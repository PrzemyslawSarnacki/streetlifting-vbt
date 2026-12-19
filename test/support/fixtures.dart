import 'package:lift_judge/domain/entities/exercise.dart';
import 'package:lift_judge/domain/entities/lift_set.dart';
import 'package:lift_judge/domain/entities/metrics.dart';
import 'package:lift_judge/domain/entities/rep.dart';

/// Builds metrics with sensible, overridable defaults.
Metrics buildMetrics({
  double meanConcentricVelocity = 0.80,
  double peakConcentricVelocity = 1.10,
  double romMeters = 0.60,
  Duration concentricDuration = const Duration(milliseconds: 900),
  Duration eccentricDuration = Duration.zero,
  Duration pauseDuration = Duration.zero,
  double velocityLossPercent = 0,
  double? estimatedRpe,
  double? meanEccentricVelocity,
}) {
  return Metrics(
    meanConcentricVelocity: meanConcentricVelocity,
    peakConcentricVelocity: peakConcentricVelocity,
    romMeters: romMeters,
    concentricDuration: concentricDuration,
    eccentricDuration: eccentricDuration,
    pauseDuration: pauseDuration,
    velocityLossPercent: velocityLossPercent,
    estimatedRpe: estimatedRpe,
    meanEccentricVelocity: meanEccentricVelocity,
  );
}

/// Builds a rep with a passing depth judgement by default.
Rep buildRep({
  int index = 0,
  Metrics? metrics,
  DepthStatus status = DepthStatus.passed,
  DepthRule rule = DepthRule.hipCreaseBelowKnee,
  Duration startOffset = Duration.zero,
  Duration endOffset = const Duration(seconds: 1),
}) {
  return Rep(
    index: index,
    metrics: metrics ?? buildMetrics(),
    depth: DepthJudgement(
      status: status,
      rule: rule,
      marginMeters: status == DepthStatus.passed ? 0.03 : -0.04,
      confidence: 0.92,
    ),
    startOffset: startOffset,
    endOffset: endOffset,
  );
}

/// Builds a valid, fully populated set.
LiftSet buildLiftSet({
  String id = 'set-1',
  String exerciseId = 'barbell-back-squat',
  String exerciseName = 'Barbell Back Squat',
  DateTime? performedAt,
  double weightKg = 100,
  List<Rep>? reps,
  String? note,
  double? rpe,
  bool isWarmup = false,
}) {
  return LiftSet(
    id: id,
    exerciseId: exerciseId,
    exerciseName: exerciseName,
    performedAt: performedAt ?? DateTime.utc(2026, 1, 15, 18, 30),
    weightKg: weightKg,
    reps: reps ?? <Rep>[buildRep(index: 0), buildRep(index: 1)],
    note: note,
    rpe: rpe,
    isWarmup: isWarmup,
  );
}
