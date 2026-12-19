import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../application/recent_sets_provider.dart';
import '../../../core/routing/app_routes.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/widgets/app_button.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/widgets/app_empty_state.dart';
import '../../../core/widgets/app_error_view.dart';
import '../../../core/widgets/lift_app_bar.dart';
import '../../../core/widgets/section_header.dart';
import '../../../domain/entities/lift_set.dart';
import 'set_analysis_view.dart';

/// The Analysis tab: the full breakdown of the most recent set.
///
/// Beyond a headline number this tab has one job — get the athlete to the lift that
/// matters. So the *latest* set is expanded in full (rather than summarised), and the
/// rest of the session is one tap away.
class AnalysisScreen extends ConsumerWidget {
  const AnalysisScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sets = ref.watch(recentSetsProvider);

    return Scaffold(
      appBar: const LiftAppBar(title: 'Analysis'),
      body: sets.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, stackTrace) => AppErrorView(
          error: error,
          onRetry: () => ref.invalidate(recentSetsProvider),
        ),
        data: (items) => items.isEmpty
            ? AppEmptyState(
                icon: Icons.show_chart_outlined,
                title: 'Nothing to analyse yet',
                message:
                    'Record or import a set and its velocity, range of motion, '
                    'depth and effort show up here.',
                action: AppButton(
                  label: 'Record a set',
                  expand: false,
                  onPressed: () => context.push(AppRoutes.record),
                ),
              )
            : _AnalysisBody(sets: items),
      ),
    );
  }
}

class _AnalysisBody extends ConsumerWidget {
  const _AnalysisBody({required this.sets});

  final List<LiftSet> sets;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final latest = sets.first;
    final others = sets.skip(1).take(_recentLimit).toList(growable: false);

    final textTheme = Theme.of(context).textTheme;

    // One scrolling list: the breakdown takes the rest of the session as its
    // trailing content, rather than being nested inside another list.
    return SetAnalysisView(
      liftSet: latest,
      leading: <Widget>[
        Text('Latest set', style: textTheme.labelMedium),
        const SizedBox(height: AppSpacing.xs),
      ],
      trailing: <Widget>[
        const SizedBox(height: AppSpacing.xxl),
        if (others.isNotEmpty) ...<Widget>[
          const SectionHeader(title: 'Earlier sets'),
          const SizedBox(height: AppSpacing.xs),
          for (final set in others)
            InkWell(
              onTap: () => context.push(AppRoutes.setDetailPath(set.id)),
              borderRadius: BorderRadius.circular(AppRadius.md),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
                child: Row(
                  children: <Widget>[
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(set.exerciseName, style: textTheme.titleSmall),
                          const SizedBox(height: AppSpacing.xxs),
                          Text(
                            '${set.weightKg.toStringAsFixed(1)} kg × '
                            '${set.repCount} · '
                            '${Formatters.dateTime(set.performedAt)}',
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
            ),
          const SizedBox(height: AppSpacing.md),
        ],
        Row(
          children: <Widget>[
            Expanded(
              child: AppButton(
                label: 'All sets',
                tone: AppButtonTone.outline,
                onPressed: () => context.go(AppRoutes.log),
              ),
            ),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: AppButton(
                label: 'Velocity profiles',
                tone: AppButtonTone.outline,
                onPressed: () => context.push(AppRoutes.velocityProfiles),
              ),
            ),
          ],
        ),
      ],
    );
  }

  /// How many earlier sets to surface under the main breakdown.
  ///
  /// Three is enough to answer "how did the rest of the session go" without turning the
  /// Analysis tab into a second log.
  static const int _recentLimit = 3;
}
