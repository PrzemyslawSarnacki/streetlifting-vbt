import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants/rpe_constants.dart';
import '../../../core/di/providers.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/widgets/app_button.dart';
import '../../../core/widgets/app_card.dart';
import '../../../core/widgets/app_empty_state.dart';
import '../../../core/widgets/app_error_view.dart';
import '../../../core/widgets/lift_app_bar.dart';
import '../../../core/widgets/metric_tile.dart';
import '../../../core/widgets/section_header.dart';
import '../../../domain/entities/exercise.dart';
import '../../../domain/entities/load_velocity_profile.dart';
import '../../../domain/entities/movement_velocity.dart';
import '../../tracking/application/tracking_providers.dart';
import '../application/analysis_providers.dart';
import '../domain/build_velocity_profile.dart';
import '../domain/general_load_velocity.dart';
import '../domain/one_rep_max_history.dart';
import 'widgets/one_rep_max_trend_chart.dart';
import 'widgets/velocity_profile_chart.dart';

/// Builds and explains one exercise's load-velocity profile.
///
/// ## Why this screen exists at all
///
/// Without a profile the app can only estimate RPE from velocity loss, which cannot know
/// how heavy the first rep was. The profile is what turns velocity into intensity — so it
/// is the single highest-leverage thing an athlete can do to make the numbers trustworthy.
/// This screen therefore spends most of its space on *explaining* rather than charting.
class VelocityProfileScreen extends ConsumerWidget {
  const VelocityProfileScreen({super.key, required this.exerciseId});

  final String exerciseId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final exercises = ref.watch(exercisesProvider);
    final imperial = ref.watch(appSettingsProvider).value?.isImperial ?? false;

    return Scaffold(
      appBar: const LiftAppBar(title: 'Velocity profile', showBackButton: true),
      body: exercises.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, stackTrace) => AppErrorView(error: error),
        data: (items) {
          final exercise = items
              .where((item) => item.id == exerciseId)
              .firstOrNull;
          if (exercise == null) {
            return const AppEmptyState(
              icon: Icons.search_off_rounded,
              title: 'Unknown lift',
              message: 'This exercise is not in your library any more.',
            );
          }
          return _Body(exercise: exercise, imperial: imperial);
        },
      ),
    );
  }
}

class _Body extends ConsumerStatefulWidget {
  const _Body({required this.exercise, required this.imperial});

  final Exercise exercise;
  final bool imperial;

  @override
  ConsumerState<_Body> createState() => _BodyState();
}

class _BodyState extends ConsumerState<_Body> {
  bool _building = false;

  @override
  Widget build(BuildContext context) {
    final profile = ref.watch(velocityProfileProvider(widget.exercise.id));
    final readiness = ref.watch(profileReadinessProvider(widget.exercise));

    return profile.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (error, stackTrace) => AppErrorView(
        error: error,
        onRetry: () =>
            ref.invalidate(velocityProfileProvider(widget.exercise.id)),
      ),
      data: (value) => ListView(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.screenPadding,
          AppSpacing.md,
          AppSpacing.screenPadding,
          AppSpacing.xxxl,
        ),
        children: <Widget>[
          _ChartCard(profile: value, exerciseName: widget.exercise.name),
          const SizedBox(height: AppSpacing.lg),
          _QualityCard(profile: value),
          if (value.estimatedOneRepMaxKg != null) ...<Widget>[
            const SizedBox(height: AppSpacing.lg),
            _OneRepMaxCard(
              profile: value,
              movement: widget.exercise.movement,
              imperial: widget.imperial,
            ),
          ],
          const SizedBox(height: AppSpacing.lg),
          AppButton(
            label: value.quality == ProfileQuality.insufficient
                ? 'Build profile'
                : 'Rebuild from history',
            icon: Icons.refresh_rounded,
            isLoading: _building,
            onPressed: _building ? null : _rebuild,
          ),
          const SizedBox(height: AppSpacing.xl),
          const SectionHeader(title: 'How to build a better profile'),
          const SizedBox(height: AppSpacing.md),
          _GuidanceCard(
            readiness: readiness.value,
            threshold: widget.exercise.movement.minimumVelocityThreshold,
          ),
        ],
      ),
    );
  }

  Future<void> _rebuild() async {
    setState(() => _building = true);
    try {
      await ref.read(refreshVelocityProfileProvider)(widget.exercise);
      if (!mounted) {
        return;
      }
      final profile = ref
          .read(velocityProfileProvider(widget.exercise.id))
          .value;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            profile == null || profile.points.isEmpty
                ? 'No usable sets yet. Log a few working sets first.'
                : 'Profile rebuilt from ${profile.points.length} sets.',
          ),
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _building = false);
      }
    }
  }
}

class _ChartCard extends StatelessWidget {
  const _ChartCard({required this.profile, required this.exerciseName});

  final LoadVelocityProfile profile;
  final String exerciseName;

  @override
  Widget build(BuildContext context) {
    return AppCard(
      padding: const EdgeInsets.all(AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.only(
              left: AppSpacing.xs,
              top: AppSpacing.xs,
              bottom: AppSpacing.sm,
            ),
            child: Text(
              exerciseName,
              style: Theme.of(context).textTheme.titleSmall,
            ),
          ),
          VelocityProfileChart(profile: profile),
          const SizedBox(height: AppSpacing.sm),
          Wrap(
            spacing: AppSpacing.md,
            runSpacing: AppSpacing.xs,
            children: <Widget>[
              _LegendDot(
                color: AppColors.traceAlt,
                label: 'Fastest rep of a set',
              ),
              _LegendDot(color: AppColors.accent, label: 'Fitted line'),
              _LegendDot(color: AppColors.traceMuted, label: 'Predicted 1RM'),
            ],
          ),
        ],
      ),
    );
  }
}

class _LegendDot extends StatelessWidget {
  const _LegendDot({required this.color, required this.label});

  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Container(
          width: 7,
          height: 7,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: AppSpacing.xs),
        Text(label, style: Theme.of(context).textTheme.labelSmall),
      ],
    );
  }
}

class _QualityCard extends StatelessWidget {
  const _QualityCard({required this.profile});

  final LoadVelocityProfile profile;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final colour = switch (profile.quality) {
      ProfileQuality.high => AppColors.success,
      ProfileQuality.low => AppColors.warning,
      ProfileQuality.insufficient => AppColors.textMuted,
    };

    return AppCard(
      borderColor: colour.withValues(alpha: 0.5),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(Icons.verified_outlined, size: 16, color: colour),
              const SizedBox(width: AppSpacing.sm),
              Text(
                profile.quality.label,
                style: textTheme.titleSmall?.copyWith(color: colour),
              ),
              const Spacer(),
              Text(
                '${profile.points.length} sets',
                style: textTheme.labelSmall,
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          Text(profile.quality.explanation, style: textTheme.bodySmall),
          if (profile.quality != ProfileQuality.insufficient) ...<Widget>[
            const SizedBox(height: AppSpacing.sm),
            Text(
              'Fit quality R² = ${profile.rSquared.toStringAsFixed(2)} · '
              '${profile.distinctLoadCount} distinct loads · '
              '${profile.lightestLoadKg.round()}–${profile.heaviestLoadKg.round()} kg',
              style: textTheme.labelSmall,
            ),
          ],
        ],
      ),
    );
  }
}

class _OneRepMaxCard extends StatelessWidget {
  const _OneRepMaxCard({
    required this.profile,
    required this.movement,
    required this.imperial,
  });

  final LoadVelocityProfile profile;
  final MovementPattern movement;
  final bool imperial;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final oneRepMax = profile.estimatedOneRepMaxKg!;
    final low = profile.oneRepMaxLowKg;
    final high = profile.oneRepMaxHighKg;
    final asOf = profile.asOf;
    final unit = Formatters.weightUnit(imperial: imperial);
    final history = oneRepMaxHistory(
      profile,
      groupFraction: BuildVelocityProfile.groupFractionFor(movement),
    );
    final hasGroup = GeneralLoadVelocity.covers(movement);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(
              child: MetricTile(
                label: 'Estimated 1RM',
                value: Formatters.weightValue(oneRepMax, imperial: imperial),
                unit: unit,
                icon: Icons.fitness_center_rounded,
                accent: AppColors.traceMuted,
              ),
            ),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: low == null || high == null
                  ? MetricTile(
                      label: 'At velocity',
                      value: profile.minimumVelocityThreshold.toStringAsFixed(
                        2,
                      ),
                      unit: Formatters.velocityUnit,
                      icon: Icons.speed_rounded,
                    )
                  : MetricTile(
                      label: 'Likely range',
                      value:
                          '${Formatters.weightValue(low, imperial: imperial)}'
                          '–${Formatters.weightValue(high, imperial: imperial)}',
                      unit: unit,
                      icon: Icons.unfold_more_rounded,
                    ),
            ),
          ],
        ),
        if (history.length >= 2) ...<Widget>[
          const SizedBox(height: AppSpacing.md),
          AppCard(
            padding: const EdgeInsets.all(AppSpacing.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text('Estimated 1RM over time', style: textTheme.titleSmall),
                const SizedBox(height: AppSpacing.sm),
                OneRepMaxTrendChart(history: history),
              ],
            ),
          ),
        ],
        const SizedBox(height: AppSpacing.sm),
        Text(
          '${asOf == null ? '' : 'As of ${Formatters.date(asOf)}. '}'
          'From the fastest good rep of each set: where your line crosses '
          '${profile.minimumVelocityThreshold.toStringAsFixed(2)} m/s, the speed '
          'of a max. Recent sets count most: one from four weeks ago counts '
          'half${hasGroup ? ', and the published equation for this lift fills '
                    'in where your sets are few' : ''}. '
          'An estimate, not a tested max.',
          style: textTheme.labelSmall,
        ),
      ],
    );
  }
}

class _GuidanceCard extends StatelessWidget {
  const _GuidanceCard({required this.readiness, required this.threshold});

  final ProfileReadiness? readiness;
  final double threshold;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final ready = readiness?.isReady ?? false;

    return AppCard(
      backgroundColor: AppColors.surfaceHigh.withValues(alpha: 0.4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          if (readiness != null && !ready) ...<Widget>[
            Text(
              readiness!.hasEnoughSets
                  ? 'Log sets at ${readiness!.loadsRemaining} more '
                        '${readiness!.loadsRemaining == 1 ? 'weight' : 'weights'}.'
                  : 'Log ${readiness!.setsRemaining} more '
                        '${readiness!.setsRemaining == 1 ? 'set' : 'sets'}.',
              style: textTheme.titleSmall?.copyWith(color: AppColors.accent),
            ),
            const SizedBox(height: AppSpacing.sm),
          ],
          const _Bullet(
            'Vary the load across sets. Three sets at the same weight cannot produce '
            'a line.',
          ),
          _Bullet(
            'Include at least one heavy set. The app needs loads above '
            '${(ProfileLimits.minimumLoadFractionForFit * 100).round()}% of your '
            'heaviest to fit the linear region.',
          ),
          const _Bullet(
            'Log warm-ups separately — they are excluded automatically, so marking '
            'them keeps them out of the fit.',
          ),
          _Bullet(
            'Aim for real differences: a 10% spread between your lightest and '
            'heaviest working set is the minimum.',
          ),
          const SizedBox(height: AppSpacing.sm),
          Text(
            'The ${threshold.toStringAsFixed(2)} m/s marker is this lift\'s minimum '
            'velocity threshold — the bar speed of a true 1RM.',
            style: textTheme.labelSmall,
          ),
        ],
      ),
    );
  }
}

class _Bullet extends StatelessWidget {
  const _Bullet(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.xs),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            '· ',
            style: Theme.of(
              context,
            ).textTheme.bodySmall?.copyWith(color: AppColors.textMuted),
          ),
          Expanded(
            child: Text(text, style: Theme.of(context).textTheme.bodySmall),
          ),
        ],
      ),
    );
  }
}
