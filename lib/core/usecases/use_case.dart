import '../error/result.dart';

/// Contract for a single, observable business action.
///
/// `Output` is what the caller gets on success, `Input` is the parameter type
/// (use [NoInput] when there is nothing to pass).
abstract interface class UseCase<Output, Input> {
  Future<Result<Output>> call(Input input);
}

/// Marker for use cases that take no parameters.
final class NoInput {
  const NoInput();
}

/// Base class for use cases whose body throws on failure.
///
/// Subclasses implement [execute] and let this class translate exceptions into
/// [AppFailure] values, so no use case repeats `try/catch`.
abstract class GuardedUseCase<Output, Input>
    implements UseCase<Output, Input> {
  const GuardedUseCase();

  @override
  Future<Result<Output>> call(Input input) =>
      runGuarded<Output>(() => execute(input));

  /// The actual business logic. May throw any exception; it will be captured.
  Future<Output> execute(Input input);
}
