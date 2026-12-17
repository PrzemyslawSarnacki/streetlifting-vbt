import '../../../core/error/app_exception.dart';

/// A request to keep only the lift window of a recording.
class TrimRequest {
  const TrimRequest({
    required this.sourcePath,
    required this.start,
    required this.end,
  });

  final String sourcePath;
  final Duration start;
  final Duration end;

  Duration get duration => end - start;
}

/// Result of a successful trim.
class TrimResult {
  const TrimResult({
    required this.outputPath,
    required this.start,
    required this.end,
  });

  final String outputPath;
  final Duration start;
  final Duration end;
}

/// Contract for the auto-trim step of the pipeline.
///
/// The interface exists in Phase 1 so the tracking feature is written against
/// it; the FFmpeg implementation lands in Phase 3 (`ffmpeg_kit_flutter_new` is
/// already declared in `pubspec.yaml`).
abstract interface class VideoTrimmingService {
  String get backendName;

  bool get isAvailable;

  Future<TrimResult> trim(TrimRequest request);
}

/// Explicit "not wired yet" implementation.
///
/// Failing loudly with a typed exception is better than silently returning the
/// untrimmed file: callers get a clear signal and the UI can explain it.
class UnavailableVideoTrimmingService implements VideoTrimmingService {
  const UnavailableVideoTrimmingService();

  @override
  String get backendName => 'FFmpegKit (scheduled for Phase 3)';

  @override
  bool get isAvailable => false;

  @override
  Future<TrimResult> trim(TrimRequest request) async {
    throw const VideoProcessingException(
      'Auto-trim is not available in this build.',
    );
  }
}
