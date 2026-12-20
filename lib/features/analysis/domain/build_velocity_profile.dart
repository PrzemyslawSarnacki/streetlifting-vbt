import '../../../core/constants/rpe_constants.dart';
import '../../../core/usecases/use_case.dart';
import '../../../domain/entities/exercise.dart';
import '../../../domain/entities/lift_set.dart';
import '../../../domain/entities/load_velocity_profile.dart';
import '../../../domain/entities/movement_velocity.dart';
import '../../../domain/entities/rep.dart';
import '../../../domain/repositories/lift_set_repository.dart';
import '../../../domain/repositories/load_velocity_profile_repository.dart';
import 'general_load_velocity.dart';

/// Input for [BuildVelocityProfile].
class BuildVelocityProfileInput {
  const BuildVelocityProfileInput({required this.exercise});

  final Exercise exercise;
}

/// Rebuilds an exercise's load-velocity profile from the athlete's own logged sets.
///
/// ## Why it rebuilds instead of accumulating
///
/// The profile is a pure function of history. Storing incrementally means a deleted,
/// edited or mis-logged set permanently poisons the line, and the athlete has no way to
/// repair it short of wiping everything. Recomputing from the source of truth makes
/// every correction self-healing — which matters, because the commonest reason a profile
/// is wrong is one bad set.
///
/// The cost is a full pass over one exercise's history, which for even a decade of
/// training is a few thousand small objects.
class BuildVelocityProfile
    extends GuardedUseCase<LoadVelocityProfile, BuildVelocityProfileInput> {
  const BuildVelocityProfile({
    required LiftSetRepository liftSetRepository,
    required LoadVelocityProfileRepository profileRepository,
  }) : _liftSets = liftSetRepository,
       _profiles = profileRepository;

  final LiftSetRepository _liftSets;
  final LoadVelocityProfileRepository _profiles;

  /// Builds the profile from history and persists the result.
  ///
  /// Persists even when the fit is insufficient: the stored points let the profile
  /// screen say *"2 of 3 sets logged"* rather than starting the athlete from nothing.
  @override
  Future<LoadVelocityProfile> execute(BuildVelocityProfileInput input) =>
      build(input.exercise);

  /// Builds the profile without persisting it, for previews and tests.
  Future<LoadVelocityProfile> build(Exercise exercise) async {
    final sets = await _liftSets.getForExercise(exercise.id);

    final points = <ProfilePoint>[
      for (final set in sets)
        if (_isUsable(set))
          if (fastestValidRep(set) case final velocity?)
            ProfilePoint(
              loadKg: set.weightKg,
              meanVelocity: velocity,
              repCount: set.repCount,
              recordedAt: set.performedAt,
            ),
    ];

    final profile = LoadVelocityProfile.fit(
      exerciseId: exercise.id,
      exerciseName: exercise.name,
      points: points,
      minimumVelocityThreshold: exercise.movement.minimumVelocityThreshold,
      groupFraction: groupFractionFor(exercise.movement),
    );

    await _profiles.save(profile);
    return profile;
  }

  /// The group load-velocity equation for [movement], where one is published.
  static double? Function(double)? groupFractionFor(MovementPattern movement) =>
      GeneralLoadVelocity.covers(movement)
      ? (velocity) =>
            GeneralLoadVelocity.fractionOfOneRepMax(movement, velocity)
      : null;

  /// The set's fastest rep that was not failed (m/s), or `null` without one.
  ///
  /// The fastest rep is the least fatigued, so it shows what the load costs fresh:
  /// a set of five averages in its slow last reps and would read as a heavier load. A
  /// failed rep (a high squat) moved less far and faster than a real one.
  static double? fastestValidRep(LiftSet set) {
    double? fastest;
    for (final rep in set.reps) {
      final velocity = rep.metrics.meanConcentricVelocity;
      if (rep.verdict == DepthStatus.failed ||
          velocity <= RpeModelConstants.minimumUsableVelocity) {
        continue;
      }
      if (fastest == null || velocity > fastest) {
        fastest = velocity;
      }
    }
    return fastest;
  }

  /// Whether a set contributes a trustworthy observation.
  ///
  /// Excludes warm-ups and sets whose velocity is implausible. A warm-up set is
  /// deliberately submaximal and would drag the line down; a set with no velocity
  /// signal would contribute a zero and corrupt the slope outright.
  static bool _isUsable(LiftSet set) {
    if (set.isWarmup) {
      return false;
    }
    if (set.weightKg <= 0 || set.repCount <= 0) {
      return false;
    }
    return set.aggregateMetrics.meanConcentricVelocity >
        RpeModelConstants.minimumUsableVelocity;
  }
}
