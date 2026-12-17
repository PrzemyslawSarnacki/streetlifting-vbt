import '../../core/utils/json_reader.dart';

/// Per-rep joint-angle extremes, captured while the pose track is still in hand.
///
/// Kept on the rep (rather than recomputed from the pose track on every render)
/// so the numbers survive logging, CSV export and a screen that no longer has the
/// video loaded. `null` means the pose model could not resolve that joint.
class JointAngleSummary {
  const JointAngleSummary({
    this.minKnee,
    this.maxKnee,
    this.minElbow,
    this.maxElbow,
    this.minHip,
    this.maxHip,
    this.meanTorso,
  });

  factory JointAngleSummary.fromJson(Map<String, dynamic> json) {
    return JointAngleSummary(
      minKnee: asDoubleOrNull(json['minKnee']),
      maxKnee: asDoubleOrNull(json['maxKnee']),
      minElbow: asDoubleOrNull(json['minElbow']),
      maxElbow: asDoubleOrNull(json['maxElbow']),
      minHip: asDoubleOrNull(json['minHip']),
      maxHip: asDoubleOrNull(json['maxHip']),
      meanTorso: asDoubleOrNull(json['meanTorso']),
    );
  }

  static const JointAngleSummary empty = JointAngleSummary();

  /// Deepest knee flexion in the rep (smallest interior angle), degrees.
  final double? minKnee;

  /// Most extended knee in the rep, degrees.
  final double? maxKnee;

  /// Deepest elbow flexion in the rep, degrees.
  final double? minElbow;

  /// Most extended elbow in the rep, degrees.
  final double? maxElbow;

  /// Deepest hip angle in the rep, degrees.
  final double? minHip;

  /// Most open hip angle in the rep, degrees.
  final double? maxHip;

  /// Mean torso inclination from vertical, degrees.
  final double? meanTorso;

  bool get isEmpty =>
      minKnee == null &&
      maxKnee == null &&
      minElbow == null &&
      maxElbow == null &&
      minHip == null &&
      maxHip == null &&
      meanTorso == null;

  /// Knee excursion (how many degrees the knee travelled), when known.
  double? get kneeExcursion =>
      minKnee == null || maxKnee == null ? null : maxKnee! - minKnee!;

  /// Elbow excursion, when known.
  double? get elbowExcursion =>
      minElbow == null || maxElbow == null ? null : maxElbow! - minElbow!;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'minKnee': minKnee,
    'maxKnee': maxKnee,
    'minElbow': minElbow,
    'maxElbow': maxElbow,
    'minHip': minHip,
    'maxHip': maxHip,
    'meanTorso': meanTorso,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is JointAngleSummary &&
          other.minKnee == minKnee &&
          other.maxKnee == maxKnee &&
          other.minElbow == minElbow &&
          other.maxElbow == maxElbow &&
          other.minHip == minHip &&
          other.maxHip == maxHip &&
          other.meanTorso == meanTorso;

  @override
  int get hashCode => Object.hash(
    minKnee,
    maxKnee,
    minElbow,
    maxElbow,
    minHip,
    maxHip,
    meanTorso,
  );
}

/// How well one rep satisfies the movement, scored out of 100.
///
/// The four components come straight from the KineticAI reference model:
///
/// | Component   | Max | Meaning                                         |
/// |-------------|-----|-------------------------------------------------|
/// | [rangeScore]| 40  | ROM relative to the movement's expected ROM     |
/// | [timingScore]| 25 | Slowest of the two phases vs. a 0.5 s reference |
/// | [consistencyScore]| 20 | Tempo vs. the set's median rep             |
/// | [coverageScore]| 15 | Mean tracking confidence while the rep ran   |
///
/// A score is a coaching hint, not a competition verdict: depth remains the job
/// of [DepthJudgement], and the two are never blended into one number.
class RepQuality {
  const RepQuality({
    required this.score,
    required this.rangeScore,
    required this.timingScore,
    required this.consistencyScore,
    required this.coverageScore,
    required this.trackingConfidence,
    this.angles = JointAngleSummary.empty,
  });

  factory RepQuality.fromJson(Map<String, dynamic> json) {
    return RepQuality(
      score: asInt(json['score']),
      rangeScore: asDouble(json['rangeScore']),
      timingScore: asDouble(json['timingScore']),
      consistencyScore: asDouble(json['consistencyScore']),
      coverageScore: asDouble(json['coverageScore']),
      trackingConfidence: asDouble(json['trackingConfidence']),
      angles: json['angles'] == null
          ? JointAngleSummary.empty
          : JointAngleSummary.fromJson(asJsonMap(json['angles'])),
    );
  }

  /// Overall score, `0..100`.
  final int score;

  /// Range-of-motion component, `0..40`.
  final double rangeScore;

  /// Phase-timing component, `0..25`.
  final double timingScore;

  /// Tempo-consistency component, `0..20`.
  final double consistencyScore;

  /// Tracking-coverage component, `0..15`.
  final double coverageScore;

  /// Mean confidence of the tracked samples during the rep, `0..1`.
  final double trackingConfidence;

  /// Angle extremes for this rep, used by the stats panel and the notes.
  final JointAngleSummary angles;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'score': score,
    'rangeScore': rangeScore,
    'timingScore': timingScore,
    'consistencyScore': consistencyScore,
    'coverageScore': coverageScore,
    'trackingConfidence': trackingConfidence,
    'angles': angles.toJson(),
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is RepQuality &&
          other.score == score &&
          other.rangeScore == rangeScore &&
          other.timingScore == timingScore &&
          other.consistencyScore == consistencyScore &&
          other.coverageScore == coverageScore &&
          other.trackingConfidence == trackingConfidence &&
          other.angles == angles;

  @override
  int get hashCode => Object.hash(
    score,
    rangeScore,
    timingScore,
    consistencyScore,
    coverageScore,
    trackingConfidence,
    angles,
  );
}
