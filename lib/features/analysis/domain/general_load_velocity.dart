import 'dart:math' as math;

import '../../../domain/entities/exercise.dart';

/// 1RM from one set, by the published group load–velocity equations.
///
/// Without an athlete's own load–velocity profile, a rep's mean concentric velocity
/// says what share of a 1RM the load was, on average across lifters. Only lifts with a
/// published equation from mean velocity are covered:
///
/// * back squat: Sánchez-Medina et al. 2017, Sports Med Int Open 1:E80–E88,
///   %1RM = −12.87·MV² − 46.31·MV + 116.3 (R² 0.948, SEE 4.3 %1RM), fitted from 40 %
///   to 100 % 1RM; MV at 1RM 0.32 m/s;
/// * bench press: González-Badillo & Sánchez-Medina 2010, as quoted by
///   Sánchez-Medina et al. 2018, Sports Med Int Open 2:E17–E19,
///   %1RM = 7.5786·MV² − 75.865·MV + 113.02; MV at 1RM 0.16 m/s.
///
/// Individual lifters differ from the group by several per cent, so the estimate is a
/// range, and the athlete's own profile, where the app has one, is better.
abstract final class GeneralLoadVelocity {
  /// Share of 1RM (0..1) that a load moved at [meanVelocity] (m/s) was; `null` for a
  /// lift without an equation, or a velocity outside the range it was fitted on.
  static double? fractionOfOneRepMax(
    MovementPattern movement,
    double meanVelocity,
  ) {
    final v = meanVelocity;
    final percent = switch (movement) {
      MovementPattern.squat => -12.87 * v * v - 46.31 * v + 116.3,
      MovementPattern.benchPress => 7.5786 * v * v - 75.865 * v + 113.02,
      _ => null,
    };
    if (percent == null || v <= 0 || percent < _lightestPercent) {
      return null;
    }
    // Slower than the group's 1RM: as heavy as it gets.
    return math.min(percent, 100) / 100;
  }

  /// Whether [movement] has an equation.
  static bool covers(MovementPattern movement) =>
      movement == MovementPattern.squat ||
      movement == MovementPattern.benchPress;

  /// Estimated 1RM (kg) from a rep with [loadKg] on the bar moved at [meanVelocity],
  /// with a low and high end from the equations' error and lifters' spread.
  static ({double estimate, double low, double high})? oneRepMax({
    required MovementPattern movement,
    required double loadKg,
    required double meanVelocity,
  }) {
    final fraction = fractionOfOneRepMax(movement, meanVelocity);
    if (fraction == null || loadKg <= 0) {
      return null;
    }
    final estimate = loadKg / fraction;
    // The load was lifted, so the 1RM is at least that.
    return (
      estimate: estimate,
      low: math.max(loadKg, loadKg / math.min(1, fraction + _spread)),
      high: loadKg / math.max(0.4, fraction - _spread),
    );
  }

  /// Below this share of 1RM the equations were not fitted.
  static const double _lightestPercent = 40;

  /// Spread of a lifter's %1RM at a given velocity around the group's: about twice
  /// the equations' standard error.
  static const double _spread = 0.08;
}
