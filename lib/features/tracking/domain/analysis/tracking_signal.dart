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

  /// Number of analysed frames, or of tracked points when that is unknown.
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
    int? frameCount,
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
      totalSamples: frameCount ?? ordered.length,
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

    final (smoothed, velocities) = _localFit(samples);

    runs.add(
      SignalRun(
        samples: List<SignalSample>.unmodifiable(samples),
        positionsMeters: smoothed,
        velocitiesMps: velocities,
        calibration: calibration,
      ),
    );
  }

  /// Position and velocity from a quadratic fitted around every sample.
  ///
  /// A moving average pulls every peak and valley inwards, which shortens the range of
  /// motion and lowers peak velocity — most of all at 30 fps. A local quadratic follows a
  /// turnaround instead of flattening it, and its slope *is* the velocity, so nothing has
  /// to be differentiated and smoothed a second time. It works on timestamps, so a few
  /// missing frames do not bend the curve.
  ///
  /// The second pass lowers the weight of samples far from the first fit: one frame where
  /// the detector latched onto the wrong ring should not appear as bar speed.
  static (List<double>, List<double>) _localFit(List<SignalSample> samples) {
    final times = <double>[
      for (final sample in samples)
        sample.timestamp.inMicroseconds / Duration.microsecondsPerSecond,
    ];
    final values = <double>[for (final sample in samples) sample.positionMeters];
    final weights = List<double>.filled(values.length, 1);
    var positions = values;
    var velocities = List<double>.filled(values.length, 0);

    for (var pass = 0; pass < 2; pass++) {
      final nextPositions = List<double>.filled(values.length, 0);
      final nextVelocities = List<double>.filled(values.length, 0);
      for (var i = 0; i < values.length; i++) {
        final fit = _quadraticAt(times, values, weights, i);
        nextPositions[i] = fit.$1;
        nextVelocities[i] = fit.$2;
      }
      positions = nextPositions;
      velocities = nextVelocities;

      final residuals = <double>[
        for (var i = 0; i < values.length; i++) (values[i] - positions[i]).abs(),
      ];
      final sorted = List<double>.of(residuals)..sort();
      final limit = math.max(
        6 * sorted[sorted.length ~/ 2],
        SignalProcessing.outlierFloorMeters,
      );
      for (var i = 0; i < values.length; i++) {
        final u = residuals[i] / limit;
        weights[i] = u >= 1 ? 0.01 : math.pow(1 - u * u, 2).toDouble();
      }
    }
    return (positions, velocities);
  }

  static (double, double) _quadraticAt(
    List<double> times,
    List<double> values,
    List<double> weights,
    int index,
  ) {
    const half = SignalProcessing.fitHalfWindowSeconds;
    var from = index;
    var to = index;
    while (from > 0 && times[index] - times[from - 1] <= half) {
      from--;
    }
    while (to < times.length - 1 && times[to + 1] - times[index] <= half) {
      to++;
    }
    // Sparse stretches still need enough points for a parabola.
    while (to - from < 4 && (from > 0 || to < times.length - 1)) {
      if (from > 0) from--;
      if (to < times.length - 1) to++;
    }

    // Normal equations for value = p + v·t + q·t², centred on the sample.
    var s0 = 0.0, s1 = 0.0, s2 = 0.0, s3 = 0.0, s4 = 0.0;
    var y0 = 0.0, y1 = 0.0, y2 = 0.0;
    final span = math.max(half, math.max(times[index] - times[from], times[to] - times[index]));
    for (var i = from; i <= to; i++) {
      final t = times[i] - times[index];
      final u = t / (span * 1.15);
      final w = weights[i] * (1 - u * u);
      final t2 = t * t;
      s0 += w;
      s1 += w * t;
      s2 += w * t2;
      s3 += w * t2 * t;
      s4 += w * t2 * t2;
      y0 += w * values[i];
      y1 += w * values[i] * t;
      y2 += w * values[i] * t2;
    }
    final determinant =
        s0 * (s2 * s4 - s3 * s3) - s1 * (s1 * s4 - s3 * s2) + s2 * (s1 * s3 - s2 * s2);
    if (determinant.abs() < 1e-14) {
      final slope = s0 * s2 - s1 * s1;
      if (slope.abs() < 1e-12) {
        return (values[index], 0);
      }
      return ((y0 * s2 - y1 * s1) / slope, (s0 * y1 - s1 * y0) / slope);
    }
    final p =
        (y0 * (s2 * s4 - s3 * s3) - s1 * (y1 * s4 - s3 * y2) + s2 * (y1 * s3 - s2 * y2)) /
        determinant;
    final v =
        (s0 * (y1 * s4 - y2 * s3) - y0 * (s1 * s4 - s3 * s2) + s2 * (s1 * y2 - y1 * s2)) /
        determinant;
    return (p, v);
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
  ///
  /// [cameraOffsetY] is how far the camera has shifted the picture (short-edge units) and
  /// is removed from the measurement, but not from the overlay coordinates.
  SignalSample? build({
    required TrackedPoint point,
    required int frameIndex,
    required Duration timestamp,
    double cameraOffsetY = 0,
  }) {
    if (!point.isReliable) {
      return null;
    }

    // Image y grows downwards; negate so that "up" is positive.
    final positionMeters = -calibration.heightToMeters(
      geometry.vertical(point.y) - cameraOffsetY,
    );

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
