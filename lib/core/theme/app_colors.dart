import 'package:flutter/material.dart';

/// Raw colour tokens for LiftJudge's dark, gym-friendly palette.
///
/// The interface is monochrome: neutral greys with off-white as the one
/// interactive colour, the way a referee's lights are white for a good lift.
/// Colour is reserved for meaning (a verdict, a warning) and for drawings on
/// video and charts, where it has to stand out from the picture.
///
/// Screens should prefer [ColorScheme] roles or [AppPalette] semantics; these
/// constants exist so the theme itself has a single source of truth.
abstract final class AppColors {
  // Base surfaces: neutral near-black (no blue cast) to cut glare in a gym.
  static const Color background = Color(0xFF0D0D0D);
  static const Color surface = Color(0xFF161616);
  static const Color surfaceHigh = Color(0xFF1F1F1F);
  static const Color surfaceHighest = Color(0xFF2A2A2A);

  /// The single interface accent: buttons, selection, focus.
  static const Color accent = Color(0xFFF2F1EC);

  /// The accent at low emphasis, for selected backgrounds.
  static const Color accentDim = Color(0xFF2C2C2A);

  /// Drawings over video and the main series in charts (bar path, skeleton).
  static const Color trace = Color(0xFFF5C542);

  /// The second series in charts and overlays.
  static const Color traceAlt = Color(0xFF6FB8C9);

  /// A third, quieter series (predictions, the strength zone).
  static const Color traceMuted = Color(0xFF8E96B8);

  // Text.
  static const Color textPrimary = Color(0xFFF2F1EC);
  static const Color textSecondary = Color(0xFFB9B8B2);
  static const Color textMuted = Color(0xFF8C8B86);

  // Lines.
  static const Color outline = Color(0xFF353533);
  static const Color outlineSoft = Color(0xFF242423);

  // Semantic.
  static const Color success = Color(0xFF5CC98A);
  static const Color warning = Color(0xFFF0A040);
  static const Color danger = Color(0xFFF0605A);

  /// Ink used on top of the accent.
  static const Color ink = Color(0xFF0D0D0D);

  // Velocity bands, ordered fast -> slow.
  static const Color velocityFast = Color(0xFF6FB8C9);
  static const Color velocityModerate = Color(0xFF8FC97A);
  static const Color velocitySlow = Color(0xFFF0A040);
}
