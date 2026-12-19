import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../domain/entities/rep.dart';
import '../../domain/analysis/analysis_result.dart';

/// Metrics the rep bar chart can show.
enum RepBarMetric { duration, range, peakVelocity, meanVelocity, deviation }

extension RepBarMetricInfo on RepBarMetric {
  String get label => switch (this) {
    RepBarMetric.duration => 'Duration',
    RepBarMetric.range => 'Range',
    RepBarMetric.peakVelocity => 'Peak speed',
    RepBarMetric.meanVelocity => 'Mean speed',
    RepBarMetric.deviation => 'Tempo deviation',
  };

  String get unit => switch (this) {
    RepBarMetric.duration || RepBarMetric.deviation => 's',
    RepBarMetric.range => 'cm',
    RepBarMetric.peakVelocity || RepBarMetric.meanVelocity => 'm/s',
  };

  int get decimals => this == RepBarMetric.range ? 0 : 2;
}

/// A per-rep bar chart, mirroring KineticAI's rep breakdown.
///
/// One bar per rep, scaled against the largest value in the set. Tapping a bar
/// seeks the video to that rep, so an outlier is one tap away from the footage.
class RepBarChart extends StatefulWidget {
  const RepBarChart({
    super.key,
    required this.result,
    this.activeIndex,
    this.onSeekRequested,
  });

  final AnalysisResult result;

  /// Rep under the playhead / selected, highlighted brighter.
  final int? activeIndex;

  final ValueChanged<Duration>? onSeekRequested;

  @override
  State<RepBarChart> createState() => _RepBarChartState();
}

class _RepBarChartState extends State<RepBarChart> {
  RepBarMetric _metric = RepBarMetric.duration;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final reps = widget.result.reps;
    if (reps.isEmpty) {
      return const SizedBox.shrink();
    }

    final values = _values(reps, _metric);
    final largest = _largest(values);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Row(
          children: <Widget>[
            Text('Rep breakdown', style: textTheme.titleSmall),
            const Spacer(),
            Text(_metric.unit, style: textTheme.labelSmall),
          ],
        ),
        const SizedBox(height: AppSpacing.sm),
        SizedBox(
          height: 34,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: <Widget>[
                for (final metric in RepBarMetric.values)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: _BarChip(
                      label: metric.label,
                      selected: metric == _metric,
                      onTap: () => setState(() => _metric = metric),
                    ),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: AppSpacing.sm),
        SizedBox(
          height: 168,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final count = reps.length;
              final barWidth = math.max(40.0, constraints.maxWidth / count);
              final totalWidth = math.max(
                constraints.maxWidth,
                barWidth * count,
              );
              return SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: SizedBox(
                  width: totalWidth,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      for (var index = 0; index < count; index++)
                        SizedBox(
                          width: totalWidth / count,
                          child: _RepBar(
                            rep: reps[index],
                            value: values[index],
                            largest: largest,
                            metric: _metric,
                            isActive: widget.activeIndex == index,
                            onTap: () => widget.onSeekRequested?.call(
                              reps[index].startOffset,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  /// The metric value for every rep, in display units.
  static List<double> _values(List<Rep> reps, RepBarMetric metric) {
    final median = _medianSeconds(reps);
    return <double>[
      for (final rep in reps)
        switch (metric) {
          RepBarMetric.duration => rep.duration.inMilliseconds / 1000,
          RepBarMetric.range => rep.metrics.romMeters * 100,
          RepBarMetric.peakVelocity => rep.metrics.peakConcentricVelocity,
          RepBarMetric.meanVelocity => rep.metrics.meanConcentricVelocity,
          RepBarMetric.deviation =>
            (rep.duration.inMilliseconds / 1000 - median).abs(),
        },
    ];
  }

  static double _medianSeconds(List<Rep> reps) {
    final durations = <double>[
      for (final rep in reps) rep.duration.inMilliseconds / 1000,
    ]..sort();
    if (durations.isEmpty) {
      return 0;
    }
    final middle = durations.length ~/ 2;
    return durations.length.isOdd
        ? durations[middle]
        : (durations[middle - 1] + durations[middle]) / 2;
  }

  static double _largest(List<double> values) {
    var largest = 0.0;
    for (final value in values) {
      largest = math.max(largest, value);
    }
    return largest;
  }
}

class _RepBar extends StatelessWidget {
  const _RepBar({
    required this.rep,
    required this.value,
    required this.largest,
    required this.metric,
    required this.isActive,
    required this.onTap,
  });

  final Rep rep;
  final double value;
  final double largest;
  final RepBarMetric metric;
  final bool isActive;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final factor = largest <= 0 ? 0.0 : (value / largest).clamp(0.03, 1.0);

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppRadius.sm),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 3),
        child: Column(
          children: <Widget>[
            Text(
              value.toStringAsFixed(metric.decimals),
              maxLines: 1,
              overflow: TextOverflow.fade,
              style: textTheme.labelSmall?.copyWith(
                color: isActive ? AppColors.trace : AppColors.textSecondary,
              ),
            ),
            const SizedBox(height: AppSpacing.xs),
            Expanded(
              child: Align(
                alignment: Alignment.bottomCenter,
                child: FractionallySizedBox(
                  widthFactor: 0.6,
                  heightFactor: factor,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: isActive
                          ? AppColors.trace
                          : AppColors.trace.withValues(alpha: 0.55),
                      borderRadius: const BorderRadius.vertical(
                        top: Radius.circular(3),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: AppSpacing.xs),
            Text(
              '${rep.index + 1}',
              style: textTheme.labelSmall?.copyWith(
                color: isActive ? AppColors.trace : AppColors.textMuted,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _BarChip extends StatelessWidget {
  const _BarChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return InkWell(
      borderRadius: BorderRadius.circular(AppRadius.pill),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: selected
              ? AppColors.accent.withValues(alpha: 0.16)
              : AppColors.surfaceHigh,
          borderRadius: BorderRadius.circular(AppRadius.pill),
          border: Border.all(
            color: selected ? AppColors.accent : AppColors.outlineSoft,
          ),
        ),
        child: Text(
          label,
          style: textTheme.labelSmall?.copyWith(
            color: selected ? AppColors.accent : AppColors.textSecondary,
          ),
        ),
      ),
    );
  }
}
