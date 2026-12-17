import 'json_key_value_store.dart';

/// A database that owns a set of named [JsonKeyValueStore] collections.
///
/// Two implementations exist: [HiveDatabase] (durable, on-device) and
/// [InMemoryDatabase] (volatile, used for tests and the
/// `USE_IN_MEMORY_STORAGE` dev flag).
abstract interface class LocalDatabase {
  String get backendName;

  /// Prepares the backend. Must be called once during bootstrap.
  Future<void> open();

  /// Returns the store for [boxName], creating it if needed.
  JsonKeyValueStore store(String boxName);

  /// Wipes every stored document (the Settings "erase local data" action).
  Future<void> clearAll();

  Future<void> close();
}
