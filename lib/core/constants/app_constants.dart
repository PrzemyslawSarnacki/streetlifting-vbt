/// App-wide constants.
///
/// Rule of thumb: if a number is used in more than one place, or if changing it
/// would change product behaviour, it belongs in a constants file like this one
/// instead of being inlined as a "magic number".
abstract final class AppConstants {
  static const String appName = 'LiftJudge';
  static const String appTagline =
      'Velocity-based judging for streetlifting & powerlifting.';
  static const String version = '0.1.0';

  /// Directory (inside the app documents folder) that holds all Hive boxes.
  static const String storageDirectory = 'lift_judge_db';

  /// Default page size for the workout log.
  static const int recentSetsPageSize = 20;

  /// Default page size for the clip library.
  ///
  /// Smaller than the set log because each row is a video thumbnail-sized card
  /// with a decode-free placeholder; 12 keeps the first paint cheap.
  static const int recentClipsPageSize = 12;

  /// Shown in the delete-set confirmation.
  ///
  /// Names the consequence explicitly: an athlete deleting the wrong set should be told
  /// what else goes with it, not merely asked "are you sure?".
  static const String deleteSetWarning =
      'This removes it from your history and from your velocity profile. '
      'It cannot be undone.';

  /// Plausible height bounds in centimetres.
  ///
  /// Used to reject typos in the profile editor rather than to police athletes: 90 cm
  /// and 260 cm are wide enough to admit every adult and narrow enough to catch a
  /// height entered in metres (1.78) or inches when centimetres were expected.
  static const double minimumAthleteHeightCm = 90;
  static const double maximumAthleteHeightCm = 260;

  /// Plausible bodyweight ceiling in kilograms, for the same reason.
  static const double maximumAthleteBodyweightKg = 400;

  /// Maximum length of the provenance note captured from an imported file name.
  static const int maxClipNoteLength = 120;

  /// Minimum time the splash screen stays visible, so cold starts do not flicker.
  static const Duration splashMinimumDuration = Duration(milliseconds: 900);

  /// Conversion factor used by the unit-aware formatters.
  static const double poundsPerKilogram = 2.2046226218487757;

  /// Email-less, account-less default athlete id (offline-first by design).
  static const String defaultAthleteName = 'Athlete';
}
