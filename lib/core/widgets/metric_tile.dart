import 'package:flutter/material.dart';

import '../theme/app_colors.dart';
import '../theme/app_spacing.dart';

/// Compact readout for a single metric (velocity, ROM, pause…).
///
/// A label above a large number, nothing else: the number is the point.
/// Numbers use tabular figures so values do not jump horizontally while they
/// update during a set. [accent] colours the value only when it carries
/// meaning (a warning, a verdict); [icon] is accepted for older callers and
/// not drawn.
class MetricTile extends StatelessWidget {
  const MetricTile({
    super.key,
    required this.label,
    required this.value,
    this.unit,
    this.accent,
    this.icon,
    this.isDimmed = false,
  });

  final String label;
  final String value;
  final String? unit;
  final Color? accent;
  final IconData? icon;
  final bool isDimmed;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final valueColor = isDimmed
        ? AppColors.textMuted
        : _meaningful(accent)
        ? accent!
        : AppColors.textPrimary;

    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.md),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: textTheme.labelMedium,
          ),
          const SizedBox(height: AppSpacing.xs),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: <Widget>[
              Flexible(
                child: Text(
                  value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.headlineSmall?.copyWith(
                    color: valueColor,
                    fontFeatures: const <FontFeature>[
                      FontFeature.tabularFigures(),
                    ],
                  ),
                ),
              ),
              if (unit != null) ...<Widget>[
                const SizedBox(width: AppSpacing.xs),
                Text(unit!, style: textTheme.labelMedium),
              ],
            ],
          ),
        ],
      ),
    );
  }

  /// Only semantic colours tint a value; decorative series colours do not.
  static bool _meaningful(Color? color) =>
      color == AppColors.danger ||
      color == AppColors.warning ||
      color == AppColors.success;
}
