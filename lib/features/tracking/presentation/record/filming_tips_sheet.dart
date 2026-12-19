import 'package:flutter/material.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../domain/entities/exercise.dart';
import '../../domain/analysis/filming_guide.dart';

/// Shows how to film [movement] correctly.
///
/// ## Why this is reachable from the camera, not buried in settings
///
/// The tips only matter at the moment the phone is being propped against a water bottle.
/// Putting them behind a settings page means the athlete who most needs them — the one
/// setting up wrong right now — will not read them.
Future<void> showFilmingTips({
  required BuildContext context,
  required MovementPattern movement,
}) {
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: AppColors.surface,
    isScrollControlled: true,
    builder: (_) => _FilmingTipsSheet(guide: FilmingGuide.forMovement(movement)),
  );
}

class _FilmingTipsSheet extends StatelessWidget {
  const _FilmingTipsSheet({required this.guide});

  final FilmingGuide guide;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.72,
      maxChildSize: 0.94,
      minChildSize: 0.4,
      builder: (context, scrollController) => ListView(
        controller: scrollController,
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.lg,
          AppSpacing.lg,
          AppSpacing.lg,
          AppSpacing.xxxl,
        ),
        children: <Widget>[
          Center(
            child: Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: AppColors.outline,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.lg),
          Text('How to film this lift', style: textTheme.titleMedium),
          const SizedBox(height: AppSpacing.xxs),
          Text(guide.summary, style: textTheme.bodySmall),
          const SizedBox(height: AppSpacing.lg),
          _MustSeeRow(landmarks: guide.landmarksThatMustBeVisible),
          const SizedBox(height: AppSpacing.lg),
          for (final tip in guide.tips) ...<Widget>[
            _TipTile(tip: tip),
            const SizedBox(height: AppSpacing.md),
          ],
          const SizedBox(height: AppSpacing.sm),
          Container(
            padding: const EdgeInsets.all(AppSpacing.md),
            decoration: BoxDecoration(
              color: AppColors.surfaceHigh.withValues(alpha: 0.5),
              borderRadius: BorderRadius.circular(AppSpacing.md),
            ),
            child: Row(
              children: <Widget>[
                const Icon(
                  Icons.lock_outline_rounded,
                  size: 16,
                  color: AppColors.traceAlt,
                ),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: Text(
                    'Filming is the only thing the app cannot correct later. '
                    'A good angle makes every number trustworthy.',
                    style: textTheme.labelSmall,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The joints the pipeline needs to see, named so the athlete knows what "in frame"
/// actually means for their lift.
class _MustSeeRow extends StatelessWidget {
  const _MustSeeRow({required this.landmarks});

  final List<String> landmarks;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;

    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: AppColors.accent.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(AppSpacing.md),
        border: Border.all(color: AppColors.accent.withValues(alpha: 0.35)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          const Icon(Icons.visibility_outlined, size: 16, color: AppColors.accent),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  'Must stay visible',
                  style: textTheme.labelSmall?.copyWith(color: AppColors.accent),
                ),
                const SizedBox(height: AppSpacing.xxs),
                Text(landmarks.join(' · '), style: textTheme.bodySmall),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _TipTile extends StatelessWidget {
  const _TipTile({required this.tip});

  final FilmingTip tip;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;

    final (colour, icon) = switch (tip.severity) {
      TipSeverity.critical => (AppColors.danger, Icons.priority_high_rounded),
      TipSeverity.important => (AppColors.warning, Icons.info_outline_rounded),
      TipSeverity.helpful => (AppColors.textMuted, Icons.lightbulb_outline_rounded),
    };

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Container(
          width: 22,
          height: 22,
          decoration: BoxDecoration(
            color: colour.withValues(alpha: 0.16),
            shape: BoxShape.circle,
          ),
          child: Icon(icon, size: 13, color: colour),
        ),
        const SizedBox(width: AppSpacing.md),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Expanded(
                    child: Text(tip.title, style: textTheme.titleSmall),
                  ),
                  Text(
                    tip.severity.label,
                    style: textTheme.labelSmall?.copyWith(color: colour),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.xxs),
              Text(tip.detail, style: textTheme.bodySmall),
              const SizedBox(height: AppSpacing.xs),
              Text(
                tip.why,
                style: textTheme.labelSmall?.copyWith(
                  color: AppColors.textMuted,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
