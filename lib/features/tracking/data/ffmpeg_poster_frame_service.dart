import 'dart:io';
import 'dart:typed_data';

import 'package:ffmpeg_kit_flutter_new/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new/return_code.dart';
import 'package:path/path.dart' as p;

import '../../../core/constants/media_constants.dart';
import '../../../core/logging/app_logger.dart';
import '../domain/poster_frame_service.dart';

/// [PosterFrameService] implemented with FFmpeg.
///
/// ## Why seek before the input
///
/// `-ss` placed *before* `-i` makes FFmpeg seek by keyframe and then discard, which is
/// far faster on a long clip. That trade is right here and wrong for analysis: a poster
/// that is a few frames off still shows the plate, while a rep boundary being a few frames
/// off corrupts a velocity.
///
/// ## Why the scale is expressed as a short edge
///
/// The same filter has to work for portrait and landscape clips. `scale=540:-2` would
/// squeeze a 4K landscape clip to 540 px wide and a portrait one to 540 px wide too,
/// leaving the portrait poster three times taller than the landscape one — and the
/// confirmation sheet crops to a square. Normalising on the short edge keeps the crop
/// consistent.
class FfmpegPosterFrameService implements PosterFrameService {
  const FfmpegPosterFrameService({required AppLogger logger}) : _logger = logger;

  final AppLogger _logger;

  /// JPEG quality, matching the analysis frame extractor: high enough that a plate edge
  /// is crisp, low enough that a library of posters stays small.
  static const String _jpegQuality = '4';

  @override
  String get backendName => 'FFmpeg poster';

  @override
  bool get isAvailable => Platform.isAndroid || Platform.isIOS;

  @override
  Future<Uint8List?> extract({
    required String absolutePath,
    required Duration at,
  }) async {
    if (!isAvailable) {
      return null;
    }
    final source = File(absolutePath);
    if (!await source.exists()) {
      return null;
    }

    final workspace = await Directory.systemTemp.createTemp('liftjudge_poster_');
    final output = p.join(workspace.path, 'poster.jpg');

    try {
      final seconds =
          (at.inMicroseconds / Duration.microsecondsPerSecond).toStringAsFixed(3);
      final session = await FFmpegKit.executeWithArguments(<String>[
        '-y',
        '-ss',
        seconds,
        '-i',
        source.path,
        '-frames:v',
        '1',
        '-vf',
        _filter,
        '-q:v',
        _jpegQuality,
        output,
      ]);

      final returnCode = await session.getReturnCode();
      if (!ReturnCode.isSuccess(returnCode)) {
        _logger.warning('Poster extraction failed for ${source.path}');
        return null;
      }

      final file = File(output);
      if (!await file.exists()) {
        return null;
      }
      return await file.readAsBytes();
    } on Object catch (error) {
      // A poster is a convenience; never let it fail an analysis.
      _logger.warning('Poster extraction threw: $error');
      return null;
    } finally {
      await _deleteQuietly(workspace);
    }
  }

  /// Downscales so the *short* edge matches [PosterLimits.shortEdgePx].
  ///
  /// `force_original_aspect_ratio=decrease` plus `-2` keeps even dimensions, and the
  /// branch avoids upscaling a clip that is already smaller than the poster size.
  static String get _filter =>
      'scale=${PosterLimits.shortEdgePx}:-2:force_original_aspect_ratio=decrease';

  Future<void> _deleteQuietly(Directory directory) async {
    try {
      if (await directory.exists()) {
        await directory.delete(recursive: true);
      }
    } on FileSystemException catch (error) {
      _logger.warning('Could not remove a poster workspace: $error');
    }
  }
}
