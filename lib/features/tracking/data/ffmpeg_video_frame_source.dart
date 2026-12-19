import 'dart:async';
import 'dart:io';

import 'package:ffmpeg_kit_flutter_new/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new/return_code.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;

import '../../../core/constants/tracking_constants.dart';
import '../../../core/error/app_exception.dart';
import '../../../core/logging/app_logger.dart';
import '../../../domain/entities/video_clip.dart';
import '../../../domain/repositories/video_storage.dart';
import '../domain/analysis/video_frame.dart';
import '../domain/analysis/video_frame_source.dart';

/// A running frame extraction: [done] completes with `true` on success, and [cancel]
/// stops it early.
typedef RunningExtraction = ({Future<bool> done, Future<void> Function() cancel});

/// Starts FFmpeg with the given arguments without waiting for it to finish.
typedef FrameExtractor = Future<RunningExtraction> Function(List<String> arguments);

/// Decodes a clip into JPEG frames on disk using FFmpeg.
///
/// ## Why FFmpeg writes files instead of frames reaching Dart
///
/// ML Kit's most reliable input on both platforms is `InputImage.fromFilePath`: it
/// reads the JPEG itself, so there is no colour-format conversion, no stride
/// arithmetic and no 3 MB `Uint8List` per frame crossing the platform channel.
///
/// ## Two files per frame
///
/// Next to each JPEG, FFmpeg writes the same frame as a small grayscale PGM at the size
/// the plate search works at. Decoding a JPEG in Dart and averaging it down to gray cost
/// more than half of the plate search itself; FFmpeg does both natively in the same pass.
///
/// ## Frames are handed out while FFmpeg is still decoding
///
/// A frame is ready once FFmpeg has started writing the next one (each image file is
/// closed before the next is opened) or has finished. Analysis therefore runs alongside
/// decoding instead of after it.
///
/// ## Why sampling happens in FFmpeg, not in Dart
///
/// `fps=N` decodes once and discards unneeded frames inside the native pipeline.
///
/// ## Timestamps
///
/// Frames are emitted with **absolute clip timestamps** (`plan.windowStart + i/fps`)
/// rather than starting at zero, so the analysis can be mapped back onto the
/// player's timeline without a second offset to keep in sync.
class FfmpegVideoFrameSource implements VideoFrameSource {
  FfmpegVideoFrameSource({
    required VideoStorage storage,
    required AppLogger logger,
    FrameExtractor? extractor,
    bool? isAvailable,
    Duration pollInterval = const Duration(milliseconds: 8),
  }) : _storage = storage,
       _logger = logger,
       _extractor = extractor ?? _ffmpegKit,
       _isAvailable = isAvailable,
       _pollInterval = pollInterval;

  final VideoStorage _storage;
  final AppLogger _logger;
  final FrameExtractor _extractor;
  final bool? _isAvailable;
  final Duration _pollInterval;

  /// JPEG quality for extracted frames (FFmpeg `-q:v`, 2 = best, 31 = worst).
  static const String _jpegQuality = '3';

  static const String _framePattern = 'frame_%05d.jpg';
  static const String _lumaPattern = 'luma_%05d.pgm';

  @override
  String get backendName => 'FFmpeg frames';

  @override
  bool get isAvailable => _isAvailable ?? (Platform.isAndroid || Platform.isIOS);

  @override
  Stream<VideoFrame> frames(VideoClip clip, VideoSamplingPlan plan) async* {
    if (!isAvailable) {
      throw const VideoProcessingException(
        'Frame decoding is only available on Android and iOS.',
      );
    }
    if (plan.estimatedFrameCount <= 0) {
      return;
    }
    final frameRate = plan.effectiveFrameRate;
    if (frameRate <= 0) {
      throw const VideoProcessingException(
        'The frame rate of this clip could not be determined.',
      );
    }

    final input = await _storage.resolve(clip.relativePath);
    if (!await input.exists()) {
      throw const VideoProcessingException(
        'The video file for this clip is missing from the device.',
      );
    }

    final workspace = await Directory.systemTemp.createTemp('liftjudge_frames_');
    String frameFile(int index) =>
        p.join(workspace.path, 'frame_${(index + 1).toString().padLeft(5, '0')}.jpg');
    String lumaFile(int index) =>
        p.join(workspace.path, 'luma_${(index + 1).toString().padLeft(5, '0')}.pgm');

    final arguments = extractionArguments(
      inputPath: input.path,
      plan: plan,
      framePattern: p.join(workspace.path, _framePattern),
      lumaPattern: p.join(workspace.path, _lumaPattern),
    );
    _logger.debug('Extracting frames: ${arguments.join(' ')}');

    RunningExtraction? extraction;
    var finished = false;
    try {
      extraction = await _extractor(arguments);
      var succeeded = false;
      unawaited(
        extraction.done.then((ok) {
          succeeded = ok;
          finished = true;
        }),
      );

      (int, int)? dimensions;
      var index = 0;
      while (true) {
        // Read the flag first: once FFmpeg is done, every file it wrote is complete.
        final done = finished;
        final ready = done
            ? File(frameFile(index)).existsSync()
            : File(frameFile(index + 1)).existsSync() &&
                  File(lumaFile(index + 1)).existsSync();
        if (!ready) {
          if (done) {
            break;
          }
          await Future<void>.delayed(_pollInterval);
          continue;
        }

        dimensions ??= await _probeDimensions(File(frameFile(index)));
        final luma = lumaFile(index);
        yield VideoFrame(
          index: index,
          timestamp:
              plan.windowStart +
              Duration(
                microseconds: (index * Duration.microsecondsPerSecond / frameRate)
                    .round(),
              ),
          width: dimensions.$1,
          height: dimensions.$2,
          filePath: frameFile(index),
          lumaFilePath: File(luma).existsSync() ? luma : null,
        );
        index++;
      }

      if (!succeeded && index == 0) {
        throw const VideoProcessingException(
          'The video could not be decoded. It may use a codec this device does not '
          'support.',
        );
      }
      if (!succeeded) {
        _logger.warning('FFmpeg stopped early; analysing the $index frames it wrote.');
      }
      if (index == 0) {
        throw const VideoProcessingException(
          'No frames could be extracted from this clip.',
        );
      }
    } finally {
      // Runs on normal completion *and* on subscription cancel, which is what stops an
      // abandoned analysis from decoding on and filling the cache directory.
      if (extraction != null && !finished) {
        await extraction.cancel();
      }
      await _deleteQuietly(workspace);
    }
  }

  /// The FFmpeg command: one decode, two outputs.
  ///
  /// `-ss` before `-i` jumps to the keyframe before the window and then decodes up to
  /// the exact start (FFmpeg's accurate seek, on by default when re-encoding), so a trim
  /// that starts late in the file no longer decodes everything before it.
  static List<String> extractionArguments({
    required String inputPath,
    required VideoSamplingPlan plan,
    required String framePattern,
    required String lumaPattern,
  }) {
    final rate = plan.effectiveFrameRate <= 0
        ? plan.targetFrameRate.toDouble()
        : plan.effectiveFrameRate;
    final cap = plan.maxShortEdgePx;
    final frames = '${plan.estimatedFrameCount + 10}';
    return <String>[
      '-y',
      '-ss',
      _seekSeconds(plan.windowStart),
      // On the input, so it bounds both outputs; after `-i` it would only bound the first.
      '-t',
      _seconds(plan.windowDuration),
      '-i',
      inputPath,
      '-filter_complex',
      // `fps` first so scaling only touches kept frames.
      '[0:v]fps=${rate.toStringAsFixed(3)},split=2[pose][plate];'
          '[pose]${cap != null && cap > 0 ? _shortEdge(cap) : 'null'}[jpeg];'
          '[plate]${_shortEdge(PlateGeometry.rimAnalysisShortEdgePx)}:flags=area,'
          'format=gray[luma]',
      '-map',
      '[jpeg]',
      '-q:v',
      _jpegQuality,
      // Slack so a slightly optimistic frame-count estimate never truncates a rep.
      '-frames:v',
      frames,
      framePattern,
      '-map',
      '[luma]',
      '-frames:v',
      frames,
      lumaPattern,
    ];
  }

  /// Scales the short edge to at most [edge], keeping the aspect ratio with an even long
  /// edge, whichever way up the video is.
  static String _shortEdge(int edge) =>
      "scale='if(lt(iw,ih),min($edge,iw),-2)':'if(lt(iw,ih),-2,min($edge,ih))'";

  /// Rounded down to the millisecond: FFmpeg drops a frame that starts even a fraction
  /// before the seek point, so rounding up could lose the first frame of the window.
  static String _seekSeconds(Duration duration) =>
      (duration.inMilliseconds / Duration.millisecondsPerSecond).toStringAsFixed(3);

  static String _seconds(Duration duration) =>
      (duration.inMicroseconds / Duration.microsecondsPerSecond)
          .toStringAsFixed(3);

  static Future<RunningExtraction> _ffmpegKit(List<String> arguments) async {
    final done = Completer<bool>();
    final session = await FFmpegKit.executeWithArgumentsAsync(
      arguments,
      (session) async {
        final code = await session.getReturnCode();
        done.complete(ReturnCode.isSuccess(code));
      },
    );
    return (
      done: done.future,
      cancel: () => FFmpegKit.cancel(session.getSessionId()),
    );
  }

  /// Reads real pixel dimensions from a decoded frame.
  ///
  /// Necessary rather than convenient: FFmpeg silently applies the container's
  /// rotation and constrains odd scale factors, so the planned dimensions are a
  /// prediction, not a fact. Normalising landmarks against a predicted size would
  /// introduce a systematic scale error into every velocity.
  Future<(int width, int height)> _probeDimensions(File frame) async {
    final bytes = await frame.readAsBytes();
    final decoded = img.decodeImage(bytes);
    if (decoded == null) {
      throw const VideoProcessingException(
        'Extracted frames could not be read back.',
      );
    }
    return (decoded.width, decoded.height);
  }

  Future<void> _deleteQuietly(Directory directory) async {
    try {
      if (await directory.exists()) {
        await directory.delete(recursive: true);
      }
    } on FileSystemException catch (error) {
      _logger.warning('Could not remove the frame workspace: $error');
    }
  }
}
