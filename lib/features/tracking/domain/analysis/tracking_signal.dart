import 'dart:math' as math;

import '../../../../core/constants/tracking_constants.dart';
import 'frame_geometry.dart';
import 'scale_calibration.dart';
import 'tracked_point.dart';

/// One raw tracking sample, already converted into analysis space.
///
/// [positionMeters] is the aspect-corrected vertical position with **up positive**.
/// Flipping the sign once, here, means no downstream algorithm has to remember
/// that image space grows downwards — the classic source of sign errors that turn a
/// squat into a negative velocity.
class SignalSample {
  const SignalSample({
    required this.frameIndex,
    required this.timestamp,
    required this.positionMeters,
    required this.confidence,
    required this.source,
    required this.normalisedX,
    required this.normalisedY,
  });

  /// Index of the source frame in the sampled stream.
  final int frameIndex;

  final Duration timestamp;

  /// Vertical position in metres, relative to the frame top. Only differences are
  /// meaningful; the absolute origin is arbitrary.
  final double positionMeters;

  final double confidence;
  final TrackedPointSource source;

  /// Original normalised coordinates, retained so the overlay can draw the path
  /// in video space without re-running the tracker.
  final double normalisedX;
  final double normalisedY;
}

/// A contiguous stretch of samples sharing one tracking source and no long gaps.
///
/// ## Why runs exist
///
/// Two independent failure modes corrupt a position series:
///
/// * **Source switches** — a plate point and a shoulder point have different
///   offsets, so joining them injects a fake displacement.
/// * **Time gaps** — a dropped frame or an athlete leaving shot makes the
///   derivative across the gap meaningless.
///
/// Both are handled by cutting the series into runs and requiring every rep to fit
/// *inside* one run. A rep that spans a cut is dropped instead of being reported
/// with a fabricated velocity, and the smoothing filter never averages across a
/// discontinuity.
class SignalRun {
  SignalRun({
    required this.samples,
    required this.positionsMeters,
    required this.velocitiesMps,
    required this.calibration,
  });

  /// Samples belonging to this run, in time order.
  final List<SignalSample> samples;

  /// Smoothed position per sample (metres).
  final List<double> positionsMeters;

  /// Smoothed velocity per sample (metres per second, up positive).
  final List<double> velocitiesMps;

  final ScaleCalibration calibration;

  int get length => samples.length;

  bool get isEmpty => samples.isEmpty;

  TrackedPointSource get source =>
      samples.isEmpty ? TrackedPointSource.hips : samples.first.source;

  Duration get startTimestamp =>
      samples.isEmpty ? Duration.zero : samples.first.timestamp;

  Duration get endTimestamp =>
      samples.isEmpty ? Duration.zero : samples.last.timestamp;

  Duration get duration => endTimestamp - startTimestamp;

  /// Average sample rate (fps) actually achieved in this run.
  double get frameRate {
    final seconds = duration.inMicroseconds / Duration.microsecondsPerSecond;
    if (seconds <= 0 || length < 2) {
      return 0;
    }
    return (length - 1) / seconds;
  }

  /// Whether this run is long enough to contain a rep at all.
  bool get isUsableForAnalysis =>
      length >= LandmarkTracking.minimumFramesForSignal * 2;

  /// Mean confidence across the run.
  double get meanConfidence {
    if (samples.isEmpty) {
      return 0;
    }
    var total = 0.0;
    for (final sample in samples) {
      total += sample.confidence;
    }
    return total / samples.length;
  }

  /// Whether the run holds enough samples for the requested index window.
  bool containsRange(int startIndex, int endIndex) =>
      startIndex >= 0 && endIndex < length && endIndex >= startIndex;
}

/// The full position/velocity series for one clip, split into usable runs.
class TrackingSignal {
  const TrackingSignal({
    required this.runs,
    required this.geometry,
    required this.calibration,
    required this.totalSamples,
  });

  final List<SignalRun> runs;
  final FrameGeometry geometry;
  final ScaleCalibration calibration;

  /// Number of frames that produced a tracked point (before run splitting).
  final int totalSamples;

  /// Runs that are long enough to analyse.
  Iterable<SignalRun> get analysableRuns =>
      runs.where((run) => run.isUsableForAnalysis);

  bool get hasAnalysableRun => analysableRuns.isNotEmpty;

  double get coverage {
    if (totalSamples <= 0) {
      return 0;
    }
    final covered = runs.fold<int>(0, (sum, run) => sum + run.length);
    return covered / totalSamples;
  }

  TrackedPointSource? get dominantSource {
    if (runs.isEmpty) {
      return null;
    }
    var best = runs.first;
    for (final run in runs) {
      if (run.length > best.length) {
        best = run;
      }
    }
    return best.source;
  }

  /// Builds the signal from raw samples.
  ///
  /// Returns `null` when there is nothing to work with (no samples, no usable
  /// calibration, or no run long enough). Callers surface that as an actionable
  /// message rather than as zero-valued metrics: "0.00 m/s" and "could not
  /// measure" must never look the same.
  static TrackingSignal? build({
    required List<SignalSample> samples,
    required FrameGeometry geometry,
    required ScaleCalibration calibration,
  }) {
    if (samples.isEmpty || !calibration.isUsable) {
      return null;
    }

    final ordered = List<SignalSample>.of(samples)
      ..sort((a, b) => a.timestamp.compareTo(b.timestamp));

    final runs = <SignalRun>[];
    var current = <SignalSample>[];

    for (final sample in ordered) {
      if (current.isNotEmpty) {
        final previous = current.last;
        final gapMs = (sample.timestamp - previous.timestamp).inMilliseconds;
        final sourceChanged = sample.source != previous.source;
        if (sourceChanged || gapMs > SignalProcessing.maximumSampleGapMs) {
          _appendRun(runs, current, calibration);
          current = <SignalSample>[];
        }
      }
      current.add(sample);
    }
    if (current.isNotEmpty) {
      _appendRun(runs, current, calibration);
    }

    if (runs.isEmpty) {
      return null;
    }

    return TrackingSignal(
      runs: runs,
      geometry: geometry,
      calibration: calibration,
      totalSamples: ordered.length,
    );
  }

  static void _appendRun(
    List<SignalRun> runs,
    List<SignalSample> samples,
    ScaleCalibration calibration,
  ) {
    if (samples.length < LandmarkTracking.minimumFramesForSignal) {
      return;
    }

    final smoothed = _smoothPositions(samples);
    final velocities = _smoothVelocities(
      smoothed,
      samples.map((sample) => sample.timestamp).toList(),
    );

    runs.add(
      SignalRun(
        samples: List<SignalSample>.unmodifiable(samples),
        positionsMeters: smoothed,
        velocitiesMps: velocities,
        calibration: calibration,
      ),
    );
  }

  /// Centred moving average with a shrinking window at the edges.
  ///
  /// Edge handling matters: padding with the first value would create a flat spot
  /// at the start and end of every run, and those are precisely the frames where
  /// the athlete is at lockout and a rep boundary is decided.
  static List<double> _smoothPositions(List<SignalSample> samples) {
    final halfWidth = SignalProcessing.smoothingHalfWidth;
    final values = samples.map((sample) => sample.positionMeters).toList();
    final result = List<double>.filled(values.length, 0);

    for (var index = 0; index < values.length; index++) {
      final from = math.max(0, index - halfWidth);
      final to = math.min(values.length - 1, index + halfWidth);
      var total = 0.0;
      for (var cursor = from; cursor <= to; cursor++) {
        total += values[cursor];
      }
      result[index] = total / (to - from + 1);
    }
    return result;
  }

  /// Centred-difference derivative followed by a second smoothing pass.
  ///
  /// A derivative amplifies jitter, so velocity is never taken from raw positions.
  /// The centred difference is used instead of a forward difference because a
  /// forward difference is biased half a sample into the future, which shifts the
  /// measured peak away from the actual moment of maximum bar speed.
  static List<double> _smoothVelocities(
    List<double> positions,
    List<Duration> timestamps,
  ) {
    final halfWidth = SignalProcessing.velocitySmoothingHalfWidth;
    final raw = List<double>.filled(positions.length, 0);

    for (var index = 0; index < positions.length; index++) {
      final previous = math.max(0, index - 1);
      final next = math.min(positions.length - 1, index + 1);
      if (previous == next) {
        raw[index] = 0;
        continue;
      }
      final seconds = (timestamps[next] - timestamps[previous]).inMicroseconds /
          Duration.microsecondsPerSecond;
      if (seconds <= 0) {
        raw[index] = 0;
        continue;
      }
      raw[index] = (positions[next] - positions[previous]) / seconds;
    }

    final smoothed = List<double>.filled(raw.length, 0);
    for (var index = 0; index < raw.length; index++) {
      final from = math.max(0, index - halfWidth);
      final to = math.min(raw.length - 1, index + halfWidth);
      var total = 0.0;
      for (var cursor = from; cursor <= to; cursor++) {
        total += raw[cursor];
      }
      smoothed[index] = total / (to - from + 1);
    }
    return smoothed;
  }
}

/// Accumulates [SignalSample]s from a [TrackedPoint], applying the geometry and
/// calibration exactly once.
///
/// Kept as a separate collaborator so the conversion (normalised → short-edge →
/// metres, with the up-positive flip) is written once and unit-tested in one
/// place, instead of being repeated in the pipeline and the overlay.
class SignalSampleBuilder {
  const SignalSampleBuilder({
    required this.geometry,
    required this.calibration,
  });

  final FrameGeometry geometry;
  final ScaleCalibration calibration;

  /// Converts a tracked point into a sample, or `null` when it cannot be trusted.
  SignalSample? build({
    required TrackedPoint point,
    required int frameIndex,
    required Duration timestamp,
  }) {
    if (!point.isReliable) {
      return null;
    }

    // Image y grows downwards; negate so that "up" is positive.
    final verticalInShortEdges = -geometry.vertical(point.y);
    final positionMeters = calibration.toMeters(verticalInShortEdges);

    if (!positionMeters.isFinite) {
      return null;
    }

    return SignalSample(
      frameIndex: frameIndex,
      timestamp: timestamp,
      positionMeters: positionMeters,
      confidence: point.confidence,
      source: point.source,
      normalisedX: point.x,
      normalisedY: point.y,
    );
  }
}
