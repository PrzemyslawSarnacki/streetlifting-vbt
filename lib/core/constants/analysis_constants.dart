/// Thresholds and windows used by the analysis pipeline.
///
/// These values are intentionally *not* hardcoded inside algorithms so that
/// coaches can tune them per athlete, device or exercise without touching the
/// math. They are grouped by concern and documented with their physical unit.
abstract final class VelocityThresholds {
  /// Mean concentric velocity (m/s) separating "speed" work from the rest.
  static const double speed = 1.00;

  /// Upper bound of the "strength-speed" band.
  static const double strengthSpeed = 0.75;

  /// Upper bound of the "speed-strength" band.
  static const double speedStrength = 0.50;

  // Below [speedStrength] the rep is classified as "strength" (max effort).
}

abstract final class VelocityLossThresholds {
  /// Typical "stop the set" cut-off for hypertrophy blocks.
  static const double moderate = 0.20;

  /// Typical "stop the set" cut-off for power/velocity blocks.
  static const double low = 0.10;

  /// Any drop above this is flagged as a high-fatigue set.
  static const double high = 0.30;
}

abstract final class TrackingLimits {
  /// Minimum usable capture rate (fps). Below this, ROM resolution is too coarse.
  static const int minimumFrameRate = 30;

  /// Preferred capture rate (fps) for peak-velocity accuracy.
  static const int preferredFrameRate = 60;

  /// Minimum keypoint confidence for a joint to be trusted (0..1).
  static const double keypointConfidence = 0.50;

  /// Horizontal tolerance (metres) before a squat is judged parallel.
  static const double squatParallelToleranceMeters = 0.010;

  /// Rack/barbell width used as a scale reference when no plate is detected (m).
  static const double defaultBarbellWidthMeters = 1.31;

  /// A rep must move at least this far to count (metres).
  static const double minimumRepRomMeters = 0.05;
}

abstract final class MediaProcessing {
  /// Context kept before the first rep when auto-trimming.
  ///
  /// Long enough that the athlete is visibly set up and initiating the descent —
  /// a clip that starts mid-rep is useless for judging. Also keeps the cut inside
  /// static footage, where player keyframe seeking cannot produce a frozen first
  /// frame.
  static const Duration trimLeadIn = Duration(milliseconds: 1500);

  /// Context kept after the last rep when auto-trimming.
  ///
  /// Short: enough for the lockout to register, not so long that the athlete
  /// re-racking and walking away is preserved.
  static const Duration trimLeadOut = Duration(milliseconds: 1000);

  /// Frame rate of the quick pass that finds the set: every 4th frame of a 30 fps video
  /// (7.5 fps), every 8th of a 60 fps one.
  ///
  /// On the eight example clips 7.5 fps finds the same reps as the 30 fps analysis, with
  /// the set edges within 0.4 s; 6 fps already missed one mid-set rep. Half the frames of
  /// the 15 fps it replaced, and every frame it sees is one the analysis will need, so the
  /// analysis reuses them.
  static const int repScanFrameRate = 8;

  /// Footage kept before the first descent of the set.
  ///
  /// Enough for the analysis to see the bar standing still before it moves, plus the
  /// uncertainty of the quick pass (one frame, 2/15 s); the walk-in, the unrack and the
  /// step onto the bars are cut.
  static const Duration setLeadIn = Duration(milliseconds: 800);

  /// Footage kept after the last lockout of the set; the re-rack and stepping down are
  /// cut.
  static const Duration setLeadOut = Duration(milliseconds: 800);

  /// Maximum resolution (short edge) of the frames handed to the pose model.
  ///
  /// The model looks at a 256-pixel crop around the athlete whatever it is given, so
  /// larger frames only cost decoding, encoding and disk. On the example clips, joints
  /// found at 480 differ from those at 720 by no more than re-encoding the same 720
  /// frame moves them, and every depth verdict came out the same. The plate search gets
  /// its own grayscale copy and does not depend on this.
  static const int maxAnalysisShortEdgePx = 480;
}
