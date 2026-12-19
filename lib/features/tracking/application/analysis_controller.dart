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
import '../domain/analysis/frame_evidence_cache.dart';
import '../domain/analysis/video_frame.dart';
import 'analysis_setup_controller.dart';
import 'auto_trim_controller.dart';
import 'set_finder_controller.dart';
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
    this.isFindingReps = false,
  });

  /// Whether this is the quick pass that finds the set, before the analysis itself.
  final bool isFindingReps;

  final int processedFrames;
  final int totalFrames;

  /// `0..1`, or `null` when the total is not yet known.
  double? get fraction =>
      totalFrames <= 0 ? null : (processedFrames / totalFrames).clamp(0.0, 1.0);

  /// Human-readable stage, so a long run does not look stalled.
  String get stage => switch (fraction) {
    _ when isFindingReps => 'Finding your set…',
    null => 'Preparing frames…',
    final value when value < 0.35 => 'Detecting the athlete…',
    final value when value < 0.85 => 'Tracking the movement…',
    _ => 'Measuring reps…',
  };
}

/// The clip was trimmed to its reps and the analysis has not started yet.
///
/// The run stops here on purpose: the athlete can watch the trimmed clip, save it, adjust
/// it or undo it, and only then start the analysis.
final class AnalysisTrimReady extends AnalysisState {
  const AnalysisTrimReady(this.trim);

  final AutoTrimApplied trim;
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

  /// Changes whenever a run is started or cancelled, so work that finishes late can tell
  /// that nobody is waiting for it any more.
  int _run = 0;

  @override
  AnalysisState build() {
    // The setup card is only on screen while idle. Without a listener here the athlete's
    // choices, a marked plate included, would be dropped as soon as a run starts.
    ref.listen(analysisSetupProvider, (_, _) {});
    // Keeps the set finder alive between the search and the analysis, and shows the
    // search's progress as this run's.
    ref.listen<SetFinderState>(setFinderProvider, (_, next) {
      final current = state;
      if (next is SetFinderSearching &&
          current is AnalysisRunning &&
          current.isFindingReps) {
        state = AnalysisRunning(
          processedFrames: next.processedFrames,
          totalFrames: next.totalFrames,
          isFindingReps: true,
        );
      }
    });
    ref.onDispose(() {
      _run++;
      unawaited(_subscription?.cancel());
      _subscription = null;
    });
    return const AnalysisIdle();
  }

  /// Starts on [clip]: trims it to its set first when that is wanted, or analyses it.
  ///
  /// A clip that already has a trim is analysed as it is. That trim was chosen by the
  /// athlete or accepted by them, and either way it is not this method's to change.
  ///
  /// Re-entrant calls cancel the previous run first, so double-tapping the button
  /// cannot start two decoders.
  Future<void> run({
    required VideoClip clip,
    Exercise? exercise,
  }) async {
    if (clip.isTrimmed || !_autoTrimEnabled) {
      return analyse(clip: clip, exercise: exercise);
    }

    final run = await _begin(
      const AnalysisRunning(
        processedFrames: 0,
        totalFrames: 0,
        isFindingReps: true,
      ),
    );
    if (run != _run) {
      return;
    }

    // Not awaited, like the analysis: the caller only starts the run.
    unawaited(
      ref
          .read(setFinderProvider.notifier)
          .find(clip: clip, exercise: exercise, quiet: true)
          .then((outcome) => _afterSearch(run, clip, exercise, outcome)),
    );
  }

  /// Waits for the athlete when the clip was trimmed, or analyses it.
  Future<void> _afterSearch(
    int run,
    VideoClip clip,
    Exercise? exercise,
    SetFinderState? outcome,
  ) async {
    if (run != _run || outcome == null) {
      return;
    }
    if (outcome is SetFinderTrimmed) {
      state = AnalysisTrimReady(outcome.trim);
      return;
    }
    // Nothing to trim to: the analysis looks at the whole clip at the full frame rate,
    // so it gives the better answer anyway.
    await analyse(clip: clip, exercise: exercise);
  }

  /// Takes back the trim made by [run] and returns to the start.
  ///
  /// Automatic trimming is switched off for this clip as well, otherwise the next tap on
  /// the button would make the same cut again.
  Future<void> undoTrim() async {
    final current = state;
    if (current is! AnalysisTrimReady) {
      return;
    }
    ref.read(analysisSetupProvider.notifier).setAutoTrim(false);
    state = const AnalysisIdle();
    await ref.read(setFinderProvider.notifier).undo();
  }

  /// Analyses [clip] inside its current trim window.
  Future<void> analyse({
    required VideoClip clip,
    Exercise? exercise,
  }) async {
    final run = await _begin(
      const AnalysisRunning(processedFrames: 0, totalFrames: 0),
    );
    if (run != _run) {
      return;
    }

    // Taken, not kept: after this run the cache has served its purpose, and it holds a
    // pose for every frame.
    final evidence = ref.read(setFinderProvider.notifier).takeEvidence(clip.id);
    final request = _requestFor(clip, exercise, evidence: evidence);

    _subscription = ref.read(analysisPipelineProvider).analyse(request).listen(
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
            // immediately; a poster is a refinement, not part of the result.
            unawaited(_postProcess(clip, result));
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

  /// Stops whatever is running and shows [initial]. Returns the new run's number.
  Future<int> _begin(AnalysisRunning initial) async {
    final run = ++_run;
    final previous = _subscription;
    _subscription = null;
    state = initial;
    await previous?.cancel();
    return run;
  }

  /// The per-clip choice wins; otherwise the settings screen's standing preference.
  bool get _autoTrimEnabled =>
      ref.read(analysisSetupProvider).autoTrim ??
      ref.read(appSettingsProvider).value?.autoTrimVideo ??
      true;

  AnalysisRequest _requestFor(
    VideoClip clip,
    Exercise? exercise, {
    VideoSamplingPlan? plan,
    FrameEvidenceCache? evidence,
  }) {
    return AnalysisRequest(
      clip: clip,
      exercise: exercise,
      athleteHeightMeters: ref.read(userProfileProvider).value?.heightMeters,
      // The athlete's chosen competition standard reaches the depth judge here, so
      // the same clip can be re-judged under a different rule without re-analysing
      // the video differently.
      dipDepthStandard:
          ref.read(appSettingsProvider).value?.dipDepthStandard ??
          DipDepthStandard.upperArmBelowHorizontal,
      // The athlete's scale and plate choices, made before the run.
      setup: ref.read(analysisSetupProvider),
      plan: plan,
      evidence: evidence,
    );
  }

  /// Side effects that belong to a finished run.
  ///
  /// * **Detected window.** Recorded so the trim screen can offer it, even when automatic
  ///   trimming is off.
  /// * **Poster.** One still is kept so the plate confirmation has a picture to show and
  ///   the library has a thumbnail. Failure is logged and ignored.
  Future<void> _postProcess(VideoClip clip, AnalysisResult result) async {
    try {
      ref
          .read(detectedSetWindowsProvider.notifier)
          .record(clip.id, detectSetWindow(clip: clip, result: result));
      await _ensurePoster(clip, result);
    } on Object catch (error) {
      // A refinement must never turn a successful analysis into a failure.
      if (ref.mounted) {
        ref
            .read(appLoggerProvider)
            .warning('Analysis post-processing failed: $error');
      }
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
  Future<void> cancel() async {
    _run++;
    final finder = ref.read(setFinderProvider.notifier);
    final current = state;
    if (current is AnalysisRunning && current.isFindingReps && finder.isSearching) {
      unawaited(finder.cancel());
    }
    final subscription = _subscription;
    _subscription = null;
    state = const AnalysisIdle();
    await subscription?.cancel();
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
