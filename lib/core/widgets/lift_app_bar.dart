import 'package:flutter/material.dart';

import '../theme/app_colors.dart';
import '../theme/app_spacing.dart';

/// Consistent, flat app bar used across all screens.
///
/// Kept as a wrapper (instead of a global `AppBarTheme`) so the visual contract
/// is explicit and testable, and so screens cannot drift apart.
class LiftAppBar extends StatelessWidget implements PreferredSizeWidget {
  const LiftAppBar({
    super.key,
    required this.title,
    this.actions,
    this.showBackButton = false,
    this.leading,
  });

  final String title;
  final List<Widget>? actions;
  final bool showBackButton;
  final Widget? leading;

  @override
  Size get preferredSize => const Size.fromHeight(kToolbarHeight);

  @override
  Widget build(BuildContext context) {
    return AppBar(
      backgroundColor: AppColors.background,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      automaticallyImplyLeading: showBackButton,
      leading: leading,
      titleSpacing: showBackButton || leading != null ? 0 : AppSpacing.screenPadding,
      title: Text(
        title,
        style: showBackButton || leading != null
            ? Theme.of(context).textTheme.titleLarge
            : Theme.of(context).textTheme.headlineMedium,
      ),
      actions: <Widget>[
        ...?actions,
        const SizedBox(width: AppSpacing.md),
      ],
    );
  }
}
