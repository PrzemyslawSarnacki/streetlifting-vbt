import 'package:flutter_test/flutter_test.dart';
import 'package:lift_judge/core/constants/rpe_constants.dart';
import 'package:lift_judge/domain/entities/load_velocity_profile.dart';
import 'package:lift_judge/features/analysis/domain/rpe_model.dart';

import '../support/fixtures.dart';
import '../support/profile_fixtures.dart';

void main() {
  const model = RpeModel();

  group('RpeModel without any data', () {
    test('returns a low-confidence guess rather than a confident number', () {
      final estimate = model.estimate(
        metrics: buildMetrics(meanConcentricVelocity: 0, velocityLossPercent: 0),
        repCount: 5,
        loadKg: 100,
      );

      expect(estimate.source, RpeSource.guess);
      expect(estimate.confidence, RpeModelConstants.guessConfidence);
      expect(estimate.isReliable, isFalse);
      expect(estimate.explanation, isNotEmpty);
    });
  });

  group('RpeModel with velocity loss only', () {
    test('a heavy velocity loss reads as a hard set', () {
      final estimate = model.estimate(
        metrics: buildMetrics(velocityLossPercent: 0.40),
        repCount: 8,
        loadKg: 100,
      );

      expect(estimate.source, RpeSource.velocityLossOnly);
      expect(estimate.rpe, greaterThan(8));
      expect(estimate.isReliable, isFalse);
    });

    test('a low velocity loss reads as an easier set', () {
      final easy = model.estimate(
        metrics: buildMetrics(velocityLossPercent: 0.05),
        repCount: 8,
        loadKg: 100,
      );
      final hard = model.estimate(
        metrics: buildMetrics(velocityLossPercent: 0.35),
        repCount: 8,
        loadKg: 100,
      );

      expect(easy.rpe, lessThan(hard.rpe));
    });

    test('never leaves the 1–10 scale', () {
      for (final loss in <double>[0, 0.1, 0.5, 1.0, 5.0]) {
        final estimate = model.estimate(
          metrics: buildMetrics(velocityLossPercent: loss),
          repCount: 10,
          loadKg: 100,
        );
        expect(estimate.rpe, inInclusiveRange(1, 10));
      }
    });
  });

  group('RpeModel with a fitted profile', () {
    test('a heavy set at low velocity estimates a high RPE', () {
      final profile = squatProfile();
      final estimate = model.estimate(
        // 155 kg moving at 0.50 m/s: near the top of the profile.
        metrics: buildMetrics(
          meanConcentricVelocity: 0.50,
          velocityLossPercent: 0.25,
        ),
        repCount: 2,
        loadKg: 155,
        profile: profile,
      );

      expect(estimate.source, RpeSource.profileAndVelocityLoss);
      expect(estimate.rpe, greaterThan(8));
      expect(estimate.percentOfOneRepMax, isNotNull);
      expect(estimate.percentOfOneRepMax, greaterThan(0.85));
      expect(estimate.repsInReserve, lessThan(2));
      expect(estimate.confidence, greaterThan(0.5));
    });

    test('a light set at high velocity estimates a low RPE', () {
      final profile = squatProfile();
      final estimate = model.estimate(
        metrics: buildMetrics(
          meanConcentricVelocity: 0.92,
          velocityLossPercent: 0.05,
        ),
        repCount: 2,
        loadKg: 100,
        profile: profile,
      );

      expect(estimate.source, RpeSource.profileAndVelocityLoss);
      expect(estimate.rpe, lessThan(7));
      expect(estimate.repsInReserve, greaterThan(3));
    });

    test('the same load and reps is rated harder at higher intensity', () {
      final profile = squatProfile();
      final light = model.estimate(
        metrics: buildMetrics(
          meanConcentricVelocity: 0.86,
          velocityLossPercent: 0.10,
        ),
        repCount: 3,
        loadKg: 115,
        profile: profile,
      );
      final heavy = model.estimate(
        metrics: buildMetrics(
          meanConcentricVelocity: 0.58,
          velocityLossPercent: 0.10,
        ),
        repCount: 3,
        loadKg: 145,
        profile: profile,
      );

      expect(heavy.rpe, greaterThan(light.rpe));
    });

    test('velocity loss raises the RPE for an otherwise identical set', () {
      final profile = squatProfile();
      final fresh = model.estimate(
        metrics: buildMetrics(
          meanConcentricVelocity: 0.70,
          velocityLossPercent: 0,
        ),
        repCount: 5,
        loadKg: 128,
        profile: profile,
      );
      final fatigued = model.estimate(
        metrics: buildMetrics(
          meanConcentricVelocity: 0.70,
          velocityLossPercent: 0.35,
        ),
        repCount: 5,
        loadKg: 128,
        profile: profile,
      );

      expect(fatigued.rpe, greaterThan(fresh.rpe));
    });

    test('says "profile only" when there is no velocity loss to add', () {
      final estimate = model.estimate(
        metrics: buildMetrics(
          meanConcentricVelocity: 0.70,
          velocityLossPercent: 0,
        ),
        repCount: 5,
        loadKg: 128,
        profile: squatProfile(),
      );

      expect(estimate.source, RpeSource.profileOnly);
    });

    test('reports the estimated 1RM it reasoned from', () {
      final profile = squatProfile();
      final estimate = model.estimate(
        metrics: buildMetrics(meanConcentricVelocity: 0.65),
        repCount: 4,
        loadKg: 135,
        profile: profile,
      );

      expect(estimate.estimatedOneRepMaxKg, profile.estimatedOneRepMaxKg);
      expect(estimate.explanation, contains('kg 1RM'));
    });

    test('an unusable profile is ignored rather than trusted', () {
      final unusable = LoadVelocityProfile.empty(
        exerciseId: 'barbell-back-squat',
        exerciseName: 'Barbell Back Squat',
        minimumVelocityThreshold: MinimumVelocityThresholds.squat,
      );
      final estimate = model.estimate(
        metrics: buildMetrics(velocityLossPercent: 0.20),
        repCount: 5,
        loadKg: 100,
        profile: unusable,
      );

      expect(estimate.source, RpeSource.velocityLossOnly);
    });
  });

  group('manual override', () {
    test('a manual RPE always wins and is fully confident', () {
      final estimate = model.estimate(
        metrics: buildMetrics(meanConcentricVelocity: 0.5),
        repCount: 5,
        loadKg: 150,
        profile: squatProfile(),
        manualRpe: 9.5,
      );

      expect(estimate.source, RpeSource.manual);
      expect(estimate.rpe, 9.5);
      expect(estimate.confidence, 1);
      expect(estimate.isManual, isTrue);
    });

    test('an out-of-range manual value is ignored', () {
      for (final bad in <double>[0, 11, -3]) {
        final estimate = model.estimate(
          metrics: buildMetrics(velocityLossPercent: 0.20),
          repCount: 5,
          loadKg: 100,
          manualRpe: bad,
        );
        expect(estimate.source, isNot(RpeSource.manual));
      }
    });

    test('withManualRpe writes the value into the metrics', () {
      final metrics = buildMetrics(estimatedRpe: 7.2);

      expect(withManualRpe(metrics, 9).estimatedRpe, 9);
      expect(withManualRpe(metrics, null).estimatedRpe, 7.2);
      expect(withManualRpe(metrics, 12).estimatedRpe, 7.2);
    });
  });

  group('RepMaxTable', () {
    test('interpolates between rows', () {
      expect(RepMaxTable.repsToFailure(1.00), 1);
      expect(RepMaxTable.repsToFailure(0.90), 4);
      // Halfway between 0.90 (4 reps) and 0.85 (6 reps).
      expect(RepMaxTable.repsToFailure(0.875), 5);
    });

    test('clamps outside the table', () {
      expect(RepMaxTable.repsToFailure(1.4), 1);
      expect(RepMaxTable.repsToFailure(0.2), 30);
    });

    test('is monotonically decreasing with intensity', () {
      var previous = RepMaxTable.repsToFailure(1.0);
      for (var fraction = 0.95; fraction >= 0.5; fraction -= 0.05) {
        final reps = RepMaxTable.repsToFailure(fraction);
        expect(reps, greaterThanOrEqualTo(previous));
        previous = reps;
      }
    });
  });

  group('oneRepMaxFromLoadAndReps', () {
    test('applies Epley', () {
      expect(oneRepMaxFromLoadAndReps(loadKg: 100, reps: 5), closeTo(116.67, 0.01));
    });

    test('rejects nonsense input', () {
      expect(oneRepMaxFromLoadAndReps(loadKg: 0, reps: 5), isNull);
      expect(oneRepMaxFromLoadAndReps(loadKg: 100, reps: 0), isNull);
    });
  });

  group('display formatting', () {
    test('rounds to one decimal', () {
      const estimate = RpeEstimate(
        rpe: 8.234,
        source: RpeSource.profileAndVelocityLoss,
        confidence: 0.8,
        explanation: 'x',
      );

      expect(estimate.displayRpe, 8.2);
    });
  });
}
