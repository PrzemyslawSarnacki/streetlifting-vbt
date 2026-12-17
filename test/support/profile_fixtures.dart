import 'package:lift_judge/core/constants/rpe_constants.dart';
import 'package:lift_judge/domain/entities/load_velocity_profile.dart';

/// A load-velocity profile that behaves like real squat data:
/// ~0.90 m/s at 100 kg, ~0.47 m/s at 160 kg.
///
/// Slope = (0.47 − 0.90) / 60 ≈ −0.00717 m/s per kg, intercept ≈ 1.617.
///
/// Shared between the profile and RPE tests so both reason about the same curve:
/// if one of them changes the fixture, the other's expectations move with it.
LoadVelocityProfile squatProfile({double? minimumVelocityThreshold}) {
  return LoadVelocityProfile.fit(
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
        loadKg: 130,
        meanVelocity: 0.685,
        repCount: 3,
        recordedAt: DateTime(2024, 1, 8),
      ),
      ProfilePoint(
        loadKg: 160,
        meanVelocity: 0.47,
        repCount: 1,
        recordedAt: DateTime(2024, 1, 15),
      ),
    ],
    minimumVelocityThreshold:
        minimumVelocityThreshold ?? MinimumVelocityThresholds.squat,
  );
}
