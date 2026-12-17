import 'package:flutter/material.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/utils/formatters.dart';
import '../../../../core/widgets/velocity_zone_pill.dart';
import '../../../../domain/entities/rep.dart';

/// Colour for a depth verdict.
///
/// Three distinct states, not two. An `inconclusive` verdict painted amber is the
/// honest answer when the pose was occluded — showing green would credit a rep that
/// was never actually judged, and showing red would fail one that may have been
/// legal.
Color depthStatusColor(DepthStatus status) => switch (status) {
  DepthStatus.passed => AppColors.success,
  DepthStatus.failed => AppColors.danger,
  DepthStatus.inconclusive => AppColors.warning,
};

IconData depthStatusIcon(DepthStatus status) => switch (status) {
  DepthStatus.passed => Icons.check_rounded,
  DepthStatus.failed => Icons.close_rounded,
  DepthStatus.inconclusive => Icons.help_outline_rounded,
};

/// Verdict copy, kept short enough to sit in a chip.
String depthStatusLabel(DepthStatus status) => switch (status) {
  DepthStatus.passed => 'Pass',
  DepthStatus.failed => 'High',
  DepthStatus.inconclusive => 'Unclear',
};

/// One rep's depth chip: a coloured square with the rep number.
///
/// The primary feedback surface. Athletes count reps and want a verdict per rep, so
/// the number is inside the chip and the colour carries the judgement — no legend
/// required, readable at a glance from arm's length mid-workout.
class RepDepthChip extends StatelessWidget {
  const RepDepthChip({
    super.key,
    required this.rep,
    this.isActive = false,
    this.onTap,
  });

  final Rep rep;

  /// Whether the playhead is inside this rep.
  final bool isActive;

  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final color = depthStatusColor(rep.depth.status);
    final textTheme = Theme.of(context).textTheme;

    return Semantics(
      button: onTap != null,
      selected: isActive,
      label:
          'Rep ${rep.index + 1}: ${rep.depth.label}'
          '${rep.depth.status == DepthStatus.inconclusive ? '' : ', margin ${Formatters.meters(rep.depth.marginMeters.abs())} metres'}',
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          width: 44,
          padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
          decoration: BoxDecoration(
            color: color.withValues(alpha: isActive ? 0.30 : 0.14),
            borderRadius: BorderRadius.circular(AppRadius.sm),
            border: Border.all(
              color: isActive ? color : color.withValues(alpha: 0.45),
              width: isActive ? 2 : 1,
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(depthStatusIcon(rep.depth.status), size: 16, color: color),
              const SizedBox(height: 2),
              Text(
                '${rep.index + 1}',
                style: textTheme.labelMedium?.copyWith(
                  color: color,
                  fontWeight: FontWeight.w700,
                ),
              ),
              Text(
                depthStatusLabel(rep.depth.status),
                style: textTheme.labelSmall?.copyWith(
                  color: color,
                  fontSize: 9,
                  height: 1.1,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Horizontal strip of every rep in the set.
class RepVerdictStrip extends StatelessWidget {
  const RepVerdictStrip({
    super.key,
    required this.reps,
    this.activeRepIndex,
    this.onRepTap,
  });

  final List<Rep> reps;

  /// Rep under the playhead, so the athlete can see which chip corresponds to the
  /// frame they are looking at.
  final int? activeRepIndex;

  final ValueChanged<Rep>? onRepTap;

  @override
  Widget build(BuildContext context) {
    if (reps.isEmpty) {
      return const SizedBox.shrink();
    }

    return SizedBox(
      height: 62,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: EdgeInsets.zero,
        itemCount: reps.length,
        separatorBuilder: (_, _) => const SizedBox(width: AppSpacing.sm),
        itemBuilder: (context, index) {
          final rep = reps[index];
          return RepDepthChip(
            rep: rep,
            isActive: index == activeRepIndex,
            onTap: onRepTap == null ? null : () => onRepTap!(rep),
          );
        },
      ),
    );
  }
}

/// Detailed verdict for a single rep: depth, margin and velocity.
///
/// Shown under the chip strip for the active rep, so the headline answer ("this one
/// was high by 3 cm") is available without opening another screen.
class RepDetailCard extends StatelessWidget {
  const RepDetailCard({super.key, required this.rep});

  final Rep rep;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final color = depthStatusColor(rep.depth.status);
    final hasMargin = rep.depth.status != DepthStatus.inconclusive;

    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(depthStatusIcon(rep.depth.status), size: 18, color: color),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Text(
                  'Rep ${rep.index + 1} · ${rep.depth.label}',
                  style: textTheme.titleSmall?.copyWith(color: color),
                ),
              ),
              VelocityZonePill(zone: rep.metrics.zone),
            ],
          ),
          if (hasMargin) ...<Widget>[
            const SizedBox(height: AppSpacing.xs),
            Text(
              _marginSentence(rep),
              style: textTheme.labelSmall?.copyWith(color: AppColors.textMuted),
            ),
          ],
          const SizedBox(height: AppSpacing.md),
          Row(
            children: <Widget>[
              Expanded(
                child: _MiniStat(
                  label: 'Mean',
                  value: Formatters.velocity(rep.metrics.meanConcentricVelocity),
                  unit: Formatters.velocityUnit,
                ),
              ),
              Expanded(
                child: _MiniStat(
                  label: 'Peak',
                  value: Formatters.velocity(rep.metrics.peakConcentricVelocity),
                  unit: Formatters.velocityUnit,
                ),
              ),
              Expanded(
                child: _MiniStat(
                  label: 'ROM',
                  value: Formatters.meters(rep.metrics.romMeters),
                  unit: Formatters.metersUnit,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// Turns the signed margin into a sentence an athlete can act on.
  ///
  /// The margin is the distance *beyond* the required position, signed: positive is
  /// past the standard, negative is short. Reporting the absolute value with the
  /// right preposition is far clearer than "margin: -0.03".
  static String _marginSentence(Rep rep) {
    final margin = rep.depth.marginMeters.abs();
    final formatted = '${(margin * 100).toStringAsFixed(0)} cm';
    return switch (rep.depth.status) {
      DepthStatus.passed => '$formatted past the standard.',
      DepthStatus.failed => '$formatted short of the standard.',
      DepthStatus.inconclusive => '',
    };
  }
}

class _MiniStat extends StatelessWidget {
  const _MiniStat({
    required this.label,
    required this.value,
    required this.unit,
  });

  final String label;
  final String value;
  final String unit;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(label, style: textTheme.labelSmall),
        const SizedBox(height: AppSpacing.xxs),
        Row(
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: <Widget>[
            Text(value, style: textTheme.titleMedium),
            const SizedBox(width: 2),
            Text(unit, style: textTheme.labelSmall),
          ],
        ),
      ],
    );
  }
}

/// Compact pass/fail tally, e.g. `3 / 5 depth OK`.
///
/// Deliberately counts only *judged* reps in the denominator: including
/// inconclusive ones would make the fraction wrong in the athlete's favour or
/// against it depending on what the camera could see.
class DepthSummaryBadge extends StatelessWidget {
  const DepthSummaryBadge({super.key, required this.reps});

  final List<Rep> reps;

  @override
  Widget build(BuildContext context) {
    final judged = reps.where((rep) => !rep.depth.isInconclusive).toList();
    if (judged.isEmpty) {
      return Text(
        'Depth not judged',
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: AppColors.warning,
        ),
      );
    }

    final passed = judged.where((rep) => rep.depth.isPassed).length;
    final allPassed = passed == judged.length;
    final color = allPassed ? AppColors.success : AppColors.warning;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Icon(
          allPassed ? Icons.check_circle_rounded : Icons.warning_amber_rounded,
          size: 16,
          color: color,
        ),
        const SizedBox(width: 6),
        Text(
          '$passed / ${judged.length} depth OK',
          style: Theme.of(context).textTheme.labelMedium?.copyWith(
            color: color,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }
}
