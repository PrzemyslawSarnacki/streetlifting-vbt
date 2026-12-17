import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/local/json_key_value_store.dart';
import '../../data/local/local_database.dart';
import '../../data/media/local_video_storage.dart';
import '../../data/repositories/hive_exercise_repository.dart';
import '../../data/repositories/hive_lift_set_repository.dart';
import '../../data/repositories/hive_load_velocity_profile_repository.dart';
import '../../data/repositories/hive_session_repository.dart';
import '../../data/repositories/hive_settings_repository.dart';
import '../../data/repositories/hive_user_profile_repository.dart';
import '../../data/repositories/hive_video_clip_repository.dart';
import '../../domain/entities/app_settings.dart';
import '../../domain/entities/user_profile.dart';
import '../../domain/repositories/exercise_repository.dart';
import '../../domain/repositories/lift_set_repository.dart';
import '../../domain/repositories/load_velocity_profile_repository.dart';
import '../../domain/repositories/session_repository.dart';
import '../../domain/repositories/settings_repository.dart';
import '../../domain/repositories/user_profile_repository.dart';
import '../../domain/repositories/video_clip_repository.dart';
import '../../domain/repositories/video_storage.dart';
import '../constants/storage_keys.dart';
import '../logging/app_logger.dart';
import '../utils/id_generator.dart';

/// Central dependency-injection graph.
///
/// Riverpod is the container: every dependency is a provider, which makes
/// overrides in tests (`overrideWithValue`) trivial and keeps construction out
/// of widgets. This file holds *infrastructure* providers only; feature-level
/// providers live next to their feature.

final appLoggerProvider = Provider<AppLogger>((ref) => AppLogger());

/// The open local database.
///
/// Opening is asynchronous, so `bootstrap()` creates the concrete
/// [LocalDatabase] and installs it via `overrideWithValue`. Reading this
/// provider without that override is a programming error and fails loudly.
final localDatabaseProvider = Provider<LocalDatabase>((ref) {
  throw StateError(
    'localDatabaseProvider must be overridden in bootstrap().',
  );
});

/// Resolves a named store from the active database.
JsonKeyValueStore _store(Ref ref, String boxName) =>
    ref.watch(localDatabaseProvider).store(boxName);

final exerciseRepositoryProvider = Provider<ExerciseRepository>(
  (ref) => HiveExerciseRepository(_store(ref, HiveBoxes.exercises)),
);

final liftSetRepositoryProvider = Provider<LiftSetRepository>(
  (ref) => HiveLiftSetRepository(_store(ref, HiveBoxes.liftSets)),
);

final sessionRepositoryProvider = Provider<SessionRepository>(
  (ref) => HiveSessionRepository(_store(ref, HiveBoxes.sessions)),
);

final settingsRepositoryProvider = Provider<SettingsRepository>(
  (ref) => HiveSettingsRepository(_store(ref, HiveBoxes.settings)),
);

final userProfileRepositoryProvider = Provider<UserProfileRepository>(
  (ref) => HiveUserProfileRepository(_store(ref, HiveBoxes.userProfiles)),
);

final videoClipRepositoryProvider = Provider<VideoClipRepository>(
  (ref) => HiveVideoClipRepository(_store(ref, HiveBoxes.videoClips)),
);

final loadVelocityProfileRepositoryProvider =
    Provider<LoadVelocityProfileRepository>(
      (ref) => HiveLoadVelocityProfileRepository(
        _store(ref, HiveBoxes.velocityProfiles),
      ),
    );

/// Physical storage for clip files.
///
/// Lives in `core/di` (not in the tracking feature) because *two* features need
/// it: tracking writes clips, and settings must be able to delete them when the
/// athlete erases their data.
final videoStorageProvider = Provider<VideoStorage>((ref) {
  final storage = LocalVideoStorage(logger: ref.watch(appLoggerProvider));
  // Warm the directory tree up in the background; every operation is also
  // self-initialising, so a failure here is not fatal.
  unawaited(storage.initialise());
  return storage;
});

/// Source of new entity ids.
///
/// Overridden with `SequentialIdGenerator` in tests so stored documents are
/// readable and assertions are diffable.
final idGeneratorProvider = Provider<IdGenerator>((ref) => UuidGenerator());

/// Current app settings (reactive; invalidate to refresh after a write).
final appSettingsProvider = FutureProvider<AppSettings>(
  (ref) => ref.watch(settingsRepositoryProvider).load(),
);

/// The active athlete profile, created on demand.
final userProfileProvider = FutureProvider<UserProfile>(
  (ref) => ref.watch(userProfileRepositoryProvider).ensureProfile(),
);

/// Everything the app needs to decide where to land after the splash screen.
class AppBootstrap {
  const AppBootstrap({required this.settings, required this.profile});

  final AppSettings settings;
  final UserProfile profile;
}

/// Loads settings, ensures a profile exists and seeds the exercise catalog.
///
/// Intentionally idempotent so the splash retry button can safely re-run it.
final appBootstrapProvider = FutureProvider<AppBootstrap>((ref) async {
  final settingsRepository = ref.watch(settingsRepositoryProvider);
  final profileRepository = ref.watch(userProfileRepositoryProvider);
  final exerciseRepository = ref.watch(exerciseRepositoryProvider);

  final settings = await settingsRepository.load();
  final profile = await profileRepository.ensureProfile();
  await exerciseRepository.seedIfEmpty();

  return AppBootstrap(settings: settings, profile: profile);
});
