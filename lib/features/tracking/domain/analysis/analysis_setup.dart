import '../../../../core/constants/tracking_constants.dart';
import 'plate_region.dart';

/// The choices the athlete makes *before* a run.
///
/// ## Why these belong to the request and not to a post-hoc correction
///
/// Everything the pipeline measures is a distance divided by a time, and the distance
/// comes from one scale decision. Correcting it afterwards works, but it means the athlete
/// reads a wrong number first and has to distrust it before they can fix it. Passing the
/// choice in means the first number they see is already the one they asked for.
///
/// Both parts are optional: with no setup the pipeline detects a plate, and falls back to
/// the athlete's body if it cannot.
class AnalysisSetup {
  const AnalysisSetup({
    this.usePlateReference = true,
    this.plateDiameterMeters = PlateGeometry.olympicPlateDiameterMeters,
    this.plateRadiusFraction,
    this.plateRegion,
    this.autoTrim,
  });

  /// Whether a detected plate should be used as the scale reference.
  ///
  /// Off means body-derived scale only. Useful when the plates in shot are the wrong size
  /// to assume, or when the athlete knows the detector will lock onto something else.
  final bool usePlateReference;

  /// Diameter of the plates being used, in metres.
  ///
  /// Defaults to a competition 450 mm plate, which is what most gyms and every
  /// competition uses. Change plates are smaller, and assuming 450 mm on a 250 mm plate
  /// scales every velocity by 1.8.
  final double plateDiameterMeters;

  /// Radius of the plate the athlete confirmed, as a fraction of the frame's short edge.
  ///
  /// Set when they picked a specific candidate, so the run does not have to re-discover
  /// it — and cannot pick a different one. `null` means "detect it".
  final double? plateRadiusFraction;

  /// The circle the athlete drew over the plate, when they marked one.
  ///
  /// This is the strongest statement of intent the app can receive: "this object is the
  /// plate". It narrows the detector to that window and makes the plate the only velocity
  /// source — see [tracksPlateManually] and [requiresPlateVelocity].
  ///
  /// `null` leaves detection entirely to the colour heuristic.
  final PlateRegion? plateRegion;

  /// Whether the athlete marked the plate themselves.
  bool get tracksPlateManually => plateRegion != null && plateRegion!.isValid;

  /// Whether velocity must come from the plate and from nothing else.
  ///
  /// True when a plate was marked: the athlete pointed at the load, so falling back to a
  /// shoulder or hip midpoint would answer a question they already answered.
  bool get requiresPlateVelocity => tracksPlateManually;

  /// Whether to cut the clip down to the detected set after the run.
  ///
  /// `null` means "whatever the settings screen says", which is the right default: the
  /// global switch is the athlete's standing preference, and this only exists so a
  /// decision can be made for *this* recording — a clip that contains nothing but the set
  /// has nothing to trim, and a clip with a minute of walking in clearly does.
  final bool? autoTrim;

  /// Whether a specific plate has been confirmed.
  bool get hasConfirmedPlate =>
      plateRadiusFraction != null && plateRadiusFraction! > 0;

  AnalysisSetup copyWith({
    bool? usePlateReference,
    double? plateDiameterMeters,
    double? plateRadiusFraction,
    bool clearPlateRadius = false,
    PlateRegion? plateRegion,
    bool clearPlateRegion = false,
    bool? autoTrim,
    bool clearAutoTrim = false,
  }) {
    return AnalysisSetup(
      usePlateReference: usePlateReference ?? this.usePlateReference,
      plateDiameterMeters: plateDiameterMeters ?? this.plateDiameterMeters,
      // `null` cannot mean "clear" for a nullable field.
      plateRadiusFraction: clearPlateRadius
          ? null
          : (plateRadiusFraction ?? this.plateRadiusFraction),
      plateRegion: clearPlateRegion
          ? null
          : (plateRegion ?? this.plateRegion),
      autoTrim: clearAutoTrim ? null : (autoTrim ?? this.autoTrim),
    );
  }

  /// A setup that ignores plates entirely.
  static const AnalysisSetup bodyOnly = AnalysisSetup(usePlateReference: false);

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is AnalysisSetup &&
            other.usePlateReference == usePlateReference &&
            other.plateDiameterMeters == plateDiameterMeters &&
            other.plateRadiusFraction == plateRadiusFraction &&
            other.plateRegion == plateRegion &&
            other.autoTrim == autoTrim;
  }

  @override
  int get hashCode => Object.hash(
    usePlateReference,
    plateDiameterMeters,
    plateRadiusFraction,
    plateRegion,
    autoTrim,
  );
}
