import '../../core/constants/rpe_constants.dart';
import 'exercise.dart';

/// Velocity thresholds that belong to the *movement*, not the athlete.
///
/// Kept separate from the `MovementPattern` enum itself because they are calibration
/// data from published VBT literature rather than intrinsic properties of the enum,
/// and because they change when the science improves, not when the data model does.
extension MovementVelocity on MovementPattern {
  /// Mean concentric velocity of a true 1RM for this movement.
  ///
  /// This is the anchor that converts an absolute velocity into a percentage of 1RM.
  double get minimumVelocityThreshold => switch (this) {
    MovementPattern.squat => MinimumVelocityThresholds.squat,
    MovementPattern.benchPress => MinimumVelocityThresholds.benchPress,
    MovementPattern.deadlift => MinimumVelocityThresholds.deadlift,
    MovementPattern.pullUp => MinimumVelocityThresholds.pullUp,
    MovementPattern.dip => MinimumVelocityThresholds.dip,
    MovementPattern.muscleUp => MinimumVelocityThresholds.muscleUp,
  };
}
