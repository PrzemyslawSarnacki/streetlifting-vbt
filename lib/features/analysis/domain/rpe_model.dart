import 'dart:math' as math;

import '../../../../core/constants/rpe_constants.dart';
import '../../../../domain/entities/load_velocity_profile.dart';
import '../../../../domain/entities/metrics.dart';

/// Where an RPE number came from.
enum RpeSource {
  /// The athlete entered it. Always wins over any estimate.
  manual,

  /// Fitted load-velocity profile plus the set's velocity loss.
  profileAndVelocityLoss,

  /// Fitted profile only (no usable velocity loss).
  profileOnly,

  /// Velocity loss only (no profile for this exercise).
  velocityLossOnly,

  /// Neither input was available.
  guess;

  bool get isManual => this == RpeSource.manual;

  String get label => switch (this) {
    RpeSource.manual => 'Entered by you',
    RpeSource.profileAndVelocityLoss => 'From your velocity profile',
    RpeSource.profileOnly => 'From your velocity profile',
    RpeSource.velocityLossOnly => 'From velocity loss',
    RpeSource.guess => 'Rough guess',
  };
}

/// An RPE estimate with everything needed to justify it.
///
/// ## Why so much context is attached
///
/// RPE is the number an athlete will act on tomorrow: it decides whether they add
/// load. A bare "RPE 8.5" is therefore dangerous, because it looks equally certain
/// regardless of whether it came from four clean data points or from a fallback
/// heuristic. [source], [confidence] and [explanation] exist so the UI can never show
/// the number without the caveat.
class RpeEstimate {
  const RpeEstimate({
    required this.rpe,
    required this.source,
    required this.confidence,
    required this.explanation,
    this.repsInReserve,
    this.percentOfOneRepMax,
    this.estimatedOneRepMaxKg,
  });

  /// Estimated RPE on the 1–10 scale.
  final double rpe;

  final RpeSource source;

  /// 0..1 confidence in [rpe].
  final double confidence;

  /// One-sentence justification, suitable for display verbatim.
  final String explanation;

  /// Estimated reps in reserve, when the profile supported it.
  final double? repsInReserve;

  /// Estimated intensity of the set, as a fraction of 1RM.
  final double? percentOfOneRepMax;

  /// The 1RM the estimate was derived from.
  final double? estimatedOneRepMaxKg;

  /// Rounded display value (1 decimal).
  double get displayRpe => double.parse(rpe.toStringAsFixed(1));

  /// Whether the estimate is worth showing as a primary number.
  ///
  /// Strictly *greater* than [RpeModelConstants.velocityLossOnlyConfidence] on
  /// purpose: an estimate that only had velocity loss to work with sits exactly at that
  /// level, so it is excluded. Velocity loss cannot see the starting intensity, and
  /// calling such an estimate reliable is precisely the mistake this field exists to
  /// prevent.
  bool get isReliable =>
      confidence > RpeModelConstants.velocityLossOnlyConfidence;

  /// Whether this is a manual entry.
  bool get isManual => source.isManual;
}

/// Estimates RPE for a set from velocity.
///
/// ## The model, and why it uses two inputs
///
/// RPE answers "how many more reps could I have done?". Two different things limit
/// that, and they are measured separately:
///
/// 1. **Where the set started.** A set of 5 at 90% 1RM begins close to failure; the
///    same 5 reps at 65% begin far from it. Absolute velocity, read through the
///    athlete's own load-velocity profile, recovers the starting intensity.
/// 2. **How much was given away.** A set that loses 40% of its velocity is near
///    failure *regardless* of where it started, because velocity loss tracks fatigue
///    accumulation directly.
///
/// Using only (1) misses grinders. Using only (2) misses that a set of 2 at 95% is
/// harder than a set of 2 at 70%, even though neither loses speed. The model
/// therefore combines them:
///
/// ```text
///   rir = repsToFailure(%1RM) − repsPerformed − velocityLossPenalty
///   rpe = 10 − rir
/// ```
///
/// When no profile exists it falls back to velocity loss alone — stated honestly as
/// low confidence, because velocity loss genuinely cannot tell you the starting
/// intensity.
class RpeModel {
  const RpeModel();

  /// Estimates RPE for one set.
  ///
  /// [manualRpe] short-circuits everything: an athlete's own rating is ground truth
  /// for their own body, and the app's job is to make overriding easy, not to argue.
  RpeEstimate estimate({
    required Metrics metrics,
    required int repCount,
    required double loadKg,
    LoadVelocityProfile? profile,
    double? manualRpe,
  }) {
    final manual = _sanitiseManual(manualRpe);
    if (manual != null) {
      return RpeEstimate(
        rpe: manual,
        source: RpeSource.manual,
        confidence: 1,
        explanation: 'You entered this RPE.',
      );
    }

    final usableProfile =
        profile != null && profile.quality.canEstimate && loadKg > 0
        ? profile
        : null;

    final fraction = usableProfile?.fractionalOneRepMax(
      loadKg: loadKg,
      velocity: metrics.meanConcentricVelocity,
    );

    if (usableProfile != null && fraction != null) {
      return _fromProfile(
        metrics: metrics,
        repCount: repCount,
        loadKg: loadKg,
        profile: usableProfile,
        fractionOfOneRepMax: fraction,
      );
    }

    return _fromVelocityLossOnly(metrics: metrics, hadProfile: usableProfile != null);
  }

  /// Primary path: fitted profile supplies the starting intensity.
  RpeEstimate _fromProfile({
    required Metrics metrics,
    required int repCount,
    required double loadKg,
    required LoadVelocityProfile profile,
    required double fractionOfOneRepMax,
  }) {
    final maxReps = RepMaxTable.repsToFailure(fractionOfOneRepMax);
    final performed = repCount <= 0 ? 1 : repCount;

    // Fatigue from velocity loss, expressed in "reps worth" of capacity.
    //
    // Velocity loss is converted to RPE points first (10% per point) and then to
    // reps using the local gradient of the rep-max table, which is what makes a
    // 30% loss at 80% 1RM count for more than 30% at 60% (where reps are cheaper).
    final lossPoints =
        metrics.velocityLossPercent / RpeModelConstants.velocityLossPerRpePoint;
    final repsPerRpePoint = _repsPerRpePoint(fractionOfOneRepMax);
    final lossInReps = lossPoints * repsPerRpePoint;

    final rawRir = maxReps - performed - lossInReps;
    final rir = rawRir.clamp(0.0, maxReps.toDouble());
    final rpe = (RpeModelConstants.maximumRpe - rir).clamp(
      RpeModelConstants.minimumRpe,
      RpeModelConstants.maximumRpe,
    );

    final oneRepMax = profile.estimatedOneRepMaxKg;
    final confidence = profile.quality == ProfileQuality.high
        ? RpeModelConstants.profileConfidence
        : RpeModelConstants.profileConfidence * 0.8;

    // Without a measurable loss the second input contributed nothing, so say so
    // rather than claiming a combined estimate.
    final hasVelocityLoss = metrics.velocityLossPercent > 0;

    return RpeEstimate(
      rpe: rpe,
      source: hasVelocityLoss
          ? RpeSource.profileAndVelocityLoss
          : RpeSource.profileOnly,
      confidence: confidence,
      explanation:
          '$performed ${performed == 1 ? 'rep' : 'reps'} at '
          '${(fractionOfOneRepMax * 100).round()}% of an estimated '
          '${oneRepMax == null ? '1RM' : '${oneRepMax.toStringAsFixed(1)} kg 1RM'}'
          '${metrics.velocityLossPercent > 0 ? ', with ${(metrics.velocityLossPercent * 100).round()}% velocity loss' : ''}.',
      repsInReserve: rir,
      percentOfOneRepMax: fractionOfOneRepMax,
      estimatedOneRepMaxKg: oneRepMax,
    );
  }

  /// Fallback: velocity loss only.
  ///
  /// Velocity loss maps to RPE directly at the top of the scale — ~30% loss is
  /// essentially failure — but it cannot know where the set *started*. The mapping
  /// therefore begins from a mid-range assumption and is reported as low confidence.
  RpeEstimate _fromVelocityLossOnly({
    required Metrics metrics,
    required bool hadProfile,
  }) {
    final loss = metrics.velocityLossPercent;

    if (loss <= 0 && !metrics.hasVelocity) {
      return const RpeEstimate(
        rpe: RpeModelConstants.unknownRpe,
        source: RpeSource.guess,
        confidence: RpeModelConstants.guessConfidence,
        explanation:
            'No velocity data was recorded for this set, so this is a placeholder.',
      );
    }

    // A fresh set with no measurable loss still required effort; anchor it at the
    // low end of the working range rather than at RPE 1.
    final anchor = hadProfile
        ? RpeModelConstants.unknownRpe
        : RpeModelConstants.minimumRpe + 1;

    final rpe = (anchor + loss / RpeModelConstants.velocityLossPerRpePoint).clamp(
      RpeModelConstants.minimumRpe,
      RpeModelConstants.maximumRpe,
    );

    return RpeEstimate(
      rpe: rpe,
      source: RpeSource.velocityLossOnly,
      confidence: RpeModelConstants.velocityLossOnlyConfidence,
      explanation: loss > 0
          ? 'Based on ${(loss * 100).round()}% velocity loss. Build a load-velocity '
                'profile for a more accurate estimate.'
          : 'No velocity loss detected. Build a load-velocity profile for a more '
                'accurate estimate.',
    );
  }

  /// Reps-per-RPE-point at a given intensity, from the local gradient of the table.
  ///
  /// Near 1RM one RPE point is worth well under a rep; at 60% it is worth several.
  /// Deriving it from the table rather than hard-coding keeps the two sources of
  /// truth consistent.
  static double _repsPerRpePoint(double fractionOfOneRepMax) {
    const step = 0.05;
    final current = RepMaxTable.repsToFailure(fractionOfOneRepMax);
    final lighter = RepMaxTable.repsToFailure(
      math.max(0.5, fractionOfOneRepMax - step),
    );
    // `step` of 1RM ≈ 1 RPE point by construction of the table's granularity.
    // `.abs()` on an `int` returns `num`, which `strict-casts` will not narrow.
    final gradient = (lighter - current).abs().toDouble();
    return gradient <= 0 ? 0.5 : gradient;
  }

  /// Validates a manual entry, returning `null` when it is not usable.
  static double? _sanitiseManual(double? value) {
    if (value == null || !value.isFinite) {
      return null;
    }
    if (value < 1 || value > 10) {
      return null;
    }
    return value;
  }
}

/// Applies a manual RPE override to a set's metrics.
///
/// A tiny, pure helper so the override path is identical everywhere it is offered
/// (set detail, log row swipe, RPE screen) and testable on its own.
Metrics withManualRpe(Metrics metrics, double? rpe) {
  if (rpe == null || rpe < 1 || rpe > 10) {
    return metrics;
  }
  return metrics.copyWith(estimatedRpe: rpe);
}

/// Epley-style 1RM implied directly by load × reps.
///
/// Reported next to the velocity-derived 1RM when both exist: agreement between two
/// independent methods is the strongest evidence an athlete has that either is right,
/// and disagreement is a useful warning that one of the inputs is off.
///
/// The `30` divisor is Epley's published constant, not a tunable knob — changing it
/// would make the cross-check a different formula rather than a cross-check.
double? oneRepMaxFromLoadAndReps({required double loadKg, required int reps}) {
  if (loadKg <= 0 || reps <= 0) {
    return null;
  }
  return loadKg * (1 + reps / 30);
}
