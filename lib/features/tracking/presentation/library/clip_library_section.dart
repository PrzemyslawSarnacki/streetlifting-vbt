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

/// Horizontal shelf of the most recent clips.
///
/// A carousel rather than a grid or a list because this sits inside the tracking
/// hub: the athlete wants "the set I just filmed" one tap away, not a browsing
/// experience. A full library screen is a Phase 4 concern.
class ClipLibrarySection extends ConsumerWidget {
  const ClipLibrarySection({super.key, this.onImport});

  /// Invoked by the empty state's action (and the header's import button).
  final VoidCallback? onImport;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final clips = ref.watch(recentVideoClipsProvider);
    final exercises = ref.watch(exercisesProvider).value ?? const <Exercise>[];

    return switch (clips) {
      AsyncData(value: final items) when items.isEmpty => AppEmptyState(
        icon: Icons.video_library_rounded,
        title: 'No clips yet',
        message: 'Record a set or import a video from your gallery. Everything '
            'stays on this device.',
        compact: true,
        action: onImport == null
            ? null
            : TextButton.icon(
                onPressed: onImport,
                icon: const Icon(Icons.photo_library_rounded, size: 18),
                label: const Text('Import a video'),
              ),
      ),
      AsyncData(value: final items) => SizedBox(
        height: _ClipCard.height,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          padding: EdgeInsets.zero,
          itemCount: items.length,
          separatorBuilder: (_, _) => const SizedBox(width: AppSpacing.md),
          itemBuilder: (context, index) {
            final clip = items[index];
            return _ClipCard(
              clip: clip,
              exercise: _exerciseFor(clip, exercises),
              onTap: () => context.push(AppRoutes.clipDetailPath(clip.id)),
            );
          },
        ),
      ),
      AsyncError(:final error) => AppErrorView(
        error: error,
        onRetry: () => ref.invalidate(recentVideoClipsProvider),
      ),
      _ => const SizedBox(
        height: _ClipCard.height,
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

class _ClipCard extends StatelessWidget {
  const _ClipCard({
    required this.clip,
    required this.exercise,
    required this.onTap,
  });

  final VideoClip clip;
  final Exercise? exercise;
  final VoidCallback onTap;

  static const double width = 168;
  static const double _previewHeight = 104;
  static const double height = _previewHeight + 62;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;

    return SizedBox(
      width: width,
      child: Material(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.md),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              SizedBox(
                height: _previewHeight,
                child: Stack(
                  fit: StackFit.expand,
                  children: <Widget>[
                    // No decoded thumbnail: see TrimTimeline's doc comment. A
                    // neutral plate with the clip's own metadata is honest and
                    // costs no decoder.
                    const DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: <Color>[
                            AppColors.surfaceHigh,
                            AppColors.background,
                          ],
                        ),
                      ),
                      child: Center(
                        child: Icon(
                          Icons.play_circle_fill_rounded,
                          size: 34,
                          color: AppColors.textMuted,
                        ),
                      ),
                    ),
                    Positioned(
                      right: AppSpacing.sm,
                      bottom: AppSpacing.sm,
                      child: _Badge(
                        label: Formatters.clipDuration(clip.trimmedDuration),
                      ),
                    ),
                    if (clip.isTrimmed)
                      Positioned(
                        left: AppSpacing.sm,
                        top: AppSpacing.sm,
                        child: _Badge(
                          label: 'Trimmed',
                          accent: AppColors.lime,
                          icon: Icons.content_cut_rounded,
                        ),
                      ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.md,
                  AppSpacing.sm,
                  AppSpacing.md,
                  AppSpacing.sm,
                ),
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
                      '${Formatters.date(clip.recordedAt)} · '
                      '${clip.resolutionLabel}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.labelSmall,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge({required this.label, this.accent, this.icon});

  final String label;
  final Color? accent;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final color = accent ?? AppColors.textPrimary;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.62),
        borderRadius: BorderRadius.circular(AppRadius.pill),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          if (icon != null) ...<Widget>[
            Icon(icon, size: 10, color: color),
            const SizedBox(width: 4),
          ],
          Text(
            label,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: color,
              fontSize: 10,
            ),
          ),
        ],
      ),
    );
  }
}
