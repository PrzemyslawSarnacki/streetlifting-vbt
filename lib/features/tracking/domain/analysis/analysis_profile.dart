import '../../../../core/constants/tracking_constants.dart';
import '../../../../domain/entities/exercise.dart';
import 'filming_guide.dart';
import 'tracking_strategy.dart';

/// Per-exercise configuration for an analysis run.
///
/// ## Why this exists instead of `switch (exercise.movement)` in the pipeline
///
/// The pipeline is a fixed sequence (decode → pose → track → segment → measure →
/// judge). What varies per movement is a *small set of parameters*: which
/// landmarks to trust, whether a plate is plausible, how far the tracked point must
/// travel to count as a rep, and which depth rule applies.
///
/// Extracting those into a value object means adding a movement is a data change
/// rather than a new branch inside the pipeline, and it makes each movement's
/// tuning reviewable in one place — which matters when a coach reports that dips
/// are being double-counted.
class AnalysisProfile {
  const AnalysisProfile({
    required this.movement,
    required this.label,
    required this.landmarkChain,
    required this.usePlateDetection,
    required this.depthRule,
    required this.minimumAmplitudeMeters,
    this.judgeDepthAtLockout = false,
  });

  final MovementPattern movement;

  /// Human-readable description of what this profile does, shown in diagnostics.
  final String label;

  /// Ordered landmark fallbacks when no plate is available.
  final LandmarkTrackedPointStrategy landmarkChain;

  /// Whether a plate would meaningfully improve this movement's measurement.
  final bool usePlateDetection;

  final DepthRule depthRule;

  /// Minimum vertical travel for a repetition to be counted.
  final double minimumAmplitudeMeters;

  /// Whether the depth rule is evaluated at the *end* of the concentric phase
  /// (lockout) rather than at the turnaround.
  ///
  /// True for rules like [DepthRule.fullLockout]; false for depth rules that are
  /// properties of the bottom position.
  final bool judgeDepthAtLockout;

  /// How the athlete should film this movement.
  ///
  /// Lives on the profile so the record screen, the onboarding flow and the analysis
  /// error cards all derive their instructions from one place instead of drifting
  /// apart.
  FilmingGuide get filmingGuide => FilmingGuide.forMovement(movement);

  /// Resolves the profile for an exercise.
  ///
  /// Squat and dip are the tuned paths. Everything else gets a documented
  /// best-effort profile rather than a refusal: an untuned measurement with a
  /// visible confidence indicator is more useful than a dead end, and the athlete
  /// can see which movement family the numbers belong to.
  factory AnalysisProfile.forExercise(Exercise exercise) {
    final minimum = _minimumAmplitude(exercise.expectedRomMeters);

    return switch (exercise.movement) {
      MovementPattern.squat => AnalysisProfile(
        movement: exercise.movement,
        label: 'Squat · plate or shoulder tracking',
        // The bar rides the upper back on a back squat, so the shoulder midpoint is
        // the closest body proxy for bar height. Hips are the fallback when the
        // torso is wrapped around a rack upright or the camera is low.
        landmarkChain: LandmarkTrackedPointStrategy.torsoFirst,
        usePlateDetection: true,
        depthRule: exercise.depthRule,
        minimumAmplitudeMeters: minimum,
      ),
      MovementPattern.dip => AnalysisProfile(
        movement: exercise.movement,
        label: 'Dip · plate or shoulder tracking',
        // A weighted dip hangs its load from a belt, so the plate travels with the
        // body and is a direct, high-contrast measure of how far the athlete moved.
        // That is better than tracking a joint: joints are inferred by the pose model
        // and inherit its noise, where the plate is a physical object found in the
        // image. The shoulders are the fallback for a bodyweight dip, where there is
        // no plate at all.
        //
        // Depth is judged separately and still uses the elbow — see `depthRule` and
        // `UpperArmDepthJudge`. Velocity and depth deliberately come from different
        // evidence here: the plate measures how far you moved, the elbow decides
        // whether that distance counts.
        landmarkChain: LandmarkTrackedPointStrategy.torsoFirst,
        usePlateDetection: true,
        depthRule: exercise.depthRule,
        minimumAmplitudeMeters: minimum,
      ),
      MovementPattern.pullUp => AnalysisProfile(
        movement: exercise.movement,
        label: 'Pull-up · shoulder tracking',
        // Hands are fixed on the bar, so the body is what moves. Shoulders first;
        // wrists would be near-static and destroy the signal.
        landmarkChain: LandmarkTrackedPointStrategy.torsoFirst,
        usePlateDetection: false,
        depthRule: exercise.depthRule,
        minimumAmplitudeMeters: minimum,
        judgeDepthAtLockout: exercise.depthRule == DepthRule.fullLockout,
      ),
      MovementPattern.muscleUp => AnalysisProfile(
        movement: exercise.movement,
        label: 'Muscle-up · shoulder tracking',
        // A muscle-up extends the pull-up with a press above the bar, so the rep is
        // roughly twice as long. It gets its own profile rather than sharing the
        // pull-up one because the amplitude floor differs: the pull-up floor would
        // count a rep that stalls in the transition as complete.
        landmarkChain: LandmarkTrackedPointStrategy.torsoFirst,
        usePlateDetection: false,
        depthRule: exercise.depthRule,
        minimumAmplitudeMeters: minimum * _muscleUpAmplitudeFactor,
        judgeDepthAtLockout: true,
      ),
      MovementPattern.benchPress => AnalysisProfile(
        movement: exercise.movement,
        label: 'Bench · wrist or plate tracking',
        // The bar is in the hands and the torso is pinned to the bench, so the wrists
        // are the only landmark that reliably follows the bar. Hip tracking (the
        // previous choice) misreads leg drive as bar travel.
        landmarkChain: LandmarkTrackedPointStrategy.wristsFirst,
        usePlateDetection: true,
        depthRule: exercise.depthRule,
        minimumAmplitudeMeters: minimum,
      ),
      MovementPattern.deadlift => AnalysisProfile(
        movement: exercise.movement,
        label: 'Deadlift · plate or hip tracking',
        landmarkChain: LandmarkTrackedPointStrategy.hipsFirst,
        usePlateDetection: true,
        depthRule: exercise.depthRule,
        minimumAmplitudeMeters: minimum,
        judgeDepthAtLockout: exercise.depthRule == DepthRule.fullLockout,
      ),
    };
  }

  /// Profile used when the clip has no linked exercise.
  static const AnalysisProfile generic = AnalysisProfile(
    movement: MovementPattern.squat,
    label: 'Generic · shoulder tracking',
    landmarkChain: LandmarkTrackedPointStrategy.torsoFirst,
    usePlateDetection: true,
    depthRule: DepthRule.none,
    minimumAmplitudeMeters: RepDetection.minimumAmplitudeMeters,
  );

  /// Amplitude multiplier for muscle-ups, relative to the pull-up floor.
  ///
  /// 1.8 because the press adds roughly as much travel again as the pull. A rep that
  /// only clears the pull is a failed muscle-up, not a complete one, and this is what
  /// stops it being counted as a rep with suspiciously short ROM.
  static const double _muscleUpAmplitudeFactor = 1.8;

  /// Minimum amplitude for a rep, from the exercise's expected ROM.
  ///
  /// Uses a fraction rather than the full expected ROM so a deliberately partial
  /// rep is still counted (and therefore visible in the velocity-loss trend), while
  /// postural sway is not.
  static double _minimumAmplitude(double? expectedRomMeters) {
    const floor = RepDetection.minimumAmplitudeMeters;
    if (expectedRomMeters == null || expectedRomMeters <= 0) {
      return floor;
    }
    final scaled = expectedRomMeters *
        RepDetection.minimumAmplitudeFractionOfExpectedRom;
    return scaled < floor ? floor : scaled;
  }
}
