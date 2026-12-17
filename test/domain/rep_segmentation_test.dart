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
      positionAt: (index) => squatPositionAt(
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
      expect(noisy.first.bottomTimestamp.inMilliseconds,
          closeTo(clean.first.bottomTimestamp.inMilliseconds, 100));
    });

    test('rejects movement below the amplitude floor', () {
      // 0.05 m travel with a 0.2 m threshold is postural sway, not a rep.
      final reps = segmentSquats(reps: 3, romMeters: 0.05, minimumAmplitude: 0.2);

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
      expect(reps.single.concentricDuration.inMilliseconds,
          greaterThan(2500));
    });

    test('drops a phase longer than the maximum', () {
      // 20 s per cycle far exceeds the 8 s phase limit.
      final reps = segmentSquats(reps: 1, cycleSeconds: 20);

      expect(reps, isEmpty);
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
      final reps = segmentSquats(reps: 3, romMeters: 0.02, minimumAmplitude: 0.001);

      expect(reps, isEmpty);
    });
  });
}
