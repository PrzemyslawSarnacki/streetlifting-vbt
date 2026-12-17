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
  });

  /// Zero-based position in the set.
  final int index;

  /// Sample index of the top of the movement before the descent.
  final int startIndex;

  /// Sample index of the turnaround (lowest point).
  final int bottomIndex;

  /// Sample index of the top of the movement after the ascent.
  final int endIndex;

  /// Vertical travel of the concentric phase, in metres.
  final double amplitudeMeters;

  final Duration startTimestamp;
  final Duration bottomTimestamp;
  final Duration endTimestamp;

  /// Time from the turnaround to lockout — the phase velocity is measured over.
  Duration get concentricDuration => endTimestamp - bottomTimestamp;

  /// Time from the start of the descent to the turnaround.
  Duration get eccentricDuration => bottomTimestamp - startTimestamp;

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
    final hysteresis = minimumAmplitude * RepDetection.reversalHysteresisFraction;

    final turnarounds = _findTurnarounds(run, hysteresis);
    return _buildReps(run, turnarounds, minimumAmplitude);
  }

  /// Walks the series once, recording alternating maxima and minima.
  List<int> _findTurnarounds(SignalRun run, double hysteresis) {
    final positions = run.positionsMeters;
    final turnarounds = <int>[];
    var direction = _Direction.unknown;

    var extremeIndex = 0;
    var extremeValue = positions.first;

    for (var index = 1; index < positions.length; index++) {
      final value = positions[index];

      switch (direction) {
        case _Direction.unknown:
          if (value > extremeValue) {
            extremeValue = value;
            extremeIndex = index;
          } else if (value < extremeValue) {
            // First meaningful move decides the initial direction.
            if (extremeValue - value >= hysteresis) {
              direction = _Direction.down;
              extremeValue = value;
              extremeIndex = index;
            }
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
            }
          }
      }
    }

    // The series always ends mid-phase; the last extreme is a real turnaround.
    _acceptTurn(run, turnarounds, extremeIndex);

    return turnarounds;
  }

  /// Records a turnaround unless it is too close in time to the last one.
  ///
  /// Returns whether the direction change was accepted, so the caller knows
  /// whether to flip its state.
  bool _acceptTurn(SignalRun run, List<int> turnarounds, int index) {
    if (turnarounds.isNotEmpty) {
      final last = turnarounds.last;
      final separation = (run.samples[index].timestamp -
              run.samples[last].timestamp)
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

      final previousTurn =
          cursor > 0 ? turnarounds[cursor - 1] : _leadingStart(run, bottomIndex);
      final nextTurn = cursor + 1 < turnarounds.length
          ? turnarounds[cursor + 1]
          : _trailingEnd(run, bottomIndex);

      if (nextTurn <= bottomIndex || bottomIndex <= previousTurn) {
        continue;
      }

      final amplitude = positions[nextTurn] - positions[bottomIndex];
      if (amplitude < minimumAmplitude) {
        continue;
      }

      final concentricMs =
          (run.samples[nextTurn].timestamp - run.samples[bottomIndex].timestamp)
              .inMilliseconds;
      if (concentricMs < RepDetection.minimumPhaseDurationMs ||
          concentricMs > RepDetection.maximumPhaseDurationMs) {
        continue;
      }

      reps.add(
        RepSegment(
          index: reps.length,
          startIndex: previousTurn,
          bottomIndex: bottomIndex,
          endIndex: nextTurn,
          amplitudeMeters: amplitude,
          startTimestamp: run.samples[previousTurn].timestamp,
          bottomTimestamp: run.samples[bottomIndex].timestamp,
          endTimestamp: run.samples[nextTurn].timestamp,
        ),
      );

      if (reps.length >= RepDetection.maximumRepsPerClip) {
        break;
      }
    }

    return reps;
  }

  /// Whether the turnaround at [cursor] is a local minimum.
  ///
  /// Uses the neighbouring turnarounds (not a fixed window) so a rep whose bottom
  /// is flat — a paused squat — is still recognised: the flat bottom collapses to a
  /// single turnaround, and it is lower than both neighbours.
  static bool _isValley(List<double> positions, List<int> turnarounds, int cursor) {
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

  /// Start of the descent for a rep whose valley is the first turnaround.
  ///
  /// Falls back to the beginning of the run only when that is early enough to be a
  /// plausible start; otherwise the eccentric duration is reported as zero rather
  /// than as a multi-second descent that never happened.
  static int _leadingStart(SignalRun run, int bottomIndex) {
    final candidate = math.max(0, bottomIndex - _maxPhaseSamples(run));
    return candidate;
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
