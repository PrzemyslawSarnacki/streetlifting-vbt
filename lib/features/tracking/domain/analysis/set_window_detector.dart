import '../../../../core/constants/analysis_constants.dart';
import '../../../../core/constants/media_constants.dart';
import 'rep_segmentation.dart';

/// The detected boundaries of one set inside a clip.
///
/// ## Why a set window is not just "first rep to last rep"
///
/// The purpose of auto-trimming is to remove footage the athlete will never watch
/// again: the walk-in, the phone adjustment, the rest between sets. But cutting
/// exactly on the first and last rep frame has two practical problems:
///
/// 1. **Context.** A clip that begins one frame before a squat has no visible
///    setup, which makes the descent impossible to judge. The buffer exists so the
///    trimmed clip still shows how the athlete got into position.
/// 2. **Encoder boundaries.** Players seek to keyframes. Trimming flush to an
///    action can land mid-GOP and produce a visibly frozen first frame on some
///    Android devices. The buffer moves the cut into static footage, where a
///    keyframe inaccuracy is invisible.
///
/// The window is therefore `first rep − lead-in` to `last rep + lead-out`,
/// clamped to the clip.
class SetWindow {
  const SetWindow({
    required this.start,
    required this.end,
    required this.repCount,
    this.filteredRepCount = 0,
  });

  /// Start of the kept region, in clip-absolute time.
  final Duration start;

  /// End of the kept region, in clip-absolute time.
  final Duration end;

  /// Reps inside the window.
  final int repCount;

  /// Detected movements that were rejected as not part of the set.
  ///
  /// Surfaced to the athlete because a silently dropped rep is worse than a
  /// visible one: if the app says "3 of 4 movements counted", the athlete can
  /// open the fine-tune screen and extend the window.
  final int filteredRepCount;

  Duration get duration => end - start;

  bool get isEmpty => repCount == 0;

  /// Value equality.
  ///
  /// This is a value object that ends up inside notifier state and comparison-based UI
  /// caches, where identity equality would make an identical window look like a change
  /// and trigger needless rebuilds.
  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is SetWindow &&
            other.start == start &&
            other.end == end &&
            other.repCount == repCount &&
            other.filteredRepCount == filteredRepCount;
  }

  @override
  int get hashCode => Object.hash(start, end, repCount, filteredRepCount);

  @override
  String toString() =>
      'SetWindow(${start.inMilliseconds}..${end.inMilliseconds}ms, '
      '$repCount reps)';
}

/// Detects the set inside a clip from its detected repetitions.
///
/// ## The set-boundary problem
///
/// A clip is not a set. Athletes film a whole sequence: warm-up single, walk
/// around, chalk up, working set. Simply taking the first and last turnaround
/// would keep everything, including the two minutes of standing around.
///
/// Instead the reps are grouped by **time gap**: consecutive reps closer than
/// [maximumRepGapSeconds] belong to the same set. The largest group wins, because
/// in real gym footage the working set is the long one — a stray single at the
/// start is one rep against five.
///
/// Ties are broken towards the *later* group, on the assumption that the athlete
/// started recording, did something incidental, then performed the set they care
/// about.
class SetWindowDetector {
  const SetWindowDetector();

  /// Gap that ends a set. A superset rest under 45 s still counts as the same
  /// set; anything longer is the athlete setting up again.
  static const double maximumRepGapSeconds = 45;

  /// Detects the set in [segments], which must be ordered and measured against
  /// [clipDuration].
  ///
  /// Returns `null` when there is nothing worth trimming to.
  SetWindow? detect({
    required List<RepSegment> segments,
    required Duration clipDuration,
    Duration leadIn = MediaProcessing.trimLeadIn,
    Duration leadOut = MediaProcessing.trimLeadOut,
  }) {
    if (segments.isEmpty || clipDuration <= Duration.zero) {
      return null;
    }

    final ordered = List<RepSegment>.of(segments)
      ..sort((a, b) => a.startTimestamp.compareTo(b.startTimestamp));

    final groups = _groupByGap(ordered);
    final best = _largestGroup(groups);

    if (best.isEmpty) {
      return null;
    }

    final firstRep = best.first;
    final lastRep = best.last;

    // The lead-in is measured from the start of the descent, not the turnaround,
    // so the trimmed clip shows the athlete lowering the bar.
    final rawStart = firstRep.startTimestamp - leadIn;
    final rawEnd = lastRep.endTimestamp + leadOut;

    final start = rawStart.isNegative ? Duration.zero : rawStart;
    final end = rawEnd > clipDuration ? clipDuration : rawEnd;

    if (end <= start) {
      return null;
    }

    // A window that keeps essentially the whole clip is not a trim; reporting it
    // as one would make the app claim work it did not do.
    final removed = clipDuration - (end - start);
    final isEffectivelyWhole =
        removed.inMilliseconds < TrimmingLimits.edgeSnapTolerance.inMilliseconds;

    return SetWindow(
      start: isEffectivelyWhole ? Duration.zero : start,
      end: isEffectivelyWhole ? clipDuration : end,
      repCount: best.length,
      filteredRepCount: ordered.length - best.length,
    );
  }

  /// Splits ordered reps into contiguous groups separated by a long gap.
  List<List<RepSegment>> _groupByGap(List<RepSegment> segments) {
    final groups = <List<RepSegment>>[];
    var current = <RepSegment>[];

    for (final segment in segments) {
      if (current.isNotEmpty) {
        final gap =
            (segment.startTimestamp - current.last.endTimestamp).inMilliseconds /
            1000;
        if (gap > maximumRepGapSeconds) {
          groups.add(current);
          current = <RepSegment>[];
        }
      }
      current.add(segment);
    }
    if (current.isNotEmpty) {
      groups.add(current);
    }
    return groups;
  }

  /// The group with the most reps, preferring the later one on a tie.
  static List<RepSegment> _largestGroup(List<List<RepSegment>> groups) {
    if (groups.isEmpty) {
      return const <RepSegment>[];
    }
    var best = groups.first;
    for (final group in groups.skip(1)) {
      if (group.length >= best.length) {
        best = group;
      }
    }
    return best;
  }

  /// Suggests a window from a single known rep range.
  ///
  /// Used when the athlete analyses a clip whose reps were already detected and
  /// then wants the trim to match: the same buffer policy applies, which keeps the
  /// auto-trim and the fine-tune screen consistent.
  SetWindow? fromRange({
    required Duration firstStart,
    required Duration lastEnd,
    required Duration clipDuration,
    int repCount = 1,
    Duration leadIn = MediaProcessing.trimLeadIn,
    Duration leadOut = MediaProcessing.trimLeadOut,
  }) {
    if (clipDuration <= Duration.zero) {
      return null;
    }

    final start = (firstStart - leadIn).inMilliseconds.clamp(0, clipDuration.inMilliseconds);
    final end = (lastEnd + leadOut).inMilliseconds.clamp(
      0,
      clipDuration.inMilliseconds,
    );

    if (end <= start) {
      return null;
    }

    return SetWindow(
      start: Duration(milliseconds: start),
      end: Duration(milliseconds: end),
      repCount: repCount,
    );
  }
}

/// Extension that spells out the buffer policy in one place.
abstract final class AutoTrimPolicy {
  /// Whether a detected window is worth applying automatically.
  ///
  /// A window must remove a meaningful amount of footage to be worth the
  /// disruption of changing the clip the athlete just recorded. Below this the app
  /// leaves the trim alone and lets them decide.
  static const Duration minimumMeaningfulTrim = Duration(milliseconds: 500);

  /// Whether [window] removes enough footage to be applied without asking.
  static bool isWorthApplying(SetWindow window, Duration clipDuration) {
    if (window.isEmpty) {
      return false;
    }
    final removed = clipDuration - window.duration;
    return removed >= minimumMeaningfulTrim;
  }

  /// Whether the kept region is long enough to remain reviewable.
  static bool isReviewable(SetWindow window) =>
      window.duration >= TrimmingLimits.minimumTrimDuration;
}
