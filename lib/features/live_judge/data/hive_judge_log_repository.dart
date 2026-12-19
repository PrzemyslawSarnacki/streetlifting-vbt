import '../../../data/local/json_key_value_store.dart';
import '../domain/judge_call.dart';
import '../domain/live_ports.dart';

/// Hive-backed [JudgeLogRepository], one record per clip.
class HiveJudgeLogRepository implements JudgeLogRepository {
  HiveJudgeLogRepository(this._store);

  final JsonKeyValueStore _store;

  @override
  Future<JudgeLog?> forClip(String clipId) async {
    final json = _store.read(clipId);
    return json == null ? null : JudgeLog.fromJson(json);
  }

  @override
  Future<void> save(JudgeLog log) => _store.write(log.clipId, log.toJson());

  @override
  Future<void> delete(String clipId) => _store.delete(clipId);
}
