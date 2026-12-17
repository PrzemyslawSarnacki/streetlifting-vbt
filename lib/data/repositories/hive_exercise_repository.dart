import '../../domain/entities/exercise.dart';
import '../../domain/entities/exercise_catalog.dart';
import '../../domain/repositories/exercise_repository.dart';
import '../local/json_key_value_store.dart';

/// Hive-backed [ExerciseRepository].
class HiveExerciseRepository implements ExerciseRepository {
  HiveExerciseRepository(this._store);

  final JsonKeyValueStore _store;

  @override
  Future<List<Exercise>> getAll() async {
    final exercises = _store.readAll().map(Exercise.fromJson).toList();
    exercises.sort(
      (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
    );
    return exercises;
  }

  @override
  Future<Exercise?> getById(String id) async {
    final json = _store.read(id);
    return json == null ? null : Exercise.fromJson(json);
  }

  @override
  Future<void> save(Exercise exercise) =>
      _store.write(exercise.id, exercise.toJson());

  @override
  Future<void> seedIfEmpty({
    List<Exercise> exercises = ExerciseCatalog.defaults,
  }) async {
    if (_store.length > 0) {
      return;
    }
    for (final exercise in exercises) {
      await _store.write(exercise.id, exercise.toJson());
    }
  }
}
