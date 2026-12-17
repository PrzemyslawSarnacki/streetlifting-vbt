import 'package:hive_ce/hive.dart';

import '../../core/error/app_exception.dart';
import 'json_key_value_store.dart';

/// [JsonKeyValueStore] backed by a single Hive box of JSON maps.
///
/// No Hive adapters or code generation are involved: every entity knows how to
/// produce/consume `Map<String, dynamic>`. Values are deep-copied on write and
/// normalised on read because Hive returns nested maps with `dynamic` keys.
class HiveJsonStore implements JsonKeyValueStore {
  HiveJsonStore(this._box);

  final Box<dynamic> _box;

  @override
  String get name => _box.name;

  @override
  int get length => _box.length;

  @override
  Map<String, dynamic>? read(String key) {
    try {
      return _toJsonMap(_box.get(key));
    } on HiveError catch (error, stackTrace) {
      throw StorageException(
        'Failed to read "$key" from "$name".',
        cause: error,
        stackTrace: stackTrace,
      );
    }
  }

  @override
  Future<void> write(String key, Map<String, dynamic> value) async {
    try {
      await _box.put(key, _toJsonMap(value));
    } on HiveError catch (error, stackTrace) {
      throw StorageException(
        'Failed to write "$key" to "$name".',
        cause: error,
        stackTrace: stackTrace,
      );
    }
  }

  @override
  Future<void> delete(String key) async {
    try {
      await _box.delete(key);
    } on HiveError catch (error, stackTrace) {
      throw StorageException(
        'Failed to delete "$key" from "$name".',
        cause: error,
        stackTrace: stackTrace,
      );
    }
  }

  @override
  bool containsKey(String key) => _box.containsKey(key);

  @override
  List<Map<String, dynamic>> readAll() {
    try {
      return _box.values
          .map(_toJsonMap)
          .whereType<Map<String, dynamic>>()
          .toList(growable: false);
    } on HiveError catch (error, stackTrace) {
      throw StorageException(
        'Failed to read "$name".',
        cause: error,
        stackTrace: stackTrace,
      );
    }
  }

  @override
  Future<void> clear() async {
    try {
      await _box.clear();
    } on HiveError catch (error, stackTrace) {
      throw StorageException(
        'Failed to clear "$name".',
        cause: error,
        stackTrace: stackTrace,
      );
    }
  }

  /// Deep-copies and stringifies map keys, producing a Hive-safe document.
  static Map<String, dynamic>? _toJsonMap(Object? raw) {
    if (raw is! Map) {
      return null;
    }
    final result = <String, dynamic>{};
    raw.forEach((key, value) {
      result[key.toString()] = _normalizeValue(value);
    });
    return result;
  }

  static Object? _normalizeValue(Object? value) {
    if (value is Map) {
      return _toJsonMap(value) ?? const <String, dynamic>{};
    }
    if (value is List) {
      return value.map(_normalizeValue).toList(growable: false);
    }
    return value;
  }
}
