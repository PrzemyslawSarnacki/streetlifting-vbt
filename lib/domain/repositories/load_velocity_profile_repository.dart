import '../entities/load_velocity_profile.dart';

/// Storage contract for per-exercise load-velocity profiles.
///
/// One profile per exercise, keyed by exercise id. Profiles are *derived* data —
/// they can always be rebuilt from the logged sets — but caching them means the
/// analysis screen does not re-run a regression every frame it rebuilds.
abstract interface class LoadVelocityProfileRepository {
  /// The profile for [exerciseId], or `null` if the athlete has not built one.
  Future<LoadVelocityProfile?> getForExercise(String exerciseId);

  /// Every stored profile, for the profile list screen.
  Future<List<LoadVelocityProfile>> getAll();

  /// Inserts or replaces the profile for its exercise.
  Future<void> save(LoadVelocityProfile profile);

  /// Removes the profile for [exerciseId].
  Future<void> delete(String exerciseId);

  /// Removes every profile, used by "erase local data".
  Future<void> deleteAll();
}
