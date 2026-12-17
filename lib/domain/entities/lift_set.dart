import '../../core/utils/json_reader.dart';
import 'metrics.dart';
import 'rep.dart';

/// A recorded set of one exercise.
///
/// Named `LiftSet` (not `Set`) to avoid colliding with `dart:core`'s `Set`,
/// which would otherwise force every importing file to alias core collections.
///
/// [exerciseName] is a snapshot taken at log time so that renaming or deleting
/// an exercise never rewrites the athlete's history.
class LiftSet {
  const LiftSet({
    required this.id,
    required this.exerciseId,
    required this.exerciseName,
    required this.performedAt,
    required this.weightKg,
    this.reps = const <Rep>[],
    this.sessionId,
    this.bodyweightKg,
    this.videoPath,
    this.trimmedVideoPath,
    this.note,
    this.rpe,
    this.isWarmup = false,
  });

  factory LiftSet.fromJson(Map<String, dynamic> json) {
    return LiftSet(
      id: asString(json['id']),
      exerciseId: asString(json['exerciseId']),
      exerciseName: asString(json['exerciseName'], fallback: 'Unknown lift'),
      performedAt: asDateTime(json['performedAt']),
      weightKg: asDouble(json['weightKg']),
      reps: asJsonList<Rep>(json['reps'], Rep.fromJson),
      sessionId: asStringOrNull(json['sessionId']),
      bodyweightKg: asDoubleOrNull(json['bodyweightKg']),
      videoPath: asStringOrNull(json['videoPath']),
      trimmedVideoPath: asStringOrNull(json['trimmedVideoPath']),
      note: asStringOrNull(json['note']),
      rpe: asDoubleOrNull(json['rpe']),
      isWarmup: asBool(json['isWarmup']),
    );
  }

  final String id;
  final String exerciseId;
  final String exerciseName;
  final DateTime performedAt;

  /// External load in kilograms. For bodyweight movements this is the *added*
  /// weight, which is exactly how streetlifting scores a lift.
  final double weightKg;

  final List<Rep> reps;
  final String? sessionId;
  final double? bodyweightKg;

  /// Absolute path to the original recording (Phase 2+).
  final String? videoPath;

  /// Absolute path to the trimmed clip (auto-trim, Phase 3+).
  final String? trimmedVideoPath;

  final String? note;

  /// Athlete-reported RPE, if they chose to log one. The velocity-derived
  /// estimate lives on `reps[i].metrics.estimatedRpe`.
  final double? rpe;

  final bool isWarmup;

  int get repCount => reps.length;

  /// Tonnage for the set in kilograms.
  double get volumeKg => weightKg * repCount;

  bool get hasVideo => videoPath != null;

  bool get hasTrimmedVideo => trimmedVideoPath != null;

  /// Rep-level metrics rolled up to the set (see [Metrics.aggregate]).
  Metrics get aggregateMetrics =>
      Metrics.aggregate(reps.map((rep) => rep.metrics));

  /// True when every judged rep passed its depth rule and at least one rep
  /// could be judged. Inconclusive reps never make a set look "good".
  bool get areAllRepsValid {
    final judged = reps.where((rep) => !rep.depth.isInconclusive);
    return judged.isNotEmpty && judged.every((rep) => rep.isDepthValid);
  }

  LiftSet copyWith({
    String? id,
    String? exerciseId,
    String? exerciseName,
    DateTime? performedAt,
    double? weightKg,
    List<Rep>? reps,
    String? sessionId,
    double? bodyweightKg,
    String? videoPath,
    String? trimmedVideoPath,
    String? note,
    double? rpe,
    bool clearRpe = false,
    bool? isWarmup,
  }) {
    return LiftSet(
      id: id ?? this.id,
      exerciseId: exerciseId ?? this.exerciseId,
      exerciseName: exerciseName ?? this.exerciseName,
      performedAt: performedAt ?? this.performedAt,
      weightKg: weightKg ?? this.weightKg,
      reps: reps ?? this.reps,
      sessionId: sessionId ?? this.sessionId,
      bodyweightKg: bodyweightKg ?? this.bodyweightKg,
      videoPath: videoPath ?? this.videoPath,
      trimmedVideoPath: trimmedVideoPath ?? this.trimmedVideoPath,
      note: note ?? this.note,
      // `null` cannot mean "clear" for a nullable field, so removing the athlete's
      // manual rating needs its own flag — otherwise "clear" silently keeps the value.
      rpe: clearRpe ? null : (rpe ?? this.rpe),
      isWarmup: isWarmup ?? this.isWarmup,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'exerciseId': exerciseId,
    'exerciseName': exerciseName,
    'performedAt': dateToJson(performedAt),
    'weightKg': weightKg,
    'reps': reps.map((rep) => rep.toJson()).toList(growable: false),
    'sessionId': sessionId,
    'bodyweightKg': bodyweightKg,
    'videoPath': videoPath,
    'trimmedVideoPath': trimmedVideoPath,
    'note': note,
    'rpe': rpe,
    'isWarmup': isWarmup,
  };

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    if (other is! LiftSet) {
      return false;
    }
    if (other.id != id ||
        other.exerciseId != exerciseId ||
        other.exerciseName != exerciseName ||
        other.performedAt != performedAt ||
        other.weightKg != weightKg ||
        other.sessionId != sessionId ||
        other.bodyweightKg != bodyweightKg ||
        other.videoPath != videoPath ||
        other.trimmedVideoPath != trimmedVideoPath ||
        other.note != note ||
        other.rpe != rpe ||
        other.isWarmup != isWarmup ||
        other.reps.length != reps.length) {
      return false;
    }
    for (var i = 0; i < reps.length; i++) {
      if (other.reps[i] != reps[i]) {
        return false;
      }
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(
    id,
    exerciseId,
    exerciseName,
    performedAt,
    weightKg,
    Object.hashAll(reps),
    sessionId,
    bodyweightKg,
    videoPath,
    trimmedVideoPath,
    note,
    rpe,
    isWarmup,
  );

  @override
  String toString() =>
      'LiftSet($exerciseName, ${weightKg.toStringAsFixed(1)}kg x $repCount)';
}
