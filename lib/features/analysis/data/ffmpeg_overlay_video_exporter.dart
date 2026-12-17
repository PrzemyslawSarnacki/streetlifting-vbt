import 'dart:io';

import 'package:ffmpeg_kit_flutter_new/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new/return_code.dart';

import '../../../core/config/app_config.dart';
import '../../../core/logging/app_logger.dart';
import '../../analysis/domain/export/overlay_video_exporter.dart';

/// FFmpeg-backed [OverlayVideoExporter].
///
/// ## Why the export is a re-encode, not a remux
///
/// Burning a trail into the picture changes every frame, so the video stream has to be
/// decoded and re-encoded. That costs time — a 20-second set takes a few seconds — which
/// is why export is an explicit, athlete-initiated action rather than something that
/// happens on save.
///
/// ## Why the audio track is copied
///
/// `-c:a copy` keeps the original audio bit-for-bit. Re-encoding it would degrade the
/// coaching audio the athlete may be listening to for no benefit, since the overlay does
/// not touch audio.
///
/// ## Why `-preset veryfast`
///
/// This runs on a phone, foregrounded, with the athlete waiting. `medium` produces a
/// marginally smaller file for roughly three times the encode time; on a mobile encoder
/// the quality difference at a fixed CRF is not worth it.
class FfmpegOverlayVideoExporter implements OverlayVideoExporter {
  FfmpegOverlayVideoExporter({required AppLogger logger}) : _logger = logger;

  final AppLogger _logger;

  /// Constant Rate Factor. 23 is FFmpeg's default for H.264 and visually lossless at
  /// gym-video bitrates; the overlay is what matters and a higher CRF would make the
  /// thin trail line mushy.
  static const String _crf = '23';

  static const String _preset = 'veryfast';

  @override
  String get backendName => 'FFmpeg overlay';

  @override
  bool get isAvailable =>
      AppConfig.enableFfmpegExport && (Platform.isAndroid || Platform.isIOS);

  @override
  Future<OverlayExportResult> export(OverlayExportRequest request) async {
    if (!AppConfig.enableFfmpegExport) {
      throw const OverlayExportUnavailableException(
        'Overlay video export is turned off in this build.',
      );
    }
    if (!isAvailable) {
      throw const OverlayExportUnavailableException(
        'Overlay video export is only available on Android and iOS.',
      );
    }
    if (!request.isExportable) {
      throw const OverlayExportUnavailableException(
        'There is no tracked path to draw for this clip.',
      );
    }

    final source = File(request.sourcePath);
    if (!await source.exists()) {
      throw const OverlayExportUnavailableException(
        'The video file for this clip is missing from the device.',
      );
    }

    final dimensions = await _probeDimensions(source.path);
    if (dimensions == null) {
      throw const OverlayExportUnavailableException(
        'The video dimensions could not be read, so the overlay cannot be placed.',
      );
    }

    final filter = buildOverlayFilter(
      points: request.renderablePoints,
      width: dimensions.$1,
      height: dimensions.$2,
    );

    final output = File(request.outputPath);
    await output.parent.create(recursive: true);
    if (await output.exists()) {
      await output.delete();
    }

    final command =
        '-y -i "${source.path}" -vf "$filter" '
        '-c:v libx264 -preset $_preset -crf $_crf -pix_fmt yuv420p '
        '-c:a copy -movflags +faststart "${output.path}"';

    final session = await FFmpegKit.execute(command);
    final returnCode = await session.getReturnCode();

    if (!ReturnCode.isSuccess(returnCode)) {
      final logs = await session.getOutput();
      _logger.warning('Overlay export failed: ${logs ?? 'no FFmpeg output'}');
      throw const OverlayExportUnavailableException(
        'The video could not be processed. The original recording is untouched.',
      );
    }

    if (!await output.exists()) {
      throw const OverlayExportUnavailableException(
        'The export finished but produced no file.',
      );
    }

    return OverlayExportResult(
      outputPath: output.path,
      pointsDrawn: request.renderablePoints.length,
      backendName: backendName,
    );
  }

  /// Reads video dimensions with FFprobe.
  ///
  /// Returns `null` when they cannot be determined, which the caller turns into a clear
  /// message rather than a guessed overlay position.
  Future<(int, int)?> _probeDimensions(String path) async {
    final session = await FFmpegKit.execute(
      '-v error -select_streams v:0 -show_entries stream=width,height '
      '-of csv=s=x:p=0 "$path"',
    );
    final output = await session.getOutput();
    if (output == null) {
      return null;
    }
    // Expected shape: `1920x1080`.
    for (final line in output.trim().split('\n')) {
      final parts = line.trim().split('x');
      if (parts.length != 2) {
        continue;
      }
      final width = int.tryParse(parts[0]);
      final height = int.tryParse(parts[1]);
      if (width != null && height != null && width > 0 && height > 0) {
        return (width, height);
      }
    }
    return null;
  }

}
