import '../../../../core/constants/tracking_constants.dart';
import 'frame_geometry.dart';
import 'plate_perspective.dart';

/// What a calibration was derived from.
///
/// Ordered by trustworthiness (highest first) so the hybrid selector can compare
/// candidates without a separate priority table.
enum ScaleSource {
  /// A regulation-sized plate was detected. A known object ⇒ best accuracy.
  plate,

  /// The athlete's full standing height was measured against a known height.
  bodyHeight,

  /// Torso length measured against an anthropometric ratio.
  torsoLength,

  /// Nothing measurable in frame; a population-default scale was assumed.
  assumed;

  /// Whether measurements derived from this source are worth showing.
  bool get isMeasurable => this != ScaleSource.assumed;

  /// Whether the scale came from a known physical object rather than the athlete's body.
  ///
  /// A plate is the only source whose real-world size is externally defined, which is why
  /// it outranks every body-derived estimate instead of competing with them.
  bool get isPhysicallyReferenced => this == ScaleSource.plate;

  String get label => switch (this) {
    ScaleSource.plate => 'Plate size',
    ScaleSource.bodyHeight => 'Body height',
    ScaleSource.torsoLength => 'Torso length',
    ScaleSource.assumed => 'Assumed scale',
  };

  /// Short explanation shown next to the metrics, so the athlete knows how much
  /// to trust the numbers.
  String get detail => switch (this) {
    ScaleSource.plate => 'Calibrated from a detected plate (450 mm).',
    ScaleSource.bodyHeight => 'Calibrated from your height in frame.',
    ScaleSource.torsoLength => 'Estimated from torso length.',
    ScaleSource.assumed => 'No reference object found — distances are '
        'approximate.',
  };
}

/// Conversion between short-edge units and metres for one clip.
///
/// ## Why this is a value object and not four loose doubles
///
/// Every metric in the app (velocity, ROM, depth margin) is a distance divided by
/// a time. Getting the distance wrong produces numbers that *look* fine and are
/// silently 20% off, which is worse than no measurement. Making the conversion a
/// single object with a [confidence] and a [source] means:
///
/// * there is exactly one place where pixels become metres;
/// * the UI can show *how* the scale was obtained and refuse to present values it
///   cannot justify;
/// * a strategy that cannot calibrate returns [ScaleCalibration.none] instead of
///   guessing.
class ScaleCalibration {
  const ScaleCalibration({
    required this.metersPerShortEdge,
    required this.source,
    required this.confidence,
    this.perspective,
  });

  /// No usable calibration. Metres derived from this are meaningless, so
  /// [isUsable] is `false` and callers must fall back to normalised output.
  static const ScaleCalibration none = ScaleCalibration(
    metersPerShortEdge: 0,
    source: ScaleSource.assumed,
    confidence: 0,
  );

  /// How many metres one short-edge length spans in the real world.
  final double metersPerShortEdge;

  final ScaleSource source;

  /// 0..1 confidence in the calibration itself.
  final double confidence;

  /// How the scale changes with height in the picture, when a tracked plate revealed it.
  ///
  /// `null` means one scale for the whole frame.
  final PlatePerspective? perspective;

  /// Whether distances from this calibration may be presented as metres.
  bool get isUsable =>
      metersPerShortEdge > 0 && confidence >= ScaleLimits.minimumUsableConfidence;

  /// Whether the calibration came from a known physical object (a plate).
  bool get isPhysicallyReferenced => source == ScaleSource.plate;

  /// Converts a length in short-edge units to metres.
  double toMeters(double shortEdgeUnits) => shortEdgeUnits * metersPerShortEdge;

  /// Converts an image height (short-edge units, growing downwards) to metres, growing
  /// downwards too. Only differences are meaningful.
  double heightToMeters(double y) {
    final model = perspective;
    if (model == null) {
      return toMeters(y);
    }
    // The product of the last two is the real plate radius, and it stays right when the
    // athlete picks another plate size afterwards.
    return model.heightInRadii(y) * metersPerShortEdge * model.referenceRadius;
  }

  /// Converts metres back to short-edge units.
  double toShortEdgeUnits(double meters) =>
      metersPerShortEdge <= 0 ? 0 : meters / metersPerShortEdge;

  /// Converts a normalised vertical displacement to metres.
  ///
  /// The convenience used by every vertical-motion metric; the geometry handles
  /// the aspect-ratio correction.
  double verticalNormalisedToMeters(double normalisedDeltaY, FrameGeometry geometry) =>
      toMeters(geometry.vertical(normalisedDeltaY));

  /// A deliberately approximate calibration used when nothing measurable is in frame.
  ///
  /// Confidence is below [ScaleLimits.minimumUsableConfidence], so [isUsable] is `false`
  /// and every consumer treats the metres as unverified — but [metersPerShortEdge] is
  /// positive, so the pipeline can still produce reps, ranges of motion and a depth
  /// estimate. The alternative (refusing to analyse) gives the athlete nothing to correct.
  factory ScaleCalibration.assumed({required double metersPerShortEdge}) {
    return ScaleCalibration(
      metersPerShortEdge: metersPerShortEdge,
      source: ScaleSource.assumed,
      confidence: PlateGeometry.assumedScaleConfidence,
    );
  }

  /// Builds a calibration from a detected plate radius.
  ///
  /// [radiusFraction] is the plate's radius as a fraction of the frame's short
  /// edge, which is exactly what the detector measures before any geometry is
  /// applied. Returns [none] when the implied scale is physically implausible —
  /// a "plate" spanning 60% of the frame is a wall, not a plate.
  factory ScaleCalibration.fromPlate({
    required double radiusFraction,
    double confidence = PlateGeometry.confidentDetectionScore,
  }) {
    if (radiusFraction <= 0) {
      return ScaleCalibration.none;
    }

    final diameterInShortEdges = radiusFraction * 2;
    final metersPerShortEdge =
        PlateGeometry.olympicPlateDiameterMeters / diameterInShortEdges;

    if (!_isPlausible(metersPerShortEdge)) {
      return ScaleCalibration.none;
    }

    return ScaleCalibration(
      metersPerShortEdge: metersPerShortEdge,
      source: ScaleSource.plate,
      confidence: confidence.clamp(0.0, 1.0),
    );
  }

  /// Builds a calibration from the athlete's measured standing height in frame.
  ///
  /// [heightFraction] is the athlete's full pixel height as a fraction of the
  /// short edge. Only valid when head and feet are both visible — a half-body
  /// shot would halve the scale and double every velocity.
  factory ScaleCalibration.fromBodyHeight({
    required double heightFraction,
    required double athleteHeightMeters,
  }) {
    if (heightFraction <= 0 || athleteHeightMeters <= 0) {
      return ScaleCalibration.none;
    }

    final metersPerShortEdge = athleteHeightMeters / heightFraction;
    if (!_isPlausible(metersPerShortEdge)) {
      return ScaleCalibration.none;
    }

    return ScaleCalibration(
      metersPerShortEdge: metersPerShortEdge,
      source: ScaleSource.bodyHeight,
      confidence: BodyProportions.bodyScaleConfidence,
    );
  }

  /// Builds a calibration from a measured torso, using the anthropometric ratio.
  ///
  /// This is the fallback for a close-up dip or pull-up where the athlete's full
  /// height leaves the frame: the torso is the largest body segment that stays
  /// visible, so it is the only thing left to measure.
  factory ScaleCalibration.fromTorso({
    required double torsoFraction,
    required double athleteHeightMeters,
  }) {
    if (torsoFraction <= 0 || athleteHeightMeters <= 0) {
      return ScaleCalibration.none;
    }

    final torsoMeters = athleteHeightMeters * BodyProportions.torsoToHeightRatio;
    final metersPerShortEdge = torsoMeters / torsoFraction;
    if (!_isPlausible(metersPerShortEdge)) {
      return ScaleCalibration.none;
    }

    return ScaleCalibration(
      metersPerShortEdge: metersPerShortEdge,
      source: ScaleSource.torsoLength,
      // Below the body-height figure: one ratio estimate stacked on another.
      confidence: BodyProportions.bodyScaleConfidence * 0.8,
    );
  }

  /// Picks the best available calibration.
  ///
  /// Selection is confidence-first, not source-first, so a very clean body-height
  /// measurement can beat a marginal plate hit. Ties go to the more trustworthy
  /// source via the enum's declaration order.
  factory ScaleCalibration.best(Iterable<ScaleCalibration> candidates) {
    ScaleCalibration best = ScaleCalibration.none;
    for (final candidate in candidates) {
      if (!candidate.isUsable) {
        continue;
      }
      if (candidate.confidence > best.confidence ||
          (candidate.confidence == best.confidence &&
              candidate.source.index < best.source.index)) {
        best = candidate;
      }
    }
    return best;
  }

  /// Whether the implied scale is physically possible for a phone camera.
  static bool _isPlausible(double metersPerShortEdge) =>
      metersPerShortEdge >= ScaleLimits.minimumMetersPerShortEdge &&
      metersPerShortEdge <= ScaleLimits.maximumMetersPerShortEdge;

  @override
  String toString() =>
      'ScaleCalibration(${metersPerShortEdge.toStringAsFixed(2)} m/shortEdge, '
      '${source.name}, ${confidence.toStringAsFixed(2)})';
}
