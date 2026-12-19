import 'package:flutter/material.dart';

import '../theme/app_spacing.dart';

/// Visual weight of an [AppButton].
enum AppButtonTone { primary, tonal, outline, ghost }

/// The app's single button primitive.
///
/// Guarantees a 52px touch target, a built-in loading state and consistent
/// icon/text spacing, so screens never hand-roll button styling.
class AppButton extends StatelessWidget {
  const AppButton({
    super.key,
    required this.label,
    this.onPressed,
    this.icon,
    this.isLoading = false,
    this.tone = AppButtonTone.primary,
    this.expand = true,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final bool isLoading;
  final AppButtonTone tone;
  final bool expand;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null && !isLoading;

    final content = Row(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: <Widget>[
        if (isLoading) ...<Widget>[
          const SizedBox(
            height: 18,
            width: 18,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
          const SizedBox(width: AppSpacing.sm),
        ] else if (icon != null) ...<Widget>[
          Icon(icon, size: 20),
          const SizedBox(width: AppSpacing.sm),
        ],
        // Shrinks rather than overflows on a narrow phone with large text.
        Flexible(
          child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
      ],
    );

    final button = switch (tone) {
      AppButtonTone.primary => FilledButton(
        onPressed: enabled ? onPressed : null,
        child: content,
      ),
      AppButtonTone.tonal => FilledButton.tonal(
        onPressed: enabled ? onPressed : null,
        child: content,
      ),
      AppButtonTone.outline => OutlinedButton(
        onPressed: enabled ? onPressed : null,
        child: content,
      ),
      AppButtonTone.ghost => TextButton(
        onPressed: enabled ? onPressed : null,
        child: content,
      ),
    };

    return SizedBox(
      width: expand ? double.infinity : null,
      height: 52,
      child: button,
    );
  }
}
