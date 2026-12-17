import '../../core/constants/storage_keys.dart';
import '../../domain/entities/user_profile.dart';
import '../../domain/repositories/user_profile_repository.dart';
import '../local/json_key_value_store.dart';

/// Hive-backed [UserProfileRepository].
class HiveUserProfileRepository implements UserProfileRepository {
  HiveUserProfileRepository(this._store);

  final JsonKeyValueStore _store;

  @override
  Future<UserProfile?> load() async {
    final json = _store.read(StorageKeys.activeProfile);
    return json == null ? null : UserProfile.fromJson(json);
  }

  @override
  Future<UserProfile> ensureProfile() async {
    final existing = await load();
    if (existing != null) {
      return existing;
    }
    final created = UserProfile.initial();
    await save(created);
    return created;
  }

  @override
  Future<void> save(UserProfile profile) =>
      _store.write(StorageKeys.activeProfile, profile.toJson());

  @override
  Future<UserProfile> update(
    UserProfile Function(UserProfile current) transform,
  ) async {
    final next = transform(await ensureProfile());
    await save(next);
    return next;
  }
}
