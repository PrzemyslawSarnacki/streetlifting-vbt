/// Velocity-based RPE estimation and load-velocity profiling.
///
/// ## Where these numbers come from
///
/// The model is the standard VBT approach (González-Badillo & Sánchez-Medina;
/// Helms et al.): every lift has a **minimum velocity threshold (MVT)** — the mean
/// concentric velocity of a true 1RM — and a roughly linear relationship between
/// load and velocity above ~55% 1RM. Fit that line through the athlete's own logged
/// sets and you can convert *"this rep moved at 0.42 m/s"* into *"this is about 80%
/// of your 1RM, you have ~2 reps in reserve"*.
///
/// Nothing here is derived from a formula the app invented, and every threshold is
/// adjustable — a coach who disagrees with a table can change one constant.
library;

/// Minimum velocity threshold (MVT) per movement.
///
/// The mean concentric velocity at 1RM. Values are drawn from published VBT
/// literature ranges and are deliberately the *midpoint* of each range: a single
/// number must serve every athlete, and erring high makes the app slightly
/// conservative about 1RM rather than optimistic.
///
/// Because MVT is a property of the *movement and its biomechanics* rather than the
/// athlete, this is keyed by movement pattern and is not user-configurable. The
/// athlete-specific adaptation happens through the fitted profile instead.
abstract final class MinimumVelocityThresholds {
  /// Squat: high systemic load, high absolute MVT.
  static const double squat = 0.32;

  /// Bench press: small range of motion, lowest MVT of the three powerlifts.
  static const double benchPress = 0.17;

  /// Deadlift: heaviest absolute loads, low MVT.
  static const double deadlift = 0.20;

  /// Pull-up: bodyweight-plus-load, moderate MVT.
  static const double pullUp = 0.22;

  /// Dip: short ROM, similar to bench.
  static const double dip = 0.20;

  /// Muscle-up: explosive, so the 1RM rep still moves comparatively fast.
  static const double muscleUp = 0.30;

  /// Fallback when the movement is unknown.
  ///
  /// Chosen as the median of the documented values so an unrecognised exercise
  /// produces a plausible estimate rather than a wild one.
  static const double unknown = 0.24;
}

/// Load-velocity profile fitting limits.
abstract final class ProfileLimits {
  /// Minimum logged points before a line may be fitted.
  ///
  /// Two points determine a line but give no way to detect a bad one — a set of
  /// fives and a mis-logged single would produce a confident, useless slope. Three
  /// is the smallest number that allows the fit quality to be judged.
  static const int minimumPoints = 3;

  /// Minimum number of *distinct* loads required.
  ///
  /// Three sets at the same weight are one x-value; the slope is undefined. This is
  /// the most common way an athlete accidentally builds a meaningless profile.
  static const int minimumDistinctLoads = 2;

  /// Minimum load spread as a fraction of the heaviest load.
  ///
  /// Two loads 2.5 kg apart produce a slope dominated by measurement noise. 10% of
  /// the top load is wide enough to be informative and narrow enough to be
  /// achievable in one session.
  static const double minimumLoadSpreadFraction = 0.10;

  /// Minimum coefficient of determination (R²) for the fit to be trusted.
  ///
  /// 0.60 is intentionally permissive: real gym data is noisy, and a usable profile
  /// today beats a perfect one never. Below this the estimate is still shown but
  /// flagged as low confidence.
  static const double minimumRSquared = 0.60;

  /// R² at or above which the profile is reported as high confidence.
  static const double highConfidenceRSquared = 0.85;

  /// Maximum plausible 1RM as a multiple of the heaviest logged load.
  ///
  /// A shallow slope extrapolated to the MVT can imply an absurd 1RM. Capping at
  /// 1.6× the heaviest set keeps the number honest: you cannot be 2× stronger than
  /// anything you have ever lifted.
  static const double maximumOneRepMaxMultiple = 1.6;

  /// Minimum plausible 1RM as a multiple of the heaviest logged load.
  ///
  /// The reverse guard: an estimate below what the athlete has already lifted is
  /// self-contradictory.
  static const double minimumOneRepMaxMultiple = 1.0;

  /// Loads below this fraction of the best load are excluded from the fit.
  ///
  /// Very light work (warm-up sets at 40%) falls outside the linear region of the
  /// load-velocity relationship and flattens the slope.
  static const double minimumLoadFractionForFit = 0.55;

  /// Age at which a logged set counts half as much as one from today.
  ///
  /// Strength changes over weeks: a set from last month says less about today's max
  /// than one from last week, and one from last season almost nothing. Four weeks keeps
  /// a training block in view while letting a new block take over the line.
  static const Duration recencyHalfLife = Duration(days: 28);

  /// Weight below which a set is too old to count at all: six half-lives, about
  /// five and a half months.
  static const double minimumRecencyWeight = 1 / 64;

  /// Least scatter (m/s) assumed for one set's velocity around the athlete's line.
  ///
  /// The same load moves 0.02–0.04 m/s faster or slower from day to day; three sets on
  /// a perfect line do not make the line perfect.
  static const double velocityNoise = 0.03;

  /// How far, as a share of 1RM, a lifter typically sits from the group
  /// load-velocity equation: about twice the equations' standard error.
  static const double groupEquationSpread = 0.08;

  /// The likely range is the estimate ± this many standard errors (about 80 %).
  static const double rangeStandardErrors = 1.28;
}

/// RPE model tuning.
abstract final class RpeModelConstants {
  /// Widest RPE the model will ever report.
  static const double maximumRpe = 10;

  /// Narrowest RPE the model will ever report.
  ///
  /// 4 rather than 1: a working set that gets logged is rarely a warm-up, and
  /// reporting "RPE 2" from velocity data reads as a bug to a lifter.
  static const double minimumRpe = 4;

  /// RPE assumed when there is neither a profile nor a velocity loss.
  static const double unknownRpe = 7;

  /// Velocity-loss fraction that corresponds to one unit of RPE at the top end.
  ///
  /// Empirically, ~10% velocity loss per RPE point holds up well in the 7–10 range
  /// (Helms' guidance), and is what makes "30% loss ≈ RPE 9.5–10" fall out of the
  /// model without a lookup table.
  static const double velocityLossPerRpePoint = 0.10;

  /// Confidence assigned to an estimate from a fitted profile plus velocity data.
  static const double profileConfidence = 0.80;

  /// Confidence assigned to an estimate from velocity loss alone.
  ///
  /// Velocity loss says how much fatigue accumulated, not how close to failure the
  /// first rep was, so this is a materially weaker claim.
  static const double velocityLossOnlyConfidence = 0.40;

  /// Confidence assigned when neither input is available.
  static const double guessConfidence = 0.10;

  /// Load at which a linear load-velocity fit is considered reliable.
  ///
  /// Below ~55% 1RM the relationship flattens as the athlete's intent, not the load,
  /// becomes the limiter.
  static const double reliableLoadFloorFraction = 0.55;

  /// Mean concentric velocity below which a set is treated as having no usable
  /// signal.
  ///
  /// 0.05 m/s is far under any real rep (a genuine 1RM rep moves 0.15–0.35 m/s) and
  /// far above the noise floor of a tracked path, so it separates "slow" from
  /// "tracking failed" without discarding a single legitimate observation.
  static const double minimumUsableVelocity = 0.05;
}

/// Reps-to-failure by fractional 1RM, used to derive reps in reserve.
///
/// A coarse, widely published rep-max table. Interpolated linearly between rows.
/// Stored as ascending `(fractionOf1Rm, maxReps)` pairs.
///
/// The table is deliberately coarse: precision here would be false precision, since
/// individual variation in reps-at-%1RM is larger than the gaps between rows.
abstract final class RepMaxTable {
  /// Ascending `(fractionOfOneRepMax, repsToFailure)` rows.
  static const List<(double, int)> rows = <(double, int)>[
    (1.00, 1),
    (0.95, 2),
    (0.90, 4),
    (0.85, 6),
    (0.80, 8),
    (0.75, 10),
    (0.70, 12),
    (0.65, 15),
    (0.60, 20),
    (0.55, 24),
    (0.50, 30),
  ];

  /// Interpolates reps to failure for a fractional 1RM.
  ///
  /// Clamps outside the table rather than extrapolating: below 50% the relationship
  /// stops being meaningful for RPE purposes.
  static int repsToFailure(double fractionOfOneRepMax) {
    if (fractionOfOneRepMax >= rows.first.$1) {
      return rows.first.$2;
    }
    if (fractionOfOneRepMax <= rows.last.$1) {
      return rows.last.$2;
    }

    for (var index = 1; index < rows.length; index++) {
      final (upperFraction, upperReps) = rows[index - 1];
      final (lowerFraction, lowerReps) = rows[index];
      if (fractionOfOneRepMax <= upperFraction &&
          fractionOfOneRepMax >= lowerFraction) {
        final span = upperFraction - lowerFraction;
        final t = span <= 0 ? 0.0 : (upperFraction - fractionOfOneRepMax) / span;
        return (upperReps + (lowerReps - upperReps) * t).round();
      }
    }
    return rows.last.$2;
  }
}

/// CSV export formatting.
abstract final class CsvExportConstants {
  /// Field separator. Comma, because the target consumers are spreadsheets.
  static const String separator = ',';

  /// Line terminator. CRLF is what Excel expects on every platform.
  static const String lineEnding = '\r\n';

  /// File name prefix; the timestamp is appended by the exporter.
  static const String fileNamePrefix = 'liftjudge-export-';

  /// File name time format (no separators, so it sorts and is safe on all systems).
  static const String fileNameTimestampFormat = 'yyyyMMdd-HHmmss';

  /// Files larger than this are refused rather than silently truncated.
  static const int maximumExportRows = 50000;

  /// RPE decimal places in exports.
  static const int rpeDecimals = 1;

  /// Velocity decimal places in exports.
  static const int velocityDecimals = 3;
}

/// Log search and filter behaviour.
abstract final class LogFilterConstants {
  /// Debounce before a keystroke triggers a query, so typing does not re-filter a
  /// few thousand sets on every character.
  static const int searchDebounceMs = 250;

  /// Sets loaded per page in the log list.
  static const int pageSize = 50;

  /// Minimum query length before search runs.
  ///
  /// A single character matches almost everything and makes the list jump.
  static const int minimumQueryLength = 2;

  /// Weight (kg) tolerance used by the "same load" filter.
  static const double loadToleranceKg = 0.5;
}
