import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/di/providers.dart';
import '../../../core/routing/app_routes.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/widgets/app_button.dart';
import '../../../core/widgets/app_error_view.dart';

/// First screen: initialises the app and decides between onboarding and the
/// tab shell.
///
/// Navigation is driven by data (has onboarding been completed?), not by a
/// static route, so a returning athlete never sees the intro again.
class SplashScreen extends ConsumerStatefulWidget {
  const SplashScreen({super.key});

  @override
  ConsumerState<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends ConsumerState<SplashScreen> {
  Object? _error;

  @override
  void initState() {
    super.initState();
    // Post-frame so the first frame paints immediately (no white flash).
    WidgetsBinding.instance.addPostFrameCallback((_) => _resolveDestination());
  }

  Future<void> _resolveDestination() async {
    if (!mounted) {
      return;
    }
    setState(() => _error = null);
    final stopwatch = Stopwatch()..start();

    try {
      final bootstrap = await ref.read(appBootstrapProvider.future);
      await _holdSplash(stopwatch);
      if (!mounted) {
        return;
      }
      context.go(
        bootstrap.settings.onboardingCompleted
            ? AppRoutes.tracking
            : AppRoutes.onboarding,
      );
    } on Object catch (error, stackTrace) {
      ref
          .read(appLoggerProvider)
          .error('Splash bootstrap failed.', error, stackTrace);
      await _holdSplash(stopwatch);
      if (!mounted) {
        return;
      }
      setState(() => _error = error);
    }
  }

  /// Keeps the splash visible long enough to avoid a flash on fast devices.
  Future<void> _holdSplash(Stopwatch stopwatch) async {
    final remaining = AppConstants.splashMinimumDuration - stopwatch.elapsed;
    if (remaining > Duration.zero) {
      await Future<void>.delayed(remaining);
    }
  }

  void _retry() {
    ref.invalidate(appBootstrapProvider);
    _resolveDestination();
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;

    return Scaffold(
      body: DecoratedBox(
        decoration: const BoxDecoration(
          gradient: RadialGradient(
            center: Alignment(0, -0.6),
            radius: 1.3,
            colors: <Color>[AppColors.surfaceHigh, AppColors.background],
          ),
        ),
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.xl),
            child: Column(
              children: <Widget>[
                const Spacer(),
                TweenAnimationBuilder<double>(
                  tween: Tween<double>(begin: 0.9, end: 1),
                  duration: const Duration(milliseconds: 700),
                  curve: Curves.easeOutBack,
                  builder: (context, scale, child) =>
                      Transform.scale(scale: scale, child: child),
                  child: const _LogoMark(),
                ),
                const SizedBox(height: AppSpacing.xl),
                Text(
                  AppConstants.appName,
                  style: textTheme.displayMedium,
                ),
                const SizedBox(height: AppSpacing.sm),
                Text(
                  AppConstants.appTagline,
                  textAlign: TextAlign.center,
                  style: textTheme.bodyMedium?.copyWith(
                    color: AppColors.textMuted,
                  ),
                ),
                const Spacer(),
                if (_error == null)
                  const SizedBox(
                    width: 140,
                    child: LinearProgressIndicator(
                      minHeight: 4,
                      backgroundColor: AppColors.outlineSoft,
                      borderRadius: BorderRadius.all(Radius.circular(2)),
                    ),
                  )
                else
                  Column(
                    children: <Widget>[
                      AppErrorView(error: _error!, onRetry: _retry),
                      const SizedBox(height: AppSpacing.md),
                      AppButton(
                        label: 'Retry',
                        icon: Icons.refresh_rounded,
                        tone: AppButtonTone.outline,
                        onPressed: _retry,
                      ),
                    ],
                  ),
                const SizedBox(height: AppSpacing.lg),
                Text(
                  'v${AppConstants.version} · on-device processing',
                  style: textTheme.labelSmall,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Simple geometric mark: a lime plate on a dark plinth.
class _LogoMark extends StatelessWidget {
  const _LogoMark();

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 104,
      width: 104,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(30),
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[AppColors.lime, AppColors.teal],
        ),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: AppColors.lime.withValues(alpha: 0.30),
            blurRadius: 44,
            spreadRadius: 4,
          ),
        ],
      ),
      child: const Center(
        child: Icon(
          Icons.fitness_center_rounded,
          size: 48,
          color: AppColors.ink,
        ),
      ),
    );
  }
}
