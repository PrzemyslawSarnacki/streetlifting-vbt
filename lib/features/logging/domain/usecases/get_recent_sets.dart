import '../../../../core/constants/app_constants.dart';
import '../../../../core/usecases/use_case.dart';
import '../../../../domain/entities/lift_set.dart';
import '../../../../domain/repositories/lift_set_repository.dart';

/// Query parameters for [GetRecentSets].
class RecentSetsQuery {
  const RecentSetsQuery({this.limit = AppConstants.recentSetsPageSize});

  final int limit;
}

/// Returns the most recently performed sets, newest first.
class GetRecentSets extends GuardedUseCase<List<LiftSet>, RecentSetsQuery> {
  const GetRecentSets(this._repository);

  final LiftSetRepository _repository;

  @override
  Future<List<LiftSet>> execute(RecentSetsQuery input) =>
      _repository.getRecent(limit: input.limit);
}
