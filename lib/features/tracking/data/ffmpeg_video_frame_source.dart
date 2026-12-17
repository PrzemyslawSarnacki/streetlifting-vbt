import 'dart:io';

import 'package:ffmpeg_kit_flutter_new/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new/return_code.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;

import '../../../core/error/app_exception.dart';
import '../../../core/logging/app_logger.dart';
import '../../../domain/entities/video_clip.dart';
import '../../../domain/repositories/video_storage.dart';
import '../domain/analysis/video_frame.dart';
import '../domain/analysis/video_frame_source.dart';

/// Decodes a clip into JPEG frames on disk using FFmpeg.
///
/// ## Why FFmpeg writes files instead of frames reaching Dart
///
/// ML Kit's most reliable input on both platforms is `InputImage.fromFilePath`: it
/// reads the JPEG itself, so there is no colour-format conversion, no stride
/// arithmetic and no 3 MB `Uint8List` per frame crossing the platform channel.
/// FFmpeg performs hardware-accelerated decode and writes JPEGs far faster than
/// Dart could rotate and scale them.
///
/// ## Why sampling happens in FFmpeg, not in Dart
///
/// `-vf fps=N` decodes once and discards unneeded frames inside the native
/// pipeline. Decoding every frame at 60 fps and dropping every other one in Dart
/// would double the work and the I/O for an identical result.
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
  }) : _storage = storage,
       _logger = logger;

  final VideoStorage _storage;
  final AppLogger _logger;

  /// JPEG quality for extracted frames (FFmpeg `-q:v`, 2 = best, 31 = worst).
  ///
  /// 3 keeps keypoint-relevant edges crisp while halving the file size of a 2,
  /// which matters because ML Kit reads each file from disk.
  static const String _jpegQuality = '3';

  @override
  String get backendName => 'FFmpeg frames';

  @override
  bool get isAvailable => Platform.isAndroid || Platform.isIOS;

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

    final input = await _storage.resolve(clip.relativePath);
    if (!await input.exists()) {
      throw const VideoProcessingException(
        'The video file for this clip is missing from the device.',
      );
    }

    final workspace = await Directory.systemTemp.createTemp('liftjudge_frames_');
    final pattern = p.join(workspace.path, 'frame_%05d.jpg');

    try {
      await _runExtraction(
        input: input,
        plan: plan,
        outputPattern: pattern,
      );

      final files = await _extractedFiles(workspace);
      if (files.isEmpty) {
        throw const VideoProcessingException(
          'No frames could be extracted from this clip.',
        );
      }

      final dimensions = await _probeDimensions(files.first);
      final frameRate = plan.effectiveFrameRate;
      if (frameRate <= 0) {
        throw const VideoProcessingException(
          'The frame rate of this clip could not be determined.',
        );
      }

      for (var index = 0; index < files.length; index++) {
        final timestamp = plan.windowStart +
            Duration(
              microseconds: (index * Duration.microsecondsPerSecond / frameRate)
                  .round(),
            );

        yield VideoFrame(
          index: index,
          timestamp: timestamp,
          width: dimensions.$1,
          height: dimensions.$2,
          filePath: files[index].path,
        );
      }
    } finally {
      // Clean-up runs on normal completion *and* on subscription cancel, which is
      // what stops an abandoned analysis from filling the cache directory.
      await _deleteQuietly(workspace);
    }
  }

  Future<void> _runExtraction({
    required File input,
    required VideoSamplingPlan plan,
    required String outputPattern,
  }) async {
    final arguments = <String>[
      '-y',
      '-i',
      input.path,
      // `-ss` after `-i` seeks by decoding, which is frame-accurate. Placing it
      // before `-i` is faster but rounds to a keyframe — up to half a second of
      // error at the start of a rep, which would shift every measured velocity.
      '-ss',
      _seconds(plan.windowStart),
      '-t',
      _seconds(plan.windowDuration),
      '-vf',
      _videoFilter(plan),
      '-q:v',
      _jpegQuality,
      // Slack so a slightly optimistic frame-count estimate never truncates a rep.
      '-frames:v',
      '${plan.estimatedFrameCount + 10}',
      outputPattern,
    ];

    _logger.debug('Extracting frames: ${arguments.join(' ')}');

    final session = await FFmpegKit.executeWithArguments(arguments);
    final returnCode = await session.getReturnCode();

    if (!ReturnCode.isSuccess(returnCode)) {
      final logs = await session.getOutput();
      _logger.warning('FFmpeg failed (${returnCode?.getValue()}): $logs');
      throw VideoProcessingException(
        'The video could not be decoded. It may use a codec this device does not '
        'support.',
      );
    }
  }

  /// Builds the `-vf` chain.
  ///
  /// Scaling is requested only when the plan says the source is larger than the
  /// inference budget, and `-2` keeps the aspect ratio with an even height (some
  /// JPEG encoders reject odd dimensions).
  static String _videoFilter(VideoSamplingPlan plan) {
    // `fps` first so the expensive `scale` only touches kept frames.
    final rate = plan.effectiveFrameRate <= 0
        ? plan.targetFrameRate.toDouble()
        : plan.effectiveFrameRate;
    final parts = <String>['fps=${rate.toStringAsFixed(3)}'];
    final cap = plan.maxShortEdgePx;
    if (cap != null && cap > 0) {
      parts.add('scale=$cap:-2');
    }
    return parts.join(',');
  }

  static String _seconds(Duration duration) =>
      (duration.inMicroseconds / Duration.microsecondsPerSecond)
          .toStringAsFixed(3);

  /// Lists extracted frames in numeric order.
  ///
  /// Sorting by name is safe because FFmpeg zero-pads the index, and it avoids
  /// relying on directory listing order, which is not guaranteed to be sorted.
  Future<List<File>> _extractedFiles(Directory workspace) async {
    final files = <File>[];
    await for (final entity in workspace.list()) {
      if (entity is File && entity.path.endsWith('.jpg')) {
        files.add(entity);
      }
    }
    files.sort((a, b) => a.path.compareTo(b.path));
    return files;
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
