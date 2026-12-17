import 'package:flutter_test/flutter_test.dart';
import 'package:lift_judge/features/tracking/domain/analysis/rep_scoring.dart';

RepScoreInput input({
  double romMeters = 0.4,
  Duration concentric = const Duration(milliseconds: 500),
  Duration eccentric = const Duration(milliseconds: 500),
  double confidence = 1.0,
}) {
  return RepScoreInput(
    romMeters: romMeters,
    concentricDuration: concentric,
    eccentricDuration: eccentric,
    trackingConfidence: confidence,
  );
}

void main() {
  group('RepScorer', () {
    test('a full-range, controlled, well-tracked rep scores 100', () {
      final scores = RepScorer.score(
        <RepScoreInput>[input()],
        targetRomMeters: 0.4,
      );

      expect(scores.single.score, 100);
      expect(scores.single.rangeScore, closeTo(40, 0.01));
      expect(scores.single.timingScore, closeTo(25, 0.01));
      expect(scores.single.consistencyScore, closeTo(20, 0.01));
      expect(scores.single.coverageScore, closeTo(15, 0.01));
    });

    test('half the target range halves the range component', () {
      final scores = RepScorer.score(
        <RepScoreInput>[input(romMeters: 0.2)],
        targetRomMeters: 0.4,
      );

      expect(scores.single.rangeScore, closeTo(20, 0.01));
    });

    test('low tracking confidence costs the coverage component', () {
      final scores = RepScorer.score(
        <RepScoreInput>[input(confidence: 0.4)],
        targetRomMeters: 0.4,
      );

      expect(scores.single.coverageScore, closeTo(6, 0.01));
      expect(scores.single.trackingConfidence, closeTo(0.4, 0.01));
    });

    test('a fast rep loses timing credit', () {
      final scores = RepScorer.score(
        <RepScoreInput>[
          input(
            concentric: const Duration(milliseconds: 250),
            eccentric: const Duration(milliseconds: 250),
          ),
        ],
        targetRomMeters: 0.4,
      );

      expect(scores.single.timingScore, closeTo(12.5, 0.01));
    });

    test('the rep furthest from the median tempo loses consistency', () {
      final scores = RepScorer.score(
        <RepScoreInput>[
          input(),
          input(),
          input(concentric: const Duration(seconds: 2)),
        ],
        targetRomMeters: 0.4,
      );

      expect(scores[0].consistencyScore, closeTo(20, 0.01));
      expect(scores[2].consistencyScore, lessThan(scores[0].consistencyScore));
    });

    test('without a target, the best rep becomes the target', () {
      final scores = RepScorer.score(<RepScoreInput>[
        input(romMeters: 0.2),
        input(romMeters: 0.4),
      ]);

      expect(scores[1].rangeScore, closeTo(40, 0.01));
      expect(scores[0].rangeScore, closeTo(20, 0.01));
    });
  });
}
