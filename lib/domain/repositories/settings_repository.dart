import '../entities/app_settings.dart';

/// Storage contract for app-wide settings.
abstract interface class SettingsRepository {
  /// Returns the persisted settings, or defaults on first launch.
  Future<AppSettings> load();

  Future<void> save(AppSettings settings);

  /// Read-modify-write helper so the UI can toggle one field without racing.
  Future<AppSettings> update(
    AppSettings Function(AppSettings current) transform,
  );
}
