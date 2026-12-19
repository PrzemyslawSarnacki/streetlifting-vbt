import 'dart:math' as math;

import '../../tracking/domain/analysis/tracked_point.dart';

/// Where the plate is in the live frame, in the same isotropic units as the pose.
typedef PlateSighting = ({double x, double y, double radius});

/// Follows one plate from frame to frame through the rim search's candidates.
///
/// The offline analysis picks the plate after seeing the whole clip; live there is only
/// the past. The tracker locks onto the strongest candidate, then keeps the candidate
/// nearest to where the plate was, of about the same size. After a few frames without
/// one it lets go and locks on again.
class LivePlateTracker {
  /// Frames without a match before the tracker locks on afresh.
  static const int patience = 5;

  /// Weakest candidate to lock onto.
  static const double minimumConfidence = 0.5;

  /// How far the plate may move between two frames, in radii.
  static const double maximumStepRadii = 1.5;

  /// How much the radius may change between two frames.
  static const double radiusTolerance = 0.25;

  PlateSighting? _last;
  int _misses = 0;

  /// The plate in this frame, or `null`.
  ///
  /// [candidates] are normalised to an upright frame of [width] × [height] pixels; the
  /// sighting is in pixels over the long side, as the live pose is.
  PlateSighting? update(
    List<PlateDetection> candidates, {
    required double width,
    required double height,
  }) {
    final shortEdge = math.min(width, height);
    final longSide = math.max(width, height);
    PlateSighting toSighting(PlateDetection candidate) => (
      x: candidate.centerX * width / longSide,
      y: candidate.centerY * height / longSide,
      radius: candidate.radiusFraction * shortEdge / longSide,
    );

    final last = _last;
    if (last != null) {
      PlateSighting? best;
      var bestDistance = double.infinity;
      for (final candidate in candidates) {
        final sighting = toSighting(candidate);
        final step = math.sqrt(
          math.pow(sighting.x - last.x, 2) + math.pow(sighting.y - last.y, 2),
        );
        final sizeChange = (sighting.radius - last.radius).abs() / last.radius;
        if (step <= maximumStepRadii * last.radius &&
            sizeChange <= radiusTolerance &&
            step < bestDistance) {
          best = sighting;
          bestDistance = step;
        }
      }
      if (best != null) {
        _misses = 0;
        return _last = best;
      }
      if (++_misses < patience) {
        return null;
      }
    }

    PlateDetection? strongest;
    for (final candidate in candidates) {
      if (candidate.confidence >= minimumConfidence &&
          (strongest == null || candidate.confidence > strongest.confidence)) {
        strongest = candidate;
      }
    }
    _misses = 0;
    _last = strongest == null ? null : toSighting(strongest);
    return _last;
  }

  void reset() {
    _last = null;
    _misses = 0;
  }
}
