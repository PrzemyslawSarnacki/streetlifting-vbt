import 'package:flutter_test/flutter_test.dart';
import 'package:lift_judge/domain/entities/exercise.dart';
import 'package:lift_judge/features/analysis/domain/general_load_velocity.dart';

void main() {
  test('a squat at the group 1RM velocity is a 1RM', () {
    // −12.87·0.32² − 46.31·0.32 + 116.3 ≈ 100.1 %.
    expect(
      GeneralLoadVelocity.fractionOfOneRepMax(MovementPattern.squat, 0.32),
      1.0,
    );
  });

  test('a faster squat was a lighter share of the 1RM', () {
    // At 0.80 m/s: −8.24 − 37.05 + 116.3 = 71.0 %.
    expect(
      GeneralLoadVelocity.fractionOfOneRepMax(MovementPattern.squat, 0.80),
      closeTo(0.710, 0.001),
    );
  });

  test('bench press uses its own equation', () {
    // At 0.50 m/s: 1.89 − 37.93 + 113.02 = 76.98 %.
    expect(
      GeneralLoadVelocity.fractionOfOneRepMax(MovementPattern.benchPress, 0.50),
      closeTo(0.7698, 0.001),
    );
  });

  test('says nothing for lifts without an equation or too light a load', () {
    expect(
      GeneralLoadVelocity.fractionOfOneRepMax(MovementPattern.dip, 0.4),
      isNull,
    );
    expect(
      GeneralLoadVelocity.fractionOfOneRepMax(MovementPattern.squat, 1.6),
      isNull,
    );
  });

  test('estimates the 1RM with a range that starts at the load lifted', () {
    final max = GeneralLoadVelocity.oneRepMax(
      movement: MovementPattern.squat,
      loadKg: 142,
      meanVelocity: 0.80,
    )!;

    expect(max.estimate, closeTo(200, 0.5));
    expect(max.low, lessThan(max.estimate));
    expect(max.high, greaterThan(max.estimate));
    expect(max.low, greaterThanOrEqualTo(142));
  });
}
