import 'package:flutter/material.dart';

import '../theme/app_palette.dart';

/// Small, high-frequency `BuildContext` helpers.
extension BuildContextX on BuildContext {
  ThemeData get appTheme => Theme.of(this);

  ColorScheme get colors => Theme.of(this).colorScheme;

  TextTheme get textStyles => Theme.of(this).textTheme;

  /// Semantic colours that Material's [ColorScheme] does not model
  /// (success, warning, velocity bands, elevated surfaces).
  AppPalette get palette =>
      Theme.of(this).extension<AppPalette>() ?? AppPalette.dark;

  bool get isDarkMode => Theme.of(this).brightness == Brightness.dark;

  double get screenWidth => MediaQuery.sizeOf(this).width;

  double get screenHeight => MediaQuery.sizeOf(this).height;

  bool get isCompact => screenWidth < 380;

  EdgeInsets get safeArea => MediaQuery.viewPaddingOf(this);

  /// Replaces any visible snackbar with [message] instead of stacking them.
  void showSnack(String message) {
    final messenger = ScaffoldMessenger.of(this);
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }
}
