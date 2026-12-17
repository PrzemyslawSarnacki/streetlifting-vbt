import '../../core/constants/storage_keys.dart';
import 'json_key_value_store.dart';
import 'local_database.dart';

/// Volatile [JsonKeyValueStore] used by widget tests and the
/// `USE_IN_MEMORY_STORAGE=true` dev flag.
///
/// Writes deep-copy their input, mirroring Hive's value semantics so tests
/// cannot accidentally mutate stored documents through shared references.
class InMemoryJsonStore implements JsonKeyValueStore {
  InMemoryJsonStore({this.name = 'in-memory'});

  final Map<String, Map<String, dynamic>> _documents =
      <String, Map<String, dynamic>>{};

  @override
  final String name;

  @override
  int get length => _documents.length;

  @override
  Map<String, dynamic>? read(String key) {
    final document = _documents[key];
    return document == null
        ? null
        : Map<String, dynamic>.from(_deepCopy(document) as Map);
  }

  @override
  Future<void> write(String key, Map<String, dynamic> value) async {
    _documents[key] = _deepCopy(value) as Map<String, dynamic>;
  }

  @override
  Future<void> delete(String key) async {
    _documents.remove(key);
  }

  @override
  bool containsKey(String key) => _documents.containsKey(key);

  @override
  List<Map<String, dynamic>> readAll() => _documents.values
      .map((document) => _deepCopy(document) as Map<String, dynamic>)
      .toList(growable: false);

  @override
  Future<void> clear() async {
    _documents.clear();
  }

  static Object? _deepCopy(Object? value) {
    if (value is Map) {
      final result = <String, dynamic>{};
      value.forEach((key, item) {
        result[key.toString()] = _deepCopy(item);
      });
      return result;
    }
    if (value is List) {
      return value.map(_deepCopy).toList(growable: false);
    }
    return value;
  }
}

/// Volatile database with the same collection layout as [HiveDatabase].
class InMemoryDatabase implements LocalDatabase {
  final Map<String, JsonKeyValueStore> _stores = <String, JsonKeyValueStore>{};

  @override
  String get backendName => 'In-memory (volatile)';

  @override
  Future<void> open() async {
    for (final boxName in HiveBoxes.all) {
      _stores[boxName] = InMemoryJsonStore(name: boxName);
    }
  }

  @override
  JsonKeyValueStore store(String boxName) =>
      _stores.putIfAbsent(boxName, () => InMemoryJsonStore(name: boxName));

  @override
  Future<void> clearAll() async {
    for (final store in _stores.values) {
      await store.clear();
    }
  }

  @override
  Future<void> close() async {
    _stores.clear();
  }
}
