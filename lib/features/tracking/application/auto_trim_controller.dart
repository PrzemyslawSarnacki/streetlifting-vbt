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
/// ## Two entry points, one behaviour
///
/// * [autoApplyIfEnabled] runs when analysis finishes, if the athlete's auto-trim
///   setting is on. It refuses to touch a clip that already has a trim, so a manual
///   decision — or a previous automatic result — is never overwritten.
/// * [applyTo] is the explicit button, available when automatic trimming is off.
///
/// Both keep an undo record in [AutoTrimApplied], because a detection is a guess and a
/// guess that costs a manual re-trim is worse than no automation at all.
class AutoTrimController extends Notifier<AutoTrimOutcome?> {
  @override
  AutoTrimOutcome? build() => null;

  /// Clears the last outcome so the UI stops reacting to it.
  void acknowledge() => state = null;

  /// Clips that have already had an automatic trim attempted.
  ///
  /// Kept on the notifier rather than in a widget so a rebuild, a re-listen or a second
  /// `AnalysisReady` event cannot re-trim a clip that was already handled.
  final Set<String> _autoHandled = <String>{};

  /// Whether automatic trimming has already been attempted for [clipId].
  bool hasAutoHandled(String clipId) => _autoHandled.contains(clipId);

  /// Applies the detected set window automatically, honouring the athlete's setting.
  ///
  /// ## Why this now applies rather than only offering
  ///
  /// The settings switch is labelled "Auto-trim video", and for a long time it only made
  /// a button appear further down the results — which is why it read as broken. Applying
  /// the window is what the athlete asked for, and every automatic trim carries an undo,
  /// so a bad detection costs one tap rather than a manual re-trim.
  ///
  /// Deliberately *not* applied when the clip already has a trim: that trim is either a
  /// previous automatic result or a manual decision, and silently overwriting a manual
  /// decision is the worst possible behaviour.
  ///
  /// Returns the outcome, or `null` when nothing was attempted.
  Future<AutoTrimOutcome?> autoApplyIfEnabled({
    required VideoClip clip,
    required AnalysisResult result,
    required bool enabled,
  }) async {
    if (!enabled) {
      return null;
    }
    // Respect an existing window, whether automatic or manual.
    if (clip.isTrimmed || _autoHandled.contains(clip.id)) {
      return null;
    }

    final window = detectSetWindow(clip: clip, result: result);
    if (window == null) {
      return null;
    }

    // Record the attempt *before* awaiting: a second listener call while the write is in
    // flight must not start a duplicate trim.
    _autoHandled.add(clip.id);
    return applyTo(clip: clip, result: result);
  }

  /// Detects the set in [result] and, if it is meaningfully different, saves it.
  Future<AutoTrimOutcome> applyTo({
    required VideoClip clip,
    required AnalysisResult result,
  }) async {
    final window = detectSetWindow(clip: clip, result: result);
    if (window == null) {
      const outcome = AutoTrimNoSet();
      state = outcome;
      return outcome;
    }

    if (!AutoTrimPolicy.isWorthApplying(window, clip.duration) ||
        !AutoTrimPolicy.isReviewable(window)) {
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
/// Deliberately **not** `autoDispose`.
///
/// Auto-trimming runs from a stream callback, which is not a widget rebuild: an
/// auto-disposed notifier created there has no listener and is torn down before its
/// `state` write is observed, so the athlete never sees the notice and `_autoHandled`
/// resets — the exact "auto-trim does nothing" symptom. Keeping it alive is cheap: it
/// holds one nullable outcome plus a set of clip ids.
final autoTrimControllerProvider =
    NotifierProvider<AutoTrimController, AutoTrimOutcome?>(
      AutoTrimController.new,
    );

/// Detection of the set window for a clip, without applying it.
///
/// Exposed separately so the UI can show "we think the set is 12s–31s" before the
/// athlete commits.
SetWindow? detectSetWindow({
  required VideoClip clip,
  required AnalysisResult result,
}) {
  if (result.reps.isEmpty) {
    return null;
  }
  var first = result.reps.first.startOffset;
  var last = result.reps.first.endOffset;
  for (final rep in result.reps) {
    if (rep.startOffset < first) {
      first = rep.startOffset;
    }
    if (rep.endOffset > last) {
      last = rep.endOffset;
    }
  }
  return const SetWindowDetector().fromRange(
    firstStart: clip.trimStart + first,
    lastEnd: clip.trimStart + last,
    clipDuration: clip.duration,
    repCount: result.reps.length,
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
