import '../entities/lift_set.dart';
import 'lift_set_query.dart';

/// Storage contract for logged sets.
abstract interface class LiftSetRepository {
  /// Most recently performed sets first.
  Future<List<LiftSet>> getRecent({int limit});

  /// Every set logged against [exerciseId], oldest first.
  ///
  /// Oldest-first because the load-velocity profile needs chronological order to
  /// average repeated loads in the order they were performed.
  Future<List<LiftSet>> getForExercise(String exerciseId);

  /// Sets matching [query], already filtered, sorted and paged.
  Future<List<LiftSet>> query(LiftSetQuery query, {DateTime? now});

  /// How many sets match [query], ignoring paging.
  Future<int> countMatching(LiftSetQuery query, {DateTime? now});

  Future<LiftSet?> getById(String id);

  /// Inserts or replaces a set by id.
  Future<void> save(LiftSet liftSet);

  Future<void> delete(String id);

  Future<int> count();
}
