import 'package:flutter/material.dart';

/// Type scale for LiftJudge.
///
/// Display/headline styles are tight and heavy (they read well at a glance
/// mid-set); body styles keep a generous line height for longer explanations.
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
      displayLarge: style(48, FontWeight.w800, height: 1.05, letterSpacing: -1.4),
      displayMedium:
          style(40, FontWeight.w800, height: 1.08, letterSpacing: -1.1),
      displaySmall:
          style(34, FontWeight.w800, height: 1.12, letterSpacing: -0.8),
      headlineLarge:
          style(30, FontWeight.w700, height: 1.16, letterSpacing: -0.6),
      headlineMedium:
          style(25, FontWeight.w700, height: 1.2, letterSpacing: -0.4),
      headlineSmall: style(21, FontWeight.w700, height: 1.25),
      titleLarge: style(19, FontWeight.w700),
      titleMedium: style(16, FontWeight.w600),
      titleSmall: style(14, FontWeight.w600),
      bodyLarge: style(16, FontWeight.w400, height: 1.5),
      bodyMedium: style(14, FontWeight.w400, height: 1.45),
      bodySmall:
          style(12.5, FontWeight.w400, height: 1.4, color: onSurfaceVariant),
      labelLarge: style(14, FontWeight.w700, letterSpacing: 0.3),
      labelMedium:
          style(12, FontWeight.w600, letterSpacing: 0.6,
              color: onSurfaceVariant),
      labelSmall:
          style(11, FontWeight.w600, letterSpacing: 0.9,
              color: onSurfaceVariant),
    );
  }
}
