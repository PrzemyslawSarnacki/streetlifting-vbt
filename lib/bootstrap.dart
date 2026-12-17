import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app.dart';
import 'core/config/app_config.dart';
import 'core/constants/app_constants.dart';
import 'core/di/providers.dart';
import 'core/logging/app_logger.dart';
import 'core/theme/app_theme.dart';
import 'data/local/hive_database.dart';
import 'data/local/in_memory_database.dart';
import 'data/local/local_database.dart';

/// Application entry point.
///
/// Responsibilities, in order:
/// 1. bind the Flutter engine,
/// 2. install global error handlers (so crashes are logged, not silent),
/// 3. open the persistence backend,
/// 4. install the DI overrides and start the app.
///
/// Keeping this out of `main()` makes the sequence unit-testable and easy to
/// extend (e.g. remote config, crash reporting) without touching the widget tree.
Future<void> bootstrap() async {
  WidgetsFlutterBinding.ensureInitialized();

  final logger = AppLogger(
    level: AppConfig.isProduction ? LogLevel.info : LogLevel.debug,
  );
  _installErrorHandlers(logger);

  final database = await _openDatabase(logger);
  if (database == null) {
    runApp(const _BootstrapErrorApp());
    return;
  }

  logger.info(
    '${AppConstants.appName} ${AppConstants.version} starting '
    '(${AppConfig.environment}, ${database.backendName}).',
  );

  runApp(
    ProviderScope(
      // Type is inferred from `ProviderScope.overrides`; naming `Override`
      // explicitly would couple this file to a Riverpod internal type.
      overrides: [
        appLoggerProvider.overrideWithValue(logger),
        localDatabaseProvider.overrideWithValue(database),
      ],
      child: const LiftJudgeApp(),
    ),
  );
}

/// Opens the durable database, or the volatile one when explicitly requested.
Future<LocalDatabase?> _openDatabase(AppLogger logger) async {
  final LocalDatabase database = AppConfig.useInMemoryStorage
      ? InMemoryDatabase()
      : HiveDatabase(logger: logger);

  try {
    await database.open();
    return database;
  } on Object catch (error, stackTrace) {
    logger.error('Database bootstrap failed.', error, stackTrace);
    return null;
  }
}

void _installErrorHandlers(AppLogger logger) {
  FlutterError.onError = (details) {
    logger.error(
      'Uncaught Flutter error: ${details.exceptionAsString()}',
      details.exception,
      details.stack,
    );
    FlutterError.presentError(details);
  };

  // Catches async errors that escape the Flutter framework.
  WidgetsBinding.instance.platformDispatcher.onError = (error, stackTrace) {
    logger.error('Uncaught platform error.', error, stackTrace);
    return true;
  };
}

/// Last-resort screen shown when persistence cannot even be initialised.
///
/// Deliberately dependency-free (no Riverpod, no router) so it always renders.
class _BootstrapErrorApp extends StatelessWidget {
  const _BootstrapErrorApp();

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: AppTheme.dark(),
      home: Scaffold(
        body: SafeArea(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(32),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Icon(
                    Icons.storage_rounded,
                    size: 56,
                    color: Theme.of(context).colorScheme.error,
                  ),
                  const SizedBox(height: 20),
                  Text(
                    '${AppConstants.appName} could not start',
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.headlineSmall,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'Local storage is unavailable. Free up some space and '
                    'restart the app.',
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
