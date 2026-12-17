import 'dart:math' as math;

import '../../core/constants/analysis_constants.dart';
import '../../core/utils/json_reader.dart';

/// Coaching-intent band derived from mean concentric velocity.
///
/// The thresholds live in [VelocityThresholds] so they can be tuned per athlete
/// or per exercise without touching this enum.
enum VelocityZone {
  speed,
  strengthSpeed,
  speedStrength,
  strength;

  /// Classifies a mean concentric velocity (m/s).
  ///
  /// A non-positive value is treated as "no data" and mapped to [strength],
  /// the lowest band; callers should check [Metrics.hasVelocity] first.
  static VelocityZone fromMeanVelocity(double meanVelocity) {
    if (meanVelocity >= VelocityThresholds.speed) {
      return VelocityZone.speed;
    }
    if (meanVelocity >= VelocityThresholds.strengthSpeed) {
      return VelocityZone.strengthSpeed;
    }
    if (meanVelocity >= VelocityThresholds.speedStrength) {
      return VelocityZone.speedStrength;
    }
    return VelocityZone.strength;
  }

  String get label => switch (this) {
    VelocityZone.speed => 'Speed',
    VelocityZone.strengthSpeed => 'Strength-speed',
    VelocityZone.speedStrength => 'Speed-strength',
    VelocityZone.strength => 'Strength',
  };

  String get description => switch (this) {
    VelocityZone.speed => 'Explosive intent, low load',
    VelocityZone.strengthSpeed => 'Power emphasis',
    VelocityZone.speedStrength => 'Strength emphasis',
    VelocityZone.strength => 'Max-effort strength',
  };
}

/// Kinematic summary for a rep, a set or a whole session.
///
/// All velocities are metres per second of *barbell displacement*, ROM is in
/// metres and durations are wall-clock. `null` means "not measured" (e.g.
/// eccentric velocity for lifts without a lowering phase).
class Metrics {
  const Metrics({
    required this.meanConcentricVelocity,
    required this.peakConcentricVelocity,
    required this.romMeters,
    required this.concentricDuration,
    this.meanEccentricVelocity,
    this.eccentricDuration = Duration.zero,
    this.pauseDuration = Duration.zero,
    this.velocityLossPercent = 0,
    this.estimatedRpe,
  });

  factory Metrics.fromJson(Map<String, dynamic> json) {
    return Metrics(
      meanConcentricVelocity: asDouble(json['meanConcentricVelocity']),
      peakConcentricVelocity: asDouble(json['peakConcentricVelocity']),
      meanEccentricVelocity: asDoubleOrNull(json['meanEccentricVelocity']),
      romMeters: asDouble(json['romMeters']),
      concentricDuration: microsToDuration(json['concentricDurationUs']),
      eccentricDuration: microsToDuration(json['eccentricDurationUs']),
      pauseDuration: microsToDuration(json['pauseDurationUs']),
      velocityLossPercent: asDouble(json['velocityLossPercent']),
      estimatedRpe: asDoubleOrNull(json['estimatedRpe']),
    );
  }

  static const Metrics empty = Metrics(
    meanConcentricVelocity: 0,
    peakConcentricVelocity: 0,
    romMeters: 0,
    concentricDuration: Duration.zero,
  );

  final double meanConcentricVelocity;
  final double peakConcentricVelocity;
  final double? meanEccentricVelocity;
  final double romMeters;
  final Duration concentricDuration;
  final Duration eccentricDuration;

  /// Time spent motionless at the turnaround (pause squats, bench pauses).
  final Duration pauseDuration;

  /// Velocity drop relative to the fastest rep in the set, as a 0..1 ratio.
  final double velocityLossPercent;

  /// Estimated RPE (1..10) from the velocity model; `null` when unavailable.
  final double? estimatedRpe;

  bool get hasVelocity => meanConcentricVelocity > 0;

  bool get hasSignal => hasVelocity || romMeters > 0;

  VelocityZone get zone =>
      VelocityZone.fromMeanVelocity(meanConcentricVelocity);

  /// Combines rep-level metrics into set/session level metrics.
  ///
  /// Semantics (documented so analytics stay predictable):
  /// * mean velocity -> arithmetic mean across reps
  /// * peak velocity -> maximum across reps
  /// * ROM -> mean across reps
  /// * concentric duration -> sum (total time under load)
  /// * pause -> mean across reps
  /// * velocity loss -> worst (maximum) value in the set
  /// * estimated RPE -> last available value (end-of-set fatigue)
  static Metrics aggregate(Iterable<Metrics> items) {
    final metrics = items.toList(growable: false);
    if (metrics.isEmpty) {
      return empty;
    }

    var meanSum = 0.0;
    var peakMax = 0.0;
    var romSum = 0.0;
    var eccentricSum = 0.0;
    var eccentricCount = 0;
    var concentricMicros = 0;
    var pauseMicros = 0;
    var worstVelocityLoss = 0.0;
    double? lastRpe;

    for (final item in metrics) {
      meanSum += item.meanConcentricVelocity;
      peakMax = math.max(peakMax, item.peakConcentricVelocity);
      romSum += item.romMeters;
      concentricMicros += item.concentricDuration.inMicroseconds;
      pauseMicros += item.pauseDuration.inMicroseconds;
      worstVelocityLoss = math.max(worstVelocityLoss, item.velocityLossPercent);
      lastRpe = item.estimatedRpe ?? lastRpe;

      final eccentric = item.meanEccentricVelocity;
      if (eccentric != null) {
        eccentricSum += eccentric;
        eccentricCount++;
      }
    }

    final count = metrics.length;
    return Metrics(
      meanConcentricVelocity: meanSum / count,
      peakConcentricVelocity: peakMax,
      meanEccentricVelocity: eccentricCount == 0
          ? null
          : eccentricSum / eccentricCount,
      romMeters: romSum / count,
      concentricDuration: Duration(microseconds: concentricMicros),
      pauseDuration: Duration(microseconds: pauseMicros ~/ count),
      velocityLossPercent: worstVelocityLoss,
      estimatedRpe: lastRpe,
    );
  }

  Metrics copyWith({
    double? meanConcentricVelocity,
    double? peakConcentricVelocity,
    double? meanEccentricVelocity,
    double? romMeters,
    Duration? concentricDuration,
    Duration? eccentricDuration,
    Duration? pauseDuration,
    double? velocityLossPercent,
    double? estimatedRpe,
  }) {
    return Metrics(
      meanConcentricVelocity:
          meanConcentricVelocity ?? this.meanConcentricVelocity,
      peakConcentricVelocity:
          peakConcentricVelocity ?? this.peakConcentricVelocity,
      meanEccentricVelocity:
          meanEccentricVelocity ?? this.meanEccentricVelocity,
      romMeters: romMeters ?? this.romMeters,
      concentricDuration: concentricDuration ?? this.concentricDuration,
      eccentricDuration: eccentricDuration ?? this.eccentricDuration,
      pauseDuration: pauseDuration ?? this.pauseDuration,
      velocityLossPercent: velocityLossPercent ?? this.velocityLossPercent,
      estimatedRpe: estimatedRpe ?? this.estimatedRpe,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'meanConcentricVelocity': meanConcentricVelocity,
    'peakConcentricVelocity': peakConcentricVelocity,
    'meanEccentricVelocity': meanEccentricVelocity,
    'romMeters': romMeters,
    'concentricDurationUs': concentricDuration.inMicroseconds,
    'eccentricDurationUs': eccentricDuration.inMicroseconds,
    'pauseDurationUs': pauseDuration.inMicroseconds,
    'velocityLossPercent': velocityLossPercent,
    'estimatedRpe': estimatedRpe,
  };

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is Metrics &&
            other.meanConcentricVelocity == meanConcentricVelocity &&
            other.peakConcentricVelocity == peakConcentricVelocity &&
            other.meanEccentricVelocity == meanEccentricVelocity &&
            other.romMeters == romMeters &&
            other.concentricDuration == concentricDuration &&
            other.eccentricDuration == eccentricDuration &&
            other.pauseDuration == pauseDuration &&
            other.velocityLossPercent == velocityLossPercent &&
            other.estimatedRpe == estimatedRpe;
  }

  @override
  int get hashCode => Object.hash(
    meanConcentricVelocity,
    peakConcentricVelocity,
    meanEccentricVelocity,
    romMeters,
    concentricDuration,
    eccentricDuration,
    pauseDuration,
    velocityLossPercent,
    estimatedRpe,
  );

  @override
  String toString() =>
      'Metrics(mcv: ${meanConcentricVelocity.toStringAsFixed(2)} m/s, '
      'pv: ${peakConcentricVelocity.toStringAsFixed(2)} m/s, '
      'rom: ${romMeters.toStringAsFixed(2)} m)';
}
