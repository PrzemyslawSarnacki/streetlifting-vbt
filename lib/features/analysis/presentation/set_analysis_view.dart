import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/constants/analysis_constants.dart';
import '../../../core/di/providers.dart';
import '../../../core/routing/app_routes.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/widgets/app_button.dart';
import '../../../core/widgets/app_card.dart';
import '../../../core/widgets/metric_tile.dart';
import '../../../core/widgets/section_header.dart';
import '../../../core/widgets/velocity_zone_pill.dart';
import '../../../domain/entities/lift_set.dart';
import '../../../domain/entities/load_velocity_profile.dart';
import '../../../domain/entities/metrics.dart';
import '../../tracking/application/tracking_providers.dart';
import '../../tracking/domain/analysis/analysis_profile.dart';
import '../application/analysis_providers.dart';
import 'export/export_sheet.dart';
import 'widgets/bar_path_chart.dart';
import 'widgets/depth_breakdown.dart';
import 'widgets/rpe_card.dart';

/// The full breakdown of one logged set.
///
/// ## What "full" means here
///
/// Every number the pipeline produced, in the order a lifter reads them:
///
/// 1. **What it was** — exercise, load, reps, when.
/// 2. **How fast** — mean and peak concentric velocity, plus the zone they imply.
/// 3. **How far and how long** — ROM, concentric time, pause.
/// 4. **How much it cost** — velocity loss across the set, and RPE.
/// 5. **Whether it counted** — per-rep depth verdicts.
/// 6. **What it looked like** — the bar path.
///
/// Each block is independently useful, so they are separate cards rather than one long
/// column: an athlete checking depth should not have to scroll past a velocity legend.
class SetAnalysisView extends ConsumerWidget {
  const SetAnalysisView({super.key, required this.liftSet});

  final LiftSet liftSet;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final imperial = ref.watch(appSettingsProvider).value?.isImperial ?? false;
    final metrics = liftSet.aggregateMetrics;

    return ListView(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.screenPadding,
        0,
        AppSpacing.screenPadding,
        AppSpacing.xxxl,
      ),
      children: <Widget>[
        _HeaderCard(liftSet: liftSet, imperial: imperial),
        const SizedBox(height: AppSpacing.xl),

        const SectionHeader(
          title: 'Velocity',
          subtitle: 'Mean concentric velocity is the number VBT programming uses.',
        ),
        const SizedBox(height: AppSpacing.md),
        _VelocityGrid(metrics: metrics),
        const SizedBox(height: AppSpacing.md),
        VelocityZoneExplainer(metrics: metrics),

        const SizedBox(height: AppSpacing.xl),
        const SectionHeader(title: 'Effort'),
        const SizedBox(height: AppSpacing.md),
        _EffortCard(liftSet: liftSet),

        const SizedBox(height: AppSpacing.xl),
        const SectionHeader(
          title: 'Depth',
          subtitle: 'Judged at the turnaround of each rep.',
        ),
        const SizedBox(height: AppSpacing.md),
        AppCard(child: DepthBreakdown(liftSet: liftSet)),

        const SizedBox(height: AppSpacing.xl),
        const SectionHeader(
          title: 'Bar path',
          subtitle: 'Every rep overlaid. A fanned-out set is a drifting bar.',
        ),
        const SizedBox(height: AppSpacing.md),
        AppCard(
          padding: const EdgeInsets.all(AppSpacing.sm),
          child: BarPathChart(liftSet: liftSet),
        ),

        const SizedBox(height: AppSpacing.xl),
        _ExportRow(liftSet: liftSet),
        const SizedBox(height: AppSpacing.xl),
        _EstimateNotes(liftSet: liftSet),
      ],
    );
  }
}

class _HeaderCard extends StatelessWidget {
  const _HeaderCard({required this.liftSet, required this.imperial});

  final LiftSet liftSet;
  final bool imperial;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final unit = Formatters.weightUnit(imperial: imperial);

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(liftSet.exerciseName, style: textTheme.titleLarge),
                    const SizedBox(height: AppSpacing.xxs),
                    Text(
                      Formatters.dateTime(liftSet.performedAt),
                      style: textTheme.labelSmall,
                    ),
                  ],
                ),
              ),
              if (liftSet.isWarmup)
                Padding(
                  padding: const EdgeInsets.only(right: AppSpacing.sm),
                  child: Text('WARM-UP', style: textTheme.labelSmall),
                ),
              VelocityZonePill(zone: liftSet.aggregateMetrics.zone),
            ],
          ),
          const SizedBox(height: AppSpacing.lg),
          Row(
            children: <Widget>[
              Expanded(
                child: _HeaderStat(
                  label: 'Load',
                  value:
                      '${Formatters.weightValue(liftSet.weightKg, imperial: imperial)} $unit',
                ),
              ),
              Expanded(
                child: _HeaderStat(label: 'Reps', value: '${liftSet.repCount}'),
              ),
              Expanded(
                child: _HeaderStat(
                  label: 'Volume',
                  value:
                      '${Formatters.weightValue(liftSet.volumeKg, imperial: imperial)} $unit',
                ),
              ),
            ],
          ),
          if (liftSet.note != null && liftSet.note!.trim().isNotEmpty) ...<Widget>[
            const SizedBox(height: AppSpacing.lg),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                const Icon(
                  Icons.sticky_note_2_outlined,
                  size: 14,
                  color: AppColors.textMuted,
                ),
                const SizedBox(width: AppSpacing.xs),
                Expanded(
                  child: Text(liftSet.note!, style: textTheme.bodySmall),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _HeaderStat extends StatelessWidget {
  const _HeaderStat({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(label, style: textTheme.labelSmall),
        const SizedBox(height: AppSpacing.xxs),
        Text(value, style: textTheme.titleMedium),
      ],
    );
  }
}

class _VelocityGrid extends StatelessWidget {
  const _VelocityGrid({required this.metrics});

  final Metrics metrics;

  @override
  Widget build(BuildContext context) {
    final hasVelocity = metrics.hasVelocity;

    return Column(
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(
              child: MetricTile(
                label: 'Mean velocity',
                value: Formatters.velocity(metrics.meanConcentricVelocity),
                unit: Formatters.velocityUnit,
                icon: Icons.speed_rounded,
                isDimmed: !hasVelocity,
              ),
            ),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: MetricTile(
                label: 'Peak velocity',
                value: Formatters.velocity(metrics.peakConcentricVelocity),
                unit: Formatters.velocityUnit,
                icon: Icons.bolt_rounded,
                accent: AppColors.teal,
                isDimmed: !hasVelocity,
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.md),
        Row(
          children: <Widget>[
            Expanded(
              child: MetricTile(
                label: 'Range of motion',
                value: Formatters.meters(metrics.romMeters),
                unit: Formatters.metersUnit,
                icon: Icons.height_rounded,
                accent: AppColors.violet,
                isDimmed: metrics.romMeters <= 0,
              ),
            ),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: MetricTile(
                label: 'Concentric time',
                value: Formatters.durationSeconds(metrics.concentricDuration),
                unit: Formatters.secondsUnit,
                icon: Icons.timer_outlined,
                isDimmed: metrics.concentricDuration == Duration.zero,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// Explains what the set's velocity zone means in coaching terms.
class VelocityZoneExplainer extends StatelessWidget {
  const VelocityZoneExplainer({super.key, required this.metrics});

  final Metrics metrics;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        VelocityZonePill(zone: metrics.zone),
        const SizedBox(width: AppSpacing.sm),
        Expanded(
          child: Text(
            switch (metrics.zone) {
              VelocityZone.speed =>
                'Fast bar speed. This is power or speed work, not strength work.',
              VelocityZone.strengthSpeed =>
                'Moderate bar speed. This is the strength-speed end of the curve.',
              VelocityZone.speedStrength =>
                'Slow bar speed. This is heavy strength work — expect high effort.',
              VelocityZone.strength =>
                'Very slow bar speed. This is maximal strength work, or the set was '
                    'taken close to failure.',
            },
            style: textTheme.bodySmall,
          ),
        ),
      ],
    );
  }
}

/// Effort card: velocity loss, pause, RPE.
class _EffortCard extends ConsumerWidget {
  const _EffortCard({required this.liftSet});

  final LiftSet liftSet;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final metrics = liftSet.aggregateMetrics;

    return Column(
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(
              child: MetricTile(
                label: 'Velocity loss',
                value: Formatters.percentValue(metrics.velocityLossPercent),
                unit: '%',
                icon: Icons.trending_down_rounded,
                accent: metrics.velocityLossPercent >=
                        VelocityLossThresholds.high
                    ? AppColors.danger
                    : metrics.velocityLossPercent >=
                          VelocityLossThresholds.moderate
                    ? AppColors.warning
                    : AppColors.success,
              ),
            ),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: MetricTile(
                label: 'Pause',
                value: Formatters.durationSeconds(metrics.pauseDuration),
                unit: Formatters.secondsUnit,
                icon: Icons.pause_rounded,
                accent: AppColors.teal,
                isDimmed: metrics.pauseDuration == Duration.zero,
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.md),
        RpeCard(
          liftSet: liftSet,
          onOverride: (rpe) => ref
              .read(setRpeOverrideProvider)
              .call(liftSet.id, rpe),
        ),
        if (metrics.velocityLossPercent > 0) ...<Widget>[
          const SizedBox(height: AppSpacing.sm),
          _VelocityLossHint(loss: metrics.velocityLossPercent),
        ],
      ],
    );
  }
}

class _VelocityLossHint extends StatelessWidget {
  const _VelocityLossHint({required this.loss});

  final double loss;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final (icon, message, colour) = switch (loss) {
      >= VelocityLossThresholds.high => (
        Icons.warning_amber_rounded,
        'Large velocity loss. Either the set was taken close to failure or the '
            'reps slowed sharply — both are worth comparing with your RPE.',
        AppColors.danger,
      ),
      >= VelocityLossThresholds.moderate => (
        Icons.info_outline_rounded,
        'Moderate velocity loss, typical of a set stopped a couple of reps short.',
        AppColors.warning,
      ),
      >= _lowFloor => (
        Icons.check_circle_outline_rounded,
        'Little velocity loss. This set was not taken near failure.',
        AppColors.success,
      ),
      _ => (
        Icons.check_circle_outline_rounded,
        'Almost no velocity loss — a genuinely fresh set.',
        AppColors.success,
      ),
    };

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Icon(icon, size: 14, color: colour),
        const SizedBox(width: AppSpacing.xs),
        Expanded(child: Text(message, style: textTheme.labelSmall)),
      ],
    );
  }

  /// Lower bound for "little velocity loss".
  ///
  /// Reuses the `low` threshold so this hint and the metric tile above it can never
  /// disagree about where "little" ends.
  static const double _lowFloor = VelocityLossThresholds.low;
}

class _ExportRow extends ConsumerWidget {
  const _ExportRow({required this.liftSet});

  final LiftSet liftSet;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Row(
      children: <Widget>[
        Expanded(
          child: AppButton(
            label: 'Export',
            icon: Icons.ios_share_rounded,
            tone: AppButtonTone.tonal,
            onPressed: () => showExportSheet(
              context: context,
              ref: ref,
              sets: <LiftSet>[liftSet],
            ),
          ),
        ),
        const SizedBox(width: AppSpacing.md),
        Expanded(
          child: AppButton(
            label: 'Profile',
            icon: Icons.show_chart_rounded,
            tone: AppButtonTone.outline,
            onPressed: liftSet.weightKg > 0
                ? () => context.push(
                    AppRoutes.velocityProfilePath(liftSet.exerciseId),
                  )
                : null,
          ),
        ),
      ],
    );
  }
}

/// Footer explaining what the numbers can and cannot be trusted for.
class _EstimateNotes extends ConsumerWidget {
  const _EstimateNotes({required this.liftSet});

  final LiftSet liftSet;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final textTheme = Theme.of(context).textTheme;
    final profile = ref
        .watch(velocityProfileProvider(liftSet.exerciseId))
        .value;
    final estimate = ref.watch(rpeModelProvider).estimate(
      metrics: liftSet.aggregateMetrics,
      repCount: liftSet.repCount,
      loadKg: liftSet.weightKg,
      profile: profile,
      manualRpe: liftSet.rpe,
    );
    final exercise = ref
        .watch(exercisesProvider)
        .value
        ?.where((item) => item.id == liftSet.exerciseId)
        .firstOrNull;
    final profileInfo = exercise == null
        ? AnalysisProfile.generic
        : AnalysisProfile.forExercise(exercise);

    return AppCard(
      backgroundColor: AppColors.surfaceHigh.withValues(alpha: 0.4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text('How these were measured', style: textTheme.titleSmall),
          const SizedBox(height: AppSpacing.sm),
          _Note(text: profileInfo.label),
          _Note(text: estimate.explanation),
          _Note(
            text:
                'Scale was derived from your body and, where visible, the plates. '
                'A side-on camera is required for accurate vertical tracking.',
          ),
          if (profile != null && profile.quality != ProfileQuality.high) ...<Widget>[
            const SizedBox(height: AppSpacing.sm),
            _Note(
              text:
                  'Your load-velocity profile is ${profile.quality.label.toLowerCase()}. '
                  '${profile.quality.explanation}',
              colour: AppColors.warning,
            ),
          ],
          const SizedBox(height: AppSpacing.sm),
          Text(
            'Everything here stays on this device.',
            style: textTheme.labelSmall,
          ),
        ],
      ),
    );
  }
}

class _Note extends StatelessWidget {
  const _Note({required this.text, this.colour});

  final String text;
  final Color? colour;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.xs),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            '· ',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: colour ?? AppColors.textMuted,
            ),
          ),
          Expanded(
            child: Text(
              text,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: colour,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
