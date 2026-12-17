import '../../../domain/entities/video_clip.dart';
import '../domain/capture_profile.dart';

/// Lifecycle of the recording screen's camera.
///
/// Modelled as a sealed hierarchy rather than a bag of booleans because the
/// states are genuinely exclusive: a camera is initialising, ready, recording,
/// saving or broken — never two of those. The compiler then forces the UI to
/// handle saving (the state that loses data if it is ignored).
sealed class CaptureStatus {
  const CaptureStatus();
}

/// Camera hardware is being opened / reconfigured.
final class CaptureInitialising extends CaptureStatus {
  const CaptureInitialising();
}

/// Camera is open and the preview is live.
final class CaptureReady extends CaptureStatus {
  const CaptureReady({
    required this.requestedProfile,
    required this.actualFrameRate,
    required this.actualShortEdgePx,
    required this.lens,
    required this.hasFlash,
    this.flashEnabled = false,
  });

  /// The rung of the fallback ladder that succeeded.
  final CaptureProfile requestedProfile;

  /// Frame rate actually configured (fps).
  final int actualFrameRate;

  /// Short edge of the actual preview stream, when the platform reports it.
  final int actualShortEdgePx;

  final CaptureLens lens;

  /// Whether the active lens has a torch.
  final bool hasFlash;

  final bool flashEnabled;

  /// Whether the resulting clips will be good enough for depth judgement.
  bool get isAnalysisGrade => CaptureProfileResolver.isAnalysisGrade(
    frameRate: actualFrameRate,
    shortEdgePx: actualShortEdgePx,
  );

  /// Diagnostics copy, e.g. `1080p · 60 fps`.
  String get qualityLabel => actualShortEdgePx > 0
      ? '${_label(actualShortEdgePx)} · $actualFrameRate fps'
      : requestedProfile.label;
}

/// Recording is in progress.
final class CaptureRecording extends CaptureStatus {
  const CaptureRecording({
    required this.elapsed,
    required this.actualFrameRate,
    required this.lens,
    this.isApproachingLimit = false,
  });

  final Duration elapsed;
  final int actualFrameRate;
  final CaptureLens lens;

  /// True once the clip is within a few seconds of [CaptureLimits.maxClipDuration]
  /// so the UI can warn before the auto-stop.
  final bool isApproachingLimit;
}

/// Recording finished; the file is being copied into the library.
final class CaptureSaving extends CaptureStatus {
  const CaptureSaving({required this.elapsed});
  final Duration elapsed;
}

/// The camera could not be used. [error] is an `AppException` or a plugin error;
/// the screen renders it through `AppErrorView`.
final class CaptureFailed extends CaptureStatus {
  const CaptureFailed(this.error);
  final Object error;
}

/// A clip was just saved; the screen navigates to it exactly once.
final class CaptureSaved extends CaptureStatus {
  const CaptureSaved({required this.clip});
  final VideoClip clip;
}

String _label(int shortEdgePx) {
  if (shortEdgePx >= 2160) {
    return '4K';
  }
  if (shortEdgePx >= 1080) {
    return '1080p';
  }
  if (shortEdgePx >= 720) {
    return '720p';
  }
  return '${shortEdgePx}p';
}
