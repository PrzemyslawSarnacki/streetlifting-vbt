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
    this.oneRepMaxLowKg,
    this.oneRepMaxHighKg,
    this.asOf,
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

  /// Likely range of the 1RM (about 80 %), or `null` without an estimate.
  final double? oneRepMaxLowKg;
  final double? oneRepMaxHighKg;

  /// The moment the estimate describes: sets after it were not seen.
  final DateTime? asOf;

  final DateTime? updatedAt;

  bool get isEmpty => points.isEmpty;

  /// Heaviest load in the profile.
  double get heaviestLoadKg =>
      points.isEmpty ? 0 : points.map((point) => point.loadKg).reduce(math.max);

  /// Lightest load in the profile.
  double get lightestLoadKg =>
      points.isEmpty ? 0 : points.map((point) => point.loadKg).reduce(math.min);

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

  /// Fits a profile to [points], as it stood at [asOf] (default: the latest point).
  ///
  /// ## The estimate
  ///
  /// Each set counts by its age: `w = 2^(−age / half-life)` with a four-week
  /// half-life ([ProfileLimits.recencyHalfLife]), so the line follows the athlete's
  /// current strength rather than their whole history. Sets after [asOf] are not
  /// seen, so evaluating at past dates gives the max as it was then.
  ///
  /// Two estimates of the 1RM are then combined by how sure each is:
  ///
  /// * **the athlete's own line**, `v = a + b·load` by weighted least squares, read at
  ///   the movement's MVT: `(mvt − a) / b`. Its standard error comes from the sets'
  ///   scatter around the line and how far the line is extrapolated;
  /// * **the group equation**, when [groupFraction] gives one (the share of 1RM a load
  ///   moved at a velocity is, averaged over lifters): `load / fraction(v)` over the
  ///   recent sets, with lifters' typical ±8 % spread as its error.
  ///
  /// `estimate = (E₁/σ₁² + E₂/σ₂²) / (1/σ₁² + 1/σ₂²)`. Clean data at several loads
  /// mostly speaks for itself; sets all at one load lean on the group equation; a lift
  /// without one uses the line alone.
  ///
  /// ## Guards
  ///
  /// 1. **Light sets are excluded.** Below [ProfileLimits.minimumLoadFractionForFit]
  ///    of the recent best load the relationship is not linear.
  /// 2. **Repeated loads are averaged** (recency-weighted) and count as one point, as
  ///    recent as the latest set in it: the number of sets at a weight is not evidence.
  /// 3. **The 1RM is clamped** to `[recent heaviest, recent heaviest × 1.6]`: what was
  ///    lifted in the last half-life, the athlete can lift.
  factory LoadVelocityProfile.fit({
    required String exerciseId,
    required String exerciseName,
    required List<ProfilePoint> points,
    required double minimumVelocityThreshold,
    DateTime? asOf,
    double? Function(double velocity)? groupFraction,
    DateTime? updatedAt,
  }) {
    final valid = points.where((point) => point.isValid).toList()
      ..sort((a, b) => a.recordedAt.compareTo(b.recordedAt));

    final pointsOnly = LoadVelocityProfile.empty(
      exerciseId: exerciseId,
      exerciseName: exerciseName,
      minimumVelocityThreshold: minimumVelocityThreshold,
    ).copyWithPoints(valid, updatedAt: updatedAt);

    if (valid.isEmpty) {
      return pointsOnly;
    }
    final at = asOf ?? valid.last.recordedAt;
    final weighted = <(ProfilePoint, double)>[
      for (final point in valid)
        if (!point.recordedAt.isAfter(at))
          if (recencyWeight(point.recordedAt, at) case final w
              when w >= ProfileLimits.minimumRecencyWeight)
            (point, w),
    ];
    if (weighted.length < ProfileLimits.minimumPoints) {
      return pointsOnly;
    }

    final recent = weighted.where((entry) => entry.$2 >= 0.5).toList();
    final heaviest = (recent.isEmpty ? weighted : recent)
        .map((entry) => entry.$1.loadKg)
        .reduce(math.max);
    final floor = heaviest * ProfileLimits.minimumLoadFractionForFit;
    final buckets = _averageByLoad(<(ProfilePoint, double)>[
      for (final entry in weighted)
        if (entry.$1.loadKg >= floor) entry,
    ]);

    final line = _ownLine(buckets, minimumVelocityThreshold);
    final group = groupFraction == null
        ? null
        : _groupEstimate(buckets, groupFraction);
    if (line == null && group == null) {
      return pointsOnly;
    }

    // Inverse-variance combination of whichever estimates there are.
    var precision = 0.0;
    var sum = 0.0;
    for (final (estimate, error) in <(double, double)>[
      ?line?.oneRepMax,
      ?group,
    ]) {
      final p = 1 / (error * error);
      precision += p;
      sum += estimate * p;
    }
    final minimum = heaviest * ProfileLimits.minimumOneRepMaxMultiple;
    final maximum = heaviest * ProfileLimits.maximumOneRepMaxMultiple;
    final estimate = (sum / precision).clamp(minimum, maximum);
    final margin = ProfileLimits.rangeStandardErrors / math.sqrt(precision);

    final quality = line == null
        ? ProfileQuality.low
        : _classify(
            pointCount: weighted.length,
            distinctLoads: buckets.length,
            rSquared: line.rSquared,
          );

    return LoadVelocityProfile(
      exerciseId: exerciseId,
      exerciseName: exerciseName,
      points: valid,
      slope: line?.slope ?? 0,
      intercept: line?.intercept ?? 0,
      rSquared: line?.rSquared ?? 0,
      quality: quality,
      minimumVelocityThreshold: minimumVelocityThreshold,
      estimatedOneRepMaxKg: estimate,
      oneRepMaxLowKg: (estimate - margin).clamp(minimum, estimate),
      oneRepMaxHighKg: (estimate + margin).clamp(estimate, maximum),
      asOf: at,
      updatedAt: updatedAt ?? DateTime.now(),
    );
  }

  /// How much a set from [recordedAt] counts at [at]: 1 on the day, ½ a half-life
  /// earlier.
  static double recencyWeight(DateTime recordedAt, DateTime at) {
    final age = at.difference(recordedAt);
    return math
        .pow(0.5, age.inMinutes / ProfileLimits.recencyHalfLife.inMinutes)
        .toDouble();
  }

  /// The athlete's own line through [buckets] and the 1RM it reaches at [mvt] with
  /// that estimate's standard error; `null` when the loads cannot support a line.
  static ({
    double slope,
    double intercept,
    double rSquared,
    (double, double) oneRepMax,
  })?
  _ownLine(List<_Bucket> buckets, double mvt) {
    if (buckets.length < ProfileLimits.minimumDistinctLoads ||
        _loadSpread(buckets) < ProfileLimits.minimumLoadSpreadFraction) {
      return null;
    }
    var weights = 0.0, weightsSquared = 0.0, meanX = 0.0, meanY = 0.0;
    for (final b in buckets) {
      weights += b.weight;
      weightsSquared += b.weight * b.weight;
      meanX += b.weight * b.loadKg;
      meanY += b.weight * b.velocity;
    }
    meanX /= weights;
    meanY /= weights;
    var sxy = 0.0, sxx = 0.0, syy = 0.0;
    for (final b in buckets) {
      final dx = b.loadKg - meanX, dy = b.velocity - meanY;
      sxy += b.weight * dx * dy;
      sxx += b.weight * dx * dx;
      syy += b.weight * dy * dy;
    }
    if (sxx == 0) {
      return null;
    }
    final slope = sxy / sxx;
    if (slope >= 0) {
      // Velocity rising with load is not a weaker athlete, it is bad data.
      return null;
    }
    final intercept = meanY - slope * meanX;
    // R² = explained / total variance; 0 when velocity never varies.
    final rSquared = syy == 0 ? 0.0 : (sxy * sxy / (sxx * syy)).clamp(0.0, 1.0);

    // Scatter of a set around the line, from the weighted residuals with the two
    // fitted parameters taken off the effective count, never below day-to-day noise.
    final effective = weights * weights / weightsSquared;
    var residuals = 0.0;
    for (final b in buckets) {
      final r = b.velocity - (intercept + slope * b.loadKg);
      residuals += b.weight * r * r;
    }
    final scatter = effective > 2
        ? math.sqrt(residuals / weights * effective / (effective - 2))
        : 0.0;
    final noise = math.max(scatter, ProfileLimits.velocityNoise);

    // Standard error of the line at the 1RM, turned into kilograms by the slope.
    final oneRepMax = (mvt - intercept) / slope;
    final spread = sxx / weights * effective;
    final dx = oneRepMax - meanX;
    final error =
        noise * math.sqrt(1 / effective + dx * dx / spread) / slope.abs();
    return (
      slope: slope,
      intercept: intercept,
      rSquared: rSquared,
      oneRepMax: (oneRepMax, error),
    );
  }

  /// The group equation's 1RM over [buckets] (recency-weighted) and its error.
  static (double, double)? _groupEstimate(
    List<_Bucket> buckets,
    double? Function(double velocity) fraction,
  ) {
    var weights = 0.0, sum = 0.0;
    for (final b in buckets) {
      final share = fraction(b.velocity);
      if (share == null || share <= 0) {
        continue;
      }
      weights += b.weight;
      sum += b.weight * b.loadKg / share;
    }
    if (weights == 0) {
      return null;
    }
    final estimate = sum / weights;
    return (estimate, estimate * ProfileLimits.groupEquationSpread);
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

  /// Collapses repeated loads into one point each: the recency-weighted mean
  /// velocity, counting as much as the latest set at that load.
  static List<_Bucket> _averageByLoad(List<(ProfilePoint, double)> points) {
    final buckets = <int, List<(ProfilePoint, double)>>{};
    for (final entry in points) {
      // Half-kilogram buckets: plates come in 1.25 kg pairs, so 0.5 kg is the
      // finest real distinction between two logged loads.
      final key = (entry.$1.loadKg * 2).round();
      buckets.putIfAbsent(key, () => <(ProfilePoint, double)>[]).add(entry);
    }
    final averaged = <_Bucket>[
      for (final bucket in buckets.values)
        () {
          var weights = 0.0, load = 0.0, velocity = 0.0, latest = 0.0;
          for (final (point, w) in bucket) {
            weights += w;
            load += w * point.loadKg;
            velocity += w * point.meanVelocity;
            latest = math.max(latest, w);
          }
          return _Bucket(load / weights, velocity / weights, latest);
        }(),
    ]..sort((a, b) => a.loadKg.compareTo(b.loadKg));
    return averaged;
  }

  /// Load spread normalised by the heaviest load.
  static double _loadSpread(List<_Bucket> points) {
    if (points.length < 2) {
      return 0;
    }
    final loads = points.map((point) => point.loadKg);
    final heaviest = loads.reduce(math.max);
    final lightest = loads.reduce(math.min);
    return heaviest <= 0 ? 0 : (heaviest - lightest) / heaviest;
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
      oneRepMaxLowKg: oneRepMaxLowKg,
      oneRepMaxHighKg: oneRepMaxHighKg,
      asOf: asOf,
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
    'oneRepMaxLowKg': oneRepMaxLowKg,
    'oneRepMaxHighKg': oneRepMaxHighKg,
    'asOf': asOf?.toIso8601String(),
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
      oneRepMaxLowKg: asDoubleOrNull(json['oneRepMaxLowKg']),
      oneRepMaxHighKg: asDoubleOrNull(json['oneRepMaxHighKg']),
      asOf: asDateTimeOrNull(json['asOf']),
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

/// Logged sets at one load, merged: recency-weighted means, counting as much as the
/// latest of them.
class _Bucket {
  const _Bucket(this.loadKg, this.velocity, this.weight);

  final double loadKg;
  final double velocity;
  final double weight;
}
