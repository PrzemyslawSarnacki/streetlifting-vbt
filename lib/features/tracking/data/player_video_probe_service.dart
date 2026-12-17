import 'dart:io';

import 'package:video_player/video_player.dart';

import '../../../core/error/app_exception.dart';
import '../../../core/logging/app_logger.dart';
import '../domain/video_probe_service.dart';

/// [VideoProbeService] implemented on top of `video_player`.
///
/// ## Why the player probes instead of a decoder
///
/// Initialising the platform player is the cheapest way to obtain duration and
/// coded dimensions with no extra native dependency, and it exercises exactly
/// the same platform stack the player screen will use — so "the probe worked but
/// playback fails" cannot happen.
///
/// The trade-off is that `video_player` exposes no frame rate. Rather than
/// guessing, this returns `frameRate: null`; [VideoClip.effectiveFrameRate] then
/// documents the assumption and the UI labels it "(assumed)". Phase 3's decoder
/// probe fills in the real value.
class PlayerVideoProbeService implements VideoProbeService {
  PlayerVideoProbeService({required this._logger});

  final AppLogger _logger;

  @override
  String get backendName => 'video_player';

  @override
  Future<ProbedVideoMetadata> probe(File file) async {
    if (!await file.exists()) {
      throw VideoProcessingException(
        'The selected video no longer exists on the device.',
      );
    }

    final controller = VideoPlayerController.file(file);
    try {
      await controller.initialize();
      final value = controller.value;
      if (!value.isInitialized) {
        throw const VideoProcessingException(
          'The selected file is not a playable video.',
        );
      }

      return ProbedVideoMetadata(
        duration: value.duration,
        width: value.size.width.round(),
        height: value.size.height.round(),
        rotationDegrees: _normaliseRotation(value.rotationCorrection),
      );
    } on VideoProcessingException {
      rethrow;
    } catch (error, stackTrace) {
      _logger.warning('Failed to probe ${file.path}: $error');
      throw VideoProcessingException(
        'This video could not be read. It may be damaged or use an '
        'unsupported codec.',
        cause: error,
        stackTrace: stackTrace,
      );
    } finally {
      // `dispose()` is safe to await in `finally` and is the only thing that
      // releases the platform texture; leaking it here would eventually exhaust
      // the decoder pool on Android.
      await controller.dispose();
    }
  }

  /// Collapses the platform's rotation into `0/90/180/270`.
  static int _normaliseRotation(int degrees) {
    final normalised = degrees % 360;
    final positive = normalised < 0 ? normalised + 360 : normalised;
    if (positive >= 45 && positive < 135) {
      return 90;
    }
    if (positive >= 135 && positive < 225) {
      return 180;
    }
    if (positive >= 225 && positive < 315) {
      return 270;
    }
    return 0;
  }
}
