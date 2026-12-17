import 'dart:math' as math;

import '../../../../core/constants/tracking_constants.dart';

/// How large the plate appears at each height in the picture, and what that says about
/// real distances.
///
/// ## The problem
///
/// Phones are usually propped on the floor and tilted up. The higher the bar, the further
/// it is from the lens, so the same 450 mm plate is drawn smaller at lockout than at the
/// bottom — 30% smaller in one real squat clip. One "metres per pixel" number then
/// under-reads that squat by about a third.
///
/// ## The geometry
///
/// For a plate moving straight up and down in front of a camera pitched by `θ`, one over
/// its depth is linear in its image height `y` (measured from the picture centre), and the
/// apparent radius is proportional to one over the depth. So
///
/// ```text
/// r(y) = a + b·y          tan θ = b·f / a
/// height(y) = R · y / (cos θ · r(y))
/// ```
///
/// with `R` the real plate radius and `f` the focal length. `f` only enters through
/// `cos θ`, so a typical phone value is good enough.
///
/// With a level camera `b = 0` and this reduces to the ordinary single scale.
class PlatePerspective {
  const PlatePerspective._(this.a, this.b, this.centreY, this.referenceRadius);

  /// A plate that looks the same size everywhere.
  const PlatePerspective.constant(double radiusFraction)
    : this._(radiusFraction, 0, 0, radiusFraction);

  /// Apparent radius at the picture centre, in short-edge units.
  final double a;

  /// Change of apparent radius per short edge of image height.
  final double b;

  /// Image centre, in the same units as the `y` passed in.
  final double centreY;

  /// Typical apparent radius over the clip: the size shown to the athlete, and the one a
  /// single metres-per-short-edge figure refers to.
  final double referenceRadius;

  /// Fits the relation to observed `(y, radius)` pairs in short-edge units.
  ///
  /// Uses a robust line, then shrinks the slope towards zero when the footage cannot
  /// support it: ring noise on a level clip must not be turned into a camera tilt.
  static PlatePerspective fit(
    List<(double y, double radius)> points, {
    required double centreY,
  }) {
    assert(points.isNotEmpty, 'A fit needs at least one observation.');
    final radii = <double>[for (final p in points) p.$2]..sort();
    final median = radii[radii.length ~/ 2];
    final constant = PlatePerspective.constant(median);
    if (points.length < 12) {
      return constant;
    }

    var kept = points;
    var intercept = median;
    var slope = 0.0;
    var residualSd = 0.0;
    var spread = 0.0;
    var meanY = 0.0;
    for (var pass = 0; pass < 3; pass++) {
      final n = kept.length;
      meanY = 0;
      var meanR = 0.0;
      for (final (y, r) in kept) {
        meanY += (y - centreY) / n;
        meanR += r / n;
      }
      var sxx = 0.0;
      var sxy = 0.0;
      for (final (y, r) in kept) {
        sxx += math.pow(y - centreY - meanY, 2);
        sxy += (y - centreY - meanY) * (r - meanR);
      }
      spread = math.sqrt(sxx / n);
      if (spread < 0.02) {
        return constant;
      }
      slope = sxy / sxx;
      intercept = meanR - slope * meanY;
      final residuals = <double>[
        for (final (y, r) in kept)
          (r - intercept - slope * (y - centreY)).abs(),
      ]..sort();
      residualSd = 1.48 * residuals[residuals.length ~/ 2] + 1e-5;
      final limit = math.max(3 * residualSd, 0.02 * median);
      final next = <(double, double)>[
        for (final (y, r) in points)
          if ((r - intercept - slope * (y - centreY)).abs() <= limit) (y, r),
      ];
      if (next.length < 12 || next.length < points.length * 0.5) {
        return constant;
      }
      kept = next;
    }

    // Neighbouring frames repeat the same ring error, so they are not independent.
    final effective = math.max(2.0, kept.length / 8);
    final slopeError = residualSd / (math.sqrt(effective) * spread);
    final trust = slope * slope /
        (slope * slope + math.pow(3 * slopeError, 2));
    final b = slope * trust;
    // Pivot around the observed heights: the size there is measured, the tilt is inferred.
    final a = intercept + (slope - b) * meanY;

    final tilt = b * PlateGeometry.focalLengthShortEdges / a;
    if (a <= 0 || tilt.abs() > PlateGeometry.maximumCameraTiltTangent) {
      return constant;
    }
    return PlatePerspective._(a, b, centreY, median);
  }

  /// Expected apparent radius at image height [y].
  double radiusAt(double y) =>
      math.max(a * 0.35, a + b * (y - centreY));

  /// Camera pitch in degrees; positive when the phone looks up.
  double get cameraPitchDegrees =>
      math.atan(b * PlateGeometry.focalLengthShortEdges / a) * 180 / math.pi;

  /// Real height of image position [y], in plate radii, growing **downwards** like `y`.
  ///
  /// Only differences are meaningful.
  double heightInRadii(double y) {
    final tilt = b * PlateGeometry.focalLengthShortEdges / a;
    final cosine = 1 / math.sqrt(1 + tilt * tilt);
    return (y - centreY) / (cosine * radiusAt(y));
  }
}
