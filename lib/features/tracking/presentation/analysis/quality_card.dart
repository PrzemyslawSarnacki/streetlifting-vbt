import 'package:flutter/material.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../domain/entities/rep.dart';
import '../../../../domain/entities/rep_quality.dart';
import '../../domain/analysis/analysis_result.dart';

/// Set/rep quality score with its four components.
///
/// Shows the average across the set, or the selected rep's own score when one is
/// active. Components keep their own maxima so a coach can see *why* a rep scored
/// what it did rather than only the total.
class QualityScoreCard extends StatelessWidget {
  const QualityScoreCard({super.key, required this.result, this.activeRep});

  final AnalysisResult result;

  /// Rep to show instead of the set average.
  final Rep? activeRep;

  @override
  Widget build(BuildContext context) {
    final qualities = <RepQuality>[
      for (final rep in result.reps)
        if (rep.quality != null) rep.quality!,
    ];
    if (qualities.isEmpty) {
      return const SizedBox.shrink();
    }

    final selected = activeRep?.quality;
    final score = (selected?.score ?? result.qualityScore)?.toDouble();
    if (score == null) {
      return const SizedBox.shrink();
    }

    final range = selected?.rangeScore ?? _mean(qualities.map((q) => q.rangeScore));
    final timing =
        selected?.timingScore ?? _mean(qualities.map((q) => q.timingScore));
    final consistency = selected?.consistencyScore ??
        _mean(qualities.map((q) => q.consistencyScore));
    final coverage = selected?.coverageScore ??
        _mean(qualities.map((q) => q.coverageScore));
    final angles = selected?.angles;

    final textTheme = Theme.of(context).textTheme;
    final tone = _scoreTone(score);

    return Container(
      padding: const EdgeInsets.all(AppSpacing.lg),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: AppColors.outlineSoft),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  activeRep == null
                      ? 'Rep quality (set average)'
                      : 'Rep ${activeRep!.index + 1} quality',
                  style: textTheme.titleSmall,
                ),
              ),
              _ScoreBadge(score: score, tone: tone),
            ],
          ),
          const SizedBox(height: AppSpacing.lg),
          _ComponentBar(
            label: 'Range of motion',
            value: range,
            maximum: 40,
            color: AppColors.accent,
          ),
          const SizedBox(height: AppSpacing.sm),
          _ComponentBar(
            label: 'Phase timing',
            value: timing,
            maximum: 25,
            color: AppColors.traceAlt,
          ),
          const SizedBox(height: AppSpacing.sm),
          _ComponentBar(
            label: 'Tempo consistency',
            value: consistency,
            maximum: 20,
            color: AppColors.traceMuted,
          ),
          const SizedBox(height: AppSpacing.sm),
          _ComponentBar(
            label: 'Tracking coverage',
            value: coverage,
            maximum: 15,
            color: AppColors.warning,
          ),
          if (angles != null && !angles.isEmpty) ...<Widget>[
            const SizedBox(height: AppSpacing.lg),
            Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.xs,
              children: <Widget>[
                if (angles.minKnee != null)
                  _AnglePill(label: 'Min knee', value: angles.minKnee!),
                if (angles.maxKnee != null)
                  _AnglePill(label: 'Max knee', value: angles.maxKnee!),
                if (angles.minElbow != null)
                  _AnglePill(label: 'Min elbow', value: angles.minElbow!),
                if (angles.maxElbow != null)
                  _AnglePill(label: 'Max elbow', value: angles.maxElbow!),
                if (angles.meanTorso != null)
                  _AnglePill(label: 'Torso lean', value: angles.meanTorso!),
              ],
            ),
          ],
        ],
      ),
    );
  }

  static double _mean(Iterable<double> values) {
    var total = 0.0;
    var count = 0;
    for (final value in values) {
      total += value;
      count++;
    }
    return count == 0 ? 0 : total / count;
  }

  static Color _scoreTone(double score) {
    if (score >= 80) {
      return AppColors.success;
    }
    if (score >= 60) {
      return AppColors.accent;
    }
    if (score >= 40) {
      return AppColors.warning;
    }
    return AppColors.danger;
  }
}

class _ScoreBadge extends StatelessWidget {
  const _ScoreBadge({required this.score, required this.tone});

  final double score;
  final Color tone;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(
        color: tone.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(AppRadius.pill),
        border: Border.all(color: tone.withValues(alpha: 0.6)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: <Widget>[
          Text(
            score.round().toString(),
            style: Theme.of(context)
                .textTheme
                .headlineSmall
                ?.copyWith(color: tone, fontWeight: FontWeight.w800),
          ),
          const SizedBox(width: 2),
          Text(
            '/100',
            style: Theme.of(context)
                .textTheme
                .labelSmall
                ?.copyWith(color: tone),
          ),
        ],
      ),
    );
  }
}

class _ComponentBar extends StatelessWidget {
  const _ComponentBar({
    required this.label,
    required this.value,
    required this.maximum,
    required this.color,
  });

  final String label;
  final double value;
  final double maximum;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final fraction = maximum <= 0 ? 0.0 : (value / maximum).clamp(0.0, 1.0);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(child: Text(label, style: textTheme.labelSmall)),
            Text(
              '${value.round()} / ${maximum.round()}',
              style: textTheme.labelSmall?.copyWith(color: color),
            ),
          ],
        ),
        const SizedBox(height: 4),
        ClipRRect(
          borderRadius: BorderRadius.circular(AppRadius.pill),
          child: LinearProgressIndicator(
            value: fraction,
            minHeight: 6,
            backgroundColor: AppColors.surfaceHigh,
            valueColor: AlwaysStoppedAnimation<Color>(color),
          ),
        ),
      ],
    );
  }
}

class _AnglePill extends StatelessWidget {
  const _AnglePill({required this.label, required this.value});

  final String label;
  final double value;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: AppColors.surfaceHigh,
        borderRadius: BorderRadius.circular(AppRadius.pill),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Text(
            '$label ',
            style: Theme.of(context).textTheme.labelSmall,
          ),
          Text(
            '${value.round()}°',
            style: Theme.of(context)
                .textTheme
                .labelSmall
                ?.copyWith(color: AppColors.accent),
          ),
        ],
      ),
    );
  }
}

/// Technique notes derived from the measured data.
class InsightList extends StatelessWidget {
  const InsightList({super.key, required this.insights});

  final List<String> insights;

  @override
  Widget build(BuildContext context) {
    if (insights.isEmpty) {
      return const SizedBox.shrink();
    }
    final textTheme = Theme.of(context).textTheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text('Technique notes', style: textTheme.titleSmall),
        const SizedBox(height: AppSpacing.sm),
        for (final insight in insights)
          Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.xs),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                const Icon(
                  Icons.lightbulb_outline_rounded,
                  size: 14,
                  color: AppColors.traceAlt,
                ),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: Text(insight, style: textTheme.labelSmall),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
