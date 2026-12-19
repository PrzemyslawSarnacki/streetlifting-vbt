import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/error/app_failure.dart';
import '../../../domain/entities/video_clip.dart';
import '../domain/analysis/analysis_result.dart';
import '../domain/analysis/set_window_detector.dart';
import '../domain/usecases/clip_use_cases.dart';
import 'tracking_providers.dart';

/// Outcome of an auto-trim attempt.
sealed class AutoTrimOutcome {
  const AutoTrimOutcome();
}

/// The clip was trimmed to the detected set.
final class AutoTrimApplied extends AutoTrimOutcome {
  const AutoTrimApplied({
    required this.clip,
    required this.window,
    required this.previousStart,
    required this.previousEnd,
  });

  final VideoClip clip;
  final SetWindow window;

  /// The trim window before this operation, so it can be restored.
  final Duration previousStart;
  final Duration previousEnd;

  /// Footage removed by this trim.
  Duration get removed =>
      (window.start - previousStart) + (previousEnd - window.end);
}

/// No reps were detected, so there is no set to trim to.
final class AutoTrimNoSet extends AutoTrimOutcome {
  const AutoTrimNoSet();
}

/// The detected window was too close to the existing one to be worth applying.
final class AutoTrimNotWorthIt extends AutoTrimOutcome {
  const AutoTrimNotWorthIt(this.window);

  final SetWindow window;
}

/// The trim could not be saved.
final class AutoTrimFailed extends AutoTrimOutcome {
  const AutoTrimFailed(this.failure);

  final AppFailure failure;
}

/// Applies an auto-detected set window to a clip.
///
/// Called before the analysis when automatic trimming is on, and from the "Trim to set"
/// button otherwise. Every trim keeps an undo record in [AutoTrimApplied], because a
/// detection is a guess, and fixing a wrong guess must not take more than one tap.
class AutoTrimController extends Notifier<AutoTrimOutcome?> {
  @override
  AutoTrimOutcome? build() => null;

  /// Clears the last outcome so the UI stops reacting to it.
  void acknowledge() => state = null;

  /// Detects the set in [result] and, if it is meaningfully different, saves it.
  ///
  /// With [frameRate], the rate [result] was analysed at, the window starts on one of
  /// the frames that analysis looked at.
  Future<AutoTrimOutcome> applyTo({
    required VideoClip clip,
    required AnalysisResult result,
    double? frameRate,
  }) async {
    return applyWindow(
      clip: clip,
      window: detectSetWindow(clip: clip, result: result, frameRate: frameRate),
    );
  }

  /// Saves [window] as the trim of [clip], if it is meaningfully different.
  Future<AutoTrimOutcome> applyWindow({
    required VideoClip clip,
    required SetWindow? window,
  }) async {
    if (window == null) {
      const outcome = AutoTrimNoSet();
      state = outcome;
      return outcome;
    }

    // Compared with what is kept now, so a clip that is already trimmed to the set is
    // left alone.
    final unchanged =
        (window.start - clip.trimStart).abs() <
            AutoTrimPolicy.minimumMeaningfulTrim &&
        (window.end - clip.effectiveTrimEnd).abs() <
            AutoTrimPolicy.minimumMeaningfulTrim;
    if (unchanged || !AutoTrimPolicy.isReviewable(window)) {
      final outcome = AutoTrimNotWorthIt(window);
      state = outcome;
      return outcome;
    }

    final previousStart = clip.trimStart;
    final previousEnd = clip.effectiveTrimEnd;

    final saved = await ref.read(updateClipTrimUseCaseProvider)(
      UpdateClipTrimInput(
        clipId: clip.id,
        start: window.start,
        end: window.end,
      ),
    );

    final failure = saved.failureOrNull;
    if (failure != null) {
      final outcome = AutoTrimFailed(failure);
      state = outcome;
      return outcome;
    }

    final trimmed = saved.valueOrNull;
    if (trimmed == null) {
      const outcome = AutoTrimFailed(
        AppFailure(
          kind: FailureKind.validation,
          message: 'The trim could not be applied.',
        ),
      );
      state = outcome;
      return outcome;
    }

    ref.invalidate(videoClipProvider(clip.id));
    ref.invalidate(recentVideoClipsProvider);

    final outcome = AutoTrimApplied(
      clip: trimmed,
      window: window,
      previousStart: previousStart,
      previousEnd: previousEnd,
    );
    state = outcome;
    return outcome;
  }

  /// Restores the window that existed before an [AutoTrimApplied].
  Future<void> undo(AutoTrimApplied applied) async {
    final restored = await ref.read(updateClipTrimUseCaseProvider)(
      UpdateClipTrimInput(
        clipId: applied.clip.id,
        start: applied.previousStart,
        end: applied.previousEnd,
      ),
    );

    if (restored.isFailure) {
      state = AutoTrimFailed(restored.failureOrNull!);
      return;
    }

    ref.invalidate(videoClipProvider(applied.clip.id));
    ref.invalidate(recentVideoClipsProvider);
    state = null;
  }
}

/// Auto-trim state for the clip under review.
///
/// Deliberately **not** `autoDispose`: the trim runs from a stream callback, where an
/// auto-disposed notifier has no listener and is torn down before its state is seen.
final autoTrimControllerProvider =
    NotifierProvider<AutoTrimController, AutoTrimOutcome?>(
      AutoTrimController.new,
    );

/// Detection of the set window for a clip, without applying it.
///
/// Exposed separately so the UI can show "we think the set is 12s–31s" before the
/// athlete commits.
///
/// With [frameRate], the start is moved back to the last frame on that grid (counted
/// from the clip's current start), to the whole millisecond below it: the decoder seeks to
/// milliseconds and drops a frame that falls even a fraction before the seek point.
SetWindow? detectSetWindow({
  required VideoClip clip,
  required AnalysisResult result,
  double? frameRate,
}) {
  final window = const SetWindowDetector().fromScan(
    scan: result,
    origin: clip.trimStart,
    clipDuration: clip.duration,
  );
  if (window == null || frameRate == null || frameRate <= 0) {
    return window;
  }
  final step = Duration.microsecondsPerSecond / frameRate;
  final origin = clip.trimStart.inMicroseconds;
  final frames = ((window.start.inMicroseconds - origin) / step).floor();
  if (frames <= 0) {
    return window;
  }
  final onGrid = origin + (frames * step).round();
  return SetWindow(
    start: Duration(milliseconds: onGrid ~/ Duration.microsecondsPerMillisecond),
    end: window.end,
    repCount: window.repCount,
    filteredRepCount: window.filteredRepCount,
  );
}

/// The most recently detected set window, per clip.
///
/// Exists so the *manual* trim screen can offer "snap to the detected set" without
/// re-running the analysis. Auto-trim covers the common path, but an athlete who turns
/// it off — or who opens the trim screen before analysing — still gets the benefit of the
/// detection instead of dragging by hand.
class DetectedSetWindows extends Notifier<Map<String, SetWindow>> {
  @override
  Map<String, SetWindow> build() => const <String, SetWindow>{};

  /// Records the window detected while analysing [clipId].
  void record(String clipId, SetWindow? window) {
    if (window == null) {
      return;
    }
    state = <String, SetWindow>{...state, clipId: window};
  }

  /// Returns the recorded window for [clipId], if any.
  SetWindow? forClip(String clipId) => state[clipId];

  /// Drops a clip's window once its metadata changes.
  void forget(String clipId) {
    if (!state.containsKey(clipId)) {
      return;
    }
    state = <String, SetWindow>{...state}..remove(clipId);
  }
}

final detectedSetWindowsProvider =
    NotifierProvider<DetectedSetWindows, Map<String, SetWindow>>(
      DetectedSetWindows.new,
    );
