import '../../../../core/constants/tracking_constants.dart';
import 'plate_track.dart';
import 'tracked_point.dart';

/// The plate the app proposes to use as its ruler.
///
/// ## Why a plate, and why it needs confirming
///
/// A regulation plate is a known 450 mm circle, which makes it the best scale
/// reference available: converting pixels to metres from a known object is exact, where
/// converting from body height depends on the athlete's declared height *and* on the pose
/// model seeing their whole body in frame.
///
/// But a detector that guesses wrong is worse than no detector, because a wrong scale
/// silently multiplies every velocity. So the app reports *which* plate it found, with
/// enough geometry to draw a ring around it on the reference frame, and lets the athlete
/// confirm or correct it. That is the difference between a measurement and a claim.
class PlateReference {
  const PlateReference({
    required this.centerX,
    required this.centerY,
    required this.radiusFraction,
    required this.presence,
    required this.confidence,
    required this.timestamp,
    required this.detectedFrames,
  });

  /// Normalised centre of the best detection (`0..1` of width).
  final double centerX;

  /// Normalised centre of the best detection (`0..1` of height).
  final double centerY;

  /// Median radius across the run, as a fraction of the frame's short edge.
  ///
  /// The median rather than the mean or the best single frame: occlusion cuts a
  /// plate into a crescent whose "radius" is small, and a single frame's estimate is
  /// the noisiest sample available.
  final double radiusFraction;

  /// Fraction of analysed frames in which this plate was seen, `0..1`.
  final double presence;

  /// Confidence of the best single detection, `0..1`.
  final double confidence;

  /// Clip-relative time of the frame this reference should be previewed at.
  final Duration timestamp;

  /// How many frames contributed.
  final int detectedFrames;

  /// Whether the reference is strong enough to be offered as a preset option.
  bool get isStrong =>
      detectedFrames >= PlateGeometry.stabilityFrames &&
      presence >= PlateGeometry.minimumReferencePresence;

  /// Implied metres per short-edge length for a plate of [diameterMeters].
  ///
  /// The plate's radius in short-edge units is [radiusFraction], so one short edge spans
  /// `radius / radiusFraction` metres.
  double metersPerShortEdgeFor(double diameterMeters) {
    final radiusMeters = diameterMeters / 2;
    if (radiusFraction <= 0 || radiusMeters <= 0) {
      return 0;
    }
    return radiusMeters / radiusFraction;
  }

  /// Plate diameter implied by a scale, used to show what the app assumed.
  double diameterMetersFor(double metersPerShortEdge) =>
      metersPerShortEdge * radiusFraction * 2;

  @override
  String toString() =>
      'PlateReference(r=${radiusFraction.toStringAsFixed(3)}, '
      'presence=${presence.toStringAsFixed(2)}, '
      'frames=$detectedFrames)';
}

/// One plate detection together with when it happened.
class PlateObservation {
  const PlateObservation({required this.plate, required this.timestamp});

  final PlateDetection plate;
  final Duration timestamp;
}

/// Collapses per-frame plate detections into the single plate worth offering.
///
/// ## Grouping by radius, not by position
///
/// A plate on a barbell moves: in a squat it travels most of the frame's height every
/// rep. Clustering by position would split one plate into a dozen "different" plates and
/// then pick whichever happened to sit still. Radius is constant for a given physical
/// plate at a given distance, so it is the property that actually identifies "the same
/// plate".
///
/// Buckets are coarse (5% of the short edge) because the detector's radius estimate is
/// itself noisy; two genuinely different plates in one clip differ by far more than that.
abstract final class PlateReferenceBuilder {
  /// Bucket width in short-edge units.
  static const double _radiusBucketWidth = 0.05;

  /// Returns the strongest reference, or `null` when nothing is worth offering.
  ///
  /// [frameCount] is the number of analysed frames, used to compute presence. A plate
  /// seen in a single frame is a coincidence, not a reference.
  static PlateReference? build(
    List<PlateObservation> observations, {
    required int frameCount,
  }) {
    final candidates = buildCandidates(
      observations,
      frameCount: frameCount,
    );
    return candidates.isEmpty ? null : candidates.first;
  }

  /// Every plate worth offering, strongest first.
  ///
  /// ## Why more than one
  ///
  /// A gym frame can contain a plate on each side of the bar, plus a saturated object that
  /// is not a plate at all. Picking one and hoping leaves the athlete with no way to say
  /// "no, the other one" — which is precisely the complaint that prompted this. Returning
  /// a ranked list lets the UI draw each candidate and let the athlete choose, which is the
  /// only reliable answer to "which of these is a plate".
  ///
  /// Candidates are separate physical plates, distinguished by radius, so two plates at
  /// the same distance appear once. That is intentional: either gives the same scale.
  static List<PlateReference> buildCandidates(
    List<PlateObservation> observations, {
    required int frameCount,
  }) {
    if (observations.isEmpty || frameCount <= 0) {
      return const <PlateReference>[];
    }

    final buckets = <int, List<PlateObservation>>{};
    for (final observation in observations) {
      final radius = observation.plate.radiusFraction;
      if (radius <= 0) {
        continue;
      }
      final key = (radius / _radiusBucketWidth).round();
      buckets.putIfAbsent(key, () => <PlateObservation>[]).add(observation);
    }

    if (buckets.isEmpty) {
      return const <PlateReference>[];
    }

    final clusters = buckets.values
        .where((bucket) => bucket.length / frameCount >=
            PlateGeometry.minimumReferencePresence)
        .toList()
      ..sort((a, b) => _better(a, b) ? -1 : 1);

    return <PlateReference>[
      for (final cluster in clusters.take(PlateGeometry.maximumReferenceCandidates))
        _toReference(cluster, frameCount),
    ];
  }

  /// The reference for a plate that was followed through the clip.
  ///
  /// The preview frame is one where the plate has its typical size, so the ring drawn on
  /// the still fits it.
  static PlateReference fromTrack(
    PlateTrack track, {
    required List<Duration> timestamps,
  }) {
    final radius = track.perspective.referenceRadius;
    int? best;
    var bestScore = double.negativeInfinity;
    for (var i = 0; i < track.detections.length; i++) {
      final plate = track.detections[i];
      if (plate == null) {
        continue;
      }
      final score =
          plate.confidence - 4 * (plate.radiusFraction / radius - 1).abs();
      if (score > bestScore) {
        bestScore = score;
        best = i;
      }
    }
    final plate = track.detections[best!]!;
    return PlateReference(
      centerX: plate.centerX,
      centerY: plate.centerY,
      radiusFraction: radius,
      presence: track.coverage,
      confidence: plate.confidence,
      timestamp: timestamps[best],
      detectedFrames: track.detectedCount,
    );
  }

  /// Converts a cluster of observations into a reference.
  static PlateReference _toReference(
    List<PlateObservation> bucket,
    int frameCount,
  ) {
    final radii = _sortedRadii(bucket);
    final strongest = _mostConfident(bucket);
    return PlateReference(
      centerX: strongest.plate.centerX.clamp(0.0, 1.0),
      centerY: strongest.plate.centerY.clamp(0.0, 1.0),
      radiusFraction: radii[radii.length ~/ 2],
      presence: (bucket.length / frameCount).clamp(0.0, 1.0),
      confidence: strongest.plate.confidence.clamp(0.0, 1.0),
      timestamp: strongest.timestamp,
      detectedFrames: bucket.length,
    );
  }

  static List<double> _sortedRadii(List<PlateObservation> bucket) {
    final radii = bucket.map((item) => item.plate.radiusFraction).toList()
      ..sort();
    return radii;
  }

  static PlateObservation _mostConfident(List<PlateObservation> bucket) {
    var best = bucket.first;
    for (final item in bucket.skip(1)) {
      if (item.plate.confidence > best.plate.confidence) {
        best = item;
      }
    }
    return best;
  }

  static bool _better(
    List<PlateObservation> candidate,
    List<PlateObservation> incumbent,
  ) {
    if (candidate.length != incumbent.length) {
      return candidate.length > incumbent.length;
    }
    final candidateConfidence = _mostConfident(candidate).plate.confidence;
    final incumbentConfidence = _mostConfident(incumbent).plate.confidence;
    if ((candidateConfidence - incumbentConfidence).abs() > 1e-6) {
      return candidateConfidence > incumbentConfidence;
    }
    final candidateRadius = _medianRadius(candidate);
    return candidateRadius < _medianRadius(incumbent);
  }

  static double _medianRadius(List<PlateObservation> bucket) {
    final sorted = _sortedRadii(bucket);
    return sorted[sorted.length ~/ 2];
  }

  /// Chooses the scale for a confirmed plate, guarding against a nonsense diameter.
  ///
  /// Returns `null` when the implied scale is outside the plausible range for a phone
  /// camera, so a mis-tapped plate cannot produce a scale that silently doubles every
  /// velocity.
  static double? confirmedMetersPerShortEdge({
    required PlateReference reference,
    required double diameterMeters,
  }) {
    final scale = reference.metersPerShortEdgeFor(diameterMeters);
    if (scale <= 0 || !scale.isFinite) {
      return null;
    }
    if (scale < ScaleLimits.minimumMetersPerShortEdge ||
        scale > ScaleLimits.maximumMetersPerShortEdge) {
      return null;
    }
    // Sanity: a plate larger than this fraction of the frame is not a plate.
    if (reference.radiusFraction > PlateGeometry.maximumRadiusFraction) {
      return null;
    }
    return scale;
  }
}
