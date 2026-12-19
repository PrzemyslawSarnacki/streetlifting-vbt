import 'dart:math' as math;

import '../../../../core/constants/tracking_constants.dart';
import 'tracking_signal.dart';

/// One detected repetition.
///
/// Indices point into the [SignalRun] that produced it, so the metrics calculator
/// and the overlay both work against the same smoothed series.
///
/// ## Phase naming
///
/// A rep deliberately spans *three* boundaries, not two:
///
/// ```text
///   top ──────┐                 ┌────── top     (endIndex)
///             │                 │
///             └───── bottom ────┘              (bottomIndex)
///        startIndex
///  \_______/ \_________________/
///   eccentric     concentric
/// ```
///
/// Measuring from the turnaround rather than from the start of the rep is what
/// makes mean concentric velocity comparable between a lifter who pauses at the
/// bottom and one who bounces: the eccentric phase never contaminates the
/// concentric average.
class RepSegment {
  const RepSegment({
    required this.index,
    required this.startIndex,
    required this.bottomIndex,
    required this.endIndex,
    required this.amplitudeMeters,
    required this.startTimestamp,
    required this.bottomTimestamp,
    required this.endTimestamp,
    int? arrivalIndex,
    Duration? arrivalTimestamp,
    this.isCutShort = false,
    this.isBottomUnseen = false,
  }) : arrivalIndex = arrivalIndex ?? bottomIndex,
       arrivalTimestamp = arrivalTimestamp ?? bottomTimestamp;

  /// Zero-based position in the set.
  final int index;

  /// Sample index of the top of the movement before the descent.
  final int startIndex;

  /// Sample index where the ascent starts: the last sample at the bottom.
  final int bottomIndex;

  /// Sample index where the descent ended: the first sample at the bottom.
  ///
  /// Equal to [bottomIndex] for a touch-and-go rep; earlier for a paused one.
  final int arrivalIndex;

  final Duration arrivalTimestamp;

  /// Whether the clip ended while the bar was still rising, so lockout was not filmed.
  final bool isCutShort;

  /// Whether the bar was already rising when it was first seen, so the true bottom may
  /// have been lower than anything measured.
  final bool isBottomUnseen;

  /// Whether part of the ascent is missing from the measurement.
  bool get isPartial => isCutShort || isBottomUnseen;

  /// Sample index of the top of the movement after the ascent.
  final int endIndex;

  /// Vertical travel of the concentric phase, in metres.
  final double amplitudeMeters;

  final Duration startTimestamp;
  final Duration bottomTimestamp;
  final Duration endTimestamp;

  /// Time from the turnaround to lockout — the phase velocity is measured over.
  Duration get concentricDuration => endTimestamp - bottomTimestamp;

  /// Time from the start of the descent to reaching the bottom, without the pause.
  Duration get eccentricDuration => arrivalTimestamp - startTimestamp;

  /// Number of samples in the rep.
  int get sampleCount => endIndex - startIndex + 1;

  @override
  String toString() =>
      'RepSegment($index, ${amplitudeMeters.toStringAsFixed(3)}m, '
      '${concentricDuration.inMilliseconds}ms concentric)';
}

/// Contract for turning a position series into repetitions.
///
/// Separate from the metrics calculator because segmentation and kinematics are
/// different problems with different failure modes: a segmenter that finds three
/// reps where there were four is a detection bug, while a wrong velocity on a
/// correctly found rep is a calibration or filtering bug. Keeping them apart makes
/// each testable on its own.
abstract interface class RepSegmenter {
  String get name;

  /// Finds repetitions in [run].
  ///
  /// [minimumAmplitudeMeters] is supplied by the caller because it depends on the
  /// exercise (`AnalysisProfile`): a dip travels ~0.35 m, a squat ~0.60 m, and a
  /// single threshold cannot serve both.
  List<RepSegment> segment(
    SignalRun run, {
    required double minimumAmplitudeMeters,
  });
}

/// Direction of travel between two samples.
enum _Direction { unknown, up, down }

/// Hysteresis-based peak/valley segmenter.
///
/// ## Why this algorithm
///
/// The naive approach — "a rep is a threshold crossing" — fails on the two things
/// real gym footage always contains: keypoint jitter at the turnaround, and a
/// lifter who pauses or grinds mid-rep. Both produce many small direction changes
/// that a simple threshold turns into phantom reps.
///
/// This segmenter uses **hysteresis** instead: a direction change is only accepted
/// once the signal has retraced a fixed fraction of the current swing. That has
/// three consequences which are exactly what "robust" means here:
///
/// * jitter smaller than the hysteresis band is invisible;
/// * a slow grind is still one continuous phase, because a phase only ends when
///   the signal genuinely reverses;
/// * the detected turnaround sits at the true extreme, because the extreme is
///   tracked continuously rather than inferred from a threshold crossing.
///
/// A minimum separation between turnarounds is enforced *inside* the state machine
/// rather than as a post-filter, so the up/down alternation invariant can never be
/// broken — which is what allows reps to be paired without extra validation.
class AmplitudeRepSegmenter implements RepSegmenter {
  const AmplitudeRepSegmenter();

  /// Default instance; the algorithm is stateless.
  static const AmplitudeRepSegmenter instance = AmplitudeRepSegmenter();

  @override
  String get name => 'amplitude-hysteresis';

  @override
  List<RepSegment> segment(
    SignalRun run, {
    required double minimumAmplitudeMeters,
  }) {
    if (run.length < SignalProcessing.minimumSamplesPerPhase * 2) {
      return const <RepSegment>[];
    }

    final minimumAmplitude = math.max(
      minimumAmplitudeMeters,
      RepDetection.minimumAmplitudeMeters,
    );
    final hysteresis =
        minimumAmplitude * RepDetection.reversalHysteresisFraction;

    final turnarounds = _withoutInterruptions(
      run.positionsMeters,
      _findTurnarounds(run, hysteresis),
    );
    return _buildReps(run, turnarounds, minimumAmplitude);
  }

  /// Walks the series once, recording alternating maxima and minima.
  List<int> _findTurnarounds(SignalRun run, double hysteresis) {
    final positions = run.positionsMeters;
    final turnarounds = <int>[];
    var direction = _Direction.unknown;

    var extremeIndex = 0;
    var extremeValue = positions.first;
    var highest = 0;
    var lowest = 0;

    for (var index = 1; index < positions.length; index++) {
      final value = positions[index];

      switch (direction) {
        case _Direction.unknown:
          // Both extremes are followed until the bar has clearly moved one way. The one
          // it moved away from is the first turnaround: the lockout before a squat, or
          // the floor before a deadlift. Dropping it loses the first pull entirely.
          if (value > positions[highest]) {
            highest = index;
          } else if (value < positions[lowest]) {
            lowest = index;
          }
          if (positions[highest] - value >= hysteresis) {
            turnarounds.add(highest);
            direction = _Direction.down;
            extremeValue = value;
            extremeIndex = index;
          } else if (value - positions[lowest] >= hysteresis) {
            // A clip that opens halfway through an ascent has no bottom in it.
            if (lowest > 2 ||
                run.velocitiesMps.first.abs() <
                    RepDetection.movingAtEdgeVelocity) {
              turnarounds.add(lowest);
            }
            direction = _Direction.up;
            extremeValue = value;
            extremeIndex = index;
          }

        case _Direction.up:
          if (value >= extremeValue) {
            extremeValue = value;
            extremeIndex = index;
          } else if (extremeValue - value >= hysteresis) {
            // A peak: the signal fell back by the hysteresis band.
            //
            // When the reversal is rejected (too soon after the previous turn)
            // the extreme is deliberately *kept*: the old peak is still the true
            // peak, and discarding it here would record the current, lower sample
            // as a peak and shift every subsequent boundary.
            if (_acceptTurn(run, turnarounds, extremeIndex)) {
              direction = _Direction.down;
              extremeValue = value;
              extremeIndex = index;
            } else if (value < positions[turnarounds.last]) {
              // Too brief to be a phase, and the descent went on below where it was
              // interrupted: the interruption never happened.
              turnarounds.removeLast();
              direction = _Direction.down;
              extremeValue = value;
              extremeIndex = index;
            }
          }

        case _Direction.down:
          if (value <= extremeValue) {
            extremeValue = value;
            extremeIndex = index;
          } else if (value - extremeValue >= hysteresis) {
            // A valley: the signal rose back by the hysteresis band.
            if (_acceptTurn(run, turnarounds, extremeIndex)) {
              direction = _Direction.up;
              extremeValue = value;
              extremeIndex = index;
            } else if (value > positions[turnarounds.last]) {
              turnarounds.removeLast();
              direction = _Direction.up;
              extremeValue = value;
              extremeIndex = index;
            }
          }
      }
    }

    // The series always ends mid-phase; the last extreme is a real turnaround.
    _acceptTurn(run, turnarounds, extremeIndex);

    return turnarounds;
  }

  /// Removes reversals that are small next to the movement they interrupt.
  ///
  /// A bar that sinks 4 cm halfway through a grind is one rep with a fault in it, not two
  /// reps. The fault itself is judged later, from the position series.
  static List<int> _withoutInterruptions(
    List<double> positions,
    List<int> turnarounds,
  ) {
    final turns = List<int>.of(turnarounds);
    double swing(int a, int b) =>
        (positions[turns[a]] - positions[turns[b]]).abs();
    var i = 1;
    while (i + 2 < turns.length) {
      final reversal = swing(i, i + 1);
      final whole = swing(i - 1, i + 2);
      if (reversal < whole * RepDetection.interruptionFraction &&
          reversal < swing(i - 1, i) &&
          reversal < swing(i + 1, i + 2)) {
        turns.removeRange(i, i + 2);
        i = math.max(1, i - 2);
      } else {
        i++;
      }
    }
    return turns;
  }

  /// Records a turnaround unless it is too close in time to the last one.
  ///
  /// Returns whether the direction change was accepted, so the caller knows
  /// whether to flip its state.
  bool _acceptTurn(SignalRun run, List<int> turnarounds, int index) {
    if (turnarounds.isNotEmpty) {
      final last = turnarounds.last;
      final separation =
          (run.samples[index].timestamp - run.samples[last].timestamp)
              .inMilliseconds
              .abs();
      if (separation < RepDetection.minimumTurnaroundSeparationMs) {
        return false;
      }
    }
    if (turnarounds.isNotEmpty && turnarounds.last == index) {
      return false;
    }
    turnarounds.add(index);
    return true;
  }

  /// Pairs each valley with the peak that follows it to form a concentric phase.
  List<RepSegment> _buildReps(
    SignalRun run,
    List<int> turnarounds,
    double minimumAmplitude,
  ) {
    if (turnarounds.length < 2) {
      return const <RepSegment>[];
    }

    final positions = run.positionsMeters;
    final reps = <RepSegment>[];

    // Turnarounds alternate, but the series may start with either type, so the
    // valley is identified by comparing the two neighbours rather than by parity.
    for (var cursor = 0; cursor < turnarounds.length; cursor++) {
      final bottomIndex = turnarounds[cursor];
      if (!_isValley(positions, turnarounds, cursor)) {
        continue;
      }

      // No peak before this valley means the lift starts at the bottom (a deadlift, a
      // dead hang): there is no descent to measure.
      final previousTurn = cursor > 0 ? turnarounds[cursor - 1] : bottomIndex;
      final nextTurn = cursor + 1 < turnarounds.length
          ? turnarounds[cursor + 1]
          : _trailingEnd(run, bottomIndex);

      if (nextTurn <= bottomIndex) {
        continue;
      }

      final amplitude = positions[nextTurn] - positions[bottomIndex];
      if (amplitude < minimumAmplitude) {
        continue;
      }

      // Trim standing still off both ends of each phase. Both conditions matter: a slow
      // start is part of the rep, and cutting it would inflate the mean velocity.
      //
      // Each edge is also held to the movement that actually crosses the phase: the
      // ascent cannot start before the continuous rise that reaches the top. Without
      // that, a long wait joins the rep: before a deadlift the bar can sit on the floor
      // for fifteen seconds with its lowest point anywhere in that wait, and trimming
      // forward from there stopped at the first wobble, made the pull longer than any
      // rep, and dropped it.
      final velocities = run.velocitiesMps;
      bool isStill(int index) =>
          velocities[index].abs() < RepDetection.stillVelocity;
      final band = amplitude * RepDetection.arrivalBandFraction;
      final low = positions[bottomIndex] + band;
      final high = positions[nextTurn] - band;

      var ascentStart = bottomIndex;
      while (ascentStart + 1 < nextTurn &&
          positions[ascentStart + 1] <= low &&
          isStill(ascentStart + 1)) {
        ascentStart++;
      }
      var lockout = nextTurn;
      while (lockout - 1 > ascentStart &&
          positions[lockout - 1] >= high &&
          isStill(lockout - 1)) {
        lockout--;
      }
      // The rise that reaches the top: from the last sample at the bottom, back
      // through every sample that was already moving up.
      final topReached = _firstIndex(
        bottomIndex + 1,
        nextTurn,
        (i) => positions[i] >= high,
        orElse: nextTurn,
      );
      var riseStart = _lastIndex(
        bottomIndex,
        topReached - 1,
        (i) => positions[i] <= low,
        orElse: bottomIndex,
      );
      while (riseStart - 1 >= bottomIndex &&
          velocities[riseStart - 1] >= RepDetection.stillVelocity) {
        riseStart--;
      }
      // The last still sample is where the rise begins, as in the trim above.
      if (riseStart - 1 >= bottomIndex) {
        riseStart--;
      }
      if (riseStart > ascentStart && riseStart < lockout) {
        ascentStart = riseStart;
      }

      // A lift that starts at the bottom (a deadlift, a dead hang) has no descent: the
      // rep begins with the ascent.
      var arrival = ascentStart;
      var descentStart = ascentStart;
      if (previousTurn < bottomIndex) {
        arrival = bottomIndex;
        while (arrival - 1 > previousTurn &&
            positions[arrival - 1] <= low &&
            isStill(arrival - 1)) {
          arrival--;
        }
        descentStart = previousTurn;
        final startHigh = positions[previousTurn] - band;
        while (descentStart + 1 < arrival &&
            positions[descentStart + 1] >= startHigh &&
            isStill(descentStart + 1)) {
          descentStart++;
        }
        // The fall that reaches the bottom, as for the rise: a long hold at the top
        // is not part of the descent.
        final bottomReached = _firstIndex(
          previousTurn + 1,
          bottomIndex,
          (i) => positions[i] <= low,
          orElse: bottomIndex,
        );
        var fallStart = _lastIndex(
          previousTurn,
          bottomReached - 1,
          (i) => positions[i] >= startHigh,
          orElse: previousTurn,
        );
        while (fallStart - 1 >= previousTurn &&
            velocities[fallStart - 1] <= -RepDetection.stillVelocity) {
          fallStart--;
        }
        if (fallStart - 1 >= previousTurn) {
          fallStart--;
        }
        if (fallStart > descentStart && fallStart < arrival) {
          descentStart = fallStart;
        }
      }

      final concentricMs =
          (run.samples[lockout].timestamp - run.samples[ascentStart].timestamp)
              .inMilliseconds;
      if (concentricMs < RepDetection.minimumPhaseDurationMs ||
          concentricMs > RepDetection.maximumPhaseDurationMs) {
        continue;
      }

      reps.add(
        RepSegment(
          index: reps.length,
          startIndex: descentStart,
          arrivalIndex: arrival,
          bottomIndex: ascentStart,
          endIndex: lockout,
          amplitudeMeters: amplitude,
          startTimestamp: run.samples[descentStart].timestamp,
          arrivalTimestamp: run.samples[arrival].timestamp,
          bottomTimestamp: run.samples[ascentStart].timestamp,
          endTimestamp: run.samples[lockout].timestamp,
          // No descent and no hold before the ascent: the run simply starts here.
          isBottomUnseen:
              cursor == 0 &&
              ascentStart <
                  (run.samples.first.frameIndex <=
                          RepDetection.minimumSamplesAtBottom
                      ? RepDetection.minimumSamplesAtBottom
                      : RepDetection.minimumSamplesAtBottomMidClip),
          isCutShort:
              nextTurn >= run.length - 2 &&
              run.velocitiesMps.last > RepDetection.movingAtEdgeVelocity,
        ),
      );

      if (reps.length >= RepDetection.maximumRepsPerClip) {
        break;
      }
    }

    return reps;
  }

  /// First index in `[from, to]` where [test] holds, or [orElse].
  static int _firstIndex(
    int from,
    int to,
    bool Function(int index) test, {
    required int orElse,
  }) {
    for (var i = from; i <= to; i++) {
      if (test(i)) {
        return i;
      }
    }
    return orElse;
  }

  /// Last index in `[from, to]` where [test] holds, or [orElse].
  static int _lastIndex(
    int from,
    int to,
    bool Function(int index) test, {
    required int orElse,
  }) {
    for (var i = to; i >= from; i--) {
      if (test(i)) {
        return i;
      }
    }
    return orElse;
  }

  /// Whether the turnaround at [cursor] is a local minimum.
  ///
  /// Uses the neighbouring turnarounds (not a fixed window) so a rep whose bottom
  /// is flat — a paused squat — is still recognised: the flat bottom collapses to a
  /// single turnaround, and it is lower than both neighbours.
  static bool _isValley(
    List<double> positions,
    List<int> turnarounds,
    int cursor,
  ) {
    final value = positions[turnarounds[cursor]];
    final previous = cursor > 0 ? positions[turnarounds[cursor - 1]] : null;
    final next = cursor + 1 < turnarounds.length
        ? positions[turnarounds[cursor + 1]]
        : null;

    if (previous == null && next == null) {
      return false;
    }
    if (previous != null && value > previous) {
      return false;
    }
    if (next != null && value > next) {
      return false;
    }
    return true;
  }

  /// End of the ascent for a rep whose peak is the last turnaround.
  static int _trailingEnd(SignalRun run, int bottomIndex) =>
      math.min(run.length - 1, bottomIndex + _maxPhaseSamples(run));

  static int _maxPhaseSamples(SignalRun run) {
    final fps = run.frameRate;
    if (fps <= 0) {
      return run.length - 1;
    }
    final maxSeconds = RepDetection.maximumPhaseDurationMs / 1000;
    return math.max(1, (fps * maxSeconds).round());
  }
}
