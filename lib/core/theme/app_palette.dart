import 'package:flutter/material.dart';

import 'app_colors.dart';

/// Semantic colours that Material's `ColorScheme` does not model.
///
/// Registered as a [ThemeExtension] so widgets read them from the theme
/// (`context.palette.success`) instead of importing raw constants. That keeps
/// light/dark or high-contrast variants a theme-level change only.
@immutable
class AppPalette extends ThemeExtension<AppPalette> {
  const AppPalette({
    required this.success,
    required this.warning,
    required this.danger,
    required this.muted,
    required this.surfaceElevated,
    required this.velocityFast,
    required this.velocityModerate,
    required this.velocitySlow,
  });

  /// The only palette for Phase 1 (the app is dark-mode-first by design).
  static const AppPalette dark = AppPalette(
    success: AppColors.success,
    warning: AppColors.warning,
    danger: AppColors.danger,
    muted: AppColors.textMuted,
    surfaceElevated: AppColors.surfaceHigh,
    velocityFast: AppColors.velocityFast,
    velocityModerate: AppColors.velocityModerate,
    velocitySlow: AppColors.velocitySlow,
  );

  final Color success;
  final Color warning;
  final Color danger;
  final Color muted;
  final Color surfaceElevated;
  final Color velocityFast;
  final Color velocityModerate;
  final Color velocitySlow;

  @override
  AppPalette copyWith({
    Color? success,
    Color? warning,
    Color? danger,
    Color? muted,
    Color? surfaceElevated,
    Color? velocityFast,
    Color? velocityModerate,
    Color? velocitySlow,
  }) {
    return AppPalette(
      success: success ?? this.success,
      warning: warning ?? this.warning,
      danger: danger ?? this.danger,
      muted: muted ?? this.muted,
      surfaceElevated: surfaceElevated ?? this.surfaceElevated,
      velocityFast: velocityFast ?? this.velocityFast,
      velocityModerate: velocityModerate ?? this.velocityModerate,
      velocitySlow: velocitySlow ?? this.velocitySlow,
    );
  }

  @override
  AppPalette lerp(ThemeExtension<AppPalette>? other, double t) {
    if (other is! AppPalette) {
      return this;
    }
    return AppPalette(
      success: Color.lerp(success, other.success, t) ?? success,
      warning: Color.lerp(warning, other.warning, t) ?? warning,
      danger: Color.lerp(danger, other.danger, t) ?? danger,
      muted: Color.lerp(muted, other.muted, t) ?? muted,
      surfaceElevated:
          Color.lerp(surfaceElevated, other.surfaceElevated, t) ??
          surfaceElevated,
      velocityFast:
          Color.lerp(velocityFast, other.velocityFast, t) ?? velocityFast,
      velocityModerate:
          Color.lerp(velocityModerate, other.velocityModerate, t) ??
          velocityModerate,
      velocitySlow:
          Color.lerp(velocitySlow, other.velocitySlow, t) ?? velocitySlow,
    );
  }
}
