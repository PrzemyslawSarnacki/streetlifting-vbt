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

  // ---------------------------------------------------------------------------
  // Rim detector (any plate colour)
  // ---------------------------------------------------------------------------

  /// Short edge the frame is reduced to before searching for rims (pixels).
  ///
  /// A 450 mm plate filmed at a normal distance is then ~90 px across, so the fitted
  /// centre is good to a millimetre or two.
  static const int rimAnalysisShortEdgePx = 288;

  /// Radii searched, as a fraction of the short edge.
  static const double minimumRimRadiusFraction = 0.07;
  static const double maximumRimRadiusFraction = 0.36;

  /// Ratio between neighbouring search radii.
  static const double rimRadiusStep = 1.06;

  /// Weakest edge (grey levels per pixel) that may vote.
  ///
  /// Deliberately low: a black plate against a black rubber floor differs by a handful of
  /// grey levels, and that is the normal case for a weighted dip.
  static const double minimumRimGradient = 1.8;

  /// Edge strength beyond which a stronger edge earns no more weight.
  static const double fullRimGradient = 8.0;

  /// Votes a centre needs, per pixel of circumference, to be examined at all.
  static const double minimumRimVoteFraction = 0.14;

  /// Share of the rim that must show a radially aligned edge.
  static const double minimumRimSupport = 0.22;

  /// Radius fractions separating small, medium and large circles.
  static const List<double> rimSizeBands = <double>[0.11, 0.18];

  /// Accumulator peaks refined, and circles kept, per size band and frame.
  static const int maximumRimPeaksPerBand = 140;
  static const int maximumRimCandidatesPerBand = 14;

  // ---------------------------------------------------------------------------
  // Linking circles across the clip
  // ---------------------------------------------------------------------------

  /// Distinct moving circles extracted before ranking them.
  static const int maximumTrackCandidates = 10;

  /// Frames a plate may be unseen before its path is cut.
  static const int maximumTrackGapFrames = 8;

  /// Rim support that counts as neutral evidence; weaker circles cost a path score.
  static const double trackConfidenceBias = 0.28;

  /// The same once the plate's size is known: a faint circle of exactly the right size in
  /// the right place is much better evidence than a faint circle alone.
  static const double knownSizeConfidenceBias = 0.20;

  /// Fastest plausible plate, in radii per second (≈3 m/s for a 450 mm plate).
  static const double maximumTrackSpeedRadii = 13.5;

  /// Furthest a plate may reappear from where it was last seen, in radii.
  static const double maximumTrackJumpRadii = 2.0;

  /// Largest change of `ln(radius)` between linked frames.
  static const double maximumTrackGrowth = 0.09;

  /// Vertical travel, in radii, below which a circle is scenery, and the travel at which
  /// movement stops adding to a path's score. The shortest real lift, a bench press, is
  /// roughly 1.3 radii.
  static const double minimumTrackTravelRadii = 0.45;
  static const double fullTrackTravelRadii = 1.2;

  /// Half-length of the window in which a circle is checked for standing still.
  static const double sceneryWindowSeconds = 2.0;

  /// Share of that window a circle may spend in one spot before it is treated as scenery,
  /// the share at which the full penalty applies, and that penalty.
  ///
  /// The start leaves room for the lockout between reps and for a paused bottom.
  static const double sceneryShareStart = 0.50;
  static const double sceneryShareFull = 0.75;
  static const double sceneryPenalty = 0.30;

  /// How far a circle's size may be from the size expected at its height, as `ln(ratio)`,
  /// once the plate's size is known.
  static const double trackSizeTolerance = 0.14;

  /// Longest time the plate may be hidden when re-linking with a known size (frames).
  static const int maximumRelinkGapFrames = 45;

  /// Focal length of a typical phone video, in short edges (≈28 mm equivalent).
  static const double focalLengthShortEdges = 1.35;

  /// Steepest camera tilt accepted (tan 42°). Beyond it the fit is wrong, not the phone.
  static const double maximumCameraTiltTangent = 0.90;

  /// Share of frames a path must cover.
  static const double minimumTrackCoverage = 0.4;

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

  /// Fraction of frames a marked plate must be tracked in for a measurement to exist.
  ///
  /// The athlete pointed at a specific object, so a run that only finds it in a third of
  /// the frames is not measuring that object. Failing with an explanation is better than
  /// reporting a velocity from something else.
  static const double minimumManualPlateCoverage = 0.5;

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
  /// Half-length of the window a quadratic is fitted over for position and velocity.
  ///
  /// ±120 ms is 7 samples at 30 fps: enough to average out sub-pixel detector noise,
  /// short enough to keep the shape of a fast turnaround.
  static const double fitHalfWindowSeconds = 0.12;

  /// Deviation from the local fit below which a sample is never treated as an outlier.
  static const double outlierFloorMeters = 0.012;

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

  /// Largest reversal, relative to the whole movement, that still belongs to one rep.
  static const double interruptionFraction = 0.35;

  /// Distance from the turnaround or lockout, as a fraction of the rep, inside which the
  /// bar counts as having arrived.
  ///
  /// Without it a lifter who stands at lockout for two seconds while drifting up a
  /// centimetre has those two seconds averaged into their concentric velocity.
  static const double arrivalBandFraction = 0.025;

  /// Speed (m/s) at the first sample above which the clip started mid-movement.
  static const double movingAtEdgeVelocity = 0.15;

  /// Speed below which the bar counts as standing still, in metres per second.
  static const double stillVelocity = 0.05;

  /// Samples at the bottom needed to believe a lift really starts there.
  static const int minimumSamplesAtBottom = 4;

  /// The same when the tracked point only appeared partway through the clip. A plate that
  /// comes back into the picture during a slow grind looks still for a moment.
  static const int minimumSamplesAtBottomMidClip = 15;

  /// Minimum separation between accepted turnarounds (milliseconds).
  static const int minimumTurnaroundSeparationMs = 180;

  /// Hard cap on detected reps in one clip.
  static const int maximumRepsPerClip = 60;
}

/// Velocity estimation.
abstract final class VelocityEstimation {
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

/// Judging tolerances per rule.
///
/// ## Why there is a band and not a line
///
/// Three sizes of the same pose model, run on the same frame of a real dip, place the
/// shoulder up to 3 cm apart. A rep closer to the line than that cannot honestly be
/// called either way, so each rule has a pass line in the athlete's favour, a fail line
/// beyond the measurement error, and "too close to call" in between.
abstract final class DepthTolerances {
  /// Squat: how far the hip may be above the knee and still pass, in metres.
  static const double squatParallelMeters = 0.020;

  /// Dip: how far the shoulder may be above the elbow and still pass, in metres.
  static const double dipDepthMeters = 0.020;

  /// Dip, strict standard: how far the shoulder must drop below the elbow, in metres.
  ///
  /// A drop a side judge can see. The earlier value, half an upper arm (~15 cm), failed
  /// every legal dip.
  static const double dipStrictDropMeters = 0.030;

  /// Width of the "too close to call" zone below the pass line, in metres.
  static const double uncertaintyMeters = 0.020;

  /// Minimum joint confidence before a depth verdict is emitted.
  ///
  /// Below this the answer is `inconclusive` rather than a guess.
  static const double minimumJudgeConfidence = 0.55;

  /// Time either side of the turnaround searched for the deepest position.
  ///
  /// A plate hanging from a belt reaches its lowest point a few frames away from the
  /// shoulders, so judging exactly one frame under-reads depth.
  static const Duration judgeWindow = Duration(milliseconds: 250);

  /// Limb length, relative to its usual length in the clip, outside which a skeleton is
  /// considered broken.
  static const double minimumLimbRatio = 0.72;
  static const double maximumLimbRatio = 1.45;

  /// Shortest the judged bone (upper arm, thigh) may look, relative to its usual length,
  /// and still prove a pass.
  ///
  /// At the bottom of real dips the upper arm measured 0.5–0.9 of its length at the top,
  /// with the shoulder plainly below the elbow. Below about 0.4 the model has put the
  /// shoulder on top of the arm, next to the elbow.
  static const double minimumForeshortenedRatio = 0.45;

  /// Margin taken off a joint rebuilt from bone lengths, in metres.
  ///
  /// On 2,300 real dip frames where the shoulder was clearly seen, the rebuilt shoulder
  /// landed within about 3 cm of it (10th–90th percentile) with no bias. Taking off the
  /// squat and dip tolerance means a rebuilt joint must be level with, or below, the
  /// elbow or knee itself.
  static const double rebuiltJointMeters = 0.020;

  /// Frames a bone must be seen in before its length is trusted for rebuilding a joint.
  static const int minimumBoneSamples = 10;

  /// A run of frames shorter than this, with a jump at both ends, is a guessed skeleton.
  static const int guessedIslandFrames = 6;

  /// Share of frames around the turnaround that must hold a believable skeleton.
  static const double minimumBelievableShare = 0.6;

  /// Change of the margin between neighbouring frames above which the skeleton is jumping
  /// around. A fast descent moves about 2 cm per frame.
  static const double maximumMarginStepMeters = 0.045;

  /// Elbow angle that counts as locked out, and the angle below which it clearly is not.
  static const double lockoutDegrees = 160;
  static const double notLockedDegrees = 148;

  /// How far below its starting height the bar may finish and still count as locked out,
  /// and the shortfall that clearly is not.
  static const double lockoutHeightMeters = 0.03;
  static const double notLockedHeightMeters = 0.06;

  /// Downward movement during the ascent that counts as a drop, in metres.
  static const double ascentDropMeters = 0.02;
}

/// Analysis-run limits.
abstract final class AnalysisRun {
  /// Frames whose plates are searched at the same time, each on its own isolate.
  static const int parallelPlateScans = 4;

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
