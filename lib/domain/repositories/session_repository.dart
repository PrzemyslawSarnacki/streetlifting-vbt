import '../entities/workout_session.dart';

/// Storage contract for workout sessions.
abstract interface class SessionRepository {
  /// Most recent sessions first.
  Future<List<WorkoutSession>> getRecent({int limit});

  Future<WorkoutSession?> getById(String id);

  Future<void> save(WorkoutSession session);

  Future<void> delete(String id);
}
