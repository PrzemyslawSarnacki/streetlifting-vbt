import 'app_exception.dart';
import 'app_failure.dart';

/// A minimal `Either`-style result used at the domain boundary.
///
/// Sealed so call sites get exhaustiveness checking from the compiler.
sealed class Result<T> {
  const Result();

  bool get isSuccess => this is ResultSuccess<T>;

  bool get isFailure => this is ResultFailure<T>;

  T? get valueOrNull => switch (this) {
    ResultSuccess<T>(:final value) => value,
    ResultFailure<T>() => null,
  };

  AppFailure? get failureOrNull => switch (this) {
    ResultSuccess<T>() => null,
    ResultFailure<T>(:final failure) => failure,
  };

  /// Exhaustive handling without `if (result is ...)` chains.
  ///
  /// The failure field is aliased when destructured so it does not shadow the
  /// `failure` callback of the same name.
  R when<R>({
    required R Function(T value) success,
    required R Function(AppFailure failure) failure,
  }) => switch (this) {
    ResultSuccess<T>(:final value) => success(value),
    ResultFailure<T>(failure: final failedWith) => failure(failedWith),
  };
}

final class ResultSuccess<T> extends Result<T> {
  const ResultSuccess(this.value);

  final T value;
}

final class ResultFailure<T> extends Result<T> {
  const ResultFailure(this.failure);

  final AppFailure failure;
}

/// Bridges an [AppFailure] back into the exception world.
///
/// Riverpod's `AsyncValue` transports `Object` errors, while the domain layer
/// speaks in failures. Providers that expose `Result` values convert a
/// `ResultFailure` into this exception so `AsyncError` carries readable copy.
///
/// It deliberately does *not* extend [AppException]: that hierarchy is sealed
/// and models infrastructure faults, whereas this is a transport wrapper for a
/// failure that already happened. It intentionally exposes no message of its
/// own so callers are forced to read [failure] (and therefore
/// `AppFailure.userMessage`).
final class FailureException implements Exception {
  const FailureException(this.failure);

  final AppFailure failure;

  @override
  String toString() => 'FailureException(${failure.kind.name})';
}

/// Executes [body] and converts any thrown object into a typed failure.
///
/// This is the single place where infrastructure exceptions become domain
/// failures, which keeps use cases free of `try/catch` noise.
Future<Result<T>> runGuarded<T>(Future<T> Function() body) async {
  try {
    return ResultSuccess<T>(await body());
  } on AppException catch (error) {
    return ResultFailure<T>(AppFailure.fromException(error));
  } catch (error) {
    return ResultFailure<T>(AppFailure.fromException(error));
  }
}
