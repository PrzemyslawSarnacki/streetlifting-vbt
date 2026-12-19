import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../features/analysis/presentation/analysis_screen.dart';
import '../../features/analysis/presentation/set_analysis_screen.dart';
import '../../features/analysis/presentation/velocity_profile_screen.dart';
import '../../features/analysis/presentation/velocity_profiles_screen.dart';
import '../../features/logging/presentation/logging_screen.dart';
import '../../features/onboarding/presentation/onboarding_screen.dart';
import '../../features/settings/presentation/settings_screen.dart';
import '../../features/shell/presentation/app_shell.dart';
import '../../features/splash/presentation/splash_screen.dart';
import '../../features/tracking/presentation/player/clip_player_screen.dart';
import '../../features/tracking/presentation/player/plate_marker_screen.dart';
import '../../features/tracking/presentation/player/trim_clip_screen.dart';
import '../../features/live_judge/presentation/live_judge_screen.dart';
import '../../features/tracking/presentation/record/record_screen.dart';
import '../../features/tracking/presentation/tracking_screen.dart';
import '../config/app_config.dart';
import '../widgets/app_error_view.dart';
import 'app_routes.dart';

/// The app router.
///
/// The four tab destinations live inside a [StatefulShellRoute.indexedStack],
/// which preserves each tab's navigation stack and scroll position — essential
/// when the athlete is mid-workout and switches to the log and back.
final routerProvider = Provider<GoRouter>((ref) {
  final router = GoRouter(
    initialLocation: AppRoutes.splash,
    debugLogDiagnostics: AppConfig.isDevelopment,
    routes: <RouteBase>[
      GoRoute(
        path: AppRoutes.splash,
        name: AppRoutes.splashName,
        builder: (context, state) => const SplashScreen(),
      ),
      GoRoute(
        path: AppRoutes.onboarding,
        name: AppRoutes.onboardingName,
        builder: (context, state) => const OnboardingScreen(),
      ),
      // Full-screen media routes (no bottom navigation).
      GoRoute(
        path: AppRoutes.record,
        name: AppRoutes.recordName,
        builder: (context, state) => const RecordScreen(),
      ),
      GoRoute(
        path: AppRoutes.liveJudge,
        name: AppRoutes.liveJudgeName,
        builder: (context, state) => const LiveJudgeScreen(),
      ),
      GoRoute(
        path: AppRoutes.clipDetail,
        name: AppRoutes.clipDetailName,
        builder: (context, state) => ClipPlayerScreen(
          clipId: state.pathParameters['clipId'] ?? '',
        ),
        routes: <RouteBase>[
          GoRoute(
            path: 'trim',
            name: AppRoutes.trimClipName,
            builder: (context, state) => TrimClipScreen(
              clipId: state.pathParameters['clipId'] ?? '',
            ),
          ),
          GoRoute(
            path: 'plate',
            name: AppRoutes.plateMarkerName,
            builder: (context, state) => PlateMarkerScreen(
              clipId: state.pathParameters['clipId'] ?? '',
            ),
          ),
        ],
      ),
      StatefulShellRoute.indexedStack(
        builder: (context, state, navigationShell) =>
            AppShell(navigationShell: navigationShell),
        branches: <StatefulShellBranch>[
          StatefulShellBranch(
            routes: <RouteBase>[
              GoRoute(
                path: AppRoutes.tracking,
                name: AppRoutes.trackingName,
                builder: (context, state) => const TrackingScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: <RouteBase>[
              GoRoute(
                path: AppRoutes.analysis,
                name: AppRoutes.analysisName,
                builder: (context, state) => const AnalysisScreen(),
                routes: <RouteBase>[
                  // Nested so the bottom navigation stays put: profiling is part of
                  // reading your training, not a separate task.
                  GoRoute(
                    path: 'profiles',
                    name: AppRoutes.velocityProfilesName,
                    builder: (context, state) => const VelocityProfilesScreen(),
                    routes: <RouteBase>[
                      GoRoute(
                        path: ':exerciseId',
                        name: AppRoutes.velocityProfileName,
                        builder: (context, state) => VelocityProfileScreen(
                          exerciseId: state.pathParameters['exerciseId'] ?? '',
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
          StatefulShellBranch(
            routes: <RouteBase>[
              GoRoute(
                path: AppRoutes.log,
                name: AppRoutes.logName,
                builder: (context, state) => const LoggingScreen(),
                routes: <RouteBase>[
                  GoRoute(
                    path: ':setId',
                    name: AppRoutes.setDetailName,
                    builder: (context, state) => SetAnalysisScreen(
                      setId: state.pathParameters['setId'] ?? '',
                    ),
                  ),
                ],
              ),
            ],
          ),
          StatefulShellBranch(
            routes: <RouteBase>[
              GoRoute(
                path: AppRoutes.settings,
                name: AppRoutes.settingsName,
                builder: (context, state) => const SettingsScreen(),
              ),
            ],
          ),
        ],
      ),
    ],
    errorBuilder: (context, state) => RouteErrorScreen(
      message: 'No screen is registered for "${state.matchedLocation}".',
    ),
  );

  ref.onDispose(router.dispose);
  return router;
});
