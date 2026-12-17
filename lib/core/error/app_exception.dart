/// Typed exceptions thrown by the data/infrastructure layer.
///
/// The domain layer does not catch these; use cases convert them into
/// [AppFailure] values via `runGuarded`, so the UI never has to know which
/// concrete infrastructure failed.
sealed class AppException implements Exception {
  const AppException(this.message, {this.cause, this.stackTrace});

  /// Developer-facing description. Not shown to end users verbatim.
  final String message;

  /// Original error, when this exception wraps a lower-level failure.
  final Object? cause;

  final StackTrace? stackTrace;

  @override
  String toString() => '$runtimeType: $message';
}

/// Local persistence (Hive, filesystem) failed.
final class StorageException extends AppException {
  const StorageException(super.message, {super.cause, super.stackTrace});
}

/// User or data input failed validation.
final class ValidationException extends AppException {
  const ValidationException(super.message, {super.cause, super.stackTrace});
}

/// Pose estimation (MediaPipe/ML Kit/TFLite) failed or is unavailable.
final class PoseDetectionException extends AppException {
  const PoseDetectionException(super.message, {super.cause, super.stackTrace});
}

/// Video decoding, trimming or frame extraction failed.
final class VideoProcessingException extends AppException {
  const VideoProcessingException(
    super.message, {
    super.cause,
    super.stackTrace,
  });
}

/// The operating system denied a capability the feature needs (camera, photos).
///
/// Distinct from [UnsupportedException] because it is actionable: the athlete
/// can grant it in system settings, so the UI offers a "Open settings" path
/// instead of a dead end.
final class PermissionException extends AppException {
  const PermissionException(super.message, {super.cause, super.stackTrace});
}

/// A requested capability is not available on this device/build.
final class UnsupportedException extends AppException {
  const UnsupportedException(super.message, {super.cause, super.stackTrace});
}
