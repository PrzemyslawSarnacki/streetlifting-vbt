import 'dart:developer' as developer;

/// Log severity, ordered from most to least verbose.
enum LogLevel { debug, info, warning, error }

/// Thin, dependency-free logger built on `dart:developer`.
///
/// Using `developer.log` means messages show up in DevTools and `flutter logs`,
/// while staying silent in release builds unless the level allows it.
class AppLogger {
  AppLogger({this.level = LogLevel.debug, this.name = 'LiftJudge'});

  final LogLevel level;
  final String name;

  void debug(String message, [Object? error, StackTrace? stackTrace]) =>
      _log(LogLevel.debug, message, error, stackTrace);

  void info(String message, [Object? error, StackTrace? stackTrace]) =>
      _log(LogLevel.info, message, error, stackTrace);

  void warning(String message, [Object? error, StackTrace? stackTrace]) =>
      _log(LogLevel.warning, message, error, stackTrace);

  void error(String message, [Object? error, StackTrace? stackTrace]) =>
      _log(LogLevel.error, message, error, stackTrace);

  /// Returns a logger that prefixes every message with [scope].
  ///
  /// Handy for feature-level logging: `logger.scoped('TrackingController')`.
  AppLogger scoped(String scope) =>
      AppLogger(level: level, name: '$name/$scope');

  void _log(
    LogLevel severity,
    String message,
    Object? error,
    StackTrace? stackTrace,
  ) {
    if (severity.index < level.index) {
      return;
    }
    developer.log(
      message,
      name: name,
      level: _severityValue(severity),
      error: error,
      stackTrace: stackTrace,
    );
  }

  static int _severityValue(LogLevel severity) => switch (severity) {
    LogLevel.debug => 500,
    LogLevel.info => 800,
    LogLevel.warning => 900,
    LogLevel.error => 1000,
  };
}
