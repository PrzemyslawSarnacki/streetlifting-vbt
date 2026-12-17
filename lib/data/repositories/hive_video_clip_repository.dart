import '../../domain/entities/video_clip.dart';
import '../../domain/repositories/video_clip_repository.dart';
import '../local/json_key_value_store.dart';

/// Hive-backed [VideoClipRepository].
///
/// Sorting happens in memory: even a heavy year of training is a few thousand
/// rows of small JSON, and the box is already fully resident after the first
/// read. If the library ever outgrows that, this becomes an index inside Hive —
/// call sites do not change.
class HiveVideoClipRepository implements VideoClipRepository {
  HiveVideoClipRepository(this._store);

  final JsonKeyValueStore _store;

  @override
  Future<List<VideoClip>> getRecent({int limit = 20}) async {
    final clips = _store.readAll().map(VideoClip.fromJson).toList()
      ..sort((a, b) => b.recordedAt.compareTo(a.recordedAt));
    if (limit <= 0 || clips.length <= limit) {
      return clips;
    }
    return clips.sublist(0, limit);
  }

  @override
  Future<List<VideoClip>> getForLiftSet(String liftSetId) async {
    final clips = _store
        .readAll()
        .map(VideoClip.fromJson)
        .where((clip) => clip.liftSetId == liftSetId)
        .toList()
      ..sort((a, b) => a.recordedAt.compareTo(b.recordedAt));
    return clips;
  }

  @override
  Future<VideoClip?> getById(String id) async {
    final json = _store.read(id);
    return json == null ? null : VideoClip.fromJson(json);
  }

  @override
  Future<void> save(VideoClip clip) => _store.write(clip.id, clip.toJson());

  @override
  Future<void> delete(String id) => _store.delete(id);

  @override
  Future<int> count() async => _store.length;
}
