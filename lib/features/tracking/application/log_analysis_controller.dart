import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/di/providers.dart';
import '../../../core/error/app_failure.dart';
import '../../../domain/entities/exercise.dart';
import '../../../domain/entities/lift_set.dart';
import '../../../domain/entities/video_clip.dart';
import '../../logging/domain/usecases/save_analysis_as_set.dart';
import '../../../application/recent_sets_provider.dart';
import '../domain/analysis/analysis_result.dart';

/// Outcome of saving an analysis to history.
sealed class LogAnalysisOutcome {
  const LogAnalysisOutcome();
}

final class LogAnalysisSucceeded extends LogAnalysisOutcome {
  const LogAnalysisSucceeded(this.set);

  final LiftSet set;
}

final class LogAnalysisFailed extends LogAnalysisOutcome {
  const LogAnalysisFailed(this.failure);

  final AppFailure failure;
}

/// Persists an analysis result as a logged set.
///
/// `Notifier<bool>` rather than a sealed state because the UI only needs the busy
/// flag; the *outcome* is returned from the call so each call site can show its own
/// confirmation. That keeps one widget's snackbar out of another's state.
class LogAnalysisController extends Notifier<bool> {
  @override
  bool build() => false;

  Future<LogAnalysisOutcome> log({
    required VideoClip clip,
    required AnalysisResult result,
    required Exercise exercise,
    required double weightKg,
  }) async {
    if (state) {
      return const LogAnalysisFailed(
        AppFailure(
          kind: FailureKind.validation,
          message: 'A save is already in progress.',
        ),
      );
    }

    state = true;
    try {
      final profile = await ref.read(userProfileProvider.future);

      final saved = await ref.read(saveAnalysisAsSetUseCaseProvider)(
        SaveAnalysisAsSetInput(
          result: result,
          exercise: exercise,
          weightKg: weightKg,
          bodyweightKg: profile.bodyweightKg,
        ),
      );

      final failure = saved.failureOrNull;
      if (failure != null) {
        return LogAnalysisFailed(failure);
      }

      final set = saved.valueOrNull;
      if (set == null) {
        return const LogAnalysisFailed(
          AppFailure(
            kind: FailureKind.unknown,
            message: 'The set could not be saved.',
          ),
        );
      }

      // History changed, so every read model that renders it must refresh.
      ref.invalidate(recentSetsProvider);
      return LogAnalysisSucceeded(set);
    } finally {
      state = false;
    }
  }
}

/// Busy flag for saving an analysis to the log.
final logAnalysisControllerProvider =
    NotifierProvider<LogAnalysisController, bool>(LogAnalysisController.new);

/// The use case, wired from the logging feature's repository.
///
/// Declared here rather than in `logging_providers.dart` because the dependency
/// direction is tracking → logging (the tracking feature is the caller), and
/// keeping it here makes that explicit.
final saveAnalysisAsSetUseCaseProvider = Provider<SaveAnalysisAsSet>(
  (ref) => SaveAnalysisAsSet(
    repository: ref.watch(liftSetRepositoryProvider),
    idGenerator: ref.watch(idGeneratorProvider),
  ),
);
