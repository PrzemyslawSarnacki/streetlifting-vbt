import 'dart:math' as math;

import '../../../../core/constants/analysis_constants.dart';
import '../../../../core/constants/media_constants.dart';
import '../../../../domain/entities/exercise.dart';
import 'analysis_result.dart';
import 'motion_series.dart';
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
        removed.inMilliseconds <
        TrimmingLimits.edgeSnapTolerance.inMilliseconds;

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
            (segment.startTimestamp - current.last.endTimestamp)
                .inMilliseconds /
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

  /// Finds the set in a quick pass over the clip and returns the window to keep.
  ///
  /// [scan] was run over the clip from [origin] on; its rep times are relative to
  /// [origin].
  ///
  /// What it cuts:
  ///
  /// * **Movements that are not reps of the set.** Reps are grouped by time gap and the
  ///   largest group kept. At either end of it, a "rep" is dropped when it is setup
  ///   rather than lifting: for a lift that starts with the descent (squat, bench, dip),
  ///   a rise with no descent before it in the middle of the footage (stepping onto the
  ///   dip bars), travel far from the other reps' (an unrack, a re-rack), or the phone
  ///   moving at the very start or end of the footage (the athlete setting it down or
  ///   picking it up). Elsewhere a rep filmed while the phone moved is kept: the athlete
  ///   may steady the phone mid-set.
  /// * **Waiting at the top.** The window starts at the last moment the bar was still
  ///   at the top before the first descent, however long or fidgety the wait before it,
  ///   and ends when the last rep reaches lockout, or, for a lift that starts at the
  ///   bottom (deadlift, pull-up), when the bar is back down. [leadIn] and [leadOut]
  ///   are kept on either side.
  ///
  /// Returns `null` when no rep was found.
  SetWindow? fromScan({
    required AnalysisResult scan,
    required Duration origin,
    required Duration clipDuration,
    Duration leadIn = MediaProcessing.setLeadIn,
    Duration leadOut = MediaProcessing.setLeadOut,
  }) {
    final phoneMoved = scan.cameraMovedReps.toSet();
    final reps = <_ScannedRep>[
      for (var index = 0; index < scan.reps.length; index++)
        _ScannedRep(
          start: scan.reps[index].startOffset,
          arrival:
              scan.reps[index].startOffset +
              scan.reps[index].metrics.eccentricDuration,
          bottom:
              scan.reps[index].endOffset -
              scan.reps[index].metrics.concentricDuration,
          end: scan.reps[index].endOffset,
          travelMeters: scan.reps[index].metrics.romMeters,
          phoneMoved: phoneMoved.contains(index),
        ),
    ]..sort((a, b) => a.start.compareTo(b.start));
    final scanEnd = clipDuration - origin;
    if (reps.isEmpty || clipDuration <= Duration.zero) {
      return null;
    }

    final groups = <List<_ScannedRep>>[
      <_ScannedRep>[reps.first],
    ];
    for (final rep in reps.skip(1)) {
      final gap = (rep.start - groups.last.last.end).inMilliseconds / 1000;
      if (gap > maximumRepGapSeconds) {
        groups.add(<_ScannedRep>[]);
      }
      groups.last.add(rep);
    }
    var set = groups.first;
    for (final group in groups.skip(1)) {
      if (group.length >= set.length) {
        set = group;
      }
    }
    set = List<_ScannedRep>.of(set);

    final descentFirst = switch (scan.profile.movement) {
      MovementPattern.squat ||
      MovementPattern.benchPress ||
      MovementPattern.dip => true,
      _ => false,
    };
    bool isSetup(_ScannedRep rep, {required bool first}) {
      final others = <_ScannedRep>[
        for (final other in set)
          if (!identical(other, rep)) other,
      ];
      if (others.isEmpty) {
        return false;
      }
      // A rise out of nothing, with footage before it, in a set whose reps do start by
      // going down: stepping up, not lifting. At the very start of the clip it may be a
      // real rep whose descent was not filmed.
      if (first &&
          descentFirst &&
          rep.arrival - rep.start < _noDescent &&
          rep.start > _clipStartSlack &&
          others.every((other) => other.arrival - other.start >= _noDescent)) {
        return true;
      }
      // The phone moving right at the start or end of the footage is the athlete
      // setting it down or reaching for it, and whatever the bar seemed to do then is
      // the picture moving. Mid-set, a moved phone is kept: it may just be steadied.
      if (rep.phoneMoved &&
          (first
              ? rep.start <= _clipEdgeSlack
              : scanEnd - rep.end <= _clipEdgeSlack)) {
        return true;
      }
      if (others.length >= 2) {
        final travels = <double>[for (final other in others) other.travelMeters]
          ..sort();
        final typical = travels[travels.length ~/ 2];
        if (typical > 0 &&
            (rep.travelMeters < typical * _minimumTravelRatio ||
                rep.travelMeters > typical * _maximumTravelRatio)) {
          return true;
        }
      }
      return false;
    }

    var changed = true;
    while (changed && set.length > 1) {
      changed = false;
      if (isSetup(set.first, first: true)) {
        set.removeAt(0);
        changed = true;
      } else if (isSetup(set.last, first: false)) {
        set.removeLast();
        changed = true;
      }
    }

    final first = set.first;
    final last = set.last;
    final onset = _descentOnset(scan.motionSeries, first);
    // A lift that starts at the bottom is finished when the bar is back down: the
    // deadlift is lowered to the floor, the pull-up returns to a dead hang.
    final lockout = descentFirst
        ? _lockoutReached(scan.motionSeries, last)
        : _returnedToBottom(scan.motionSeries, last) ??
              _lockoutReached(scan.motionSeries, last);

    final start = math.max(0, (origin + onset - leadIn).inMilliseconds);
    final end = math.min(
      clipDuration.inMilliseconds,
      (origin + lockout + leadOut).inMilliseconds,
    );
    if (end <= start) {
      return null;
    }
    return SetWindow(
      start: Duration(milliseconds: start),
      end: Duration(milliseconds: end),
      repCount: set.length,
      filteredRepCount: reps.length - set.length,
    );
  }

  /// A descent shorter than this is no descent.
  static const Duration _noDescent = Duration(milliseconds: 100);

  /// A rep ending this close to the clip's start or end runs into the footage edge.
  static const Duration _clipEdgeSlack = Duration(seconds: 1);

  /// A rep starting this close to the clip's start may have had its descent cut off.
  static const Duration _clipStartSlack = Duration(milliseconds: 500);

  /// Travel, relative to the set's other reps, outside which an edge "rep" is setup.
  ///
  /// Wide on purpose: a grinding last rep or a failed one is still part of the set.
  static const double _minimumTravelRatio = 0.45;
  static const double _maximumTravelRatio = 2.2;

  /// How far below the top the bar must be before the descent counts as started.
  static double _band(double travelMeters) =>
      math.max(0.03, travelMeters * 0.08);

  /// The last moment the bar was still at the top before [rep]'s descent.
  static Duration _descentOnset(List<MotionSample> series, _ScannedRep rep) {
    if (rep.arrival <= rep.start) {
      return rep.start;
    }
    final before = <MotionSample>[
      for (final sample in series)
        if (sample.timestamp >= rep.start && sample.timestamp <= rep.arrival)
          sample,
    ];
    if (before.length < 2) {
      return rep.start;
    }
    final top = before.map((sample) => sample.positionMeters).reduce(math.max);
    final level = top - _band(rep.travelMeters);
    var onset = rep.start;
    for (final sample in before) {
      if (sample.positionMeters >= level) {
        onset = sample.timestamp;
      }
    }
    return onset;
  }

  /// The first moment after [rep]'s turnaround that the bar was back at the top.
  static Duration _lockoutReached(List<MotionSample> series, _ScannedRep rep) {
    final after = <MotionSample>[
      for (final sample in series)
        if (sample.timestamp >= rep.bottom && sample.timestamp <= rep.end)
          sample,
    ];
    if (after.length < 2) {
      return rep.end;
    }
    final top = after.map((sample) => sample.positionMeters).reduce(math.max);
    final level = top - _band(rep.travelMeters);
    for (final sample in after) {
      if (sample.positionMeters >= level) {
        return sample.timestamp;
      }
    }
    return rep.end;
  }

  /// When the bar came back down to where [rep] started from, if it did within
  /// [_maximumReturn] of lockout.
  static Duration? _returnedToBottom(
    List<MotionSample> series,
    _ScannedRep rep,
  ) {
    MotionSample? start;
    for (final sample in series) {
      if (sample.timestamp >= rep.bottom) {
        start = sample;
        break;
      }
    }
    if (start == null) {
      return null;
    }
    final lockout = _lockoutReached(series, rep);
    final level = start.positionMeters + _band(rep.travelMeters);
    for (final sample in series) {
      if (sample.timestamp <= lockout) {
        continue;
      }
      if (sample.timestamp - lockout > _maximumReturn) {
        return null;
      }
      if (sample.positionMeters <= level) {
        return sample.timestamp;
      }
    }
    return null;
  }

  /// Longest the bar may take to come back down after the last lockout.
  static const Duration _maximumReturn = Duration(seconds: 5);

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

    final start = (firstStart - leadIn).inMilliseconds.clamp(
      0,
      clipDuration.inMilliseconds,
    );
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

/// One rep of the quick pass, with the times the set edges are read from.
class _ScannedRep {
  const _ScannedRep({
    required this.start,
    required this.arrival,
    required this.bottom,
    required this.end,
    required this.travelMeters,
    this.phoneMoved = false,
  });

  final Duration start;
  final Duration arrival;
  final Duration bottom;
  final Duration end;
  final double travelMeters;

  /// Whether the phone moved while this rep was filmed.
  final bool phoneMoved;
}
