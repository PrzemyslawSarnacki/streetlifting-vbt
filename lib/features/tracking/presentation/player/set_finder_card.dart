import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/routing/app_routes.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/utils/formatters.dart';
import '../../../../core/widgets/app_button.dart';
import '../../../../domain/entities/exercise.dart';
import '../../../../domain/entities/video_clip.dart';
import '../../application/save_trimmed_video_controller.dart';
import '../../application/set_finder_controller.dart';
import '../../application/tracking_providers.dart';
import '../analysis/save_trimmed_video_button.dart';

/// The exercise [clip] is linked to, if any.
Exercise? exerciseOfClip(WidgetRef ref, VideoClip clip) {
  final exercises = ref.read(exercisesProvider).value ?? const <Exercise>[];
  for (final candidate in exercises) {
    if (candidate.id == clip.exerciseId) {
      return candidate;
    }
  }
  return null;
}

/// "Find set" on the player: trims the clip to the set, apart from any analysis.
///
/// Shows the search's progress and then what was cut, with save, adjust and undo.
class SetFinderCard extends ConsumerWidget {
  const SetFinderCard({super.key, required this.clip});

  final VideoClip clip;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(setFinderProvider);
    final mine = state.clipId == clip.id && !state.isQuiet;

    return switch (state) {
      SetFinderSearching(:final fraction) when mine => _Searching(
        fraction: fraction,
        onCancel: () => ref.read(setFinderProvider.notifier).cancel(),
      ),
      SetFinderTrimmed(:final trim) when mine => _Trimmed(
        clip: clip,
        reps: trim.window.repCount,
        cut: clip.duration - clip.trimmedDuration,
        isAsFound:
            clip.trimStart == trim.clip.trimStart &&
            clip.effectiveTrimEnd == trim.clip.effectiveTrimEnd,
      ),
      SetFinderUnchanged(:final reason) when mine => _Unchanged(
        reason: reason,
        onDismiss: () => ref.read(setFinderProvider.notifier).dismiss(),
      ),
      _ => AppButton(
        label: state is SetFinderSearching ? 'Finding set…' : 'Find set',
        icon: Icons.auto_awesome_rounded,
        tone: AppButtonTone.tonal,
        onPressed:
            state is SetFinderSearching ||
                ref.watch(saveTrimmedVideoControllerProvider)?.status ==
                    SaveTrimmedVideoStatus.saving
            ? null
            : () => ref
                  .read(setFinderProvider.notifier)
                  .find(clip: clip, exercise: exerciseOfClip(ref, clip)),
      ),
    };
  }
}

class _Searching extends StatelessWidget {
  const _Searching({required this.fraction, required this.onCancel});

  final double? fraction;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    return _Frame(
      children: <Widget>[
        Text(
          'Finding your set…',
          style: Theme.of(context).textTheme.titleSmall,
        ),
        const SizedBox(height: AppSpacing.sm),
        ClipRRect(
          borderRadius: BorderRadius.circular(AppRadius.pill),
          child: LinearProgressIndicator(
            value: fraction,
            minHeight: 6,
            backgroundColor: AppColors.surfaceHigh,
            valueColor: const AlwaysStoppedAnimation<Color>(AppColors.accent),
          ),
        ),
        Align(
          alignment: Alignment.centerRight,
          child: TextButton(onPressed: onCancel, child: const Text('Cancel')),
        ),
      ],
    );
  }
}

class _Trimmed extends ConsumerWidget {
  const _Trimmed({
    required this.clip,
    required this.reps,
    required this.cut,
    required this.isAsFound,
  });

  final VideoClip clip;
  final int reps;
  final Duration cut;
  final bool isAsFound;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final textTheme = Theme.of(context).textTheme;
    final finder = ref.read(setFinderProvider.notifier);
    final isSaving =
        ref.watch(saveTrimmedVideoControllerProvider)?.status ==
        SaveTrimmedVideoStatus.saving;

    return _Frame(
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(
              child: Text(
                isAsFound
                    ? 'Set found · $reps rep${reps == 1 ? '' : 's'}'
                    : 'Trimmed by hand',
                style: textTheme.titleSmall,
              ),
            ),
            IconButton(
              tooltip: 'Done',
              icon: const Icon(Icons.close_rounded, size: 18),
              onPressed: isSaving ? null : finder.dismiss,
            ),
          ],
        ),
        Text(
          '${Formatters.clipDuration(clip.trimmedDuration)} kept, '
          '${Formatters.clipDuration(cut)} of setup cut. The full recording stays in '
          'LiftJudge.',
          style: textTheme.labelSmall,
        ),
        const SizedBox(height: AppSpacing.md),
        SaveTrimmedVideoButton(clip: clip),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            TextButton(
              onPressed: isSaving
                  ? null
                  : () => context.push(AppRoutes.trimClipPath(clip.id)),
              child: const Text('Adjust trim'),
            ),
            TextButton(
              onPressed: isSaving ? null : finder.undo,
              child: const Text('Undo trim'),
            ),
          ],
        ),
      ],
    );
  }
}

class _Unchanged extends StatelessWidget {
  const _Unchanged({required this.reason, required this.onDismiss});

  final SetFinderMiss reason;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final message = switch (reason) {
      SetFinderMiss.noReps =>
        'No reps found, so nothing was cut. Trim by hand instead.',
      SetFinderMiss.alreadyTight =>
        'The clip already holds just the set, so nothing was cut.',
      SetFinderMiss.failed => 'The trim could not be saved. Try again.',
    };
    return _Frame(
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(
              child: Text(
                message,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
            TextButton(onPressed: onDismiss, child: const Text('OK')),
          ],
        ),
      ],
    );
  }
}

class _Frame extends StatelessWidget {
  const _Frame({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.md,
        AppSpacing.sm,
        AppSpacing.xs,
        AppSpacing.xs,
      ),
      decoration: BoxDecoration(
        color: AppColors.accent.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: AppColors.accent.withValues(alpha: 0.30)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: children,
      ),
    );
  }
}
