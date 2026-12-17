import 'dart:io';

/// Technical facts extracted from a video file.
///
/// Every field except [duration] is nullable because real-world media lies or
/// omits data: gallery imports from social apps routinely have no frame rate,
/// some containers report a rotation instead of pre-rotated dimensions, and a
/// truncated file reports nothing at all. The importer must degrade, not crash.
class ProbedVideoMetadata {
  const ProbedVideoMetadata({
    required this.duration,
    this.width = 0,
    this.height = 0,
    this.frameRate,
    this.rotationDegrees = 0,
  });

  /// Total duration of the file.
  final Duration duration;

  final int width;
  final int height;

  /// Measured frame rate, when the container exposes it.
  final double? frameRate;

  /// Clockwise rotation the player must apply (from the container's matrix).
  final int rotationDegrees;

  /// Whether the probe produced usable dimensions.
  bool get hasDimensions => width > 0 && height > 0;
}

/// Contract for reading a file's technical metadata.
///
/// Abstracted so the importer is testable without platform channels, and so
/// Phase 3 can swap in a decoder-based probe that *does* report frame rate
/// without touching the import flow.
abstract interface class VideoProbeService {
  String get backendName;

  /// Reads metadata for [file].
  ///
  /// Throws a `VideoProcessingException` when the file is unreadable or is not
  /// a video — the importer turns that into a validation failure for the
  /// athlete.
  Future<ProbedVideoMetadata> probe(File file);
}
