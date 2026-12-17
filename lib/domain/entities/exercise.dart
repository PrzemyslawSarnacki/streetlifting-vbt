import '../../core/utils/json_reader.dart';

/// Which sport the movement belongs to.
enum ExerciseCategory { powerlifting, streetlifting }

/// Movement pattern, used to pick the tracking/analysis profile.
enum MovementPattern { squat, benchPress, deadlift, pullUp, dip, muscleUp }

/// Implement used.
enum Equipment { barbell, dumbbell, kettlebell, bodyweight, machine, other }

/// How external load is applied. Streetlifting primarily uses added weight.
enum LoadingMode { barbell, addedWeight, assisted, bodyweightOnly }

/// The geometric rule used to judge a lift.
///
/// Each rule maps to a concrete measurement in the analysis phase
/// (e.g. hip crease vs. knee joint centre for [hipCreaseBelowKnee]).
enum DepthRule {
  hipCreaseBelowKnee,
  barToChest,
  fullLockout,
  chinOverBar,
  chestToBar,
  upperArmBelowElbow,
  none;

  /// Name shown next to a verdict.
  String get label => switch (this) {
    DepthRule.hipCreaseBelowKnee => 'Hip below knee',
    DepthRule.barToChest => 'Bar to chest',
    DepthRule.fullLockout => 'Lockout',
    DepthRule.chinOverBar => 'Chin over bar',
    DepthRule.chestToBar => 'Chest to bar',
    DepthRule.upperArmBelowElbow => 'Dip depth',
    DepthRule.none => 'Depth',
  };
}

/// A movement the app can track, judge and log.
///
/// Immutable value object. [id] is stable and used as the storage key, while
/// [name] is a display snapshot that sets copy at log time so renaming an
/// exercise never rewrites history.
class Exercise {
  const Exercise({
    required this.id,
    required this.name,
    required this.category,
    required this.movement,
    required this.equipment,
    required this.loadingMode,
    required this.depthRule,
    this.isUnilateral = false,
    this.isCustom = false,
    this.expectedRomMeters,
  });

  factory Exercise.fromJson(Map<String, dynamic> json) {
    return Exercise(
      id: asString(json['id']),
      name: asString(json['name'], fallback: 'Untitled exercise'),
      category: enumByNameOr(
        ExerciseCategory.values,
        json['category'],
        ExerciseCategory.powerlifting,
      ),
      movement: enumByNameOr(
        MovementPattern.values,
        json['movement'],
        MovementPattern.squat,
      ),
      equipment: enumByNameOr(
        Equipment.values,
        json['equipment'],
        Equipment.other,
      ),
      loadingMode: enumByNameOr(
        LoadingMode.values,
        json['loadingMode'],
        LoadingMode.barbell,
      ),
      depthRule: enumByNameOr(
        DepthRule.values,
        json['depthRule'],
        DepthRule.none,
      ),
      isUnilateral: asBool(json['isUnilateral']),
      isCustom: asBool(json['isCustom']),
      expectedRomMeters: asDoubleOrNull(json['expectedRomMeters']),
    );
  }

  final String id;
  final String name;
  final ExerciseCategory category;
  final MovementPattern movement;
  final Equipment equipment;
  final LoadingMode loadingMode;
  final DepthRule depthRule;

  /// True for single-arm / single-leg variations.
  final bool isUnilateral;

  /// True when the athlete created this exercise locally.
  final bool isCustom;

  /// Expected range of motion in metres, used to sanity-check detections.
  final double? expectedRomMeters;

  bool get requiresDepthCheck => depthRule != DepthRule.none;

  bool get isStreetlifting => category == ExerciseCategory.streetlifting;

  /// Human-readable depth rule, shown in the tracking setup card.
  String get depthRuleLabel => switch (depthRule) {
    DepthRule.hipCreaseBelowKnee => 'Hip crease below knee',
    DepthRule.barToChest => 'Bar touches chest',
    DepthRule.fullLockout => 'Full lockout',
    DepthRule.chinOverBar => 'Chin over bar',
    DepthRule.chestToBar => 'Chest to bar',
    DepthRule.upperArmBelowElbow => 'Upper arm below elbow',
    DepthRule.none => 'No depth rule',
  };

  String get movementLabel => switch (movement) {
    MovementPattern.squat => 'Squat',
    MovementPattern.benchPress => 'Bench press',
    MovementPattern.deadlift => 'Deadlift',
    MovementPattern.pullUp => 'Pull-up',
    MovementPattern.dip => 'Dip',
    MovementPattern.muscleUp => 'Muscle-up',
  };

  String get loadingModeLabel => switch (loadingMode) {
    LoadingMode.barbell => 'Barbell',
    LoadingMode.addedWeight => 'Added weight',
    LoadingMode.assisted => 'Assisted',
    LoadingMode.bodyweightOnly => 'Bodyweight',
  };

  Exercise copyWith({
    String? id,
    String? name,
    ExerciseCategory? category,
    MovementPattern? movement,
    Equipment? equipment,
    LoadingMode? loadingMode,
    DepthRule? depthRule,
    bool? isUnilateral,
    bool? isCustom,
    double? expectedRomMeters,
  }) {
    return Exercise(
      id: id ?? this.id,
      name: name ?? this.name,
      category: category ?? this.category,
      movement: movement ?? this.movement,
      equipment: equipment ?? this.equipment,
      loadingMode: loadingMode ?? this.loadingMode,
      depthRule: depthRule ?? this.depthRule,
      isUnilateral: isUnilateral ?? this.isUnilateral,
      isCustom: isCustom ?? this.isCustom,
      expectedRomMeters: expectedRomMeters ?? this.expectedRomMeters,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'name': name,
    'category': category.name,
    'movement': movement.name,
    'equipment': equipment.name,
    'loadingMode': loadingMode.name,
    'depthRule': depthRule.name,
    'isUnilateral': isUnilateral,
    'isCustom': isCustom,
    'expectedRomMeters': expectedRomMeters,
  };

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is Exercise &&
            other.id == id &&
            other.name == name &&
            other.category == category &&
            other.movement == movement &&
            other.equipment == equipment &&
            other.loadingMode == loadingMode &&
            other.depthRule == depthRule &&
            other.isUnilateral == isUnilateral &&
            other.isCustom == isCustom &&
            other.expectedRomMeters == expectedRomMeters;
  }

  @override
  int get hashCode => Object.hash(
    id,
    name,
    category,
    movement,
    equipment,
    loadingMode,
    depthRule,
    isUnilateral,
    isCustom,
    expectedRomMeters,
  );

  @override
  String toString() => 'Exercise($id, $name)';
}
