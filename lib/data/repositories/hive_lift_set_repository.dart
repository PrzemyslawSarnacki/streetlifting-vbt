import '../../domain/entities/lift_set.dart';
import '../../domain/repositories/lift_set_query.dart';
import '../../domain/repositories/lift_set_repository.dart';
import '../local/json_key_value_store.dart';

/// Hive-backed [LiftSetRepository].
///
/// ## Decode cache
///
/// Every read decodes rows from JSON, and the log performs *two* reads per rebuild
/// (the page plus the filtered count). Without a cache that is two full decodes of the
/// athlete's entire history on every keystroke in the search field.
///
/// The cache is invalidated by two independent signals:
///
/// * **A write through this repository** bumps [_version]. Saves and deletes do not
///   change the row count, so a count check alone would miss them.
/// * **A change in row count** is detected on each read. That catches `clear()` and any
///   write that bypassed this repository — notably "erase local data", which clears the
///   box directly.
///
/// Between those two, a stale cache would require an in-place edit of an existing row
/// through some path other than this repository, which does not exist.
class HiveLiftSetRepository implements LiftSetRepository {
  HiveLiftSetRepository(this._store);

  final JsonKeyValueStore _store;

  List<LiftSet>? _cached;
  int _cacheVersion = -1;
  int _cacheLength = -1;
  int _version = 0;

  /// Decoded sets, newest first.
  List<LiftSet> _all() {
    final length = _store.length;
    final cached = _cached;
    if (cached != null && _cacheVersion == _version && _cacheLength == length) {
      return cached;
    }

    final sets = _store.readAll().map(LiftSet.fromJson).toList()
      ..sort((a, b) => b.performedAt.compareTo(a.performedAt));
    _cached = sets;
    _cacheVersion = _version;
    _cacheLength = length;
    return sets;
  }

  void _invalidate() => _version++;

  @override
  Future<List<LiftSet>> getRecent({int limit = 20}) async {
    final sets = _all();
    if (limit <= 0 || sets.length <= limit) {
      return List<LiftSet>.of(sets);
    }
    return sets.sublist(0, limit);
  }

  @override
  Future<LiftSet?> getById(String id) async {
    final json = _store.read(id);
    return json == null ? null : LiftSet.fromJson(json);
  }

  @override
  Future<List<LiftSet>> getForExercise(String exerciseId) async {
    final sets = _all()
        .where((set) => set.exerciseId == exerciseId)
        .toList(growable: false);
    // `_all()` is newest-first; the profile fit wants chronological order so repeated
    // loads average in the order they were performed.
    return sets.reversed.toList(growable: false);
  }

  @override
  Future<List<LiftSet>> query(LiftSetQuery query, {DateTime? now}) async {
    return query.apply(_all(), now ?? DateTime.now());
  }

  @override
  Future<int> countMatching(LiftSetQuery query, {DateTime? now}) async {
    final stamp = now ?? DateTime.now();
    return _all().where((set) => query.matches(set, stamp)).length;
  }

  @override
  Future<void> save(LiftSet liftSet) async {
    await _store.write(liftSet.id, liftSet.toJson());
    _invalidate();
  }

  @override
  Future<void> delete(String id) async {
    await _store.delete(id);
    _invalidate();
  }

  @override
  Future<int> count() async => _store.length;
}
