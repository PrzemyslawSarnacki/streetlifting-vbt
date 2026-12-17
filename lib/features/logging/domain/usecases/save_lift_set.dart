import '../../../../core/error/app_exception.dart';
import '../../../../core/usecases/use_case.dart';
import '../../../../domain/entities/lift_set.dart';
import '../../../../domain/repositories/lift_set_repository.dart';

/// Validates and persists a logged set.
///
/// The validation lives here rather than in the capture pipeline because a set
/// can also be entered manually (and imported), so the invariant "a set has at
/// least one rep" must hold at the storage boundary.
class SaveLiftSet extends GuardedUseCase<LiftSet, LiftSet> {
  const SaveLiftSet(this._repository);

  final LiftSetRepository _repository;

  @override
  Future<LiftSet> execute(LiftSet input) async {
    if (input.repCount == 0) {
      throw const ValidationException(
        'A set needs at least one repetition before it can be logged.',
      );
    }
    if (input.weightKg < 0) {
      throw const ValidationException('Load cannot be negative.');
    }
    await _repository.save(input);
    return input;
  }
}
