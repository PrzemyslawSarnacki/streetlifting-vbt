import '../../../../core/constants/tracking_constants.dart';

/// A circle the athlete drew over a plate, in normalised frame coordinates.
///
/// ## Why the athlete can mark the plate instead of trusting the detector
///
/// The colour detector is a heuristic: it finds a saturated, round, plate-sized blob. In
/// a real gym that describes a knee sleeve, a bottle, a logo or a bright patch of floor as
/// readily as it describes a plate, and no threshold tuning fixes that — the information
/// simply is not in the pixels. What *is* available is the athlete, who can point at the
/// plate in one gesture.
///
/// Two jobs come out of that one gesture:
///
/// 1. **Search gating.** The detector is only asked about the marked circle, so the arm it
///    kept confusing for a plate is never even a candidate. As the set progresses the
///    search window follows the last detection, which is ordinary template tracking.
/// 2. **A velocity source.** With the plate marked, the athlete has said "this object is
///    the load", so velocity is measured from that object and nothing else. Falling back
///    to a shoulder midpoint at that point would be measuring something they explicitly
///    rejected.
///
/// `radiusFraction` is a fraction of the frame's **short edge**, matching
/// [PlateDetection.radiusFraction] and [PlateReference.radiusFraction], so the drawn value
/// can be used directly as a scale reference when no detection survives.
class PlateRegion {
  const PlateRegion({
    required this.centerX,
    required this.centerY,
    required this.radiusFraction,
  });

  /// Horizontal centre, `0..1` of frame width.
  final double centerX;

  /// Vertical centre, `0..1` of frame height.
  final double centerY;

  /// Radius as a fraction of the frame's short edge.
  final double radiusFraction;

  /// Whether a normalised point falls inside the circle.
  bool contains(double x, double y, {required double aspectRatio}) {
    if (aspectRatio <= 0 || radiusFraction <= 0) {
      return false;
    }
    // The circle is round in pixels. `x` is normalised by the width and `y` by the
    // height, so the horizontal offset is scaled by the aspect ratio to bring both axes
    // into the same units; the radius is a fraction of the *short* edge, so the limit is
    // additionally scaled by the aspect ratio for a portrait frame whose short edge is
    // the width.
    final dx = (x - centerX) * aspectRatio;
    final dy = y - centerY;
    final shortEdge = aspectRatio < 1 ? aspectRatio : 1.0;
    final limit = radiusFraction * shortEdge;
    return dx * dx + dy * dy <= limit * limit;
  }

  /// The same circle, moved to a new centre.
  PlateRegion withCenter(double x, double y) => PlateRegion(
    centerX: x.clamp(0.0, 1.0),
    centerY: y.clamp(0.0, 1.0),
    radiusFraction: radiusFraction,
  );

  /// The same centre, resized.
  PlateRegion withRadius(double radius) => PlateRegion(
    centerX: centerX,
    centerY: centerY,
    radiusFraction: radius.clamp(
      PlateGeometry.minimumRadiusFraction,
      PlateGeometry.maximumSearchRadiusFraction,
    ),
  );

  /// Pixel bounds of the circle's bounding box in an image of [width] × [height].
  ///
  /// Returned as inclusive pixel coordinates clamped to the image, which is what the blob
  /// scan needs. A circle is round in pixels, so one radius works for both axes; the
  /// normalised extent differs per axis only because the axes are normalised differently.
  ({int left, int top, int right, int bottom}) pixelBounds({
    required int width,
    required int height,
  }) {
    if (width <= 0 || height <= 0) {
      return (left: 0, top: 0, right: 0, bottom: 0);
    }
    final shortEdge = width < height ? width : height;
    final radiusPx = radiusFraction * shortEdge;
    final centerXPx = centerX * width;
    final centerYPx = centerY * height;
    return (
      left: (centerXPx - radiusPx).floor().clamp(0, width - 1),
      top: (centerYPx - radiusPx).floor().clamp(0, height - 1),
      right: (centerXPx + radiusPx).ceil().clamp(0, width - 1),
      bottom: (centerYPx + radiusPx).ceil().clamp(0, height - 1),
    );
  }

  /// Whether the circle is usable: finite, inside the frame and above the size floor.
  bool get isValid =>
      centerX.isFinite &&
      centerY.isFinite &&
      radiusFraction.isFinite &&
      centerX >= 0 &&
      centerX <= 1 &&
      centerY >= 0 &&
      centerY <= 1 &&
      radiusFraction >= PlateGeometry.minimumRadiusFraction &&
      radiusFraction <= PlateGeometry.maximumSearchRadiusFraction;

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is PlateRegion &&
            other.centerX == centerX &&
            other.centerY == centerY &&
            other.radiusFraction == radiusFraction;
  }

  @override
  int get hashCode => Object.hash(centerX, centerY, radiusFraction);

  @override
  String toString() =>
      'PlateRegion(${centerX.toStringAsFixed(3)}, '
      '${centerY.toStringAsFixed(3)}, r=${radiusFraction.toStringAsFixed(3)})';
}
