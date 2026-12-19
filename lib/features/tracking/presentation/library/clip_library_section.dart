import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/routing/app_routes.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/utils/formatters.dart';
import '../../../../core/widgets/app_empty_state.dart';
import '../../../../core/widgets/app_error_view.dart';
import '../../../../domain/entities/exercise.dart';
import '../../../../domain/entities/video_clip.dart';
import '../../application/tracking_providers.dart';

/// The most recent clips, newest first, one row each.
///
/// A list rather than a carousel: the set you just filmed is at the top, and the
/// rest can be scanned by name and date without swiping.
class ClipLibrarySection extends ConsumerWidget {
  const ClipLibrarySection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final clips = ref.watch(recentVideoClipsProvider);
    final exercises = ref.watch(exercisesProvider).value ?? const <Exercise>[];

    return switch (clips) {
      AsyncData(value: final items) when items.isEmpty => AppEmptyState(
        icon: Icons.video_library_outlined,
        title: 'No clips yet',
        message: 'Your recorded and imported sets show up here.',
        compact: true,
      ),
      AsyncData(value: final items) => Column(
        children: <Widget>[
          for (final clip in items)
            _ClipRow(
              clip: clip,
              exercise: _exerciseFor(clip, exercises),
              onTap: () => context.push(AppRoutes.clipDetailPath(clip.id)),
            ),
        ],
      ),
      AsyncError(:final error) => AppErrorView(
        error: error,
        onRetry: () => ref.invalidate(recentVideoClipsProvider),
      ),
      _ => const SizedBox(
        height: 120,
        child: Center(child: CircularProgressIndicator()),
      ),
    };
  }

  static Exercise? _exerciseFor(VideoClip clip, List<Exercise> exercises) {
    final id = clip.exerciseId;
    if (id == null) {
      return null;
    }
    for (final exercise in exercises) {
      if (exercise.id == id) {
        return exercise;
      }
    }
    return null;
  }
}

class _ClipRow extends StatelessWidget {
  const _ClipRow({
    required this.clip,
    required this.exercise,
    required this.onTap,
  });

  final VideoClip clip;
  final Exercise? exercise;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final details = <String>[
      Formatters.date(clip.recordedAt),
      Formatters.clipDuration(clip.trimmedDuration),
      if (clip.isTrimmed) 'trimmed',
    ].join(' · ');

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppRadius.md),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
        child: Row(
          children: <Widget>[
            // No decoded thumbnail: see TrimTimeline's doc comment. A plain
            // tile costs no decoder.
            Container(
              height: 48,
              width: 48,
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(AppRadius.sm),
              ),
              child: const Icon(
                Icons.play_arrow_rounded,
                color: AppColors.textMuted,
              ),
            ),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    exercise?.name ?? clip.source.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.titleSmall,
                  ),
                  const SizedBox(height: AppSpacing.xxs),
                  Text(
                    details,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.bodySmall,
                  ),
                ],
              ),
            ),
            const Icon(
              Icons.chevron_right_rounded,
              color: AppColors.textMuted,
            ),
          ],
        ),
      ),
    );
  }
}
