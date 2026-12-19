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
  VelocityZone.strength => AppColors.traceMuted,
};

/// Compact zone label (a coloured dot and the name) used in the log and analysis screens.
class VelocityZonePill extends StatelessWidget {
  const VelocityZonePill({super.key, required this.zone});

  final VelocityZone zone;

  @override
  Widget build(BuildContext context) {
    final color = velocityZoneColor(zone);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Container(
          height: 8,
          width: 8,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: AppSpacing.xs + 2),
        Text(zone.label, style: Theme.of(context).textTheme.labelMedium),
      ],
    );
  }
}
