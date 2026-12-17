import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/config/app_config.dart';
import '../../../core/constants/rpe_constants.dart';
import '../../../application/recent_sets_provider.dart';
import '../../../core/di/providers.dart';
import '../../../core/error/app_failure.dart';
import '../../../domain/entities/exercise.dart';
import '../../../domain/entities/load_velocity_profile.dart';
import '../../../domain/entities/movement_velocity.dart';
import '../../../domain/repositories/lift_set_query.dart';
import '../../logging/application/logged_sets_provider.dart';
import '../data/ffmpeg_overlay_video_exporter.dart';
import '../domain/build_velocity_profile.dart';
import '../domain/export/csv_exporter.dart';
import '../domain/export/overlay_video_exporter.dart';
import '../domain/rpe_model.dart';

/// Pure RPE estimator; no state, so a plain provider keeps it injectable in tests.
final rpeModelProvider = Provider<RpeModel>((ref) => const RpeModel());

final csvExporterProvider = Provider<CsvExporter>((ref) => const CsvExporter());

/// Video overlay exporter, or an explicit "unavailable" one when disabled.
///
/// Deciding here rather than inside the widget means the UI only has to check
/// `isAvailable` and can show an honest message instead of catching an exception from a
/// platform channel.
final overlayVideoExporterProvider = Provider<OverlayVideoExporter>((ref) {
  if (!AppConfig.enableFfmpegExport) {
    return const UnavailableOverlayVideoExporter();
  }
  return FfmpegOverlayVideoExporter(logger: ref.watch(appLoggerProvider));
});

final buildVelocityProfileUseCaseProvider = Provider<BuildVelocityProfile>(
  (ref) => BuildVelocityProfile(
    liftSetRepository: ref.watch(liftSetRepositoryProvider),
    profileRepository: ref.watch(loadVelocityProfileRepositoryProvider),
  ),
);

/// The stored profile for one exercise.
///
/// Returns an empty (never-null) profile when nothing is stored, so screens render a
/// "build your profile" state instead of a separate null branch everywhere.
final velocityProfileProvider =
    FutureProvider.family<LoadVelocityProfile, String>((ref, exerciseId) async {
      final repository = ref.watch(loadVelocityProfileRepositoryProvider);
      final stored = await repository.getForExercise(exerciseId);
      if (stored != null) {
        return stored;
      }
      return LoadVelocityProfile.empty(
        exerciseId: exerciseId,
        exerciseName: exerciseId,
        minimumVelocityThreshold: MinimumVelocityThresholds.unknown,
      );
    });

/// Every profile, for the profile list.
final allVelocityProfilesProvider =
    FutureProvider<List<LoadVelocityProfile>>((ref) async {
      return ref.watch(loadVelocityProfileRepositoryProvider).getAll();
    });

/// Rebuilds and stores a profile from the athlete's history.
///
/// Returned as a provider-of-a-function so any screen can trigger a rebuild and the
/// invalidation of dependent providers happens in one place.
final refreshVelocityProfileProvider =
    Provider<Future<LoadVelocityProfile> Function(Exercise)>((ref) {
      return (exercise) async {
        final result = await ref.read(buildVelocityProfileUseCaseProvider)(
          BuildVelocityProfileInput(exercise: exercise),
        );
        final profile = result.valueOrNull;
        if (profile == null) {
          throw result.failureOrNull ??
              const AppFailure(
                kind: FailureKind.unknown,
                message: 'The profile could not be built.',
              );
        }
        ref.invalidate(velocityProfileProvider(exercise.id));
        ref.invalidate(allVelocityProfilesProvider);
        ref.invalidate(profileReadinessProvider(exercise));
        return profile;
      };
    });

/// How close an exercise is to being profiled, used by the call-to-action copy.
final profileReadinessProvider =
    FutureProvider.family<ProfileReadiness, Exercise>((ref, exercise) async {
      final sets = await ref
          .watch(liftSetRepositoryProvider)
          .getForExercise(exercise.id);
      final usable = sets
          .where((set) => !set.isWarmup && set.weightKg > 0)
          .toList(growable: false);
      return ProfileReadiness(
        usableSetCount: usable.length,
        distinctLoadCount:
            usable.map((set) => (set.weightKg * 2).round()).toSet().length,
        minimumVelocityThreshold: exercise.movement.minimumVelocityThreshold,
      );
    });

/// How ready an exercise is to have a load-velocity profile built.
class ProfileReadiness {
  const ProfileReadiness({
    required this.usableSetCount,
    required this.distinctLoadCount,
    required this.minimumVelocityThreshold,
  });

  final int usableSetCount;
  final int distinctLoadCount;
  final double minimumVelocityThreshold;

  bool get hasEnoughSets => usableSetCount >= ProfileLimits.minimumPoints;
  bool get hasEnoughLoads =>
      distinctLoadCount >= ProfileLimits.minimumDistinctLoads;
  bool get isReady => hasEnoughSets && hasEnoughLoads;

  /// Sets still needed, for the call-to-action copy.
  int get setsRemaining =>
      hasEnoughSets ? 0 : ProfileLimits.minimumPoints - usableSetCount;

  /// Loads still needed, when the athlete has enough sets but all at one weight.
  int get loadsRemaining => hasEnoughLoads
      ? 0
      : ProfileLimits.minimumDistinctLoads - distinctLoadCount;
}

/// Current log filter, with the mutations the filter bar needs.
///
/// A `Notifier` rather than a bare `StateProvider` (removed in Riverpod 3) and rather
/// than the widget calling `state = state.copyWith(...)`: the two-step filter updates
/// that are easy to get wrong — clearing the search *and* resetting paging — live here
/// once instead of in every control.
class LogQueryController extends Notifier<LiftSetQuery> {
  @override
  LiftSetQuery build() => const LiftSetQuery();

  /// Replaces the whole query, resetting paging so a new filter starts at the top.
  void apply(LiftSetQuery query) => state = query.copyWith(offset: 0);

  void setSearch(String text) =>
      state = state.copyWith(searchText: text, offset: 0);

  void clearSearch() => state = state.copyWith(clearSearch: true, offset: 0);

  void toggleExercise(String exerciseId) {
    final ids = Set<String>.of(state.exerciseIds);
    if (!ids.remove(exerciseId)) {
      ids.add(exerciseId);
    }
    state = state.copyWith(exerciseIds: ids, offset: 0);
  }

  void setDateRange(LogDateRange range) =>
      state = state.copyWith(dateRange: range, offset: 0);

  void setDepthFilter(DepthFilter filter) =>
      state = state.copyWith(depthFilter: filter, offset: 0);

  void setMinimumWeight(double? kilograms) => state = kilograms == null
      ? state.copyWith(clearMinimumWeight: true, offset: 0)
      : state.copyWith(minimumWeightKg: kilograms, offset: 0);

  void setMaximumWeight(double? kilograms) => state = kilograms == null
      ? state.copyWith(clearMaximumWeight: true, offset: 0)
      : state.copyWith(maximumWeightKg: kilograms, offset: 0);

  void clearAll() => state = state.cleared().copyWith(offset: 0);
}

final logQueryProvider = NotifierProvider<LogQueryController, LiftSetQuery>(
  LogQueryController.new,
);

/// Persists a manual RPE override on a logged set.
///
/// Exposed as a provider-of-a-function so any screen can offer the same override
/// without importing the repository, and so the "refresh everything that shows RPE"
/// step is impossible to forget: the log, the analysis tab and the set detail all read
/// from providers invalidated here.
///
/// Passing `null` clears the athlete's value and falls back to the estimate.
final setRpeOverrideProvider =
    Provider<Future<void> Function(String setId, double? rpe)>((ref) {
      return (setId, rpe) async {
        final repository = ref.read(liftSetRepositoryProvider);
        final set = await repository.getById(setId);
        if (set == null) {
          throw const AppFailure(
            kind: FailureKind.validation,
            message: 'That set is no longer in your log.',
          );
        }
        final updated = rpe == null
            ? set.copyWith(clearRpe: true)
            : set.copyWith(rpe: rpe);
        await repository.save(updated);

        ref
          ..invalidate(recentSetsProvider)
          ..invalidate(loggedSetsProvider);
      };
    });
