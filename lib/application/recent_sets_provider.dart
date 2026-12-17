import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/constants/app_constants.dart';
import '../core/error/result.dart';
import '../domain/entities/lift_set.dart';
import '../features/logging/application/logging_providers.dart';
import '../features/logging/domain/usecases/get_recent_sets.dart';

/// Recent training history, shared by the Analysis and Log screens.
///
/// Lives in `lib/application/` because two features consume it: neither should
/// own the read model, and duplicating the query would risk divergent ordering.
///
/// Invalidate this provider after any write (`ref.invalidate(recentSetsProvider)`).
final recentSetsProvider = FutureProvider<List<LiftSet>>((ref) async {
  final useCase = ref.watch(getRecentSetsUseCaseProvider);
  final result = await useCase(
    const RecentSetsQuery(limit: AppConstants.recentSetsPageSize),
  );

  return result.when(
    success: (sets) => sets,
    failure: (failure) => throw FailureException(failure),
  );
});
