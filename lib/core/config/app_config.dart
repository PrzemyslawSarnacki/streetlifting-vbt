/// Compile-time configuration for LiftJudge.
///
/// Everything here is resolved at build time via `--dart-define`, which keeps
/// per-environment behaviour out of the code and makes release builds explicit:
///
/// ```sh
/// flutter run --dart-define=APP_ENV=development --dart-define=POSE_ENGINE=mock
/// ```
abstract final class AppConfig {
  /// Logical environment name: `development`, `staging` or `production`.
  static const String environment = String.fromEnvironment(
    'APP_ENV',
    defaultValue: 'development',
  );

  /// When true the app uses an ephemeral, in-memory persistence layer.
  ///
  /// Useful for widget tests, demos and "guest mode" without touching disk.
  static const bool useInMemoryStorage = bool.fromEnvironment(
    'USE_IN_MEMORY_STORAGE',
  );

  /// Which pose engine to use: `mlkit` (on-device MediaPipe BlazePose through ML
  /// Kit, the default from Phase 3) or `mock` (deterministic, no native deps —
  /// used by tests and for UI work on a machine without ML Kit).
  static const String poseEngine = String.fromEnvironment(
    'POSE_ENGINE',
    defaultValue: 'mlkit',
  );

  /// Target capture frame rate. 60 fps materially improves peak-velocity
  /// accuracy, but the tracker degrades gracefully to 30 fps on mid-range
  /// devices. See [TrackingLimits.minimumFrameRate].
  static const int cameraTargetFps = int.fromEnvironment(
    'CAMERA_TARGET_FPS',
    defaultValue: 60,
  );

  /// Whether recorded clips keep an audio track.
  ///
  /// Off by default: audio is dead weight for velocity analysis, is a privacy
  /// consideration in shared gyms, and adding it triples the permission
  /// surface on both platforms. Coaches who want lifter cues can enable it.
  static const bool captureAudio = bool.fromEnvironment('CAPTURE_AUDIO');

  /// Enables the *export* of a video with the bar path burned in.
  ///
  /// Opt-in because it re-encodes every frame, which is slow on a phone. Saving a trimmed
  /// copy does not depend on this: it copies the video without re-encoding.
  static const bool enableFfmpegExport = bool.fromEnvironment(
    'ENABLE_FFMPEG_EXPORT',
  );

  static bool get isProduction => environment == 'production';

  static bool get isDevelopment => !isProduction;

  static bool get useMockPoseEngine => poseEngine != 'mlkit';
}
