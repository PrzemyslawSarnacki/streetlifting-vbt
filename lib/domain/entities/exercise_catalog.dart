import 'exercise.dart';

/// The built-in exercise library.
///
/// These are seeded into local storage on first launch (`ExerciseRepository
/// .seedIfEmpty`). Ids are stable API: never rename them, add aliases instead.
abstract final class ExerciseCatalog {
  static const List<Exercise> defaults = <Exercise>[
    Exercise(
      id: 'barbell-back-squat',
      name: 'Barbell Back Squat',
      category: ExerciseCategory.powerlifting,
      movement: MovementPattern.squat,
      equipment: Equipment.barbell,
      loadingMode: LoadingMode.barbell,
      depthRule: DepthRule.hipCreaseBelowKnee,
      expectedRomMeters: 0.60,
    ),
    Exercise(
      id: 'barbell-bench-press',
      name: 'Barbell Bench Press',
      category: ExerciseCategory.powerlifting,
      movement: MovementPattern.benchPress,
      equipment: Equipment.barbell,
      loadingMode: LoadingMode.barbell,
      depthRule: DepthRule.barToChest,
      expectedRomMeters: 0.40,
    ),
    Exercise(
      id: 'barbell-deadlift',
      name: 'Barbell Deadlift',
      category: ExerciseCategory.powerlifting,
      movement: MovementPattern.deadlift,
      equipment: Equipment.barbell,
      loadingMode: LoadingMode.barbell,
      depthRule: DepthRule.fullLockout,
      expectedRomMeters: 0.55,
    ),
    Exercise(
      id: 'streetlifting-weighted-pull-up',
      name: 'Weighted Pull-up',
      category: ExerciseCategory.streetlifting,
      movement: MovementPattern.pullUp,
      equipment: Equipment.bodyweight,
      loadingMode: LoadingMode.addedWeight,
      depthRule: DepthRule.chinOverBar,
      expectedRomMeters: 0.55,
    ),
    Exercise(
      id: 'streetlifting-bodyweight-pull-up',
      name: 'Pull-up',
      category: ExerciseCategory.streetlifting,
      movement: MovementPattern.pullUp,
      equipment: Equipment.bodyweight,
      loadingMode: LoadingMode.bodyweightOnly,
      depthRule: DepthRule.chinOverBar,
      expectedRomMeters: 0.55,
    ),
    Exercise(
      id: 'streetlifting-weighted-dip',
      name: 'Weighted Dip',
      category: ExerciseCategory.streetlifting,
      movement: MovementPattern.dip,
      equipment: Equipment.bodyweight,
      loadingMode: LoadingMode.addedWeight,
      depthRule: DepthRule.upperArmBelowElbow,
      expectedRomMeters: 0.35,
    ),
    Exercise(
      id: 'streetlifting-muscle-up',
      name: 'Muscle-up',
      category: ExerciseCategory.streetlifting,
      movement: MovementPattern.muscleUp,
      equipment: Equipment.bodyweight,
      loadingMode: LoadingMode.bodyweightOnly,
      depthRule: DepthRule.fullLockout,
      expectedRomMeters: 0.70,
    ),
    Exercise(
      id: 'streetlifting-weighted-squat',
      name: 'Streetlifting Squat',
      category: ExerciseCategory.streetlifting,
      movement: MovementPattern.squat,
      equipment: Equipment.barbell,
      loadingMode: LoadingMode.barbell,
      depthRule: DepthRule.hipCreaseBelowKnee,
      expectedRomMeters: 0.60,
    ),
  ];

  /// Looks up a built-in exercise by id.
  static Exercise? byId(String id) {
    for (final exercise in defaults) {
      if (exercise.id == id) {
        return exercise;
      }
    }
    return null;
  }

  /// Built-ins for a given sport.
  static List<Exercise> forCategory(ExerciseCategory category) =>
      defaults.where((exercise) => exercise.category == category).toList(
        growable: false,
      );
}
