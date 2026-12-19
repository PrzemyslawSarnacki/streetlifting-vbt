/// Names of the Hive boxes used by the local database.
///
/// Keeping box names in one place prevents typos drifting between repositories
/// and makes migrations (e.g. renaming a box) a single-line change.
abstract final class HiveBoxes {
  static const String exercises = 'exercises';
  static const String liftSets = 'lift_sets';
  static const String sessions = 'sessions';
  static const String userProfiles = 'user_profiles';
  static const String settings = 'settings';
  static const String videoClips = 'video_clips';
  static const String velocityProfiles = 'velocity_profiles';
  static const String judgeLogs = 'judge_logs';

  static const List<String> all = <String>[
    exercises,
    liftSets,
    sessions,
    userProfiles,
    settings,
    videoClips,
    velocityProfiles,
    judgeLogs,
  ];
}

/// Keys for singleton records inside a box.
abstract final class StorageKeys {
  /// The active (single-user) athlete profile.
  static const String activeProfile = 'active-profile';

  /// The single app settings document.
  static const String appSettings = 'app-settings';

  /// Fallback id for the local athlete profile.
  static const String defaultProfileId = 'local-athlete';
}
