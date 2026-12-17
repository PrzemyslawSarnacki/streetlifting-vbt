import 'tracking_signal.dart';

/// One sample of the tracked-point motion, ready for charting.
///
/// [timestamp] is relative to the start of the trimmed clip, matching
/// [Rep.startOffset] and the player timeline. [positionMeters] grows upward
/// (the same sign convention as the velocity signal), and [velocityMps] is the
/// smoothed metres-per-second reading.
class MotionSample {
  const MotionSample({
    required this.timestamp,
    required this.positionMeters,
    required this.velocityMps,
  });

  final Duration timestamp;
  final double positionMeters;
  final double velocityMps;

  MotionSample shiftedBy(Duration delta) => MotionSample(
    timestamp: timestamp - delta,
    positionMeters: positionMeters,
    velocityMps: velocityMps,
  );
}

/// Builds the chart series from a segmented [SignalRun].
abstract final class MotionSeriesBuilder {
  /// Default cap on retained samples.
  ///
  /// 1200 points is far more than a phone-width chart can resolve, and keeps a
  /// long set's series from bloating the in-memory result.
  static const int defaultMaximumSamples = 1200;

  static List<MotionSample> build({
    required SignalRun run,
    required Duration trimStart,
    int maximumSamples = defaultMaximumSamples,
  }) {
    if (run.isEmpty) {
      return const <MotionSample>[];
    }

    final samples = <MotionSample>[];
    for (var index = 0; index < run.samples.length; index++) {
      final sample = run.samples[index];
      final relative = sample.timestamp - trimStart;
      samples.add(
        MotionSample(
          timestamp: relative.isNegative ? Duration.zero : relative,
          positionMeters: run.positionsMeters[index],
          velocityMps: run.velocitiesMps[index],
        ),
      );
    }

    return _decimate(samples, maximumSamples);
  }

  static List<MotionSample> _decimate(
    List<MotionSample> samples,
    int maximum,
  ) {
    if (maximum <= 1 || samples.length <= maximum) {
      return List<MotionSample>.unmodifiable(samples);
    }
    final step = (samples.length - 1) / (maximum - 1);
    final result = <MotionSample>[];
    var lastIndex = -1;
    for (var index = 0; index < maximum; index++) {
      final source = (index * step).round().clamp(0, samples.length - 1);
      if (source == lastIndex) {
        continue;
      }
      lastIndex = source;
      result.add(samples[source]);
    }
    return List<MotionSample>.unmodifiable(result);
  }
}
