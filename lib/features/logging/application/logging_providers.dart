import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/di/providers.dart';
import '../domain/usecases/get_recent_sets.dart';
import '../domain/usecases/save_lift_set.dart';

/// Use cases exposed to the presentation layer.
final getRecentSetsUseCaseProvider = Provider<GetRecentSets>(
  (ref) => GetRecentSets(ref.watch(liftSetRepositoryProvider)),
);

final saveLiftSetUseCaseProvider = Provider<SaveLiftSet>(
  (ref) => SaveLiftSet(ref.watch(liftSetRepositoryProvider)),
);
