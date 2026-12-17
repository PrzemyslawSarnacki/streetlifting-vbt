import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/constants/rpe_constants.dart';
import '../../../../core/di/providers.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/widgets/app_button.dart';
import '../../../../core/widgets/app_card.dart';
import '../../../../domain/entities/lift_set.dart';
import '../../application/analysis_providers.dart';
import '../../domain/rpe_model.dart';

/// Shows the set's RPE, says where the number came from, and lets the athlete
/// replace it with their own.
///
/// ## Design intent
///
/// RPE drives tomorrow's training, so the app is deliberately *humble* here:
///
/// * The number is never shown without its provenance — "from your velocity profile"
///   and "from velocity loss" look identical as bare digits but deserve very different
///   amounts of trust.
/// * Manual entry is one tap away, never hidden behind a menu. The athlete's own
///   perception beats a regression through three data points, and the UI should say so.
/// * Overriding never edits history silently: the set stores the athlete's value, the
///   estimate stays visible alongside as a cross-check.
class RpeCard extends ConsumerStatefulWidget {
  const RpeCard({
    super.key,
    required this.liftSet,
    required this.onOverride,
  });

  final LiftSet liftSet;

  /// Persists a manual RPE (`null` clears it).
  final Future<void> Function(double? rpe) onOverride;

  @override
  ConsumerState<RpeCard> createState() => _RpeCardState();
}

class _RpeCardState extends ConsumerState<RpeCard> {
  bool _busy = false;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final set = widget.liftSet;
    final manual = set.rpe;

    // Settings decide whether the app is allowed to have an opinion. Reading them here
    // rather than at save time means turning estimation off takes effect immediately,
    // including on sets logged before the change.
    final settings = ref.watch(appSettingsProvider).value;
    final estimationEnabled = settings?.rpeEstimationEnabled ?? true;
    final showRir = settings?.showRepsInReserve ?? true;

    final profile = ref.watch(velocityProfileProvider(set.exerciseId)).value;
    final estimate = ref.watch(rpeModelProvider).estimate(
      metrics: set.aggregateMetrics,
      repCount: set.repCount,
      loadKg: set.weightKg,
      profile: estimationEnabled ? profile : null,
      manualRpe: manual,
    );

    // A stored estimate (logged before this setting existed, or before a profile
    // rebuild) is only shown while estimation is on.
    final display = manual ??
        (estimationEnabled
            ? estimate.isReliable
                  ? estimate.rpe
                  : set.aggregateMetrics.estimatedRpe
            : null);
    final accent = _rpeColor(display);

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
                    Text('Effort', style: textTheme.labelSmall),
                    const SizedBox(height: AppSpacing.xxs),
                    if (display == null)
                      Text('Not rated', style: textTheme.titleLarge)
                    else
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.baseline,
                        textBaseline: TextBaseline.alphabetic,
                        children: <Widget>[
                          Text(
                            'RPE ${display.toStringAsFixed(1)}',
                            style: textTheme.headlineSmall?.copyWith(
                              color: accent,
                              fontFeatures: const <FontFeature>[
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                          if (manual != null) ...<Widget>[
                            const SizedBox(width: AppSpacing.sm),
                            _Badge(label: 'You', color: AppColors.violet),
                          ],
                        ],
                      ),
                  ],
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              if (showRir)
                _RepsInReserveBadge(
                  estimate: estimate,
                  isManual: manual != null,
                  enabled: estimationEnabled,
                ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          Text(
            display == null
                ? estimationEnabled
                      ? 'Rate this set to make your next session easier to plan.'
                      : 'RPE estimation is off. Rate this set to record your effort.'
                : estimate.explanation,
            style: textTheme.bodySmall,
          ),
          if (display != null && manual == null) ...<Widget>[
            const SizedBox(height: AppSpacing.sm),
            _ConfidenceBar(confidence: estimate.confidence),
          ],
          const SizedBox(height: AppSpacing.md),
          Row(
            children: <Widget>[
              Expanded(
                child: AppButton(
                  label: manual == null ? 'Set RPE' : 'Change RPE',
                  icon: Icons.tune_rounded,
                  tone: AppButtonTone.tonal,
                  isLoading: _busy,
                  onPressed: _busy ? null : _pickRpe,
                ),
              ),
              if (manual != null) ...<Widget>[
                const SizedBox(width: AppSpacing.sm),
                AppButton(
                  label: 'Clear',
                  icon: Icons.undo_rounded,
                  tone: AppButtonTone.ghost,
                  expand: false,
                  onPressed: _busy ? null : () => _save(null),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _pickRpe() async {
    final current = widget.liftSet.rpe ??
        widget.liftSet.aggregateMetrics.estimatedRpe ??
        RpeModelConstants.unknownRpe;

    final chosen = await showModalBottomSheet<double>(
      context: context,
      backgroundColor: AppColors.surface,
      isScrollControlled: true,
      builder: (sheetContext) => _RpeSheet(initial: current),
    );

    if (chosen == null) {
      return;
    }
    await _save(chosen);
  }

  Future<void> _save(double? rpe) async {
    setState(() => _busy = true);
    try {
      await widget.onOverride(rpe);
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }
}

/// Colour ramp from effort: green through amber to red.
///
/// Deliberately not the velocity-zone palette — a hard set at low velocity and a hard
/// set at high velocity are both hard, and reusing the zone colours here would imply a
/// relationship that does not exist.
Color _rpeColor(double? rpe) {
  if (rpe == null) {
    return AppColors.textMuted;
  }
  if (rpe < 7) {
    return AppColors.success;
  }
  if (rpe < 9) {
    return AppColors.warning;
  }
  return AppColors.danger;
}

class _Badge extends StatelessWidget {
  const _Badge({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.18),
        borderRadius: BorderRadius.circular(AppSpacing.xs),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.sm,
          vertical: 2,
        ),
        child: Text(
          label,
          style: Theme.of(context).textTheme.labelSmall?.copyWith(color: color),
        ),
      ),
    );
  }
}

class _RepsInReserveBadge extends StatelessWidget {
  const _RepsInReserveBadge({
    required this.estimate,
    required this.isManual,
    required this.enabled,
  });

  final RpeEstimate estimate;
  final bool isManual;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final rir = estimate.repsInReserve;

    if (!enabled || isManual || rir == null) {
      return const SizedBox.shrink();
    }

    // RIR is the honest translation of RPE: "how many more could I have done" is a
    // question athletes answer far more consistently than "rate this out of ten".
    return Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: <Widget>[
        Text('${rir.toStringAsFixed(1)} RIR', style: textTheme.titleSmall),
        Text('reps left', style: textTheme.labelSmall),
      ],
    );
  }
}

class _ConfidenceBar extends StatelessWidget {
  const _ConfidenceBar({required this.confidence});

  final double confidence;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final colour = confidence >= 0.7
        ? AppColors.success
        : confidence >= 0.4
        ? AppColors.warning
        : AppColors.textMuted;

    return Row(
      children: <Widget>[
        Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(AppSpacing.xs),
            child: LinearProgressIndicator(
              value: confidence.clamp(0.0, 1.0),
              minHeight: 4,
              backgroundColor: AppColors.surfaceHigh,
              valueColor: AlwaysStoppedAnimation<Color>(colour),
            ),
          ),
        ),
        const SizedBox(width: AppSpacing.sm),
        Text(
          '${(confidence * 100).round()}% confidence',
          style: textTheme.labelSmall,
        ),
      ],
    );
  }
}

/// Half-point RPE picker.
///
/// RPE 6 vs 6.5 matters to a lifter, so the scale is in 0.5 steps rather than whole
/// numbers; anything finer (7.2) is false precision the athlete cannot perceive.
class _RpeSheet extends StatefulWidget {
  const _RpeSheet({required this.initial});

  final double initial;

  @override
  State<_RpeSheet> createState() => _RpeSheetState();
}

class _RpeSheetState extends State<_RpeSheet> {
  static const double _step = 0.5;

  late double _value = _snap(widget.initial);

  static double _snap(double value) {
    final clamped = value.clamp(1.0, 10.0);
    return (clamped / _step).round() * _step;
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text('How hard was that set?', style: textTheme.titleMedium),
            const SizedBox(height: AppSpacing.xxs),
            Text(
              '10 = nothing left. 7 = three reps in reserve. 5 = five or more left.',
              style: textTheme.bodySmall,
            ),
            const SizedBox(height: AppSpacing.lg),
            Center(
              child: Text(
                _value.toStringAsFixed(1),
                style: textTheme.displaySmall?.copyWith(
                  color: _rpeColor(_value),
                  fontFeatures: const <FontFeature>[
                    FontFeature.tabularFigures(),
                  ],
                ),
              ),
            ),
            Slider(
              value: _value,
              min: 1,
              max: 10,
              divisions: ((10 - 1) / _step).round(),
              label: _value.toStringAsFixed(1),
              activeColor: _rpeColor(_value),
              onChanged: (value) => setState(() => _value = _snap(value)),
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: <Widget>[
                Text('Easy', style: textTheme.labelSmall),
                Text('Max effort', style: textTheme.labelSmall),
              ],
            ),
            const SizedBox(height: AppSpacing.lg),
            Row(
              children: <Widget>[
                Expanded(
                  child: AppButton(
                    label: 'Cancel',
                    tone: AppButtonTone.ghost,
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: AppButton(
                    label: 'Save',
                    icon: Icons.check_rounded,
                    onPressed: () => Navigator.of(context).pop(_value),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
