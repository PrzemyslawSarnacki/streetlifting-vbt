import 'dart:math' as math;

/// Resolution-independent coordinate system for tracking math.
///
/// ## The problem this solves
///
/// Pose landmarks arrive as `x` and `y` in `0..1`, but `x` is normalised against
/// the frame *width* and `y` against the frame *height*. On a portrait 1080×1920
/// clip, `dy = 0.1` is 192 px while `dx = 0.1` is 108 px — so a single scalar
/// "pixels per metre" is meaningless, and naive metres-from-normalised-units
/// maths overestimates vertical motion by the aspect ratio.
///
/// [FrameGeometry] converts a normalised point into a **short-edge** plane, where
/// one unit is exactly one short-edge length in both axes. A single scale factor
/// then applies to every direction.
///
/// ```text
/// portrait 1080×1920     landscape 1920×1080
///   shortEdge = 1080       shortEdge = 1080
///   xPerUnit = 1.0         xPerUnit = 1.778
///   yPerUnit = 1.778       yPerUnit = 1.0
/// ```
///
/// This is why squats (vertical) and barbell paths (mostly vertical with some
/// horizontal drift) can share one calibration.
class FrameGeometry {
  const FrameGeometry({required this.width, required this.height});

  final int width;
  final int height;

  /// Geometry for a frame whose dimensions are not yet known.
  ///
  /// 9:16 keeps the arithmetic sane before probing completes; callers should
  /// check [isKnown] and refuse to emit measurements.
  static const FrameGeometry unknown = FrameGeometry(width: 0, height: 0);

  bool get isKnown => width > 0 && height > 0;

  /// Length of the shorter side, in pixels.
  int get shortEdgePx => !isKnown ? 0 : math.min(width, height);

  /// How many short-edge lengths the frame spans horizontally.
  double get xSpanInShortEdges => !isKnown ? 1 : width / shortEdgePx;

  /// How many short-edge lengths the frame spans vertically.
  double get ySpanInShortEdges => !isKnown ? 1 : height / shortEdgePx;

  /// Aspect ratio (`width / height`), used by the overlay to letterbox.
  double get aspectRatio => !isKnown ? 9 / 16 : width / height;

  /// Converts a normalised vertical coordinate (`0..1`) to short-edge units.
  double vertical(double normalisedY) => normalisedY * ySpanInShortEdges;

  /// Converts a normalised horizontal coordinate (`0..1`) to short-edge units.
  double horizontal(double normalisedX) => normalisedX * xSpanInShortEdges;

  /// Straight-line distance between two normalised points, in short-edge units.
  ///
  /// Both axes are corrected, so this is a true planar distance — which matters
  /// for barbell path analysis where a bar that drifts sideways during a squat
  /// travels further than its vertical displacement alone.
  double distance(double x1, double y1, double x2, double y2) {
    final dx = horizontal(x2) - horizontal(x1);
    final dy = vertical(y2) - vertical(y1);
    return math.sqrt(dx * dx + dy * dy);
  }

  /// Fraction of the short edge occupied by a pixel count.
  double pixelsToShortEdgeFraction(double pixels) =>
      shortEdgePx <= 0 ? 0 : pixels / shortEdgePx;

  /// A normalised point's offset from the frame centre, in short-edge units.
  ///
  /// Normalising around the centre (rather than the top-left) keeps numbers small
  /// and symmetric, which makes the smoothing and derivative stages better
  /// conditioned.
  (double x, double y) centred(double normalisedX, double normalisedY) => (
    horizontal(normalisedX) - xSpanInShortEdges / 2,
    vertical(normalisedY) - ySpanInShortEdges / 2,
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is FrameGeometry && other.width == width && other.height == height;

  @override
  int get hashCode => Object.hash(width, height);

  @override
  String toString() => 'FrameGeometry(${width}x$height)';
}
