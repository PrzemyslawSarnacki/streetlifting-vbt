import '../../../../core/constants/tracking_constants.dart';
import 'plate_region.dart';
import 'video_frame.dart';

/// The point whose vertical motion defines the lift's velocity.
///
/// ## Why the source is recorded on every sample
///
/// A hybrid tracker may resolve a plate in one frame and a shoulder landmark in
/// the next (occlusion, a glare, an athlete stepping in front of the bar). The
/// two points have different offsets, so splicing them into one position series
/// injects a fake displacement — a jump the segmenter would read as a very fast
/// rep.
///
/// Carrying the source lets the signal builder split the series into contiguous
/// runs and reject any rep that spans a switch. That turns a silent corruption
/// into a visibly dropped rep, which is the correct trade.
enum TrackedPointSource {
  /// Centre of a detected barbell plate.
  plate,

  /// Midpoint of the two shoulders — the closest body proxy for bar height on a
  /// back squat, and the standard reference for body displacement on dips and
  /// pull-ups.
  shoulders,

  /// Midpoint of the two hips. Fallback when the shoulders are occluded (a
  /// bench-press setup, a deep squat behind a rack upright).
  hips,

  /// Midpoint of the two wrists. Used for movements where the hands carry the
  /// load and the body is what moves relative to them.
  wrists,

  /// Midpoint of the two elbows. Last resort before giving up.
  elbows;

  /// Whether this source came from a known physical object rather than a body
  /// landmark (which determines which calibration is valid).
  bool get isLoadBased => this == TrackedPointSource.plate;

  String get label => switch (this) {
    TrackedPointSource.plate => 'Plate',
    TrackedPointSource.shoulders => 'Shoulders',
    TrackedPointSource.hips => 'Hips',
    TrackedPointSource.wrists => 'Wrists',
    TrackedPointSource.elbows => 'Elbows',
  };
}

/// A resolved tracking sample for one frame.
class TrackedPoint {
  const TrackedPoint({
    required this.x,
    required this.y,
    required this.confidence,
    required this.source,
  });

  /// Normalised horizontal position (`0..1` of frame width).
  final double x;

  /// Normalised vertical position (`0..1` of frame height).
  ///
  /// Image space grows downwards, so a *rising* athlete has a *decreasing* y.
  /// The signal builder flips the sign once, centrally, so no algorithm below it
  /// has to remember which way is up.
  final double y;

  /// 0..1 confidence in this sample.
  final double confidence;

  final TrackedPointSource source;

  /// Whether this sample may be used for analysis.
  bool get isReliable => confidence > 0 && confidence.isFinite;

  @override
  String toString() =>
      'TrackedPoint(${source.name}, ${x.toStringAsFixed(3)}, '
      '${y.toStringAsFixed(3)}, ${confidence.toStringAsFixed(2)})';
}

/// A plate found in one frame.
///
/// Radius is expressed as a fraction of the frame's **short edge** so it feeds
/// [ScaleCalibration.fromPlate] without any geometry knowledge leaking into the
/// detector.
class PlateDetection {
  const PlateDetection({
    required this.centerX,
    required this.centerY,
    required this.radiusFraction,
    required this.confidence,
  });

  /// Normalised centre (`0..1` of width).
  final double centerX;

  /// Normalised centre (`0..1` of height).
  final double centerY;

  /// Radius as a fraction of the frame's short edge.
  final double radiusFraction;

  final double confidence;

  /// Stable identity for temporal matching: two detections of the same plate
  /// differ by far less than this.
  bool isSamePlateAs(PlateDetection? other) {
    if (other == null) {
      return false;
    }
    final radiusDelta = (radiusFraction - other.radiusFraction).abs();
    final reference = radiusFraction <= 0 ? 1.0 : radiusFraction;
    return radiusDelta / reference <= PlateGeometry.stabilityRadiusTolerance;
  }
}

/// Contract for finding a barbell plate in a frame.
///
/// Deliberately separate from [PoseEstimator] and from the tracking strategy:
/// plate detection is the component most likely to be replaced by a trained
/// model later, and it must be swappable without touching pose or segmentation
/// code.
///
/// Implementations should return `null` rather than a low-confidence guess. The
/// hybrid tracker treats every returned detection as a claim that a plate is
/// present, and a wrong claim is more damaging than a miss.
abstract interface class PlateDetector {
  /// Human-readable backend, surfaced in the analysis diagnostics.
  String get backendName;

  /// Whether this detector can run in the current build.
  bool get isAvailable;

  /// Finds the primary plate in [frame], or `null`.
  ///
  /// [region] narrows the search to a circle the athlete marked. Implementations that can
  /// honour it must not return anything centred outside that circle: the whole point of the
  /// marker is to exclude the objects the athlete has already rejected.
  Future<PlateDetection?> detect(VideoFrame frame, {PlateRegion? region});
}
