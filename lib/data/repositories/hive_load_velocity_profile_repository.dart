import '../../domain/entities/load_velocity_profile.dart';
import '../../domain/repositories/load_velocity_profile_repository.dart';
import '../local/json_key_value_store.dart';

/// Hive-backed [LoadVelocityProfileRepository].
///
/// Profiles are one small document per exercise, so this is a straight keyed store
/// with no sorting or paging. `getAll` sorts by most recently updated, which is the
/// order the profile list wants.
class HiveLoadVelocityProfileRepository
    implements LoadVelocityProfileRepository {
  HiveLoadVelocityProfileRepository(this._store);

  final JsonKeyValueStore _store;

  @override
  Future<LoadVelocityProfile?> getForExercise(String exerciseId) async {
    final json = _store.read(exerciseId);
    return json == null ? null : LoadVelocityProfile.fromJson(json);
  }

  @override
  Future<List<LoadVelocityProfile>> getAll() async {
    final profiles = _store
        .readAll()
        .map(LoadVelocityProfile.fromJson)
        .toList();
    profiles.sort((a, b) {
      final aTime = a.updatedAt;
      final bTime = b.updatedAt;
      if (aTime == null && bTime == null) {
        return a.exerciseName.compareTo(b.exerciseName);
      }
      if (aTime == null) {
        return 1;
      }
      if (bTime == null) {
        return -1;
      }
      return bTime.compareTo(aTime);
    });
    return profiles;
  }

  @override
  Future<void> save(LoadVelocityProfile profile) =>
      _store.write(profile.exerciseId, profile.toJson());

  @override
  Future<void> delete(String exerciseId) => _store.delete(exerciseId);

  @override
  Future<void> deleteAll() => _store.clear();
}
