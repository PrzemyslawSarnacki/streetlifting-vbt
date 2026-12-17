import 'dart:math' as math;

import 'package:lift_judge/domain/entities/video_clip.dart';
import 'package:lift_judge/features/tracking/domain/analysis/frame_geometry.dart';
import 'package:lift_judge/features/tracking/domain/analysis/scale_calibration.dart';
import 'package:lift_judge/features/tracking/domain/analysis/tracked_point.dart';
import 'package:lift_judge/features/tracking/domain/analysis/tracking_signal.dart';

/// A geometry that makes the maths checkable by hand: 1080×1920 portrait.
const FrameGeometry portraitGeometry = FrameGeometry(width: 1080, height: 1920);

/// 1 short-edge unit spans 2 m, so a 0.1 m movement is 0.05 units.
const ScaleCalibration twoMetersPerShortEdge = ScaleCalibration(
  metersPerShortEdge: 2.0,
  source: ScaleSource.plate,
  confidence: 0.9,
);

/// Builds a [SignalRun] straight from a position function.
///
/// Bypassing the streaming pipeline is deliberate: segmentation and metrics are
/// pure functions of a position series, so testing them against a synthetic curve
/// isolates the algorithm from decoding, pose and calibration noise. When a test
/// here fails, the bug is in the maths and nowhere else.
SignalRun buildRun({
  required int sampleCount,
  required double Function(int index) positionAt,
  double frameRate = 30,
  TrackedPointSource source = TrackedPointSource.shoulders,
  ScaleCalibration calibration = twoMetersPerShortEdge,
}) {
  final samples = <SignalSample>[];
  final positions = <double>[];

  for (var index = 0; index < sampleCount; index++) {
    final microseconds =
        (index * Duration.microsecondsPerSecond / frameRate).round();
    final position = positionAt(index);
    positions.add(position);
    samples.add(
      SignalSample(
        frameIndex: index,
        timestamp: Duration(microseconds: microseconds),
        positionMeters: position,
        confidence: 0.9,
        source: source,
        normalisedX: 0.5,
        // Reconstructed from metres so the overlay-facing fields stay consistent.
        // Clamped because a synthetic curve may start above the synthetic frame.
        normalisedY: (0.5 -
                position /
                    (calibration.metersPerShortEdge *
                        portraitGeometry.ySpanInShortEdges))
            .clamp(0.0, 1.0),
      ),
    );
  }

  return SignalRun(
    samples: samples,
    positionsMeters: positions,
    velocitiesMps: _centralDifference(positions, frameRate),
    calibration: calibration,
  );
}

List<double> _centralDifference(List<double> positions, double frameRate) {
  final velocities = List<double>.filled(positions.length, 0);
  final dt = 1 / frameRate;
  for (var index = 0; index < positions.length; index++) {
    final previous = math.max(0, index - 1);
    final next = math.min(positions.length - 1, index + 1);
    if (previous == next) {
      continue;
    }
    velocities[index] =
        (positions[next] - positions[previous]) / ((next - previous) * dt);
  }
  return velocities;
}

/// A smooth squat cycle: starts standing, descends, returns.
///
/// One full raised-cosine cycle is exactly one repetition, with the turnaround at
/// the midpoint. `sin`-shaped rather than triangular so the peak velocity is
/// analytically known (`π · rom / cycle`), which lets the metrics tests assert real
/// numbers instead of "greater than zero".
double squatPositionAt(
  double seconds, {
  double cycleSeconds = 3.0,
  double romMeters = 0.6,
  double topMeters = 1.5,
}) {
  final phase = (seconds % cycleSeconds) / cycleSeconds;
  final depth = 0.5 - 0.5 * math.cos(2 * math.pi * phase);
  return topMeters - romMeters * depth;
}

/// Same shape with a hold at the bottom, for pause-detection tests.
double pausedSquatPositionAt(
  double seconds, {
  double cycleSeconds = 5.0,
  double romMeters = 0.6,
  double topMeters = 1.5,
  double pauseFraction = 0.2,
}) {
  final phase = (seconds % cycleSeconds) / cycleSeconds;
  final half = (1 - pauseFraction) / 2;

  if (phase < half) {
    final local = phase / half;
    return topMeters - romMeters * (0.5 - 0.5 * math.cos(math.pi * local));
  }
  if (phase < half + pauseFraction) {
    return topMeters - romMeters;
  }
  final local = (phase - half - pauseFraction) / half;
  return topMeters - romMeters * (0.5 + 0.5 * math.cos(math.pi * local));
}

/// Deterministic pseudo-noise so tests never flake.
double noiseAt(int index, {double amplitude = 0.01}) {
  final value = math.sin(index * 12.9898) * 43758.5453;
  return (value - value.floorToDouble() - 0.5) * 2 * amplitude;
}

/// A clip fixture with explicit dimensions.
VideoClip buildVideoClip({
  int width = 1080,
  int height = 1920,
  double frameRate = 30,
  Duration duration = const Duration(seconds: 10),
}) {
  return VideoClip(
    id: 'clip-1',
    relativePath: 'videos/2026/12/03/20261203--181500--clip1.mp4',
    source: ClipSource.camera,
    recordedAt: DateTime.utc(2026, 12, 3, 18, 15),
    duration: duration,
    width: width,
    height: height,
    frameRate: frameRate,
  );
}
