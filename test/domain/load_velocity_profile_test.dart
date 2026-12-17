import 'package:flutter_test/flutter_test.dart';
import 'package:lift_judge/core/constants/rpe_constants.dart';
import 'package:lift_judge/domain/entities/load_velocity_profile.dart';

import '../support/profile_fixtures.dart';

void main() {
  group('LoadVelocityProfile.fit', () {
    test('fits a straight line through clean data', () {
      final profile = squatProfile();

      expect(profile.quality, isNot(ProfileQuality.insufficient));
      expect(profile.slope, lessThan(0));
      expect(profile.rSquared, greaterThan(0.99));
      expect(profile.points, hasLength(3));
    });

    test('predicted velocity matches the measured points', () {
      final profile = squatProfile();

      expect(profile.velocityAt(100), closeTo(0.90, 0.01));
      expect(profile.velocityAt(160), closeTo(0.47, 0.01));
    });

    test('1RM is the load at the minimum velocity threshold', () {
      final profile = squatProfile();

      final oneRepMax = profile.estimatedOneRepMaxKg;
      expect(oneRepMax, isNotNull);
      // The fitted line should reach the squat MVT at the reported 1RM.
      expect(
        profile.velocityAt(oneRepMax!),
        closeTo(MinimumVelocityThresholds.squat, 0.02),
      );
      // A 160 kg single on this line implies a 1RM a little above 160.
      expect(oneRepMax, greaterThan(160));
      expect(oneRepMax, lessThan(160 * ProfileLimits.maximumOneRepMaxMultiple));
    });

    test('clamps a 1RM to the heaviest logged load when the slope is shallow', () {
      // Two nearly-identical velocities at very different loads give a near-flat
      // line, which extrapolates to an absurd 1RM if left unclamped.
      final profile = LoadVelocityProfile.fit(
        exerciseId: 'barbell-bench-press',
        exerciseName: 'Barbell Bench Press',
        points: <ProfilePoint>[
          ProfilePoint(
            loadKg: 60,
            meanVelocity: 0.60,
            repCount: 5,
            recordedAt: DateTime(2024, 1, 1),
          ),
          ProfilePoint(
            loadKg: 100,
            meanVelocity: 0.58,
            repCount: 3,
            recordedAt: DateTime(2024, 1, 8),
          ),
          ProfilePoint(
            loadKg: 120,
            meanVelocity: 0.57,
            repCount: 1,
            recordedAt: DateTime(2024, 1, 15),
          ),
        ],
        minimumVelocityThreshold: MinimumVelocityThresholds.benchPress,
      );

      expect(profile.estimatedOneRepMaxKg, isNotNull);
      expect(
        profile.estimatedOneRepMaxKg,
        lessThanOrEqualTo(120 * ProfileLimits.maximumOneRepMaxMultiple),
      );
      expect(profile.estimatedOneRepMaxKg, greaterThanOrEqualTo(120));
    });

    test('refuses a fit with fewer than the minimum points', () {
      final profile = LoadVelocityProfile.fit(
        exerciseId: 'barbell-back-squat',
        exerciseName: 'Barbell Back Squat',
        points: <ProfilePoint>[
          ProfilePoint(
            loadKg: 100,
            meanVelocity: 0.9,
            repCount: 5,
            recordedAt: DateTime(2024, 1, 1),
          ),
          ProfilePoint(
            loadKg: 140,
            meanVelocity: 0.6,
            repCount: 3,
            recordedAt: DateTime(2024, 1, 2),
          ),
        ],
        minimumVelocityThreshold: MinimumVelocityThresholds.squat,
      );

      expect(profile.quality, ProfileQuality.insufficient);
      expect(profile.estimatedOneRepMaxKg, isNull);
      // The observations are still retained so the UI can say how many more are needed.
      expect(profile.points, hasLength(2));
    });

    test('refuses a fit where every set is at the same load', () {
      final sameLoad = <ProfilePoint>[
        for (var day = 1; day <= 4; day++)
          ProfilePoint(
            loadKg: 100,
            meanVelocity: 0.9 - day * 0.01,
            repCount: 5,
            recordedAt: DateTime(2024, 1, day),
          ),
      ];

      final profile = LoadVelocityProfile.fit(
        exerciseId: 'barbell-back-squat',
        exerciseName: 'Barbell Back Squat',
        points: sameLoad,
        minimumVelocityThreshold: MinimumVelocityThresholds.squat,
      );

      expect(profile.quality, ProfileQuality.insufficient);
      expect(profile.estimatedOneRepMaxKg, isNull);
    });

    test('refuses a fit when the load spread is too narrow', () {
      final profile = LoadVelocityProfile.fit(
        exerciseId: 'barbell-back-squat',
        exerciseName: 'Barbell Back Squat',
        points: <ProfilePoint>[
          ProfilePoint(
            loadKg: 100,
            meanVelocity: 0.90,
            repCount: 5,
            recordedAt: DateTime(2024, 1, 1),
          ),
          ProfilePoint(
            loadKg: 103,
            meanVelocity: 0.88,
            repCount: 5,
            recordedAt: DateTime(2024, 1, 2),
          ),
          ProfilePoint(
            loadKg: 105,
            meanVelocity: 0.87,
            repCount: 3,
            recordedAt: DateTime(2024, 1, 3),
          ),
        ],
        minimumVelocityThreshold: MinimumVelocityThresholds.squat,
      );

      expect(profile.quality, ProfileQuality.insufficient);
    });

    test('refuses a fit where velocity rises with load', () {
      // Physically impossible data: a measurement error or a mis-logged load.
      final profile = LoadVelocityProfile.fit(
        exerciseId: 'barbell-back-squat',
        exerciseName: 'Barbell Back Squat',
        points: <ProfilePoint>[
          ProfilePoint(
            loadKg: 100,
            meanVelocity: 0.60,
            repCount: 5,
            recordedAt: DateTime(2024, 1, 1),
          ),
          ProfilePoint(
            loadKg: 130,
            meanVelocity: 0.75,
            repCount: 3,
            recordedAt: DateTime(2024, 1, 2),
          ),
          ProfilePoint(
            loadKg: 160,
            meanVelocity: 0.95,
            repCount: 1,
            recordedAt: DateTime(2024, 1, 3),
          ),
        ],
        minimumVelocityThreshold: MinimumVelocityThresholds.squat,
      );

      expect(profile.quality, ProfileQuality.insufficient);
      expect(profile.estimatedOneRepMaxKg, isNull);
    });

    test('averages repeated loads so they do not outvote distinct ones', () {
      final profile = LoadVelocityProfile.fit(
        exerciseId: 'barbell-back-squat',
        exerciseName: 'Barbell Back Squat',
        points: <ProfilePoint>[
          ProfilePoint(
            loadKg: 100,
            meanVelocity: 0.92,
            repCount: 5,
            recordedAt: DateTime(2024, 1, 1),
          ),
          ProfilePoint(
            loadKg: 100,
            meanVelocity: 0.88,
            repCount: 5,
            recordedAt: DateTime(2024, 1, 2),
          ),
          ProfilePoint(
            loadKg: 100,
            meanVelocity: 0.90,
            repCount: 5,
            recordedAt: DateTime(2024, 1, 3),
          ),
          ProfilePoint(
            loadKg: 150,
            meanVelocity: 0.55,
            repCount: 2,
            recordedAt: DateTime(2024, 1, 4),
          ),
        ],
        minimumVelocityThreshold: MinimumVelocityThresholds.squat,
      );

      // The averaged 100 kg point is 0.90, so the line passes through it.
      expect(profile.velocityAt(100), closeTo(0.90, 0.01));
    });

    test('excludes light warm-up loads from the fit', () {
      final profile = LoadVelocityProfile.fit(
        exerciseId: 'barbell-back-squat',
        exerciseName: 'Barbell Back Squat',
        points: <ProfilePoint>[
          // 60 kg is 40% of the best load: below the linear region.
          ProfilePoint(
            loadKg: 60,
            meanVelocity: 1.35,
            repCount: 8,
            recordedAt: DateTime(2024, 1, 1),
          ),
          ProfilePoint(
            loadKg: 100,
            meanVelocity: 0.90,
            repCount: 5,
            recordedAt: DateTime(2024, 1, 2),
          ),
          ProfilePoint(
            loadKg: 130,
            meanVelocity: 0.685,
            repCount: 3,
            recordedAt: DateTime(2024, 1, 3),
          ),
          ProfilePoint(
            loadKg: 160,
            meanVelocity: 0.47,
            repCount: 1,
            recordedAt: DateTime(2024, 1, 4),
          ),
        ],
        minimumVelocityThreshold: MinimumVelocityThresholds.squat,
      );

      // Had the 60 kg set been included the line would bend; the heavy-only fit is
      // the one that passes through the 160 kg observation.
      expect(profile.velocityAt(160), closeTo(0.47, 0.02));
      expect(profile.rSquared, greaterThan(0.99));
    });

    test('drops non-positive loads and velocities', () {
      final profile = LoadVelocityProfile.fit(
        exerciseId: 'barbell-back-squat',
        exerciseName: 'Barbell Back Squat',
        points: <ProfilePoint>[
          ProfilePoint(
            loadKg: 0,
            meanVelocity: 0.9,
            repCount: 5,
            recordedAt: DateTime(2024, 1, 1),
          ),
          ProfilePoint(
            loadKg: 100,
            meanVelocity: 0,
            repCount: 5,
            recordedAt: DateTime(2024, 1, 2),
          ),
        ],
        minimumVelocityThreshold: MinimumVelocityThresholds.squat,
      );

      expect(profile.points, isEmpty);
      expect(profile.quality, ProfileQuality.insufficient);
    });

    test('reports high confidence for a clean, wide fit', () {
      expect(squatProfile().quality, ProfileQuality.high);
    });
  });

  group('fractionalOneRepMax', () {
    test('inverts the profile for a load and velocity', () {
      final profile = squatProfile();
      final oneRepMax = profile.estimatedOneRepMaxKg!;

      final fraction = profile.fractionalOneRepMax(
        loadKg: 100,
        velocity: 0.90,
      );

      expect(fraction, isNotNull);
      expect(fraction, closeTo(100 / oneRepMax, 0.001));
      expect(fraction, lessThan(1));
    });

    test('returns null when the load exceeds the estimated 1RM by a wide margin', () {
      final profile = squatProfile();

      final fraction = profile.fractionalOneRepMax(
        loadKg: profile.estimatedOneRepMaxKg! * 1.5,
        velocity: 0.2,
      );

      expect(fraction, isNull);
    });

    test('returns null without a usable fit', () {
      final empty = LoadVelocityProfile.empty(
        exerciseId: 'barbell-back-squat',
        exerciseName: 'Barbell Back Squat',
        minimumVelocityThreshold: MinimumVelocityThresholds.squat,
      );

      expect(
        empty.fractionalOneRepMax(loadKg: 100, velocity: 0.9),
        isNull,
      );
      expect(empty.velocityAt(100), isNull);
      expect(empty.loadAt(0.9), isNull);
      expect(empty.isEmpty, isTrue);
    });
  });

  group('json round trip', () {
    test('preserves the fit and its provenance', () {
      final profile = squatProfile();
      final restored = LoadVelocityProfile.fromJson(profile.toJson());

      expect(restored.exerciseId, profile.exerciseId);
      expect(restored.slope, closeTo(profile.slope, 1e-9));
      expect(restored.intercept, closeTo(profile.intercept, 1e-9));
      expect(restored.rSquared, closeTo(profile.rSquared, 1e-9));
      expect(restored.quality, profile.quality);
      expect(restored.estimatedOneRepMaxKg, profile.estimatedOneRepMaxKg);
      expect(restored.points, hasLength(profile.points.length));
    });

    test('survives a missing optional field', () {
      final restored = LoadVelocityProfile.fromJson(<String, dynamic>{
        'exerciseId': 'x',
        'exerciseName': 'X',
      });

      expect(restored.quality, ProfileQuality.insufficient);
      expect(restored.estimatedOneRepMaxKg, isNull);
      expect(restored.minimumVelocityThreshold,
          MinimumVelocityThresholds.unknown);
    });
  });

  group('derived properties', () {
    test('reports the heaviest, lightest and distinct loads', () {
      final profile = squatProfile();

      expect(profile.heaviestLoadKg, 160);
      expect(profile.lightestLoadKg, 100);
      expect(profile.distinctLoadCount, 3);
    });
  });
}
