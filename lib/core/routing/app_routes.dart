/// Named routes used across the app.
///
/// Kept as constants (not raw strings at call sites) so a typo is a compile
/// error at the definition site instead of a runtime 404 screen.
abstract final class AppRoutes {
  // Pre-shell routes.
  static const String splash = '/';
  static const String onboarding = '/onboarding';

  // Bottom-navigation branches.
  static const String tracking = '/tracking';
  static const String analysis = '/analysis';
  static const String log = '/log';
  static const String settings = '/settings';

  // Media routes. Deliberately *outside* the shell so the camera and the player
  // are full-bleed: a bottom navigation bar over a live preview is exactly the
  // distraction the recording screen is designed to avoid.
  static const String record = '/record';
  static const String liveJudge = '/live-judge';
  static const String clipDetail = '/clips/:clipId';
  static const String trimClip = '/clips/:clipId/trim';
  static const String plateMarker = '/clips/:clipId/plate';

  // Detail routes pushed on top of a tab branch, so the bottom navigation stays
  // visible: the athlete is still reading their own history, not in a modal task.
  static const String setDetail = '/log/:setId';
  static const String velocityProfile = '/analysis/profiles/:exerciseId';
  static const String velocityProfiles = '/analysis/profiles';

  // Route names (used for typed navigation and analytics later).
  static const String splashName = 'splash';
  static const String onboardingName = 'onboarding';
  static const String trackingName = 'tracking';
  static const String analysisName = 'analysis';
  static const String logName = 'log';
  static const String settingsName = 'settings';
  static const String recordName = 'record';
  static const String liveJudgeName = 'liveJudge';
  static const String clipDetailName = 'clipDetail';
  static const String trimClipName = 'trimClip';
  static const String plateMarkerName = 'plateMarker';
  static const String setDetailName = 'setDetail';
  static const String velocityProfileName = 'velocityProfile';
  static const String velocityProfilesName = 'velocityProfiles';

  /// Path of a clip's player screen.
  static String clipDetailPath(String clipId) => '/clips/$clipId';

  /// Path of a clip's trim screen.
  static String trimClipPath(String clipId) => '/clips/$clipId/trim';

  /// Path of a clip's plate-marking screen.
  static String plateMarkerPath(String clipId) => '/clips/$clipId/plate';

  /// Path of a logged set's analysis screen.
  static String setDetailPath(String setId) => '/log/$setId';

  /// Path of one exercise's load-velocity profile.
  static String velocityProfilePath(String exerciseId) =>
      '/analysis/profiles/$exerciseId';

  /// Order of the bottom-navigation destinations.
  static const List<String> shellPaths = <String>[
    tracking,
    analysis,
    log,
    settings,
  ];
}
