import 'package:flutter/material.dart';

/// Raw colour tokens for LiftJudge's dark, gym-friendly palette.
///
/// Screens should prefer [ColorScheme] roles or [AppPalette] semantics; these
/// constants exist so the theme itself has a single source of truth.
abstract final class AppColors {
  // Base surfaces — deliberately near-black to reduce glare under gym lighting.
  static const Color background = Color(0xFF0B0D10);
  static const Color surface = Color(0xFF14181D);
  static const Color surfaceHigh = Color(0xFF1D232B);
  static const Color surfaceHighest = Color(0xFF262E38);

  // Brand accents.
  static const Color lime = Color(0xFFC9F24D);
  static const Color limeDark = Color(0xFF3B4A16);
  static const Color violet = Color(0xFF8468FF);
  static const Color violetDark = Color(0xFF2C2450);
  static const Color teal = Color(0xFF35D0BA);

  // Text.
  static const Color textPrimary = Color(0xFFF2F5F8);
  static const Color textSecondary = Color(0xFFC2CBD5);
  static const Color textMuted = Color(0xFF8D99A6);

  // Lines.
  static const Color outline = Color(0xFF38424D);
  static const Color outlineSoft = Color(0xFF232A33);

  // Semantic.
  static const Color success = Color(0xFF4ADE80);
  static const Color warning = Color(0xFFFFB020);
  static const Color danger = Color(0xFFFF5C5C);

  /// Deep ink used on top of the lime accent (contrast > 12:1).
  static const Color ink = Color(0xFF0B0D10);

  // Velocity bands, ordered fast -> slow.
  static const Color velocityFast = Color(0xFF35D0BA);
  static const Color velocityModerate = Color(0xFFC9F24D);
  static const Color velocitySlow = Color(0xFFFFB020);
}
