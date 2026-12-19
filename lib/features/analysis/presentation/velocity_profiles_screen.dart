import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/routing/app_routes.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/widgets/app_card.dart';
import '../../../core/widgets/app_empty_state.dart';
import '../../../core/widgets/app_error_view.dart';
import '../../../core/widgets/lift_app_bar.dart';
import '../../../domain/entities/exercise.dart';
import '../../../domain/entities/load_velocity_profile.dart';
import '../../tracking/application/tracking_providers.dart';
import '../application/analysis_providers.dart';

/// Every lift the athlete could profile, with its current state.
///
/// Lists the **catalogue**, not just the existing profiles: the point of the screen is to
/// discover that profiling is possible for each lift, and a list that only shows what
/// already exists would be empty for a new athlete at exactly the moment they need it.
class VelocityProfilesScreen extends ConsumerWidget {
  const VelocityProfilesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final exercises = ref.watch(exercisesProvider);

    return Scaffold(
      appBar: const LiftAppBar(title: 'Velocity profiles', showBackButton: true),
      body: exercises.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, stackTrace) => AppErrorView(error: error),
        data: (items) {
          final loaded = items.toList(growable: false);
          if (loaded.isEmpty) {
            return const AppEmptyState(
              icon: Icons.show_chart_rounded,
              title: 'No lifts to profile',
              message: 'Your exercise library is empty.',
            );
          }
          return ListView.separated(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.screenPadding,
              AppSpacing.md,
              AppSpacing.screenPadding,
              AppSpacing.xxxl,
            ),
            itemCount: loaded.length + 1,
            separatorBuilder: (_, index) =>
                SizedBox(height: index == 0 ? AppSpacing.md : AppSpacing.md),
            itemBuilder: (context, index) {
              if (index == 0) {
                return Text(
                  'A load-velocity profile lets the app convert bar speed into a '
                  'percentage of your 1RM, which is what makes RPE trustworthy.',
                  style: Theme.of(context).textTheme.bodySmall,
                );
              }
              return _ProfileRow(exercise: loaded[index - 1]);
            },
          );
        },
      ),
    );
  }
}

class _ProfileRow extends ConsumerWidget {
  const _ProfileRow({required this.exercise});

  final Exercise exercise;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final textTheme = Theme.of(context).textTheme;
    final profile = ref.watch(velocityProfileProvider(exercise.id)).value;
    final readiness = ref.watch(profileReadinessProvider(exercise)).value;
    final quality = profile?.quality ?? ProfileQuality.insufficient;

    final (status, colour) = switch (quality) {
      ProfileQuality.high => ('Reliable', AppColors.success),
      ProfileQuality.low => ('Rough estimate', AppColors.warning),
      ProfileQuality.insufficient => readiness?.isReady ?? false
          ? ('Ready to build', AppColors.accent)
          : ('Needs more sets', AppColors.textMuted),
    };

    return AppCard(
      onTap: () => context.push(AppRoutes.velocityProfilePath(exercise.id)),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(exercise.name, style: textTheme.titleSmall),
                const SizedBox(height: AppSpacing.xxs),
                Text(
                  quality == ProfileQuality.insufficient
                      ? '${readiness?.usableSetCount ?? 0} sets · '
                            '${readiness?.distinctLoadCount ?? 0} loads'
                      : '1RM ≈ ${profile!.estimatedOneRepMaxKg?.round() ?? '—'} kg · '
                            'R² ${profile.rSquared.toStringAsFixed(2)}',
                  style: textTheme.labelSmall,
                ),
              ],
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          Text(
            status,
            style: textTheme.labelSmall?.copyWith(color: colour),
          ),
          const SizedBox(width: AppSpacing.xs),
          const Icon(
            Icons.chevron_right_rounded,
            size: 18,
            color: AppColors.textMuted,
          ),
        ],
      ),
    );
  }
}
