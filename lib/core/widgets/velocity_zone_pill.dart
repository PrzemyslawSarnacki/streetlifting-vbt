import 'package:flutter/material.dart';

import '../../domain/entities/metrics.dart';
import '../theme/app_colors.dart';
import '../theme/app_spacing.dart';

/// Colour identity for a [VelocityZone].
///
/// Single source of truth so the legend, the pill and any future chart agree.
Color velocityZoneColor(VelocityZone zone) => switch (zone) {
  VelocityZone.speed => AppColors.velocityFast,
  VelocityZone.strengthSpeed => AppColors.velocityModerate,
  VelocityZone.speedStrength => AppColors.velocitySlow,
  VelocityZone.strength => AppColors.violet,
};

/// Compact zone badge used in the log and analysis screens.
class VelocityZonePill extends StatelessWidget {
  const VelocityZonePill({super.key, required this.zone});

  final VelocityZone zone;

  @override
  Widget build(BuildContext context) {
    final color = velocityZoneColor(zone);
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: 5,
      ),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(AppRadius.pill),
        border: Border.all(color: color.withValues(alpha: 0.4)),
      ),
      child: Text(
        zone.label,
        style: Theme.of(
          context,
        ).textTheme.labelSmall?.copyWith(color: color, fontSize: 11),
      ),
    );
  }
}
