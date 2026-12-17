import 'package:flutter/material.dart';

import '../error/app_exception.dart';
import '../error/result.dart';
import '../theme/app_spacing.dart';
import 'app_button.dart';
import 'app_empty_state.dart';

/// Renders any thrown object as a readable, retryable error state.
///
/// Understands [FailureException] and [AppException] so domain failures keep
/// their user-facing copy instead of leaking a stack trace.
class AppErrorView extends StatelessWidget {
  const AppErrorView({super.key, required this.error, this.onRetry});

  final Object error;
  final VoidCallback? onRetry;

  String get _message => switch (error) {
    FailureException(:final failure) => failure.userMessage,
    AppException(:final message) => message,
    _ => 'Something went wrong. Please try again.',
  };

  @override
  Widget build(BuildContext context) {
    return AppEmptyState(
      icon: Icons.warning_amber_rounded,
      title: 'Something went wrong',
      message: _message,
      action: onRetry == null
          ? null
          : AppButton(
              label: 'Try again',
              icon: Icons.refresh_rounded,
              tone: AppButtonTone.outline,
              onPressed: onRetry,
              expand: false,
            ),
    );
  }
}

/// Full-bleed error boundary used by the router's `errorBuilder`.
class RouteErrorScreen extends StatelessWidget {
  const RouteErrorScreen({super.key, this.message});

  final String? message;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.screenPadding),
          child: AppErrorView(
            error: message ?? 'This screen does not exist.',
          ),
        ),
      ),
    );
  }
}
