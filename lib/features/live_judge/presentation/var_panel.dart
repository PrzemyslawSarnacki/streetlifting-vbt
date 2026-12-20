import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/widgets/app_card.dart';
import '../application/live_judge_providers.dart';
import '../domain/judge_call.dart';

/// The live referee's calls on a clip, each a tap away from the moment it was made.
///
/// Shows nothing for a clip that was not judged live.
class VarPanel extends ConsumerWidget {
  const VarPanel({super.key, required this.clipId, required this.onSeek});

  final String clipId;

  /// Seeks the player to a position on the clip's own timeline.
  final ValueChanged<Duration> onSeek;

  /// How far before a call a tap seeks, so the rep it judged is seen.
  static const Duration leadIn = Duration(milliseconds: 2500);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final log = ref.watch(judgeLogProvider(clipId)).value;
    if (log == null) {
      return const SizedBox.shrink();
    }
    final textTheme = Theme.of(context).textTheme;
    final verdicts = log.calls.where((call) => call.isGood != null).toList();
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.lg),
      child: AppCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                const Icon(
                  Icons.sports_rounded,
                  color: AppColors.accent,
                  size: 20,
                ),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: Text(
                    <String>[
                      'VAR · ${log.lift.label}',
                      if (log.attempt case final attempt?) 'attempt $attempt',
                      if (log.kg case final kg?) '${_kg(kg)} kg',
                    ].join(' · '),
                    style: textTheme.titleMedium,
                  ),
                ),
                Text(
                  '${log.goodReps} good · ${log.noReps} no',
                  style: textTheme.labelMedium?.copyWith(
                    color: AppColors.textSecondary,
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.xs),
            if (!log.plan.isFree)
              Text(
                'Planned: ${log.plan.summaryFor(log.lift)}',
                style: textTheme.bodySmall?.copyWith(
                  color: AppColors.textSecondary,
                ),
              ),
            Text(
              verdicts.isEmpty
                  ? 'The referee made no call on a rep in this recording.'
                  : 'What the live referee called. Tap a call to watch the rep.',
              style: textTheme.bodySmall?.copyWith(color: AppColors.textMuted),
            ),
            const SizedBox(height: AppSpacing.sm),
            for (final call in log.calls)
              _CallRow(
                call: call,
                onTap: () =>
                    onSeek(call.at > leadIn ? call.at - leadIn : Duration.zero),
              ),
          ],
        ),
      ),
    );
  }
}

class _CallRow extends StatelessWidget {
  const _CallRow({required this.call, required this.onTap});

  final JudgeCall call;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final (icon, color) = switch (call.isGood) {
      true => (Icons.check_circle_rounded, AppColors.success),
      false => (Icons.cancel_rounded, AppColors.danger),
      null => (Icons.campaign_rounded, AppColors.textMuted),
    };
    final seconds = call.at.inMilliseconds / 1000;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
        child: Row(
          children: <Widget>[
            Icon(icon, color: color, size: 18),
            const SizedBox(width: AppSpacing.sm),
            SizedBox(
              width: 52,
              child: Text(
                '${seconds.toStringAsFixed(1)} s',
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                  color: AppColors.textSecondary,
                ),
              ),
            ),
            Expanded(child: Text(call.text)),
            if (call.tempo case final tempo?)
              Padding(
                padding: const EdgeInsets.only(left: AppSpacing.sm),
                child: Text(
                  tempo.label,
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: AppColors.textSecondary,
                    fontFeatures: const <FontFeature>[
                      FontFeature.tabularFigures(),
                    ],
                  ),
                ),
              ),
            if (call.isGood != null)
              const Icon(
                Icons.play_arrow_rounded,
                size: 18,
                color: AppColors.textMuted,
              ),
          ],
        ),
      ),
    );
  }
}

String _kg(double kg) =>
    kg == kg.roundToDouble() ? kg.toStringAsFixed(0) : kg.toStringAsFixed(1);
