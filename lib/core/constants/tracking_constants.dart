/// Tuning for the pose-tracking, plate-detection and rep-segmentation pipeline.
///
/// Every number that changes a measurement lives here rather than inside an
/// algorithm. The reason is not tidiness: velocity and depth verdicts are
/// *coaching* outputs, and a coach must be able to retune sensitivity for a
/// lifter, a camera angle or a gym's plate colours without editing math.
///
/// Units are documented per field. The pipeline mixes pixels, metres, seconds
/// and frames, and silently mixing them is the usual source of wrong numbers.
library;

/// Physical plate geometry used to convert pixels to metres.
abstract final class PlateGeometry {
  /// Diameter of a regulation Olympic bumper plate (metres).
  ///
  /// The single most valuable calibration reference in a gym: it is a
  /// standardised, high-contrast, near-perfect circle that is almost always in
  /// frame for a barbell lift. Set by IWF/IPF specification.
  static const double olympicPlateDiameterMeters = 0.450;

  /// Radius in metres, derived once so the hot path avoids a division.
  static const double olympicPlateRadiusMeters =
      olympicPlateDiameterMeters / 2;

  /// Smallest acceptable plate radius, as a fraction of the frame's short edge.
  ///
  /// Below ~4% the plate is only a few pixels across and its centre cannot be
  /// located to better than a centimetre, which is worse than the depth
  /// tolerance it is being used to judge.
  static const double minimumRadiusFraction = 0.04;

  /// Largest acceptable plate radius as a fraction of the short edge.
  ///
  /// Guards against a wall, a screen or a light source being mistaken for a
  /// plate: at >45% of the frame the object cannot be a plate on a bar with a
  /// human in shot.
  static const double maximumRadiusFraction = 0.45;

  /// Accepted height/width ratio range of the detected blob's bounding box.
  ///
  /// A plate filmed square-on is a perfect circle (ratio 1.0); a camera angle
  /// foreshortens it into an ellipse that is narrower than it is tall, never wider.
  /// So the band runs from strongly elliptical up to slightly *over* 1.0, which
  /// absorbs rasterisation and a tilt about the horizontal axis. An earlier, tighter
  /// upper bound of 0.92 wrongly rejected every head-on plate.
  static const double minimumAspectRatio = 0.55;
  static const double maximumAspectRatio = 1.08;

  /// How many of the largest blobs are geometrically evaluated per frame.
  ///
  /// 6 is enough to include a plate that is not the biggest saturated object in the
  /// frame, while keeping the per-frame cost to a handful of bbox tests.
  static const int maximumCandidateBlobs = 6;

  /// Blobs smaller than this many analysis pixels are ignored outright.
  ///
  /// At the 160 px analysis width, 120 px² is a ~6 px radius — far below the smallest
  /// usable plate and comfortably above JPEG speckle.
  static const int minimumCandidateAreaPx = 120;

  /// Minimum fill of the bounding box (blob area / bbox area).
  ///
  /// A circle fills pi/4 ≈ 0.785. Requiring most of that rejects rings, bars,
  /// and thin bright objects that happen to be roughly square-bounded.
  static const double minimumCircularity = 0.58;

  /// Minimum mean saturation (0..1) for a pixel to count as plate-coloured.
  ///
  /// Bumper plates are *extremely* saturated; an athlete's skin, a cotton t-shirt and a
  /// painted wall are not. 0.58 is the value that separates them reliably: a lower
  /// threshold (0.45, the original) selected skin and sleeves in warm gym lighting, which
  /// is how the app ended up calling an upper arm a plate.
  ///
  /// The cost is a dull, dusty plate being missed — which is a missing measurement, not a
  /// wrong one, and the athlete can now set the plate manually.
  static const double minimumSaturation = 0.58;

  /// Minimum value/brightness (0..1) so dark plates are not detected in shadow.
  static const double minimumValue = 0.20;

  /// Minimum mean brightness of a detected blob, across the blob's own pixels.
  ///
  /// A dark navy object (a mat, a bag, navy shorts) is saturated enough to pass the
  /// per-pixel mask yet far too dark to be a plate. Measured on real clips, the false
  /// positives this rejects sat at V≈0.27–0.39 while genuine painted plates sit above
  /// 0.5. Rejecting a *missed* plate only falls back to body tracking; accepting a dark
  /// blob measures the wrong object, which is strictly worse.
  static const double minimumBlobMeanValue = 0.40;

  /// Minimum travel (fraction of the short edge) a plate must show across a clip.
  ///
  /// A plate rides the load, so it moves during a set. A saturated object that stays put
  /// — a blue mat, a kettlebell on the floor, a logo — is scenery. Requiring the plate to
  /// actually move is what stops a *static* false positive becoming the velocity source
  /// even when it survives every colour and shape test.
  static const double minimumPlateTravelFraction = 0.02;

  /// Maximum fraction of a blob's pixels that may be skin-toned before it is rejected.
  ///
  /// This is the check that stops a forearm, a thigh or a bare shoulder being read as a
  /// plate. Skin is saturated enough in bright gym lighting to survive the colour mask,
  /// and an arm bent or foreshortened can look almost circular. Half of a blob being
  /// skin is unambiguous: a plate has no skin on it.
  static const double maximumSkinFraction = 0.45;

  /// Skin-tone bounds, in HSV (hue in degrees, saturation/value in 0..1).
  ///
  /// Chosen to include lit and shadowed skin (hue ~20–30°, moderate saturation) while
  /// excluding saturated painted plates: a red plate (~0°, S≈0.83) and a yellow plate
  /// (~48°, S≈0.83) both fall outside the saturation ceiling.
  static const double skinMinimumHueDegrees = 0.0;
  static const double skinMaximumHueDegrees = 50.0;
  static const double skinMinimumSaturation = 0.12;
  static const double skinMaximumSaturation = 0.78;
  static const double skinMinimumValue = 0.20;
  static const double skinMaximumValue = 0.95;

  /// Saturation floor used *inside a hand-marked circle*.
  ///
  /// The athlete has already said "this is the plate", so the colour test only has to
  /// localise it. Lowering the floor lets black rubber and navy steel plates — which the
  /// automatic detector correctly ignores — be tracked once they are marked.
  static const double manualMinimumSaturation = 0.30;

  /// Brightness floor used inside a hand-marked circle.
  static const double manualMinimumValue = 0.10;

  /// How far a blob's centroid may sit from its bounding-box centre, as a fraction
  /// of its radius.
  ///
  /// A filled circle is perfectly concentric. A shirt sleeve, a forearm or a patch of
  /// skin on an arm is an elongated, often curved region whose centroid drifts far from
  /// its box centre — this single check rejects most body parts that pass the saturation
  /// and fill tests.
  static const double maximumCentroidOffsetFraction = 0.28;

  /// Margin (analysis pixels) from the frame edge inside which a blob is rejected.
  ///
  /// A wall, a floor mat or a sponsor banner runs off the edge of the frame. A plate in a
  /// lift is surrounded by background on every side, so touching the border is a strong
  /// signal the blob is scenery rather than equipment.
  static const int borderMarginPx = 2;

  /// Width the frame is downscaled to before analysis (pixels).
  ///
  /// Plate detection is a coarse localisation problem; 160 px is plenty for a
  /// centroid and turns a 60 ms decode into ~4 ms.
  static const int detectionWidthPx = 160;

  /// Consecutive frames a plate must persist before it is trusted.
  ///
  /// A single-frame hit is usually a water bottle, a shoe or a reflection.
  /// Requiring stability costs ~100 ms of latency and removes most false locks.
  static const int stabilityFrames = 3;

  /// Maximum relative radius change between consecutive frames for a detection
  /// to count as "the same plate".
  static const double stabilityRadiusTolerance = 0.18;

  /// Minimum fraction of analysed frames a plate must appear in before it is
  /// offered as a scale reference.
  ///
  /// 15% is low enough to accept a plate that is hidden for most of a deadlift but
  /// high enough to reject a one-frame coincidence (a bright shoe, a bottle).
  static const double minimumReferencePresence = 0.15;

  /// Diameters offered in the plate confirmation sheet, in metres.
  ///
  /// 450 mm is the IWF/IPF competition standard and the default. The smaller sizes are
  /// real training plates — 400 mm rubber, 350 mm and 250 mm change plates — and the
  /// range exists because using a 450 mm assumption on a 250 mm plate scales every
  /// velocity by 1.8.
  static const List<double> standardPlateDiametersMeters = <double>[
    0.450,
    0.400,
    0.350,
    0.325,
    0.250,
  ];

  /// How many plate candidates are kept for the athlete to choose between.
  ///
  /// Three is enough to cover a plate per side plus a stray saturated object, and few
  /// enough that the choice stays a glance rather than a decision.
  static const int maximumReferenceCandidates = 3;

  /// Assumed metres spanned by the frame's short edge when nothing can be measured.
  ///
  /// A full-body shot at a normal filming distance spans roughly 2.2 m vertically. This
  /// is a fallback so an uncalibrated clip still produces reps the athlete can look at and
  /// correct, instead of failing outright — which is what a squat clip did before.
  static const double assumedMetersPerShortEdge = 2.2;

  /// Confidence attached to [assumedMetersPerShortEdge].
  ///
  /// Non-zero so the calibration is carried through, but far below
  /// [ScaleLimits.minimumUsableConfidence] so every consumer treats it as unverified.
  static const double assumedScaleConfidence = 0.10;

  /// Confidence assigned to a plate that passed every geometric check.
  static const double confidentDetectionScore = 0.90;

  /// Confidence multiplier applied per missing stability frame.
  static const double stabilityPenalty = 0.15;

  /// Maximum distance (short-edge units) a plate may sit from the athlete's body
  /// midline before it is rejected as a false positive.
  ///
  /// The sanity check that keeps a red fire-alarm or a sponsor banner out of the
  /// pipeline. Sized for a bench press, where the plate legitimately sits a fair
  /// distance above the shoulders at lockout.
  static const double maximumDistanceFromBody = 0.55;

  /// Frames of plate loss tolerated while already locked onto a plate.
  ///
  /// The athlete's torso crosses the plate at the bottom of a squat for a few
  /// frames. Dropping the lock there would put a gap in the middle of a rep,
  /// exactly where the turnaround is measured.
  static const int lostFrameTolerance = 4;

  // ---------------------------------------------------------------------------
  // Manually marked plate
  // ---------------------------------------------------------------------------

  /// Radius a newly opened plate marker starts at, as a fraction of the short edge.
  ///
  /// A plate on a filmed barbell is typically 10–20% of the short edge. Starting at the
  /// middle of that range means the athlete usually only has to drag the circle onto the
  /// plate, not resize it as well.
  static const double defaultManualRegionRadiusFraction = 0.16;

  /// Largest radius the search window may grow to while tracking a marked plate.
  ///
  /// Bigger than [maximumRadiusFraction] because this is a *search* box, not a plate: it
  /// is deliberately loose around a plate that is moving quickly.
  static const double maximumSearchRadiusFraction = 0.5;

  /// Multiplier applied to the measured plate radius to form the next frame's search box.
  ///
  /// 2.4× lets the plate travel most of its own diameter between sampled frames — enough
  /// for a fast concentric — without letting the box drift onto a neighbouring object.
  static const double plateSearchGateFactor = 2.4;

  /// How much the search box grows per frame while the plate is missing.
  ///
  /// A frozen box means a plate lost mid-rep is never found again; unbounded growth means
  /// the box eventually covers the arm the athlete was trying to exclude. 1.6× per lost
  /// frame re-acquires within a few frames and stops at
  /// [maximumSearchRadiusFraction].
  static const double lostPlateGateGrowthFactor = 1.6;

  /// Confidence penalty applied per unit of distance between a blob and the centre of
  /// the marked search window.
  ///
  /// With a marked plate the *nearest* plausible blob is almost always the right one, so
  /// location outranks shape quality. At 0.45 a blob at the edge of the window loses
  /// roughly as much confidence as it gains by being a perfect circle.
  static const double regionDistancePenalty = 0.45;

  /// Candidate blobs evaluated per frame when a plate has been marked.
  ///
  /// Higher than [maximumCandidateBlobs] because the scan is already narrowed to a small
  /// window, so evaluating more of them is cheap and a partially occluded plate should not
  /// be crowded out by specks.
  static const int maximumRegionCandidateBlobs = 12;

  /// Fraction of frames a marked plate must be tracked in for a measurement to exist.
  ///
  /// The athlete pointed at a specific object, so a run that only finds it in a third of
  /// the frames is not measuring that object. Failing with an explanation is better than
  /// reporting a velocity from something else.
  static const double minimumManualPlateCoverage = 0.5;

  /// Confidence attached to a scale derived from the circle the athlete drew.
  ///
  /// Below [confidentDetectionScore] because a hand-drawn circle is a coarse size
  /// estimate, but far above [assumedScaleConfidence] because it is still a real plate
  /// the athlete identified.
  static const double manualRegionScaleConfidence = 0.5;
}

/// Anthropometric ratios used when no plate is visible.
///
/// Streetlifting movements (dips, pull-ups) have no plate in frame, so scale has
/// to come from the athlete's body. These are population means; they are
/// deliberately conservative because a wrong scale produces a confident, wrong
/// velocity.
abstract final class BodyProportions {
  /// Shoulder-to-hip (torso) length as a fraction of standing height.
  ///
  /// Derived from anthropometric tables (torso length ≈ 0.29 × height for an
  /// adult). Used to convert a measured torso in pixels into metres.
  static const double torsoToHeightRatio = 0.29;

  /// Hip-to-knee (thigh) length as a fraction of standing height (0.245).
  static const double thighToHeightRatio = 0.245;

  /// Shoulder-to-elbow (upper arm) as a fraction of standing height (0.186).
  static const double upperArmToHeightRatio = 0.186;

  /// Nose-to-ankle span as a fraction of standing height.
  ///
  /// A pose model locates the nose and the ankle joint, not the top of the head and
  /// the floor. That span is systematically shorter than standing height, so a
  /// measured head-to-foot span must be divided by this ratio before being used as
  /// a height. Skipping the correction inflates every velocity by roughly 7%.
  static const double noseToAnkleRatio = 0.93;

  /// Default athlete height used when the profile has none (metres).
  static const double defaultHeightMeters = 1.75;

  /// Plausible height range (metres) used to reject nonsense input.
  static const double minimumHeightMeters = 1.20;
  static const double maximumHeightMeters = 2.30;

  /// Confidence assigned to a body-derived scale.
  ///
  /// Always below [PlateGeometry.confidentDetectionScore]: a plate is a known
  /// object, a body is an estimate.
  static const double bodyScaleConfidence = 0.55;
}

/// Pose-landmark handling.
abstract final class LandmarkTracking {
  /// Minimum likelihood for a landmark to be used for the tracked point.
  ///
  /// Higher than `TrackingLimits.keypointConfidence` because this is the single
  /// point every metric derives from: one bad frame corrupts a rep's peak
  /// velocity.
  static const double minimumLikelihood = 0.60;

  /// Number of consecutive reliable frames required before a landmark signal is
  /// considered usable at all.
  static const int minimumFramesForSignal = 3;

  /// Confidence of a tracked point synthesized from two averaged landmarks.
  ///
  /// Averaging left/right reduces the effect of one limb being occluded, but is
  /// not as trustworthy as a single high-confidence landmark.
  static const double bilateralAverageConfidenceFactor = 0.95;
}

/// Signal conditioning applied to the tracked point's position series.
abstract final class SignalProcessing {
  /// Half-width (in samples) of the centred moving average.
  ///
  /// A 5-sample window (~170 ms at 30 fps) removes keypoint jitter without
  /// flattening the turnaround, which is where ROM is measured. Larger windows
  /// visibly clip peak velocity.
  static const int smoothingHalfWidth = 2;

  /// Half-width (in samples) of the velocity averaging window.
  ///
  /// Velocity is a derivative, so it amplifies noise. A slightly wider window
  /// than the position filter is needed for a stable peak.
  static const int velocitySmoothingHalfWidth = 3;

  /// Weight given to the previous sample in the exponential fallback filter.
  ///
  /// Used when timestamps are irregular (variable frame rate): a centred window
  /// is not meaningful then, so a light causal filter is applied instead.
  static const double exponentialAlpha = 0.55;

  /// Maximum gap between samples (milliseconds) before the series is treated as
  /// discontinuous.
  ///
  /// Dropped frames are normal. A gap longer than this means the athlete left
  /// the frame or the decoder stalled; velocity across it would be fiction.
  static const int maximumSampleGapMs = 400;

  /// Minimum number of samples a segment needs before metrics are computed.
  static const int minimumSamplesPerPhase = 3;
}

/// Automatic repetition detection.
abstract final class RepDetection {
  /// Minimum vertical travel (metres) for a movement to count as a rep.
  ///
  /// Above hand tremor and postural sway, below a deliberately partial rep.
  /// A partial rep the athlete cares about will exceed this; a shift of weight
  /// will not.
  static const double minimumAmplitudeMeters = 0.08;

  /// Minimum amplitude as a fraction of the movement's expected ROM.
  ///
  /// Prevents a light warm-up at 30% depth being logged as a full rep when the
  /// exercise's expected ROM is known. The absolute floor above wins when it is
  /// larger.
  static const double minimumAmplitudeFractionOfExpectedRom = 0.35;

  /// Shortest accepted concentric or eccentric phase.
  ///
  /// 200 ms is roughly the fastest a loaded barbell completes a phase. Anything
  /// shorter is noise reversal.
  static const int minimumPhaseDurationMs = 200;

  /// Longest accepted phase before it is treated as a set break, not a rep.
  static const int maximumPhaseDurationMs = 8000;

  /// Hysteresis applied to direction changes, as a fraction of the rep amplitude.
  ///
  /// A direction change is only accepted once the signal retraces this much of
  /// the previous swing. This is what stops a jittery turnaround from producing
  /// three micro-reps at the bottom of a squat.
  static const double reversalHysteresisFraction = 0.22;

  /// Minimum separation between accepted turnarounds (milliseconds).
  static const int minimumTurnaroundSeparationMs = 180;

  /// Hard cap on detected reps in one clip.
  static const int maximumRepsPerClip = 60;
}

/// Velocity estimation.
abstract final class VelocityEstimation {
  /// Fraction of the concentric phase ignored at each end when averaging.
  ///
  /// The first and last ~8% of a phase contain the acceleration and deceleration
  /// ramps. Including them drags mean concentric velocity down and makes it a
  /// worse proxy for bar speed intent.
  static const double phaseEdgeTrimFraction = 0.08;

  /// Minimum samples required before [phaseEdgeTrimFraction] is applied.
  ///
  /// Trimming 8% off a 4-sample phase would leave nothing meaningful.
  static const int minimumSamplesForEdgeTrim = 8;

  /// Peak velocity is reported as this percentile of the smoothed velocity
  /// samples rather than the raw maximum.
  ///
  /// A single outlier sample (misdetected landmark) otherwise defines the peak
  /// and every downstream velocity-loss comparison.
  static const double peakPercentile = 0.95;

  /// Maximum plausible bar velocity (m/s). Anything faster is a tracking glitch.
  ///
  /// The fastest recorded barbell velocities are ~2.5 m/s; 4 m/s leaves headroom
  /// for light implements while rejecting keypoint teleports.
  static const double maximumPlausibleVelocity = 4.0;

  /// Movement below this speed (m/s) counts as stationary for pause detection.
  static const double stationaryVelocity = 0.05;

  /// Minimum pause length (milliseconds) worth reporting.
  static const int minimumPauseMs = 120;
}

/// Depth judgement tolerances per rule.
abstract final class DepthTolerances {
  /// Hip-crease-above-knee margin treated as "parallel" (metres).
  ///
  /// Powerlifting judges allow a small margin; the same slack is applied so the
  /// app does not call a visibly parallel squat high.
  static const double squatParallelMeters = 0.010;

  /// Shoulder-above-elbow margin treated as a complete dip (metres).
  static const double dipDepthMeters = 0.010;

  /// Minimum joint confidence before a depth verdict is emitted.
  ///
  /// Below this the answer is `inconclusive` rather than a guess.
  static const double minimumJudgeConfidence = 0.55;
}

/// Analysis-run limits.
abstract final class AnalysisRun {
  /// Progress is emitted every N processed frames.
  ///
  /// Rebuilding a progress bar per frame would cost more than the inference.
  static const int progressInterval = 5;

  /// Upper bound on a single run, as a safety net.
  static const Duration timeout = Duration(minutes: 3);
}

/// Plausibility bounds for a pixels-to-metres calibration.
///
/// A calibration outside this window is not a measurement, it is a bug: the
/// tracked object was probably not what the detector claimed. Rejecting it turns
/// a silently wrong velocity into a legible "could not calibrate".
abstract final class ScaleLimits {
  /// Smallest plausible metres-per-short-edge (very close framing, ~40 cm across).
  static const double minimumMetersPerShortEdge = 0.4;

  /// Largest plausible metres-per-short-edge (wide gym shot, ~10 m across).
  static const double maximumMetersPerShortEdge = 10.0;

  /// A calibration below this confidence is reported to the user as uncertain.
  static const double minimumUsableConfidence = 0.35;
}

/// Path-overlay rendering.
abstract final class PathOverlayStyle {
  /// Maximum number of path vertices retained for drawing.
  ///
  /// A 10-rep set at 30 fps is ~3000 samples; drawing them all is thousands of
  /// path segments per frame. Area-averaging down to this count keeps the shape
  /// (velocity is encoded in colour, not in vertex density) while staying smooth.
  static const int maximumPathPoints = 400;

  /// Stroke width of the path line (logical pixels).
  static const double strokeWidth = 3.5;

  /// Radius of the current-position marker (logical pixels).
  static const double markerRadius = 7;

  /// Opacity of the path between the concentric start and the current frame.
  static const double completedOpacity = 0.95;

  /// Opacity of the path that has not been "traced" yet.
  static const double pendingOpacity = 0.35;
}

/// Skeleton / joint overlay rendering.
///
/// Mirrors the layered 2D pose overlay of the KineticAI reference: bones split into
/// a left chain and a right chain, circular joints, and optional angle labels. Sizes
/// scale with the video box so the overlay reads the same on a phone and a tablet.
abstract final class PoseOverlayStyle {
  /// Maximum pose frames retained for the overlay.
  ///
  /// A five-minute clip at 30 fps is 9,000 analysed frames; keeping all of them
  /// would hold tens of megabytes of landmark maps for a picture that never shows
  /// more than one pose at a time. 1,800 is ~30 fps for a minute and comfortably
  /// smooth in slow motion.
  static const int maximumSnapshotCount = 1800;

  /// Longest time gap across which two poses may be interpolated.
  ///
  /// Beyond this the model lost the athlete, and a blended skeleton would glide
  /// through positions that never happened.
  static const int maximumInterpolationGapMs = 300;

  /// Indicator scale is derived from the shorter box edge against this width.
  static const double referenceShortEdgePx = 400;

  /// Clamp for the derived indicator scale.
  static const double minimumScale = 0.7;
  static const double maximumScale = 2.7;

  /// Stroke width of a bone at [referenceShortEdgePx].
  static const double boneStrokeWidth = 2.2;

  /// Extra width applied to arm bones (upper arm and forearm).
  ///
  /// The arms are the limbs athletes most often want to see in a press, pull-up or
  /// dip, so they are drawn slightly heavier than the trunk and legs.
  static const double armStrokeBoost = 1.4;

  /// Radius of a joint marker at [referenceShortEdgePx].
  static const double jointRadius = 3.0;

  /// Font size of an angle label at [referenceShortEdgePx].
  static const double angleLabelFontSize = 11;
}

/// Relative weights of the rep-quality score, out of 100.
///
/// The four components and their maxima are taken from the KineticAI scoring model
/// so a LiftJudge score and a KineticAI score mean the same thing: range of motion
/// dominates, then phase timing, tempo consistency and tracking coverage.
abstract final class RepScoringWeights {
  static const double range = 40;
  static const double timing = 25;
  static const double consistency = 20;
  static const double coverage = 15;

  /// A phase of this length or longer earns the full timing component.
  static const double timingReferenceSeconds = 0.5;

  /// Floor for the target ROM used by the range component.
  static const double minimumTargetRomMeters = 0.05;
}
