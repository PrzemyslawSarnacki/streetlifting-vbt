/// A keyed store of JSON documents.
///
/// Repositories depend on this interface rather than on Hive directly. That
/// keeps them unit-testable with [InMemoryJsonStore] and makes a future swap to
/// SQLite/Isar a single new implementation.
abstract interface class JsonKeyValueStore {
  /// Human-readable store name, used in error messages.
  String get name;

  int get length;

  Map<String, dynamic>? read(String key);

  Future<void> write(String key, Map<String, dynamic> value);

  Future<void> delete(String key);

  bool containsKey(String key);

  List<Map<String, dynamic>> readAll();

  Future<void> clear();
}
