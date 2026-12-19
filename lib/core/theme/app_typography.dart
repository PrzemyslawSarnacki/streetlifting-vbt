import 'package:flutter/material.dart';

/// Type scale for LiftJudge.
///
/// One family (the platform's), few weights, no tracked-out capitals. Numbers
/// carry the screens, so headings stay quiet and the readouts get the size.
abstract final class AppTypography {
  /// Builds the app [TextTheme] against the active surface colours.
  static TextTheme build({
    required Color onSurface,
    required Color onSurfaceVariant,
  }) {
    TextStyle style(
      double size,
      FontWeight weight, {
      double? height,
      double letterSpacing = 0,
      Color? color,
    }) {
      return TextStyle(
        fontSize: size,
        fontWeight: weight,
        height: height,
        letterSpacing: letterSpacing,
        color: color ?? onSurface,
      );
    }

    return TextTheme(
      displayLarge: style(48, FontWeight.w600, height: 1.05, letterSpacing: -1.2),
      displayMedium: style(40, FontWeight.w600, height: 1.08, letterSpacing: -1),
      displaySmall: style(32, FontWeight.w600, height: 1.12, letterSpacing: -0.6),
      headlineLarge: style(28, FontWeight.w600, height: 1.16, letterSpacing: -0.4),
      headlineMedium: style(24, FontWeight.w600, height: 1.2, letterSpacing: -0.3),
      headlineSmall: style(20, FontWeight.w600, height: 1.25, letterSpacing: -0.2),
      titleLarge: style(18, FontWeight.w600, height: 1.3),
      titleMedium: style(16, FontWeight.w500, height: 1.3),
      titleSmall: style(14, FontWeight.w500, height: 1.3),
      bodyLarge: style(16, FontWeight.w400, height: 1.5),
      bodyMedium: style(14, FontWeight.w400, height: 1.45),
      bodySmall: style(13, FontWeight.w400, height: 1.4, color: onSurfaceVariant),
      labelLarge: style(15, FontWeight.w500),
      labelMedium: style(13, FontWeight.w500, color: onSurfaceVariant),
      labelSmall: style(12, FontWeight.w400, color: onSurfaceVariant),
    );
  }
}
