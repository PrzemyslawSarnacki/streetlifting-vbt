import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants/analysis_constants.dart';
import '../../../core/di/providers.dart';
import '../../../domain/entities/depth_standard.dart';
import '../../../domain/entities/exercise.dart';
import '../../../domain/entities/video_clip.dart';
import '../domain/analysis/analysis_pipeline.dart';
import '../domain/analysis/analysis_result.dart';
import '../domain/analysis/frame_evidence_cache.dart';
import '../domain/analysis/set_window_detector.dart';
import '../domain/analysis/video_frame.dart';
import 'analysis_setup_controller.dart';
import 'auto_trim_controller.dart';
import 'tracking_providers.dart';

/// What the set finder is doing.
sealed class SetFinderState {
  const SetFinderState({this.clipId, this.isQuiet = false});

  final String? clipId;

  /// Whether the analysis started the search and shows it itself, so the player does
  /// not show it a second time.
  final bool isQuiet;
}

/// Nothing has been searched for.
final class SetFinderIdle extends SetFinderState {
  const SetFinderIdle();
}

/// The quick pass over the clip is running.
final class SetFinderSearching extends SetFinderState {
  const SetFinderSearching({
    required String super.clipId,
    required this.processedFrames,
    required this.totalFrames,
    super.isQuiet,
  });

  final int processedFrames;
  final int totalFrames;

  /// `0..1`, or `null` when the total is not yet known.
  double? get fraction =>
      totalFrames <= 0 ? null : (processedFrames / totalFrames).clamp(0.0, 1.0);
}

/// The set was found and the clip trimmed to it.
final class SetFinderTrimmed extends SetFinderState {
  SetFinderTrimmed(this.trim, {super.isQuiet}) : super(clipId: trim.clip.id);

  final AutoTrimApplied trim;
}

/// The set was found, but the clip was not changed: [reason] says why.
final class SetFinderUnchanged extends SetFinderState {
  const SetFinderUnchanged({
    required String super.clipId,
    required this.reason,
    this.window,
    super.isQuiet,
  });

  final SetFinderMiss reason;

  /// The window found, when there was one.
  final SetWindow? window;
}

/// Why a search did not trim the clip.
enum SetFinderMiss {
  /// No rep was found.
  noReps,

  /// The clip already holds the set and little else.
  alreadyTight,

  /// The trim could not be saved, or the search failed.
  failed,
}

/// Finds the set in a clip — the reps and nothing of the walk-in, camera setup or
/// re-rack around them — and trims the clip to it.
///
/// A feature of its own: the player and the trim screen call it directly, and the
/// analysis calls it first when automatic trimming is on.
///
/// ## How it is quick
///
/// The search runs the analysis pipeline at [MediaProcessing.repScanFrameRate] over the
/// whole recording. What it sees of each frame is kept in a [FrameEvidenceCache], and the
/// analysis that follows takes it ([takeEvidence]) instead of looking at those frames a
/// second time.
class SetFinderController extends Notifier<SetFinderState> {
  StreamSubscription<AnalysisProgress>? _subscription;
  Completer<AnalysisResult?>? _scan;
  FrameEvidenceCache? _evidence;

  /// Changes whenever a search is started or cancelled.
  int _search = 0;

  @override
  SetFinderState build() {
    ref.onDispose(() {
      _search++;
      _evidence = null;
      unawaited(_subscription?.cancel());
      _subscription = null;
      _finishScan(null);
    });
    return const SetFinderIdle();
  }

  bool get isSearching => state is SetFinderSearching;

  /// Searches the whole of [clip] for the set and trims the clip to it.
  ///
  /// With [apply] false the window is only found and recorded in
  /// [detectedSetWindowsProvider], for the trim screen to offer. [quiet] marks a search
  /// the caller shows itself.
  ///
  /// Returns the outcome, or `null` when the search was cancelled.
  Future<SetFinderState?> find({
    required VideoClip clip,
    Exercise? exercise,
    bool apply = true,
    bool quiet = false,
  }) async {
    final search = await _begin(clip.id, quiet: quiet);

    // The whole recording, whatever the trim: the set may be outside it.
    final whole = clip.copyWith(
      trimStart: Duration.zero,
      trimEnd: clip.duration,
    );
    final plan = VideoSamplingPlan.forWindow(
      windowStart: Duration.zero,
      windowEnd: clip.duration,
      sourceFrameRate: clip.effectiveFrameRate,
      targetFrameRate: MediaProcessing.repScanFrameRate,
      sourceShortEdgePx: clip.shortEdgePx > 0 ? clip.shortEdgePx : null,
      maxShortEdgePx: MediaProcessing.maxAnalysisShortEdgePx,
    );
    final evidence = _evidence = FrameEvidenceCache(clipId: clip.id);
    final scan = _scan = Completer<AnalysisResult?>();
    AnalysisResult? found;

    _subscription = ref
        .read(analysisPipelineProvider)
        .analyse(_request(whole, exercise, plan, evidence))
        .listen(
          (event) {
            switch (event) {
              case AnalysisFrameProcessed(
                :final frameIndex,
                :final totalFrames,
              ):
                if (search == _search) {
                  state = SetFinderSearching(
                    clipId: clip.id,
                    processedFrames: frameIndex + 1,
                    totalFrames: totalFrames,
                    isQuiet: quiet,
                  );
                }
              case AnalysisSucceeded(:final result):
                found = result;
              case AnalysisFailed(:final error):
                _log('Set search failed: $error');
              case AnalysisCompleted():
                break;
            }
          },
          onError: (Object error) => _log('Set search failed: $error'),
          onDone: () {
            _subscription = null;
            if (identical(_scan, scan)) {
              _finishScan(found);
            }
          },
        );

    final result = await scan.future;
    if (search != _search) {
      return null;
    }
    if (result == null) {
      return _settle(
        SetFinderUnchanged(
          clipId: clip.id,
          reason: SetFinderMiss.noReps,
          isQuiet: quiet,
        ),
      );
    }

    final window = detectSetWindow(
      clip: whole,
      result: result,
      frameRate: plan.effectiveFrameRate,
    );
    ref.read(detectedSetWindowsProvider.notifier).record(clip.id, window);
    if (!apply) {
      return _settle(
        SetFinderUnchanged(
          clipId: clip.id,
          reason: window == null
              ? SetFinderMiss.noReps
              : SetFinderMiss.alreadyTight,
          window: window,
          isQuiet: quiet,
        ),
      );
    }

    final trimmer = ref.read(autoTrimControllerProvider.notifier);
    final outcome = await trimmer.applyWindow(clip: clip, window: window);
    if (search != _search) {
      // Cancelled while the trim was being saved.
      if (outcome is AutoTrimApplied) {
        await trimmer.undo(outcome);
      }
      return null;
    }
    return _settle(switch (outcome) {
      AutoTrimApplied() => SetFinderTrimmed(outcome, isQuiet: quiet),
      AutoTrimNoSet() => SetFinderUnchanged(
        clipId: clip.id,
        reason: SetFinderMiss.noReps,
        isQuiet: quiet,
      ),
      AutoTrimNotWorthIt(:final window) => SetFinderUnchanged(
        clipId: clip.id,
        reason: SetFinderMiss.alreadyTight,
        window: window,
        isQuiet: quiet,
      ),
      AutoTrimFailed() => SetFinderUnchanged(
        clipId: clip.id,
        reason: SetFinderMiss.failed,
        window: window,
        isQuiet: quiet,
      ),
    });
  }

  /// Puts back the trim the last search made.
  Future<void> undo() async {
    final current = state;
    if (current is! SetFinderTrimmed) {
      return;
    }
    _evidence = null;
    state = const SetFinderIdle();
    await ref.read(autoTrimControllerProvider.notifier).undo(current.trim);
  }

  /// Hides the last outcome.
  void dismiss() {
    if (!isSearching) {
      state = const SetFinderIdle();
    }
  }

  /// Stops the search in progress.
  Future<void> cancel() async {
    _search++;
    _evidence = null;
    final subscription = _subscription;
    _subscription = null;
    _finishScan(null);
    state = const SetFinderIdle();
    await subscription?.cancel();
  }

  /// Hands what the last search saw of [clipId] to the analysis, once.
  FrameEvidenceCache? takeEvidence(String clipId) {
    final evidence = _evidence;
    _evidence = null;
    return evidence?.clipId == clipId ? evidence : null;
  }

  Future<int> _begin(String clipId, {required bool quiet}) async {
    final search = ++_search;
    final previous = _subscription;
    _subscription = null;
    _finishScan(null);
    state = SetFinderSearching(
      clipId: clipId,
      processedFrames: 0,
      totalFrames: 0,
      isQuiet: quiet,
    );
    await previous?.cancel();
    return search;
  }

  void _finishScan(AnalysisResult? result) {
    final scan = _scan;
    _scan = null;
    if (scan != null && !scan.isCompleted) {
      scan.complete(result);
    }
  }

  SetFinderState _settle(SetFinderState outcome) {
    state = outcome;
    return outcome;
  }

  void _log(String message) {
    if (ref.mounted) {
      ref.read(appLoggerProvider).warning(message);
    }
  }

  AnalysisRequest _request(
    VideoClip clip,
    Exercise? exercise,
    VideoSamplingPlan plan,
    FrameEvidenceCache evidence,
  ) {
    return AnalysisRequest(
      clip: clip,
      exercise: exercise,
      athleteHeightMeters: ref.read(userProfileProvider).value?.heightMeters,
      dipDepthStandard:
          ref.read(appSettingsProvider).value?.dipDepthStandard ??
          DipDepthStandard.upperArmBelowHorizontal,
      setup: ref.read(analysisSetupProvider),
      plan: plan,
      evidence: evidence,
    );
  }
}

/// The set finder for the clip on screen.
///
/// `autoDispose`: leaving the clip stops the search and drops what it saw.
final setFinderProvider =
    NotifierProvider.autoDispose<SetFinderController, SetFinderState>(
      SetFinderController.new,
    );
