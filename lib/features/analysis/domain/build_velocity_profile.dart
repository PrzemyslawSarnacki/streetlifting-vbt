import '../../../core/constants/rpe_constants.dart';
import '../../../core/usecases/use_case.dart';
import '../../../domain/entities/exercise.dart';
import '../../../domain/entities/lift_set.dart';
import '../../../domain/entities/load_velocity_profile.dart';
import '../../../domain/entities/movement_velocity.dart';
import '../../../domain/repositories/lift_set_repository.dart';
import '../../../domain/repositories/load_velocity_profile_repository.dart';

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
          ProfilePoint(
            loadKg: set.weightKg,
            meanVelocity: set.aggregateMetrics.meanConcentricVelocity,
            repCount: set.repCount,
            recordedAt: set.performedAt,
          ),
    ];

    final profile = LoadVelocityProfile.fit(
      exerciseId: exercise.id,
      exerciseName: exercise.name,
      points: points,
      minimumVelocityThreshold: exercise.movement.minimumVelocityThreshold,
    );

    await _profiles.save(profile);
    return profile;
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
