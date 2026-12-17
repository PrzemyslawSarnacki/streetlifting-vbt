import 'dart:math' as math;

import '../../core/constants/rpe_constants.dart';
import '../../core/utils/json_reader.dart';

/// How much a fitted profile can be trusted.
enum ProfileQuality {
  /// Not enough data to fit a line at all.
  insufficient,

  /// A line was fitted but the data is thin or noisy.
  low,

  /// A line was fitted with a good spread and a high R².
  high;

  /// Whether the profile can produce a %1RM estimate.
  bool get canEstimate => this != ProfileQuality.insufficient;

  String get label => switch (this) {
    ProfileQuality.insufficient => 'Not enough data',
    ProfileQuality.low => 'Rough estimate',
    ProfileQuality.high => 'Reliable',
  };

  String get explanation => switch (this) {
    ProfileQuality.insufficient =>
      'Log at least ${ProfileLimits.minimumPoints} sets at '
          '${ProfileLimits.minimumDistinctLoads} different loads.',
    ProfileQuality.low =>
      'The fit is noisy. Add sets at heavier and lighter loads to sharpen it.',
    ProfileQuality.high => 'The fit closely matches your logged sets.',
  };
}

/// One (load, velocity) observation from a logged set.
///
/// The velocity is the set's **mean concentric velocity**, which is the standard VBT
/// input: peak velocity is too sensitive to a single frame, and first-rep velocity
/// is unavailable for sets the app analysed as a whole.
class ProfilePoint {
  const ProfilePoint({
    required this.loadKg,
    required this.meanVelocity,
    required this.repCount,
    required this.recordedAt,
  });

  factory ProfilePoint.fromJson(Map<String, dynamic> json) {
    return ProfilePoint(
      loadKg: asDouble(json['loadKg']),
      meanVelocity: asDouble(json['meanVelocity']),
      repCount: asInt(json['repCount']),
      recordedAt: asDateTime(json['recordedAt']),
    );
  }

  final double loadKg;
  final double meanVelocity;
  final int repCount;
  final DateTime recordedAt;

  bool get isValid => loadKg > 0 && meanVelocity > 0;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'loadKg': loadKg,
    'meanVelocity': meanVelocity,
    'repCount': repCount,
    'recordedAt': recordedAt.toIso8601String(),
  };
}

/// A fitted load-velocity relationship for one exercise.
///
/// ## The model
///
/// For loads above roughly 55% 1RM, mean concentric velocity decreases linearly with
/// load:
///
/// ```text
///   velocity = intercept + slope × load        (slope < 0)
/// ```
///
/// Two consequences the rest of the app depends on:
///
/// * **Predicted 1RM** — the load at which velocity reaches the movement's MVT:
///   `(mvt − intercept) / slope`.
/// * **%1RM for any rep** — invert the line: heavier load ⇒ slower ⇒ higher %1RM.
///
/// ## Why this is a value object with a quality flag
///
/// A regression through three points will *always* produce numbers. Presenting those
/// numbers as fact is how a lifter ends up training off a 1RM that is 30% wrong. So
/// the fit carries its own R², point count and quality, and callers must pass through
/// [quality] before treating the output as a prescription.
class LoadVelocityProfile {
  const LoadVelocityProfile({
    required this.exerciseId,
    required this.exerciseName,
    required this.points,
    required this.slope,
    required this.intercept,
    required this.rSquared,
    required this.quality,
    required this.minimumVelocityThreshold,
    this.estimatedOneRepMaxKg,
    this.updatedAt,
  });

  /// An empty profile: no data, no estimate, never usable for prescription.
  factory LoadVelocityProfile.empty({
    required String exerciseId,
    required String exerciseName,
    required double minimumVelocityThreshold,
  }) {
    return LoadVelocityProfile(
      exerciseId: exerciseId,
      exerciseName: exerciseName,
      points: const <ProfilePoint>[],
      slope: 0,
      intercept: 0,
      rSquared: 0,
      quality: ProfileQuality.insufficient,
      minimumVelocityThreshold: minimumVelocityThreshold,
    );
  }

  final String exerciseId;
  final String exerciseName;

  /// Observations used for the fit, oldest first.
  final List<ProfilePoint> points;

  /// Change in velocity per kilogram. Negative.
  final double slope;

  /// Velocity at zero load (a mathematical anchor, not a physical claim).
  final double intercept;

  /// Coefficient of determination, 0..1.
  final double rSquared;

  final ProfileQuality quality;

  /// The movement's MVT, captured at fit time so the profile is self-contained.
  final double minimumVelocityThreshold;

  /// Estimated 1RM in kilograms, or `null` when the fit cannot support one.
  final double? estimatedOneRepMaxKg;

  final DateTime? updatedAt;

  bool get isEmpty => points.isEmpty;

  /// Heaviest load in the profile.
  double get heaviestLoadKg => points.isEmpty
      ? 0
      : points.map((point) => point.loadKg).reduce(math.max);

  /// Lightest load in the profile.
  double get lightestLoadKg => points.isEmpty
      ? 0
      : points.map((point) => point.loadKg).reduce(math.min);

  /// Distinct loads, rounded to 0.5 kg so trivially different entries collapse.
  int get distinctLoadCount =>
      points.map((point) => (point.loadKg * 2).round()).toSet().length;

  /// Velocity predicted at [loadKg], or `null` for an unusable fit.
  double? velocityAt(double loadKg) {
    if (quality == ProfileQuality.insufficient || slope >= 0) {
      return null;
    }
    final predicted = intercept + slope * loadKg;
    return predicted > 0 ? predicted : null;
  }

  /// Load predicted to produce [velocity], or `null` for an unusable fit.
  ///
  /// This is the inverse of [velocityAt] and the core of %1RM estimation.
  double? loadAt(double velocity) {
    if (quality == ProfileQuality.insufficient || slope >= 0) {
      return null;
    }
    final load = (velocity - intercept) / slope;
    return load > 0 ? load : null;
  }

  /// Fractional 1RM (0..>1) implied by a set at [loadKg] moving at [velocity].
  ///
  /// Returns `null` when the profile cannot support the estimate, or when the
  /// implied fraction is outside the physically meaningful range — an athlete who
  /// logged a set faster than their MVT has data the model must not paper over.
  double? fractionalOneRepMax({
    required double loadKg,
    required double velocity,
  }) {
    final estimatedMax = estimatedOneRepMaxKg;
    if (estimatedMax == null || estimatedMax <= 0) {
      return null;
    }
    final fraction = loadKg / estimatedMax;
    if (fraction <= 0 || fraction > 1.05) {
      return null;
    }
    return fraction;
  }

  /// Fits a profile to [points].
  ///
  /// Fitting is deliberately conservative in three ways, each guarding a specific
  /// way real gym data produces nonsense:
  ///
  /// 1. **Light sets are excluded.** Below [ProfileLimits.minimumLoadFractionForFit]
  ///    of the best load the relationship is not linear, and including warm-ups
  ///    flattens the slope, inflating the 1RM.
  /// 2. **Duplicate loads are averaged.** Sets at the same weight are one x-value;
  ///    averaging them weights the fit by how many sets the athlete happened to do.
  /// 3. **The 1RM is clamped** to `[heaviest, heaviest × 1.6]`. A steep slope
  ///    extrapolated to the MVT can imply a 1RM twice anything ever lifted, which is
  ///    arithmetically valid and coaching nonsense.
  factory LoadVelocityProfile.fit({
    required String exerciseId,
    required String exerciseName,
    required List<ProfilePoint> points,
    required double minimumVelocityThreshold,
    DateTime? updatedAt,
  }) {
    final valid = points.where((point) => point.isValid).toList()
      ..sort((a, b) => a.recordedAt.compareTo(b.recordedAt));

    final pointsOnly = LoadVelocityProfile.empty(
      exerciseId: exerciseId,
      exerciseName: exerciseName,
      minimumVelocityThreshold: minimumVelocityThreshold,
    ).copyWithPoints(valid, updatedAt: updatedAt);

    if (valid.length < ProfileLimits.minimumPoints) {
      return pointsOnly;
    }

    final heaviest = valid.map((point) => point.loadKg).reduce(math.max);
    final floor = heaviest * ProfileLimits.minimumLoadFractionForFit;
    final forFit = valid.where((point) => point.loadKg >= floor).toList();

    final averaged = _averageByLoad(forFit);
    if (averaged.length < ProfileLimits.minimumDistinctLoads) {
      return pointsOnly;
    }

    final spread = _loadSpread(averaged);
    if (spread < ProfileLimits.minimumLoadSpreadFraction) {
      return pointsOnly;
    }

    final (slope, intercept, rSquared) = _leastSquares(averaged);
    if (slope >= 0) {
      // Velocity rising with load is not a weaker athlete, it is bad data. Refusing
      // the fit is safer than reporting a 1RM from it.
      return pointsOnly;
    }

    final rawOneRepMax =
        (minimumVelocityThreshold - intercept) / slope;
    final clampedOneRepMax = rawOneRepMax.clamp(
      heaviest * ProfileLimits.minimumOneRepMaxMultiple,
      heaviest * ProfileLimits.maximumOneRepMaxMultiple,
    );

    final quality = _classify(
      pointCount: valid.length,
      distinctLoads: averaged.length,
      rSquared: rSquared,
    );

    return LoadVelocityProfile(
      exerciseId: exerciseId,
      exerciseName: exerciseName,
      points: valid,
      slope: slope,
      intercept: intercept,
      rSquared: rSquared,
      quality: quality,
      minimumVelocityThreshold: minimumVelocityThreshold,
      estimatedOneRepMaxKg: clampedOneRepMax,
      updatedAt: updatedAt ?? DateTime.now(),
    );
  }

  /// Quality classification, shared by the factory and the UI.
  static ProfileQuality _classify({
    required int pointCount,
    required int distinctLoads,
    required double rSquared,
  }) {
    if (pointCount < ProfileLimits.minimumPoints ||
        distinctLoads < ProfileLimits.minimumDistinctLoads) {
      return ProfileQuality.insufficient;
    }
    if (rSquared < ProfileLimits.minimumRSquared) {
      return ProfileQuality.low;
    }
    if (rSquared >= ProfileLimits.highConfidenceRSquared) {
      return ProfileQuality.high;
    }
    return ProfileQuality.low;
  }

  /// Collapses repeated loads into their mean velocity.
  static List<ProfilePoint> _averageByLoad(List<ProfilePoint> points) {
    final buckets = <int, List<ProfilePoint>>{};
    for (final point in points) {
      // Half-kilogram buckets: plates come in 1.25 kg pairs, so 0.5 kg is the
      // finest real distinction between two logged loads.
      final key = (point.loadKg * 2).round();
      buckets.putIfAbsent(key, () => <ProfilePoint>[]).add(point);
    }

    final averaged = <ProfilePoint>[];
    for (final bucket in buckets.values) {
      final load = bucket.map((point) => point.loadKg).reduce((a, b) => a + b) /
          bucket.length;
      final velocity =
          bucket.map((point) => point.meanVelocity).reduce((a, b) => a + b) /
          bucket.length;
      averaged.add(
        ProfilePoint(
          loadKg: load,
          meanVelocity: velocity,
          repCount: bucket
              .map((point) => point.repCount)
              .reduce((a, b) => a + b),
          recordedAt: bucket.last.recordedAt,
        ),
      );
    }
    averaged.sort((a, b) => a.loadKg.compareTo(b.loadKg));
    return averaged;
  }

  /// Load spread normalised by the heaviest load.
  static double _loadSpread(List<ProfilePoint> points) {
    if (points.length < 2) {
      return 0;
    }
    final loads = points.map((point) => point.loadKg);
    final heaviest = loads.reduce(math.max);
    final lightest = loads.reduce(math.min);
    return heaviest <= 0 ? 0 : (heaviest - lightest) / heaviest;
  }

  /// Ordinary least squares for `velocity = intercept + slope × load`.
  static (double slope, double intercept, double rSquared) _leastSquares(
    List<ProfilePoint> points,
  ) {
    final count = points.length;
    var sumX = 0.0;
    var sumY = 0.0;
    for (final point in points) {
      sumX += point.loadKg;
      sumY += point.meanVelocity;
    }
    final meanX = sumX / count;
    final meanY = sumY / count;

    var covariance = 0.0;
    var varianceX = 0.0;
    var varianceY = 0.0;
    for (final point in points) {
      final dx = point.loadKg - meanX;
      final dy = point.meanVelocity - meanY;
      covariance += dx * dy;
      varianceX += dx * dx;
      varianceY += dy * dy;
    }

    if (varianceX == 0) {
      return (0, meanY, 0);
    }

    final slope = covariance / varianceX;
    final intercept = meanY - slope * meanX;

    // R² = (explained variance) / (total variance); 0 when y never varies, because
    // a flat velocity across all loads says nothing about the slope.
    final rSquared = varianceY == 0
        ? 0.0
        : (covariance * covariance) / (varianceX * varianceY);

    return (slope, intercept, rSquared.clamp(0.0, 1.0));
  }

  LoadVelocityProfile copyWithPoints(
    List<ProfilePoint> points, {
    DateTime? updatedAt,
  }) {
    return LoadVelocityProfile(
      exerciseId: exerciseId,
      exerciseName: exerciseName,
      points: points,
      slope: slope,
      intercept: intercept,
      rSquared: rSquared,
      quality: quality,
      minimumVelocityThreshold: minimumVelocityThreshold,
      estimatedOneRepMaxKg: estimatedOneRepMaxKg,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'exerciseId': exerciseId,
    'exerciseName': exerciseName,
    'points': points.map((point) => point.toJson()).toList(growable: false),
    'slope': slope,
    'intercept': intercept,
    'rSquared': rSquared,
    'quality': quality.name,
    'minimumVelocityThreshold': minimumVelocityThreshold,
    'estimatedOneRepMaxKg': estimatedOneRepMaxKg,
    'updatedAt': updatedAt?.toIso8601String(),
  };

  factory LoadVelocityProfile.fromJson(Map<String, dynamic> json) {
    return LoadVelocityProfile(
      exerciseId: asString(json['exerciseId']),
      exerciseName: asString(json['exerciseName'], fallback: 'Unknown lift'),
      points: asJsonList<ProfilePoint>(json['points'], ProfilePoint.fromJson),
      slope: asDouble(json['slope']),
      intercept: asDouble(json['intercept']),
      rSquared: asDouble(json['rSquared']),
      quality: enumByNameOr(
        ProfileQuality.values,
        json['quality'],
        ProfileQuality.insufficient,
      ),
      minimumVelocityThreshold: asDouble(
        json['minimumVelocityThreshold'],
        fallback: MinimumVelocityThresholds.unknown,
      ),
      estimatedOneRepMaxKg: asDoubleOrNull(json['estimatedOneRepMaxKg']),
      updatedAt: asDateTimeOrNull(json['updatedAt']),
    );
  }

  @override
  String toString() =>
      'LoadVelocityProfile($exerciseId, ${points.length} points, '
      'R²=${rSquared.toStringAsFixed(2)}, ${quality.name})';
}

/// A single point of a rendered profile chart.
class ProfileChartPoint {
  const ProfileChartPoint({
    required this.loadKg,
    required this.velocity,
    required this.isMeasured,
  });

  final double loadKg;
  final double velocity;

  /// `true` for a logged set, `false` for a point on the fitted line.
  final bool isMeasured;
}
