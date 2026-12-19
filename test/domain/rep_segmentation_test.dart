import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:lift_judge/core/constants/tracking_constants.dart';
import 'package:lift_judge/features/tracking/domain/analysis/rep_segmentation.dart';

import '../support/signal_fixtures.dart';

void main() {
  const segmenter = AmplitudeRepSegmenter.instance;

  /// 1 rep per 3 s, 3 reps, 30 fps.
  List<RepSegment> segmentSquats({
    int reps = 3,
    double cycleSeconds = 3.0,
    double romMeters = 0.6,
    double minimumAmplitude = 0.2,
    double noiseAmplitude = 0,
    double frameRate = 30,
  }) {
    final sampleCount = (reps * cycleSeconds * frameRate).round();
    final run = buildRun(
      sampleCount: sampleCount,
      frameRate: frameRate,
      positionAt: (index) =>
          squatPositionAt(
            index / frameRate,
            cycleSeconds: cycleSeconds,
            romMeters: romMeters,
          ) +
          noiseAt(index, amplitude: noiseAmplitude),
    );
    return segmenter.segment(run, minimumAmplitudeMeters: minimumAmplitude);
  }

  group('AmplitudeRepSegmenter', () {
    test('detects one rep per cycle', () {
      final reps = segmentSquats(reps: 3);

      expect(reps, hasLength(3));
    });

    test('numbers reps contiguously from zero', () {
      final reps = segmentSquats(reps: 3);

      expect(reps.map((rep) => rep.index).toList(), <int>[0, 1, 2]);
    });

    test('measures the concentric amplitude, not the eccentric one', () {
      final reps = segmentSquats(reps: 1, romMeters: 0.6);

      expect(reps.single.amplitudeMeters, closeTo(0.6, 0.01));
    });

    test('places each rep on its own cycle', () {
      final reps = segmentSquats(reps: 3, cycleSeconds: 3);

      // Cycle midpoints are at 1.5 s, 4.5 s and 7.5 s.
      expect(reps[0].bottomTimestamp.inMilliseconds, closeTo(1500, 60));
      expect(reps[1].bottomTimestamp.inMilliseconds, closeTo(4500, 60));
      expect(reps[2].bottomTimestamp.inMilliseconds, closeTo(7500, 60));
    });

    test('reports an eccentric phase and a concentric phase per rep', () {
      final rep = segmentSquats(reps: 1).single;

      expect(rep.eccentricDuration.inMilliseconds, greaterThan(1000));
      expect(rep.concentricDuration.inMilliseconds, greaterThan(1000));
      expect(rep.startIndex, lessThan(rep.bottomIndex));
      expect(rep.bottomIndex, lessThan(rep.endIndex));
    });

    test('ignores jitter at the turnaround', () {
      // Quarter of the hysteresis band: should never create a phantom reversal.
      final clean = segmentSquats(reps: 3);
      final noisy = segmentSquats(reps: 3, noiseAmplitude: 0.01);

      expect(noisy, hasLength(clean.length));
      expect(
        noisy.first.bottomTimestamp.inMilliseconds,
        closeTo(clean.first.bottomTimestamp.inMilliseconds, 100),
      );
    });

    test('rejects movement below the amplitude floor', () {
      // 0.05 m travel with a 0.2 m threshold is postural sway, not a rep.
      final reps = segmentSquats(
        reps: 3,
        romMeters: 0.05,
        minimumAmplitude: 0.2,
      );

      expect(reps, isEmpty);
    });

    test('rejects a single fast spike', () {
      // One 40 ms jump: shorter than the minimum phase duration.
      final run = buildRun(
        sampleCount: 60,
        positionAt: (index) => index == 30 ? 1.0 : 0.0,
      );

      final reps = segmenter.segment(run, minimumAmplitudeMeters: 0.1);

      expect(reps, isEmpty);
      expect(RepDetection.minimumPhaseDurationMs, greaterThan(40));
    });

    test('finds nothing in a completely flat signal', () {
      final run = buildRun(sampleCount: 120, positionAt: (_) => 1.0);

      expect(segmenter.segment(run, minimumAmplitudeMeters: 0.1), isEmpty);
    });

    test('tolerates a variable frame rate', () {
      // 24 fps instead of 30: same physical movement, coarser sampling.
      final reps = segmentSquats(reps: 2, frameRate: 24);

      expect(reps, hasLength(2));
    });

    test('merges a slow grind into one phase rather than several', () {
      // A 6 s cycle: much slower than normal, but still one rep per cycle.
      final reps = segmentSquats(reps: 1, cycleSeconds: 6);

      expect(reps, hasLength(1));
      expect(reps.single.concentricDuration.inMilliseconds, greaterThan(2500));
    });

    test('drops a phase longer than the maximum', () {
      // 15 s per phase far exceeds the 8 s limit.
      final reps = segmentSquats(reps: 1, cycleSeconds: 30);

      expect(reps, isEmpty);
    });

    test('does not count standing still as part of the rep', () {
      // 2 s standing, one 3 s squat, 2 s standing.
      final run = buildRun(
        sampleCount: 210,
        positionAt: (index) {
          final seconds = index / 30 - 2;
          return seconds < 0 || seconds > 3 ? 1.5 : squatPositionAt(seconds);
        },
      );
      final rep = segmenter.segment(run, minimumAmplitudeMeters: 0.2).single;

      expect(rep.startTimestamp.inMilliseconds, closeTo(2000, 150));
      expect(rep.endTimestamp.inMilliseconds, closeTo(5000, 150));
      expect(rep.isPartial, isFalse);
    });

    test('finds a first rep that starts from the floor', () {
      // Deadlift: 1 s still on the floor, then a 1.5 s pull.
      final run = buildRun(
        sampleCount: 90,
        positionAt: (index) {
          final seconds = index / 30 - 1;
          if (seconds < 0) return 0.2;
          if (seconds > 1.5) return 0.8;
          return squatPositionAt(1.5 + seconds, topMeters: 0.8);
        },
      );
      final rep = segmenter.segment(run, minimumAmplitudeMeters: 0.2).single;

      expect(rep.amplitudeMeters, closeTo(0.6, 0.01));
      expect(rep.isBottomUnseen, isFalse);
    });

    test('counts a grind that sinks on the way up as one rep', () {
      final run = buildRun(
        sampleCount: 181,
        positionAt: (index) =>
            squatPositionAt(index / 30.0001, cycleSeconds: 6) -
            (index > 125 && index < 150
                ? 0.2 * math.sin(math.pi * (index - 125) / 25)
                : 0),
      );

      expect(segmenter.segment(run, minimumAmplitudeMeters: 0.1), hasLength(1));
    });

    test('marks a rep whose bottom was never seen', () {
      final run = buildRun(
        sampleCount: 50,
        positionAt: (index) =>
            squatPositionAt((1.6 + index / 30).clamp(0, 2.99)),
      );
      final reps = segmenter.segment(run, minimumAmplitudeMeters: 0.2);

      expect(reps.every((rep) => rep.isBottomUnseen), isTrue);
    });

    test('respects the maximum rep cap', () {
      final reps = segmentSquats(reps: RepDetection.maximumRepsPerClip + 10);

      expect(reps.length, lessThanOrEqualTo(RepDetection.maximumRepsPerClip));
    });
  });

  group('AmplitudeRepSegmenter edge cases', () {
    test('returns nothing for a run shorter than two phases', () {
      final run = buildRun(sampleCount: 4, positionAt: (index) => index * 0.1);

      expect(segmenter.segment(run, minimumAmplitudeMeters: 0.1), isEmpty);
    });

    test('uses the highest absolute amplitude floor', () {
      // Passing a tiny threshold must still respect the global minimum.
      final reps = segmentSquats(
        reps: 3,
        romMeters: 0.02,
        minimumAmplitude: 0.001,
      );

      expect(reps, isEmpty);
    });
  });

  group('AmplitudeRepSegmenter on a lift that starts at the bottom', () {
    test('finds a deadlift pull after a long wait on the floor', () {
      // 15 s bent over the bar: it rocks a centimetre either way, and its lowest
      // point comes early, at 2 s. Then one 0.55 m pull, a hold, and the lowering.
      double floor(double t) =>
          0.01 * math.sin(2 * math.pi * t) -
          0.02 * math.max(0, 1 - (t - 2).abs() / 0.5);
      double smooth(double x) => x * x * (3 - 2 * x);
      final run = buildRun(
        sampleCount: 600,
        positionAt: (index) {
          final t = index / 30;
          if (t < 15) return floor(t);
          if (t < 16.2) return 0.55 * smooth((t - 15) / 1.2);
          if (t < 17.2) return 0.55;
          if (t < 18.2) return 0.55 * (1 - smooth(t - 17.2));
          return 0;
        },
      );

      final rep = segmenter.segment(run, minimumAmplitudeMeters: 0.19).single;

      expect(rep.bottomTimestamp.inMilliseconds, closeTo(15000, 250));
      expect(rep.concentricDuration.inMilliseconds, lessThan(1600));
      expect(rep.amplitudeMeters, closeTo(0.575, 0.02));
    });
  });
}
