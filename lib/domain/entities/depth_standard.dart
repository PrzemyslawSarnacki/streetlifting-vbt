import '../../core/constants/tracking_constants.dart';

/// How deep a dip must go to count as a valid rep.
///
/// This is a **competition rule**, not a property of the movement: the same
/// weighted dip is judged differently by different federations, so the athlete
/// chooses the standard they train under and it persists in [AppSettings].
///
/// Both standards reduce to a threshold on one measurable quantity — how far the
/// shoulder sits below the elbow at the turnaround. Because the upper arm runs from
/// shoulder to elbow, "shoulder level with the elbow" is geometrically identical to
/// "upper arm horizontal", so one enum covers both without a second detector.
enum DipDepthStandard {
  /// Upper arm reaches horizontal (parallel to the floor) at the bottom.
  ///
  /// The common streetlifting and gym standard, and the default.
  upperArmBelowHorizontal,

  /// Shoulder drops clearly below the elbow.
  ///
  /// The stricter standard. Requires roughly half an upper arm of extra depth
  /// beyond [upperArmBelowHorizontal] — the smallest drop that reads as
  /// unambiguous rather than a judgement call.
  shoulderBelowElbow;

  String get label => switch (this) {
    DipDepthStandard.upperArmBelowHorizontal => 'Upper arm parallel',
    DipDepthStandard.shoulderBelowElbow => 'Shoulder below elbow',
  };

  String get description => switch (this) {
    DipDepthStandard.upperArmBelowHorizontal =>
      'Passes when the upper arm reaches horizontal at the bottom.',
    DipDepthStandard.shoulderBelowElbow =>
      'Passes only when the shoulder drops clearly below the elbow.',
  };

  /// Depth margin required for a pass, in metres.
  ///
  /// Positive means the shoulder must be *below* the elbow by that much. The
  /// tolerance is applied in the athlete's favour so a rep that is visually correct
  /// is not failed over a centimetre of detection error.
  double thresholdMeters(double toleranceMeters) => switch (this) {
    DipDepthStandard.upperArmBelowHorizontal => -toleranceMeters,
    DipDepthStandard.shoulderBelowElbow =>
      BodyProportions.upperArmToHeightRatio *
              BodyProportions.defaultHeightMeters *
              0.5 -
          toleranceMeters,
  };
}
