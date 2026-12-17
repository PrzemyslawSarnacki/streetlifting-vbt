import '../entities/user_profile.dart';

/// Storage contract for the local athlete profile.
///
/// Account-less: there is exactly one profile per installation in Phase 1, and
/// its id travels with every logged set so multi-profile support (coach mode)
/// is an additive change.
abstract interface class UserProfileRepository {
  /// `null` when no profile has ever been stored.
  Future<UserProfile?> load();

  /// Loads the profile, creating and persisting a default one if missing.
  Future<UserProfile> ensureProfile();

  Future<void> save(UserProfile profile);

  /// Applies a transformation to the stored profile and returns the result.
  Future<UserProfile> update(
    UserProfile Function(UserProfile current) transform,
  );
}
