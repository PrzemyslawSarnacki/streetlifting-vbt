import 'app_exception.dart';

/// High-level, UI-friendly failure categories.
enum FailureKind {
  storage,
  validation,
  poseDetection,
  videoProcessing,
  permissionDenied,
  unsupported,
  unknown,
}

/// A domain-level description of something that went wrong.
///
/// This is a plain value object (not an `Exception`) so it can travel through
/// `Result` values and be rendered directly by the presentation layer.
class AppFailure {
  const AppFailure({
    required this.kind,
    required this.message,
    this.cause,
  });

  /// Maps any thrown object onto a failure, preserving the technical message.
  factory AppFailure.fromException(Object error) {
    if (error is AppFailure) {
      return error;
    }
    // The analysis pipeline reports actionable, already-written guidance as a plain
    // `String` (e.g. "could not find your body — film from the side"). Mapping that to
    // `unknown` used to replace it with "Something went wrong", which told the athlete
    // nothing and made every guidance message unreachable.
    if (error is String && error.trim().isNotEmpty) {
      return AppFailure(kind: FailureKind.validation, message: error);
    }
    if (error is StorageException) {
      return AppFailure(
        kind: FailureKind.storage,
        message: error.message,
        cause: error,
      );
    }
    if (error is ValidationException) {
      return AppFailure(
        kind: FailureKind.validation,
        message: error.message,
        cause: error,
      );
    }
    if (error is PoseDetectionException) {
      return AppFailure(
        kind: FailureKind.poseDetection,
        message: error.message,
        cause: error,
      );
    }
    if (error is VideoProcessingException) {
      return AppFailure(
        kind: FailureKind.videoProcessing,
        message: error.message,
        cause: error,
      );
    }
    if (error is PermissionException) {
      return AppFailure(
        kind: FailureKind.permissionDenied,
        message: error.message,
        cause: error,
      );
    }
    if (error is UnsupportedException) {
      return AppFailure(
        kind: FailureKind.unsupported,
        message: error.message,
        cause: error,
      );
    }
    if (error is AppException) {
      return AppFailure(
        kind: FailureKind.unknown,
        message: error.message,
        cause: error,
      );
    }
    return AppFailure(
      kind: FailureKind.unknown,
      message: error.toString(),
      cause: error,
    );
  }

  final FailureKind kind;

  /// Technical message; safe for logs and (for the moment) as UI copy fallback.
  final String message;

  final Object? cause;

  /// Copy suitable for a snackbar or error card.
  String get userMessage => switch (kind) {
    FailureKind.storage => 'Your data could not be read from this device.',
    FailureKind.validation => message,
    FailureKind.poseDetection => 'Pose tracking is unavailable right now.',
    FailureKind.videoProcessing => 'This video could not be processed.',
    FailureKind.permissionDenied =>
      'LiftJudge needs permission for this. You can grant it in Settings.',
    FailureKind.unsupported => 'This feature is not supported on this device.',
    FailureKind.unknown => 'Something went wrong. Please try again.',
  };

  @override
  String toString() => 'AppFailure(${kind.name}): $message';
}
