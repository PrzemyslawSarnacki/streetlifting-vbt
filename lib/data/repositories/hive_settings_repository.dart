import '../../core/config/app_config.dart';
import '../../core/constants/storage_keys.dart';
import '../../domain/entities/app_settings.dart';
import '../../domain/repositories/settings_repository.dart';
import '../local/json_key_value_store.dart';

/// Hive-backed [SettingsRepository].
class HiveSettingsRepository implements SettingsRepository {
  HiveSettingsRepository(this._store);

  final JsonKeyValueStore _store;

  /// First-run defaults, informed by build-time configuration
  /// (`POSE_ENGINE`, `CAMERA_TARGET_FPS`).
  AppSettings get _defaults => const AppSettings().copyWith(
    poseEngine: AppConfig.useMockPoseEngine
        ? PoseEngineKind.mock
        : PoseEngineKind.mlKit,
    targetFrameRate: AppConfig.cameraTargetFps,
  );

  @override
  Future<AppSettings> load() async {
    final json = _store.read(StorageKeys.appSettings);
    if (json == null) {
      return _defaults;
    }
    return AppSettings.fromJson(json);
  }

  @override
  Future<void> save(AppSettings settings) =>
      _store.write(StorageKeys.appSettings, settings.toJson());

  @override
  Future<AppSettings> update(
    AppSettings Function(AppSettings current) transform,
  ) async {
    final next = transform(await load());
    await save(next);
    return next;
  }
}
