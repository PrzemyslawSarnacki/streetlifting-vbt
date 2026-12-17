import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/di/providers.dart';
import '../../../core/error/app_failure.dart';
import '../../../domain/entities/exercise.dart';
import '../../../domain/entities/depth_standard.dart';
import '../../../domain/entities/video_clip.dart';
import '../../../domain/media/media_paths.dart';
import '../domain/analysis/analysis_pipeline.dart';
import '../domain/analysis/analysis_result.dart';
import '../domain/analysis/analysis_setup.dart';
import 'analysis_setup_controller.dart';
import 'auto_trim_controller.dart';
import 'tracking_providers.dart';

/// Lifecycle of an analysis run.
///
/// A sealed hierarchy rather than `isLoading`/`result`/`error` fields because the
/// states are genuinely exclusive, and because the compiler then forces the UI to
/// handle "finished but found nothing" — the state most easily mistaken for a
/// successful zero.
sealed class AnalysisState {
  const AnalysisState();
}

/// No run has been started for this clip.
final class AnalysisIdle extends AnalysisState {
  const AnalysisIdle();
}

/// A run is in progress.
final class AnalysisRunning extends AnalysisState {
  const AnalysisRunning({
    required this.processedFrames,
    required this.totalFrames,
  });

  final int processedFrames;
  final int totalFrames;

  /// `0..1`, or `null` when the total is not yet known.
  double? get fraction =>
      totalFrames <= 0 ? null : (processedFrames / totalFrames).clamp(0.0, 1.0);

  /// Human-readable stage, so a long run does not look stalled.
  String get stage => switch (fraction) {
    null => 'Preparing frames…',
    final value when value < 0.35 => 'Detecting the athlete…',
    final value when value < 0.85 => 'Tracking the movement…',
    _ => 'Measuring reps…',
  };
}

/// A run finished and produced measurements.
final class AnalysisReady extends AnalysisState {
  const AnalysisReady(this.result);

  final AnalysisResult result;
}

/// A run finished but the clip contained no detectable repetition.
///
/// Deliberately distinct from [AnalysisFailed] and from [AnalysisReady] with zero
/// reps: the clip is fine and the pipeline worked, there is simply nothing to
/// measure. The UI says so instead of showing an error or a blank result.
final class AnalysisNoReps extends AnalysisState {
  const AnalysisNoReps();
}

/// A run failed.
///
/// Named [AnalysisError] rather than `AnalysisFailed` because the pipeline already
/// uses that name for its failure *event*; the controller state is a different
/// thing with a different lifetime.
final class AnalysisError extends AnalysisState {
  const AnalysisError(this.failure);

  final AppFailure failure;
}

/// Drives one analysis run for one clip.
///
/// `autoDispose` so leaving the clip cancels the subscription and drops the result:
/// a run holds every frame's pose in memory, and keeping that alive after the screen
/// is gone is the easiest way to leak tens of megabytes.
class AnalysisController extends Notifier<AnalysisState> {
  StreamSubscription<AnalysisProgress>? _subscription;

  @override
  AnalysisState build() {
    ref.onDispose(() {
      unawaited(_subscription?.cancel());
      _subscription = null;
    });
    return const AnalysisIdle();
  }

  /// Runs the pipeline over [clip].
  ///
  /// Re-entrant calls cancel the previous run first, so double-tapping the button
  /// cannot start two decoders.
  Future<void> run({
    required VideoClip clip,
    Exercise? exercise,
  }) async {
    await cancel(notify: false);

    state = const AnalysisRunning(processedFrames: 0, totalFrames: 0);

    final profile = ref.read(userProfileProvider).value;
    final settings = ref.read(appSettingsProvider).value;
    final setup = ref.read(analysisSetupProvider);
    final pipeline = ref.read(analysisPipelineProvider);

    final request = AnalysisRequest(
      clip: clip,
      exercise: exercise,
      athleteHeightMeters: profile?.heightMeters,
      // The athlete's chosen competition standard reaches the depth judge here, so
      // the same clip can be re-judged under a different rule without re-analysing
      // the video differently.
      dipDepthStandard:
          settings?.dipDepthStandard ?? DipDepthStandard.upperArmBelowHorizontal,
      // The athlete's scale and plate choices, made before the run.
      setup: setup,
    );

    _subscription = pipeline.analyse(request).listen(
      (event) {
        switch (event) {
          case AnalysisFrameProcessed(:final frameIndex, :final totalFrames):
            state = AnalysisRunning(
              processedFrames: frameIndex + 1,
              totalFrames: totalFrames,
            );
          case AnalysisSucceeded(:final result):
            state = AnalysisReady(result);
            // Post-processing runs after the state is set so the metrics appear
            // immediately; a poster or a trim is a refinement, not part of the result.
            unawaited(_postProcess(clip, result, setup));
          case AnalysisCompleted():
            state = const AnalysisNoReps();
          case AnalysisFailed(:final error):
            state = AnalysisError(AppFailure.fromException(error));
        }
      },
      onError: (Object error) {
        state = AnalysisError(AppFailure.fromException(error));
      },
      onDone: () {
        _subscription = null;
        // If the stream ended without a terminal event, the run produced nothing.
        if (state is AnalysisRunning) {
          state = const AnalysisNoReps();
        }
      },
    );
  }

  /// Side effects that belong to a finished run.
  ///
  /// * **Auto-trim.** Applied here rather than from a widget, because a widget may not be
  ///   mounted — or may have rebuilt — by the time the run finishes, and an auto-trim that
  ///   silently does nothing is exactly the bug being fixed. The result is rebased so the
  ///   overlay keeps pointing at the same reps.
  /// * **Poster.** One still is kept so the plate confirmation has a picture to show and
  ///   the library has a thumbnail. Failure is logged and ignored.
  Future<void> _postProcess(
    VideoClip clip,
    AnalysisResult result,
    AnalysisSetup setup,
  ) async {
    try {
      final window = detectSetWindow(clip: clip, result: result);
      ref.read(detectedSetWindowsProvider.notifier).record(clip.id, window);

      // The per-clip choice wins; otherwise the settings screen's standing preference.
      final autoTrim =
          setup.autoTrim ??
          ref.read(appSettingsProvider).value?.autoTrimVideo ??
          true;
      if (autoTrim && window != null) {
        final outcome = await ref
            .read(autoTrimControllerProvider.notifier)
            .autoApplyIfEnabled(clip: clip, result: result, enabled: true);

        if (outcome is AutoTrimApplied && state is AnalysisReady) {
          // Rep offsets are relative to the clip's window, so a forward move of the
          // window start must move them too.
          final delta = outcome.window.start - outcome.previousStart;
          state = AnalysisReady(result.withWindowShiftedBy(delta));
        }
      }

      await _ensurePoster(clip, result);
    } on Object catch (error) {
      // A refinement must never turn a successful analysis into a failure.
      ref.read(appLoggerProvider).warning('Analysis post-processing failed: $error');
    }
  }

  /// Extracts and stores a poster still for [clip] when it has none.
  ///
  /// Prefers the frame the plate was found in, because that is the frame the confirmation
  /// sheet is about; falls back to the first detected rep.
  Future<void> _ensurePoster(VideoClip clip, AnalysisResult result) async {
    if (clip.hasPoster) {
      return;
    }
    final service = ref.read(posterFrameServiceProvider);
    if (!service.isAvailable) {
      return;
    }

    final storage = ref.read(videoStorageProvider);
    final File source;
    try {
      source = await storage.resolve(clip.relativePath);
    } on Object {
      return;
    }

    final reference = result.plateReference;
    final firstRep = result.reps.isEmpty ? null : result.reps.first;
    final at = reference?.timestamp ??
        (firstRep == null ? clip.trimStart : clip.trimStart + firstRep.startOffset);

    final bytes = await service.extract(absolutePath: source.path, at: at);
    if (bytes == null) {
      return;
    }

    final posterPath = MediaPaths.buildPosterPath(clip.relativePath);
    await storage.writeDerived(posterPath, bytes);

    final repository = ref.read(videoClipRepositoryProvider);
    final stored = await repository.getById(clip.id);
    if (stored == null) {
      return;
    }
    await repository.save(stored.copyWith(posterRelativePath: posterPath));
    ref.invalidate(videoClipProvider(clip.id));
  }

  /// Replaces the current result without re-running the analysis.
  ///
  /// Used when the athlete re-derives the scale by confirming a different plate: the
  /// measurement is unchanged, only its conversion to metres is. Re-running the pipeline
  /// would take seconds and produce an identical result, so the corrected result is
  /// substituted in place.
  void replaceResult(AnalysisResult result) {
    if (state is! AnalysisReady) {
      return;
    }
    state = AnalysisReady(result);
  }

  /// Cancels the run in progress.
  Future<void> cancel({bool notify = true}) async {
    final subscription = _subscription;
    _subscription = null;
    await subscription?.cancel();
    if (notify) {
      state = const AnalysisIdle();
    }
  }

  /// Returns to idle so the UI can offer the button again.
  void reset() {
    unawaited(cancel());
  }
}

/// Per-clip analysis state.
///
/// Keyed by clip id so two clips opened in sequence cannot inherit each other's
/// result, and `autoDispose` so the cached poses are released on exit.
final analysisControllerProvider =
    NotifierProvider.autoDispose<AnalysisController, AnalysisState>(
      AnalysisController.new,
    );
