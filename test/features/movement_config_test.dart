import 'package:flutter_test/flutter_test.dart';
import 'package:lift_judge/domain/entities/exercise.dart';
import 'package:lift_judge/domain/entities/exercise_catalog.dart';
import 'package:lift_judge/domain/entities/movement_velocity.dart';
import 'package:lift_judge/features/tracking/domain/analysis/analysis_profile.dart';
import 'package:lift_judge/features/tracking/domain/analysis/depth_judge.dart';
import 'package:lift_judge/features/tracking/domain/analysis/filming_guide.dart';
import 'package:lift_judge/features/tracking/domain/analysis/tracked_point.dart';
import 'package:lift_judge/features/tracking/domain/analysis/tracking_strategy.dart';

Exercise exerciseFor(MovementPattern movement) {
  return Exercise(
    id: 'test-${movement.name}',
    name: 'Test ${movement.name}',
    category: ExerciseCategory.powerlifting,
    movement: movement,
    equipment: Equipment.barbell,
    loadingMode: LoadingMode.barbell,
    depthRule: DepthRule.none,
  );
}

void main() {
  group('every movement has a complete configuration', () {
    test('every movement maps to an analysis profile', () {
      for (final movement in MovementPattern.values) {
        final profile = AnalysisProfile.forExercise(exerciseFor(movement));

        expect(
          profile.label,
          isNotEmpty,
          reason: '${movement.name} must describe what it tracks',
        );
        expect(
          profile.minimumAmplitudeMeters,
          greaterThan(0),
          reason: '${movement.name} needs a rep amplitude floor',
        );
      }
    });

    test('every movement maps to a filming guide', () {
      for (final movement in MovementPattern.values) {
        final guide = FilmingGuide.forMovement(movement);

        expect(guide.cameraView, CameraView.side, reason: '${movement.name}');
        expect(guide.tips, isNotEmpty);
        expect(guide.landmarksThatMustBeVisible, isNotEmpty);
        expect(
          guide.criticalTips,
          isNotEmpty,
          reason: '${movement.name} must say what will break the measurement',
        );
        expect(guide.summary, isNotEmpty);
      }
    });

    test('every movement defines a minimum velocity threshold', () {
      for (final movement in MovementPattern.values) {
        expect(
          movement.minimumVelocityThreshold,
          inInclusiveRange(0.1, 0.5),
          reason: '${movement.name}',
        );
      }
    });

    test('the catalogue is fully configured', () {
      for (final exercise in ExerciseCatalog.defaults) {
        final profile = AnalysisProfile.forExercise(exercise);
        final guide = FilmingGuide.forMovement(exercise.movement);
        expect(profile.label, isNotEmpty, reason: exercise.id);
        expect(guide.tips, isNotEmpty, reason: exercise.id);
      }
    });
  });

  group('movement-specific landmark choices', () {
    test('the bench press tracks wrists, not hips', () {
      // The torso is pinned to the bench, so a hip-tracking profile reports leg drive
      // as bar travel.
      final profile = AnalysisProfile.forExercise(
        exerciseFor(MovementPattern.benchPress),
      );

      expect(profile.landmarkChain.preference.first, TrackedPointSource.wrists);
    });

    test('the dip measures velocity from the plate, not a joint', () {
      // A weighted dip hangs its load from a belt, so the plate travels with the body
      // and is a physical object in the image rather than a model estimate.
      final profile = AnalysisProfile.forExercise(
        exerciseFor(MovementPattern.dip),
      );

      expect(profile.usePlateDetection, isTrue);
      // The landmark chain is only the fallback for a bodyweight dip.
      expect(profile.landmarkChain.preference.first, isNot(TrackedPointSource.elbows));
    });

    test('the dip judges depth from the elbow regardless of how velocity is tracked', () {
      // Uses the shipped catalogue entry rather than a synthetic exercise, so the test
      // fails if the real dip loses its depth rule.
      final dip = ExerciseCatalog.defaults.firstWhere(
        (exercise) => exercise.movement == MovementPattern.dip,
      );
      final profile = AnalysisProfile.forExercise(dip);

      // Velocity and depth deliberately use different evidence: the plate says how far
      // the athlete moved, the elbow decides whether that distance counts.
      expect(profile.usePlateDetection, isTrue);
      expect(profile.depthRule, DepthRule.upperArmBelowElbow);
      expect(depthJudgeFor(profile.depthRule), isA<UpperArmDepthJudge>());
    });

    test('the squat tracks the torso and uses plate detection', () {
      final profile = AnalysisProfile.forExercise(
        exerciseFor(MovementPattern.squat),
      );

      expect(profile.landmarkChain.preference.first, TrackedPointSource.shoulders);
      expect(profile.usePlateDetection, isTrue);
    });

    test('hanging movements stay body-tracked', () {
      // Their hands are fixed to the bar and the plate hangs below the athlete where
      // legs occlude it, so the body is the more reliable measurement.
      for (final movement in <MovementPattern>[
        MovementPattern.pullUp,
        MovementPattern.muscleUp,
      ]) {
        final profile = AnalysisProfile.forExercise(exerciseFor(movement));
        expect(
          profile.usePlateDetection,
          isFalse,
          reason: '${movement.name} is measured through the body, not the belt',
        );
      }
    });

    test('the muscle-up gets its own amplitude floor, larger than a pull-up', () {
      // A rep that stops in the transition is not a muscle-up, so the floor must be
      // higher than the pull-up's.
      final pullUp = AnalysisProfile.forExercise(
        exerciseFor(MovementPattern.pullUp),
      );
      final muscleUp = AnalysisProfile.forExercise(
        exerciseFor(MovementPattern.muscleUp),
      );

      expect(muscleUp.minimumAmplitudeMeters, greaterThan(pullUp.minimumAmplitudeMeters));
      expect(muscleUp.judgeDepthAtLockout, isTrue);
      expect(pullUp.judgeDepthAtLockout, isFalse);
    });

    test('each movement produces a distinct label', () {
      final labels = <String>{
        for (final movement in MovementPattern.values)
          AnalysisProfile.forExercise(exerciseFor(movement)).label,
      };

      expect(labels, hasLength(MovementPattern.values.length));
    });
  });

  group('landmark chains', () {
    test('wristsFirst prefers wrists and falls back to elbows then shoulders', () {
      expect(
        LandmarkTrackedPointStrategy.wristsFirst.preference,
        <TrackedPointSource>[
          TrackedPointSource.wrists,
          TrackedPointSource.elbows,
          TrackedPointSource.shoulders,
        ],
      );
    });

    test('elbowsFirst prefers elbows', () {
      expect(
        LandmarkTrackedPointStrategy.elbowsFirst.preference.first,
        TrackedPointSource.elbows,
      );
    });

    test('the torso chain never falls back to an arm', () {
      // A deep dip drops both shoulders and hips out of confidence for a few frames. The
      // old chain then tracked a wrist — an arm on its own path — which reported the wrong
      // velocity and made the marker jump. Shoulders and hips only.
      expect(
        LandmarkTrackedPointStrategy.torsoFirst.preference,
        <TrackedPointSource>[
          TrackedPointSource.shoulders,
          TrackedPointSource.hips,
        ],
      );
    });

    test('every chain has at least two fallbacks', () {
      for (final chain in <LandmarkTrackedPointStrategy>[
        LandmarkTrackedPointStrategy.torsoFirst,
        LandmarkTrackedPointStrategy.hipsFirst,
        LandmarkTrackedPointStrategy.wristsFirst,
        LandmarkTrackedPointStrategy.elbowsFirst,
      ]) {
        expect(
          chain.preference,
          hasLength(greaterThanOrEqualTo(2)),
          reason: 'a single landmark means no fallback when it is occluded',
        );
        expect(chain.preference.toSet(), hasLength(chain.preference.length));
      }
    });
  });

  group('filming guide specifics', () {
    test('the bench guide warns about filming from above', () {
      final guide = FilmingGuide.forMovement(MovementPattern.benchPress);
      final titles = guide.criticalTips.map((tip) => tip.title.toLowerCase());

      expect(
        titles.any((title) => title.contains('above')),
        isTrue,
        reason: 'a top-down bench angle collapses bar travel to nothing',
      );
    });

    test('every critical tip explains why it matters', () {
      for (final movement in MovementPattern.values) {
        final guide = FilmingGuide.forMovement(movement);
        for (final tip in guide.criticalTips) {
          expect(tip.why, isNotEmpty, reason: '${movement.name}: ${tip.title}');
          expect(tip.detail, isNotEmpty);
        }
      }
    });

    test('the squat guide tells the athlete the phone must be low', () {
      final guide = FilmingGuide.forMovement(MovementPattern.squat);
      final details = guide.tips.map((tip) => tip.detail.toLowerCase()).join(' ');

      expect(details, contains('hip'));
    });
  });
}
