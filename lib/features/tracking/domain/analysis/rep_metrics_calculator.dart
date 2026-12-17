import 'dart:math' as math;

import '../../../../core/constants/tracking_constants.dart';
import '../../../../domain/entities/metrics.dart';
import '../../../../domain/entities/rep.dart';
import 'rep_segmentation.dart';
import 'tracking_signal.dart';

/// The kinematics and path for one detected rep.
class RepAnalysis {
  const RepAnalysis({
    required this.segment,
    required this.metrics,
    required this.path,
  });

  final RepSegment segment;
  final Metrics metrics;

  /// Sampled positions in **video-normalised** space, ready for the overlay.
  final List<BarPathPoint> path;
}

/// Result of analysing every rep in a run.
class RunAnalysis {
  const RunAnalysis({
    required this.repAnalyses,
    required this.discardedReps,
  });

  final List<RepAnalysis> repAnalyses;

  /// Reps rejected because their measured peak velocity was physically
  /// implausible — a tracking glitch rather than a very fast lifter.
  final int discardedReps;

  bool get isEmpty => repAnalyses.isEmpty;
}

/// Turns segments into velocities, ranges of motion, pauses and paths.
///
/// ## Definitions used (and why)
///
/// * **Mean concentric velocity (MCV)** = concentric displacement ÷ concentric
///   duration. This is the VBT definition and it is deliberately *not* the mean of
///   per-sample velocities: the two differ whenever sampling is uneven, and only
///   displacement-over-time is reproducible across devices.
/// * **Peak velocity** = a high percentile (95th) of the smoothed velocity samples
///   inside the concentric phase, not the raw maximum. A single misdetected
///   landmark otherwise defines the peak, and every velocity-loss comparison
///   downstream is made against it.
/// * **ROM** = vertical travel of the concentric phase. Eccentric travel is
///   reported separately through [Metrics.meanEccentricVelocity] so a lifter who
///   descends deeper than they stand up is not credited with the difference.
/// * **Pause** = the longest continuous stretch around the turnaround during which
///   the tracked point is effectively stationary.
class RepMetricsCalculator {
  const RepMetricsCalculator();

  /// Computes metrics for every segment in [segments].
  RunAnalysis compute({
    required SignalRun run,
    required List<RepSegment> segments,
  }) {
    if (segments.isEmpty) {
      return const RunAnalysis(repAnalyses: <RepAnalysis>[], discardedReps: 0);
    }

    final raw = <_RawRep>[];
    var discarded = 0;

    for (final segment in segments) {
      final measured = _measure(run, segment);
      if (measured == null) {
        continue;
      }
      if (measured.peakVelocity > VelocityEstimation.maximumPlausibleVelocity) {
        // A keypoint teleport, not a lift. Reporting it would corrupt the set's
        // velocity loss, so it is dropped and counted.
        discarded++;
        continue;
      }
      raw.add(measured);
    }

    if (raw.isEmpty) {
      return RunAnalysis(repAnalyses: const <RepAnalysis>[], discardedReps: discarded);
    }

    var fastest = 0.0;
    for (final rep in raw) {
      fastest = math.max(fastest, rep.meanVelocity);
    }

    final analyses = <RepAnalysis>[];
    for (var index = 0; index < raw.length; index++) {
      final rep = raw[index];
      final loss = fastest <= 0 ? 0.0 : (fastest - rep.meanVelocity) / fastest;

      analyses.add(
        RepAnalysis(
          segment: _reindexed(rep.segment, index),
          metrics: Metrics(
            meanConcentricVelocity: rep.meanVelocity,
            peakConcentricVelocity: rep.peakVelocity,
            meanEccentricVelocity: rep.eccentricVelocity,
            romMeters: rep.romMeters,
            concentricDuration: rep.segment.concentricDuration,
            eccentricDuration: rep.segment.eccentricDuration,
            pauseDuration: rep.pause,
            velocityLossPercent: loss.clamp(0.0, 1.0),
          ),
          path: rep.path,
        ),
      );
    }

    return RunAnalysis(repAnalyses: analyses, discardedReps: discarded);
  }

  /// Re-indexes a segment so the reported rep numbers are contiguous after
  /// filtering. Kept explicit rather than mutating a `final` field.
  static RepSegment _reindexed(RepSegment segment, int index) => RepSegment(
    index: index,
    startIndex: segment.startIndex,
    bottomIndex: segment.bottomIndex,
    endIndex: segment.endIndex,
    amplitudeMeters: segment.amplitudeMeters,
    startTimestamp: segment.startTimestamp,
    bottomTimestamp: segment.bottomTimestamp,
    endTimestamp: segment.endTimestamp,
    arrivalIndex: segment.arrivalIndex,
    arrivalTimestamp: segment.arrivalTimestamp,
    isCutShort: segment.isCutShort,
    isBottomUnseen: segment.isBottomUnseen,
  );

  _RawRep? _measure(SignalRun run, RepSegment segment) {
    if (!run.containsRange(segment.bottomIndex, segment.endIndex) ||
        segment.endIndex <= segment.bottomIndex) {
      return null;
    }

    final positions = run.positionsMeters;
    final velocities = run.velocitiesMps;

    final concentricSeconds =
        segment.concentricDuration.inMicroseconds / Duration.microsecondsPerSecond;
    if (concentricSeconds <= 0) {
      return null;
    }

    final displacement = positions[segment.endIndex] - positions[segment.bottomIndex];
    if (displacement <= 0) {
      return null;
    }

    final meanVelocity = displacement / concentricSeconds;

    final eccentricSeconds =
        segment.eccentricDuration.inMicroseconds / Duration.microsecondsPerSecond;
    // The eccentric phase travels *down*: in up-positive space that is a negative
    // displacement from the start of the rep to the turnaround.
    final eccentricDisplacement =
        positions[segment.arrivalIndex] - positions[segment.startIndex];
    final eccentricVelocity = eccentricSeconds > 0 && eccentricDisplacement < 0
        ? eccentricDisplacement.abs() / eccentricSeconds
        : null;

    return _RawRep(
      segment: segment,
      meanVelocity: meanVelocity,
      peakVelocity: _peakVelocity(velocities, segment.bottomIndex, segment.endIndex),
      eccentricVelocity: eccentricVelocity,
      // Bottom to top, including the few millimetres trimmed off the phase ends.
      romMeters: segment.amplitudeMeters,
      pause: _pauseDuration(run, segment),
      path: _buildPath(run, segment),
    );
  }

  /// High percentile of the smoothed velocity inside the concentric phase.
  ///
  /// Velocity is signed with "up" positive, and a concentric phase is upward, so
  /// only positive samples are considered; a negative sample in that window is a
  /// brief reversal (a grind, a wobble) and must not define the peak magnitude.
  static double _peakVelocity(
    List<double> velocities,
    int fromIndex,
    int toIndex,
  ) {
    final window = <double>[];
    for (var index = fromIndex; index <= toIndex && index < velocities.length; index++) {
      if (velocities[index] > 0) {
        window.add(velocities[index]);
      }
    }
    if (window.isEmpty) {
      return 0;
    }
    window.sort();
    final position = ((window.length - 1) * VelocityEstimation.peakPercentile).round();
    return window[position.clamp(0, window.length - 1)];
  }

  /// Longest stationary stretch containing the turnaround.
  ///
  /// Grows outwards from the bottom while the tracked point is effectively still.
  /// That captures both a deliberate pause squat (stopped at the bottom) and a
  /// soft touch-and-go (a short hold), without needing to know which the athlete
  /// intended.
  static Duration _pauseDuration(SignalRun run, RepSegment segment) {
    final velocities = run.velocitiesMps;
    final samples = run.samples;
    if (velocities.isEmpty) {
      return Duration.zero;
    }

    var start = segment.bottomIndex;
    var end = segment.bottomIndex;

    while (start > segment.startIndex &&
        velocities[start - 1].abs() < VelocityEstimation.stationaryVelocity) {
      start--;
    }
    while (end < segment.endIndex &&
        velocities[end + 1].abs() < VelocityEstimation.stationaryVelocity) {
      end++;
    }

    if (start == end) {
      return Duration.zero;
    }

    final duration = samples[end].timestamp - samples[start].timestamp;
    return duration.inMilliseconds >= VelocityEstimation.minimumPauseMs
        ? duration
        : Duration.zero;
  }

  /// Samples the path between the two extremes of the rep.
  ///
  /// Positions are kept in **normalised video space** (not metres) because the
  /// overlay draws directly on top of the video: converting to metres and back
  /// would only introduce rounding, and normalised coordinates survive being
  /// stored and re-rendered on a different screen size.
  static List<BarPathPoint> _buildPath(SignalRun run, RepSegment segment) {
    final points = <BarPathPoint>[];
    final origin = segment.startTimestamp;

    for (var index = segment.startIndex; index <= segment.endIndex; index++) {
      if (index >= run.samples.length) {
        break;
      }
      final sample = run.samples[index];
      points.add(
        BarPathPoint(
          x: sample.normalisedX,
          y: sample.normalisedY,
          timestampSeconds:
              (sample.timestamp - origin).inMicroseconds /
              Duration.microsecondsPerSecond,
        ),
      );
    }
    return points;
  }
}

/// Intermediate value holder; keeps [_measure] readable.
class _RawRep {
  const _RawRep({
    required this.segment,
    required this.meanVelocity,
    required this.peakVelocity,
    required this.eccentricVelocity,
    required this.romMeters,
    required this.pause,
    required this.path,
  });

  final RepSegment segment;
  final double meanVelocity;
  final double peakVelocity;
  final double? eccentricVelocity;
  final double romMeters;
  final Duration pause;
  final List<BarPathPoint> path;
}
