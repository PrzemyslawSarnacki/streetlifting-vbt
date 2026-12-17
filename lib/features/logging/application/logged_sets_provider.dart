import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/di/providers.dart';
import '../../../domain/entities/lift_set.dart';
import '../../../application/recent_sets_provider.dart';
import '../../analysis/application/analysis_providers.dart';

/// The log, filtered and sorted by [logQueryProvider].
///
/// Separate from `recentSetsProvider` (which is a fixed-size "latest N" read used by the
/// Analysis tab): the log needs the full history under an arbitrary filter, and sharing
/// one provider between the two would mean one screen's filter silently changing the
/// other's contents.
final loggedSetsProvider = FutureProvider<List<LiftSet>>((ref) async {
  final query = ref.watch(logQueryProvider);
  return ref.watch(liftSetRepositoryProvider).query(query);
});

/// How many sets match the current filter, ignoring paging.
///
/// Tracked separately because the header must report the *filtered* total: showing
/// "50 sets" while the query is capped at 50 rows tells the athlete nothing about
/// whether their filter worked.
final loggedSetCountProvider = FutureProvider<int>((ref) async {
  final query = ref.watch(logQueryProvider);
  return ref.watch(liftSetRepositoryProvider).countMatching(query);
});

/// One set by id, for the detail screen.
///
/// `null` means the set was deleted or never existed — the screen renders a clear
/// message rather than an error, because a stale link is not a failure.
final loggedSetProvider = FutureProvider.family<LiftSet?, String>((
  ref,
  setId,
) async {
  // Depend on the log so an RPE override or delete refreshes the detail screen too.
  ref.watch(loggedSetsProvider);
  return ref.watch(liftSetRepositoryProvider).getById(setId);
});

/// An exercise that appears in the athlete's history.
class LoggedExercise {
  const LoggedExercise({
    required this.exerciseId,
    required this.exerciseName,
    required this.setCount,
  });

  final String exerciseId;
  final String exerciseName;
  final int setCount;
}

/// Exercises present in history, with set counts, for the filter chips.
///
/// Derived from the data rather than the catalog so the filter never offers a chip that
/// would return nothing — the commonest way a filter UI feels broken.
final loggedExercisesProvider = FutureProvider<List<LoggedExercise>>((ref) async {
  final sets = await ref.watch(liftSetRepositoryProvider).getRecent(limit: 0);
  final counts = <String, LoggedExercise>{};
  for (final set in sets) {
    final existing = counts[set.exerciseId];
    counts[set.exerciseId] = LoggedExercise(
      exerciseId: set.exerciseId,
      // The most recent snapshot of the name wins, so a renamed exercise shows its
      // current name even though old sets keep the old one.
      exerciseName: existing?.exerciseName ?? set.exerciseName,
      setCount: (existing?.setCount ?? 0) + 1,
    );
  }
  final result = counts.values.toList()
    ..sort((a, b) => b.setCount.compareTo(a.setCount));
  return result;
});

/// Deletes a set and refreshes every view of history.
///
/// The set's exercise is looked up *before* the delete so its load-velocity profile can
/// be invalidated afterwards. The confirmation dialog tells the athlete the deletion
/// removes the set "from your velocity profile"; that promise has to be kept, and a
/// profile left showing the deleted set's load would break it silently.
final deleteLiftSetProvider = Provider<Future<void> Function(String)>((ref) {
  return (setId) async {
    final repository = ref.read(liftSetRepositoryProvider);
    final set = await repository.getById(setId);

    await repository.delete(setId);

    ref
      ..invalidate(loggedSetsProvider)
      ..invalidate(loggedSetCountProvider)
      ..invalidate(loggedExercisesProvider)
      ..invalidate(loggedSetProvider(setId))
      ..invalidate(recentSetsProvider);

    if (set != null) {
      ref
        ..invalidate(velocityProfileProvider(set.exerciseId))
        ..invalidate(allVelocityProfilesProvider);

      // Readiness is keyed by the exercise, so the entity is needed. A missing
      // exercise means the lift was removed from the library, in which case there is
      // no readiness state to refresh.
      final exercise = await ref
          .read(exerciseRepositoryProvider)
          .getById(set.exerciseId);
      if (exercise != null) {
        ref.invalidate(profileReadinessProvider(exercise));
      }
    }
  };
});
