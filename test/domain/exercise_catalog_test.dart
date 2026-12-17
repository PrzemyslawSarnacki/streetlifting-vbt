import 'package:flutter_test/flutter_test.dart';
import 'package:lift_judge/domain/entities/exercise.dart';
import 'package:lift_judge/domain/entities/exercise_catalog.dart';

void main() {
  group('ExerciseCatalog', () {
    test('has unique, stable ids', () {
      final ids = ExerciseCatalog.defaults.map((e) => e.id).toSet();
      expect(ids.length, ExerciseCatalog.defaults.length);
    });

    test('covers both sports and every depth-judged movement', () {
      final categories = ExerciseCatalog.defaults
          .map((e) => e.category)
          .toSet();
      expect(categories, containsAll(ExerciseCategory.values));

      for (final exercise in ExerciseCatalog.defaults) {
        expect(
          exercise.requiresDepthCheck,
          isTrue,
          reason: '${exercise.id} should have a depth rule',
        );
        expect(exercise.name, isNotEmpty);
      }
    });

    test('expected ROM values are positive when provided', () {
      for (final exercise in ExerciseCatalog.defaults) {
        final rom = exercise.expectedRomMeters;
        if (rom != null) {
          expect(rom, greaterThan(0), reason: exercise.id);
        }
      }
    });

    test('byId resolves built-ins and returns null for unknown ids', () {
      expect(ExerciseCatalog.byId('barbell-back-squat')?.name,
          'Barbell Back Squat');
      expect(ExerciseCatalog.byId('does-not-exist'), isNull);
    });

    test('forCategory filters without mutating the catalog', () {
      final streetlifting = ExerciseCatalog.forCategory(
        ExerciseCategory.streetlifting,
      );
      expect(streetlifting, isNotEmpty);
      expect(
        streetlifting.every(
          (exercise) => exercise.category == ExerciseCategory.streetlifting,
        ),
        isTrue,
      );
      expect(ExerciseCatalog.defaults.length, greaterThan(streetlifting.length));
    });
  });

  group('Exercise JSON', () {
    test('round-trips all fields', () {
      final exercise = ExerciseCatalog.defaults.first;
      expect(Exercise.fromJson(exercise.toJson()), exercise);
    });

    test('unknown enum values fall back instead of throwing', () {
      final exercise = Exercise.fromJson(<String, dynamic>{
        'id': 'custom-1',
        'name': 'Zercher Squat',
        'category': 'strongman',
        'movement': 'carry',
        'equipment': 'sandbag',
        'loadingMode': 'sled',
        'depthRule': 'whatever',
        'isCustom': true,
      });

      expect(exercise.category, ExerciseCategory.powerlifting);
      expect(exercise.movement, MovementPattern.squat);
      expect(exercise.equipment, Equipment.other);
      expect(exercise.loadingMode, LoadingMode.barbell);
      expect(exercise.depthRule, DepthRule.none);
      expect(exercise.isCustom, isTrue);
      expect(exercise.requiresDepthCheck, isFalse);
    });
  });
}
