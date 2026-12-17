import '../entities/exercise.dart';
import '../entities/exercise_catalog.dart';

/// Read/write access to the exercise library.
///
/// The presentation layer never knows that this is backed by Hive; swapping in
/// SQLite, Isar or a remote catalog is a data-layer change only.
abstract interface class ExerciseRepository {
  /// All known exercises, sorted by display name.
  Future<List<Exercise>> getAll();

  Future<Exercise?> getById(String id);

  Future<void> save(Exercise exercise);

  /// Seeds the built-in catalog the first time the app runs.
  ///
  /// Idempotent: calling it on a non-empty store is a no-op.
  Future<void> seedIfEmpty({
    List<Exercise> exercises = ExerciseCatalog.defaults,
  });
}
