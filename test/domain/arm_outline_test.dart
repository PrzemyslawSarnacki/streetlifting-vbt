import 'package:flutter_test/flutter_test.dart';
import 'package:lift_judge/domain/entities/rep.dart';
import 'package:lift_judge/features/tracking/domain/analysis/arm_outline.dart';

/// A side view of a dip bottom, 200 × 300: a forearm standing on the hands, an upper
/// arm from the elbow (left) to the shoulder (right) whose top edge runs from
/// [elbowTop] to [shoulderTop], and the torso below it.
PersonMask _dip({
  required int elbowTop,
  required int shoulderTop,
  bool withArm = true,
}) {
  const width = 200, height = 300;
  final values = List<double>.filled(width * height, 0);
  void fill(int x0, int x1, int y0, int y1) {
    for (var y = y0; y < y1; y++) {
      for (var x = x0; x < x1; x++) {
        values[y * width + x] = 1;
      }
    }
  }

  fill(40, 60, 140, 200); // forearm, down to the hands at y 200
  if (withArm) {
    // Upper arm from x 40 on, its top edge sloping from elbow to shoulder (x 150) and
    // on into the back.
    for (var x = 40; x < 185; x++) {
      final top = elbowTop + ((shoulderTop - elbowTop) * (x - 40) / 110).round();
      fill(x, x + 1, top, top + 40);
    }
  }
  fill(60, 190, 160, 300); // torso and legs
  return PersonMask(width: width, height: height, confidences: values);
}

void main() {
  // Elbow at (50, 130), shoulder at (140, 140) as a pose model might place them.
  const elbow = JointMark(50 / 200, 130 / 300);
  const shoulder = JointMark(140 / 200, 140 / 300);
  const wristY = 200 / 300;
  // An upper arm of 100 px, in short-edge (200 px) units.
  const arm = 100 / 200;

  test('finds the tops of the elbow and the shoulder on the outline', () {
    final tops = armTops(
      mask: _dip(elbowTop: 100, shoulderTop: 112),
      elbow: elbow,
      shoulder: shoulder,
      wristY: wristY,
      upperArmShortEdges: arm,
    )!;

    expect(tops.elbowTop.y * 300, closeTo(100, 1));
    expect(tops.shoulderTop.y * 300, closeTo(111, 2));
    expect(tops.shoulderTop.x * 200, closeTo(139, 2));
  });

  test('a shoulder above the elbow stays above it', () {
    final tops = armTops(
      mask: _dip(elbowTop: 110, shoulderTop: 98),
      elbow: elbow,
      shoulder: shoulder,
      wristY: wristY,
      upperArmShortEdges: arm,
    )!;

    expect(tops.shoulderTop.y, lessThan(tops.elbowTop.y));
  });

  test('does not measure a mask that lost the arm', () {
    expect(
      armTops(
        mask: _dip(elbowTop: 100, shoulderTop: 112, withArm: false),
        elbow: const JointMark(50 / 200, 110 / 300),
        shoulder: shoulder,
        wristY: wristY,
        upperArmShortEdges: arm,
      ),
      isNull,
    );
  });

  test('does not measure an arm that ends before its length', () {
    expect(
      armTops(
        mask: _dip(elbowTop: 100, shoulderTop: 112),
        elbow: elbow,
        shoulder: shoulder,
        wristY: wristY,
        upperArmShortEdges: 1.0,
      ),
      isNull,
    );
  });
}
