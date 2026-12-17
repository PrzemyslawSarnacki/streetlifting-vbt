import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../application/recent_sets_provider.dart';
import '../../../core/routing/app_routes.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/widgets/app_button.dart';
import '../../../core/widgets/app_card.dart';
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
                icon: Icons.insights_rounded,
                title: 'No reps to analyse yet',
                message:
                    'Track your first set and this screen will break down '
                    'velocity, range of motion, depth and effort.',
                action: AppButton(
                  label: 'Open tracker',
                  icon: Icons.videocam_rounded,
                  expand: false,
                  onPressed: () => context.go(AppRoutes.tracking),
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

    return ListView(
      padding: EdgeInsets.zero,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.screenPadding,
            AppSpacing.md,
            AppSpacing.screenPadding,
            0,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const SectionHeader(
                title: 'Latest set',
                subtitle: 'Aggregated across every rep in the set.',
              ),
              const SizedBox(height: AppSpacing.md),
            ],
          ),
        ),
        // The detail view supplies its own padding, so it is embedded directly to
        // avoid double-insetting the whole breakdown.
        SetAnalysisView(liftSet: latest),
        if (others.isNotEmpty) ...<Widget>[
          const SizedBox(height: AppSpacing.sm),
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.screenPadding,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                const SectionHeader(title: 'Earlier today'),
                const SizedBox(height: AppSpacing.md),
                for (final set in others) ...<Widget>[
                  AppCard(
                    onTap: () =>
                        context.push(AppRoutes.setDetailPath(set.id)),
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.lg,
                      vertical: AppSpacing.md,
                    ),
                    child: Row(
                      children: <Widget>[
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Text(
                                set.exerciseName,
                                style: Theme.of(context).textTheme.titleSmall,
                              ),
                              const SizedBox(height: AppSpacing.xxs),
                              Text(
                                '${set.repCount} reps · '
                                '${set.weightKg.toStringAsFixed(1)} kg',
                                style: Theme.of(
                                  context,
                                ).textTheme.labelSmall,
                              ),
                            ],
                          ),
                        ),
                        const Icon(
                          Icons.chevron_right_rounded,
                          size: 18,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: AppSpacing.sm),
                ],
                const SizedBox(height: AppSpacing.md),
                AppButton(
                  label: 'See all sets',
                  icon: Icons.list_alt_rounded,
                  tone: AppButtonTone.outline,
                  onPressed: () => context.go(AppRoutes.log),
                ),
                const SizedBox(height: AppSpacing.lg),
                AppButton(
                  label: 'Velocity profiles',
                  icon: Icons.show_chart_rounded,
                  tone: AppButtonTone.ghost,
                  onPressed: () => context.push(AppRoutes.velocityProfiles),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  /// How many earlier sets to surface under the main breakdown.
  ///
  /// Three is enough to answer "how did the rest of the session go" without turning the
  /// Analysis tab into a second log.
  static const int _recentLimit = 3;
}
