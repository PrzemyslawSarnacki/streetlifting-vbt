import 'package:flutter/material.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/utils/formatters.dart';
import '../../../../domain/entities/lift_set.dart';
import '../../../../domain/entities/rep.dart';

/// Per-rep depth verdicts for a set.
///
/// ## Why a strip of chips rather than a summary line
///
/// "Depth: 8/10 passed" is the number a lifter quotes, but the *pattern* is what they
/// act on: reps 1–5 passing and 6–10 failing is a different problem from reps failing at
/// random. Laying the reps out in order, coloured by verdict, shows the pattern in one
/// glance at the cost of a single row.
///
/// ## Why inconclusive is visually distinct from failed
///
/// "The app could not judge" and "you were high" are opposite messages — one asks the
/// athlete to refilm, the other asks them to squat deeper. Painting both red would train
/// them to ignore the verdict.
class DepthBreakdown extends StatelessWidget {
  const DepthBreakdown({super.key, required this.liftSet});

  final LiftSet liftSet;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final reps = liftSet.reps;
    final judged = reps.where((rep) => !rep.depth.isInconclusive).toList();
    final passed = judged.where((rep) => rep.isDepthValid).length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Wrap(
          spacing: AppSpacing.sm,
          runSpacing: AppSpacing.sm,
          children: <Widget>[
            for (final rep in reps) _RepChip(rep: rep),
          ],
        ),
        const SizedBox(height: AppSpacing.md),
        Text(
          judged.isEmpty
              ? reps.map((rep) => rep.depth.note).nonNulls.firstOrNull ??
                    'No rep could be judged for depth. The video may not have shown '
                        'the joints clearly.'
              : '$passed of ${judged.length} judged '
                    '${judged.length == 1 ? 'rep' : 'reps'} reached depth.',
          style: textTheme.bodySmall,
        ),
        if (judged.isNotEmpty) ...<Widget>[
          const SizedBox(height: AppSpacing.sm),
          _MarginList(reps: judged),
        ],
      ],
    );
  }
}

class _RepChip extends StatelessWidget {
  const _RepChip({required this.rep});

  final Rep rep;

  @override
  Widget build(BuildContext context) {
    final (colour, icon) = switch (rep.depth.status) {
      DepthStatus.passed => (AppColors.success, Icons.check_rounded),
      DepthStatus.failed => (AppColors.danger, Icons.close_rounded),
      DepthStatus.inconclusive => (AppColors.textMuted, Icons.help_outline_rounded),
    };

    return Tooltip(
      message: 'Rep ${rep.index + 1} · ${rep.depth.label}',
      child: Container(
        width: 40,
        height: 40,
        decoration: BoxDecoration(
          color: colour.withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(AppSpacing.md),
          border: Border.all(color: colour.withValues(alpha: 0.5)),
        ),
        child: Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              Icon(icon, size: 14, color: colour),
              Text(
                '${rep.index + 1}',
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: colour,
                  height: 1,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// How far past (or short of) the depth line each rep landed.
///
/// Margin is the most actionable number the depth judge produces: "4.2 cm above depth"
/// tells the athlete exactly how much to change, where "failed" alone does not.
class _MarginList extends StatelessWidget {
  const _MarginList({required this.reps});

  final List<Rep> reps;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final worst = _worstMargin(reps);

    if (worst == null) {
      return const SizedBox.shrink();
    }

    final isShort = !worst.rep.depth.isPassed;
    final colour = isShort ? AppColors.danger : AppColors.success;
    final magnitude =
        '${Formatters.centimetres(worst.marginMeters.abs())} ${Formatters.centimetresUnit}';

    return Row(
      children: <Widget>[
        Icon(
          isShort ? Icons.south_rounded : Icons.north_rounded,
          size: 14,
          color: colour,
        ),
        const SizedBox(width: AppSpacing.xs),
        Expanded(
          child: Text(
            isShort
                ? 'Closest miss: ${worst.rep.index + 1} was $magnitude short of depth.'
                : worst.marginMeters <= 0
                ? 'Tightest rep: ${worst.rep.index + 1} was right at the line.'
                : 'Tightest rep: ${worst.rep.index + 1} cleared depth by $magnitude.',
            style: textTheme.labelSmall,
          ),
        ),
      ],
    );
  }

  /// The rep with the smallest margin — the one that tells the athlete how close they
  /// were to the line, in whichever direction.
  static ({Rep rep, double marginMeters})? _worstMargin(List<Rep> reps) {
    ({Rep rep, double marginMeters})? result;
    for (final rep in reps) {
      final margin = rep.depth.marginMeters;
      if (result == null || margin.abs() < result.marginMeters.abs()) {
        result = (rep: rep, marginMeters: margin);
      }
    }
    return result;
  }
}
