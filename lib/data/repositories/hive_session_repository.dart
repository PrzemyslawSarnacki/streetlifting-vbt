import '../../domain/entities/workout_session.dart';
import '../../domain/repositories/session_repository.dart';
import '../local/json_key_value_store.dart';

/// Hive-backed [SessionRepository].
class HiveSessionRepository implements SessionRepository {
  HiveSessionRepository(this._store);

  final JsonKeyValueStore _store;

  @override
  Future<List<WorkoutSession>> getRecent({int limit = 20}) async {
    final sessions = _store.readAll().map(WorkoutSession.fromJson).toList()
      ..sort((a, b) => b.startedAt.compareTo(a.startedAt));
    if (limit <= 0 || sessions.length <= limit) {
      return sessions;
    }
    return sessions.sublist(0, limit);
  }

  @override
  Future<WorkoutSession?> getById(String id) async {
    final json = _store.read(id);
    return json == null ? null : WorkoutSession.fromJson(json);
  }

  @override
  Future<void> save(WorkoutSession session) =>
      _store.write(session.id, session.toJson());

  @override
  Future<void> delete(String id) => _store.delete(id);
}
