import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:lift_judge/features/tracking/domain/analysis/rep_metrics_calculator.dart';
import 'package:lift_judge/features/tracking/domain/analysis/rep_segmentation.dart';

import '../support/signal_fixtures.dart';

void main() {
  const calculator = RepMetricsCalculator();
  const segmenter = AmplitudeRepSegmenter.instance;

  /// One isolated squat, so metrics can be compared with the analytic answer.
  ///
  /// A raised cosine of amplitude `rom` over `2 * halfCycle` seconds has
  ///   mean concentric velocity = rom / halfCycle
  ///   peak concentric velocity = π · rom / (2 · halfCycle)
  /// which is what the assertions below check.
  RunAnalysis analyseSingleSquat({
    double romMeters = 0.6,
    double cycleSeconds = 3.0,
    double frameRate = 30,
    double pauseFraction = 0,
  }) {
    final sampleCount = (cycleSeconds * frameRate).round() + 1;
    final run = buildRun(
      sampleCount: sampleCount,
      frameRate: frameRate,
      positionAt: (index) => pauseFraction == 0
          ? squatPositionAt(index / frameRate, cycleSeconds: cycleSeconds, romMeters: romMeters)
          : pausedSquatPositionAt(
              index / frameRate,
              cycleSeconds: cycleSeconds,
              romMeters: romMeters,
              pauseFraction: pauseFraction,
            ),
    );

    final segments = segmenter.segment(run, minimumAmplitudeMeters: romMeters * 0.3);
    return calculator.compute(run: run, segments: segments);
  }

  group('RepMetricsCalculator velocities', () {
    test('mean concentric velocity is displacement over time', () {
      final analysis = analyseSingleSquat(romMeters: 0.6, cycleSeconds: 3.0);

      expect(analysis.repAnalyses, hasLength(1));
      // 0.6 m climbed in 1.5 s.
      expect(
        analysis.repAnalyses.single.metrics.meanConcentricVelocity,
        closeTo(0.4, 0.02),
      );
    });

    test('peak velocity exceeds mean velocity', () {
      final metrics = analyseSingleSquat().repAnalyses.single.metrics;

      expect(
        metrics.peakConcentricVelocity,
        greaterThan(metrics.meanConcentricVelocity),
      );
    });

    test('peak velocity approximates the analytic maximum', () {
      final metrics = analyseSingleSquat(romMeters: 0.6, cycleSeconds: 3.0).repAnalyses.single.metrics;

      // Analytic peak = π · 0.6 / 3 ≈ 0.628 m/s; a 95th-percentile of the smoothed
      // signal sits just under it.
      expect(metrics.peakConcentricVelocity, closeTo(0.628, 0.07));
    });

    test('a slower rep over the same distance has lower velocity', () {
      final fast = analyseSingleSquat(cycleSeconds: 2.0).repAnalyses.single.metrics;
      final slow = analyseSingleSquat(cycleSeconds: 4.0).repAnalyses.single.metrics;

      expect(
        fast.meanConcentricVelocity,
        greaterThan(slow.meanConcentricVelocity),
      );
    });

    test('a larger ROM over the same time has higher velocity', () {
      final short = analyseSingleSquat(romMeters: 0.3).repAnalyses.single.metrics;
      final deep = analyseSingleSquat(romMeters: 0.6).repAnalyses.single.metrics;

      expect(deep.meanConcentricVelocity, greaterThan(short.meanConcentricVelocity));
    });

    test('reports ROM as the concentric travel', () {
      final metrics = analyseSingleSquat(romMeters: 0.6).repAnalyses.single.metrics;

      expect(metrics.romMeters, closeTo(0.6, 0.02));
    });

    test('reports an eccentric velocity for a controlled descent', () {
      final metrics = analyseSingleSquat().repAnalyses.single.metrics;

      expect(metrics.meanEccentricVelocity, isNotNull);
      expect(metrics.meanEccentricVelocity!, greaterThan(0));
    });
  });

  group('RepMetricsCalculator set structure', () {
    test('computes velocity loss relative to the fastest rep', () {
      // Three reps with descending amplitude: #2 and #3 are slower.
      final run = buildRun(
        sampleCount: 271,
        positionAt: (index) {
          final seconds = index / 30;
          final rep = (seconds / 3).floor().clamp(0, 2);
          final rom = 0.6 - rep * 0.1;
          return squatPositionAt(seconds, cycleSeconds: 3, romMeters: rom);
        },
      );

      final segments = segmenter.segment(run, minimumAmplitudeMeters: 0.15);
      final analysis = calculator.compute(run: run, segments: segments);

      expect(analysis.repAnalyses.length, greaterThanOrEqualTo(3));

      final losses = analysis.repAnalyses
          .map((analysis) => analysis.metrics.velocityLossPercent)
          .toList();

      expect(losses.first, closeTo(0, 0.001), reason: 'fastest rep loses nothing');
      expect(losses[1], greaterThan(losses.first));
      expect(losses.last, greaterThan(losses[1]));
    });

    test('numbers reps contiguously after filtering', () {
      final analysis = analyseSingleSquat();

      expect(analysis.repAnalyses.single.segment.index, 0);
    });

    test('builds a path with one point per sampled frame', () {
      final analysis = analyseSingleSquat();
      final rep = analysis.repAnalyses.single;
      final sampleCount = rep.segment.endIndex - rep.segment.startIndex + 1;

      expect(rep.path, hasLength(sampleCount));
      expect(rep.path.first.timestampSeconds, closeTo(0, 0.001));
    });

    test('path points stay inside normalised video space', () {
      final rep = analyseSingleSquat().repAnalyses.single;

      for (final point in rep.path) {
        expect(point.x, inInclusiveRange(0, 1));
        expect(point.y, inInclusiveRange(0, 1));
      }
    });

    test('discards a rep whose peak velocity is implausible', () {
      // A tracker sliding onto something else: 2.7 m in 0.3 s ≈ 9 m/s.
      final run = buildRun(
        sampleCount: 90,
        positionAt: (index) {
          if (index < 30) {
            return 1.0;
          }
          if (index < 40) {
            return 1.0 - (index - 30) * 0.3;
          }
          return math.min(1, -1.7 + (index - 39) * 0.3);
        },
      );

      final segments = segmenter.segment(run, minimumAmplitudeMeters: 0.2);
      final analysis = calculator.compute(run: run, segments: segments);

      expect(analysis.discardedReps, greaterThan(0));
      expect(analysis.repAnalyses, isEmpty);
    });

    test('returns an empty analysis for no segments', () {
      final run = buildRun(sampleCount: 60, positionAt: (_) => 1.0);
      final analysis = calculator.compute(run: run, segments: const <RepSegment>[]);

      expect(analysis.repAnalyses, isEmpty);
      expect(analysis.discardedReps, 0);
    });
  });

  group('RepMetricsCalculator pause detection', () {
    test('reports a pause at the turnaround', () {
      final analysis = analyseSingleSquat(
        cycleSeconds: 5,
        pauseFraction: 0.2,
      );

      expect(analysis.repAnalyses, hasLength(1));
      expect(
        analysis.repAnalyses.single.metrics.pauseDuration.inMilliseconds,
        greaterThan(500),
      );
    });

    test('reports no pause for a continuous cycle', () {
      final analysis = analyseSingleSquat();

      expect(analysis.repAnalyses.single.metrics.pauseDuration, Duration.zero);
    });
  });

  group('RepMetricsCalculator robustness', () {
    test('does not emit negative velocities for a smooth ascent', () {
      final rep = analyseSingleSquat().repAnalyses.single;

      expect(rep.metrics.meanConcentricVelocity, greaterThan(0));
      expect(rep.metrics.peakConcentricVelocity, greaterThan(0));
    });

    test('survives a 24 fps capture', () {
      final metrics = analyseSingleSquat(frameRate: 24)
          .repAnalyses
          .single
          .metrics;

      expect(metrics.meanConcentricVelocity, closeTo(0.4, 0.05));
    });

    test('peak velocity is finite for every rep', () {
      for (final analysis in <RunAnalysis>[
        analyseSingleSquat(),
        analyseSingleSquat(cycleSeconds: 4),
      ]) {
        final peak = analysis.repAnalyses.single.metrics.peakConcentricVelocity;
        expect(peak.isFinite, isTrue);
        expect(peak, lessThan(double.infinity));
      }
    });
  });
}
