import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/di/providers.dart';
import '../../../domain/entities/app_settings.dart';
import '../../../domain/entities/depth_standard.dart';
import '../../../domain/entities/measurement_unit.dart';
import '../../../domain/entities/user_profile.dart';
import '../../analysis/application/analysis_providers.dart';
import '../../logging/application/logged_sets_provider.dart';
import '../../tracking/application/tracking_providers.dart';

/// Commands for the Settings screen.
///
/// A thin application service: it performs the write and invalidates the read
/// model. Widgets stay declarative and never call repositories directly.
class SettingsController {
  const SettingsController(this._ref);

  final Ref _ref;

  Future<void> setWeightUnit(MeasurementUnit unit) =>
      _update((settings) => settings.copyWith(weightUnit: unit));

  Future<void> setHaptics(bool enabled) =>
      _update((settings) => settings.copyWith(hapticsEnabled: enabled));

  Future<void> setAutoTrim(bool enabled) =>
      _update((settings) => settings.copyWith(autoTrimVideo: enabled));

  /// Selects the standard a dip is judged against.
  Future<void> setDipDepthStandard(DipDepthStandard standard) =>
      _update((settings) => settings.copyWith(dipDepthStandard: standard));

  /// Turns velocity-derived RPE estimation on or off.
  ///
  /// When off, previously estimated values stay in history — rewriting the past would
  /// silently alter sets the athlete has already reviewed — but nothing new is
  /// estimated and the UI stops presenting estimates as current.
  Future<void> setRpeEstimation(bool enabled) =>
      _update((settings) => settings.copyWith(rpeEstimationEnabled: enabled));

  /// Shows or hides reps in reserve alongside RPE.
  Future<void> setShowRepsInReserve(bool enabled) =>
      _update((settings) => settings.copyWith(showRepsInReserve: enabled));

  /// Updates the athlete's own measurements and identity.
  ///
  /// Height is not cosmetic: without it the pixels-to-metres calibration falls back to
  /// a population average, so every velocity on a plate-less clip is off by however
  /// far the athlete differs from that average. It belongs in one obvious place rather
  /// than being baked into the first-run flow and never editable again.
  ///
  /// Passing `null` for [heightCm] or [bodyweightKg] clears the value.
  Future<UserProfile> updateProfile({
    required String displayName,
    required double? heightCm,
    required double? bodyweightKg,
    required ExperienceLevel experience,
  }) async {
    final trimmedName = displayName.trim();
    final updated = await _ref
        .read(userProfileRepositoryProvider)
        .update(
          (current) => current.copyWith(
            displayName: trimmedName.isEmpty
                ? AppConstants.defaultAthleteName
                : trimmedName,
            heightCm: heightCm,
            clearHeight: heightCm == null,
            bodyweightKg: bodyweightKg,
            clearBodyweight: bodyweightKg == null,
            experience: experience,
          ),
        );

    _ref.invalidate(userProfileProvider);
    return updated;
  }

  /// Wipes every box, deletes recorded videos and resets to first-run state.
  ///
  /// Videos are deleted first: if that fails we surface the error *before*
  /// clearing the metadata, so the athlete is not told their data is gone while
  /// clips are still on disk.
  Future<void> eraseLocalData() async {
    await _ref.read(videoStorageProvider).deleteAll();
    await _ref.read(localDatabaseProvider).clearAll();
    _ref
      ..invalidate(appSettingsProvider)
      ..invalidate(userProfileProvider)
      ..invalidate(appBootstrapProvider)
      ..invalidate(recentVideoClipsProvider)
      // Velocity profiles are derived from history that no longer exists.
      ..invalidate(allVelocityProfilesProvider)
      ..invalidate(loggedSetsProvider);
  }

  Future<void> _update(
    AppSettings Function(AppSettings current) transform,
  ) async {
    await _ref.read(settingsRepositoryProvider).update(transform);
    _ref.invalidate(appSettingsProvider);
  }
}

final settingsControllerProvider = Provider<SettingsController>(
  SettingsController.new,
);
