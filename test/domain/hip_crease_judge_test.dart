import 'package:flutter_test/flutter_test.dart';
import 'package:lift_judge/domain/entities/rep.dart';
import 'package:lift_judge/features/tracking/domain/analysis/depth_judge.dart';
import 'package:lift_judge/features/tracking/domain/analysis/frame_geometry.dart';
import 'package:lift_judge/features/tracking/domain/pose_estimator.dart';

/// The bottom of a squat seen from the side on a 1000 × 1000 frame: hip and knee
/// centres [hipBelowKnee] apart in height (short-edge units), the thigh 0.4 long.
PoseFrame _bottom(double hipBelowKnee) => PoseFrame(
  timestamp: const Duration(seconds: 2),
  joints: <Joint>[
    Joint(
      name: JointNames.leftHip,
      x: 0.70,
      y: 0.60 + hipBelowKnee,
      confidence: 0.9,
    ),
    const Joint(name: JointNames.leftKnee, x: 0.30, y: 0.60, confidence: 0.9),
  ],
);

void main() {
  const geometry = FrameGeometry(width: 1000, height: 1000);
  const judge = HipCreaseDepthJudge();
  // One short edge is 1 m, so the 0.4 thigh is 40 cm.
  DepthJudgement judged(double hipBelowKnee, {double? thigh = 0.4}) =>
      judge.judge(
        bottomPose: _bottom(hipBelowKnee),
        geometry: geometry,
        scaleMetersPerShortEdge: 1,
        boneShortEdges: thigh,
      );

  test('compares the hip crease with the top of the knee, not the joints', () {
    // Joint centres level: the crease, deeper set above its joint, is still above
    // the top of the knee, by (0.17 - 0.11) of the thigh.
    final level = judged(0);

    expect(level.marginMeters, closeTo(-0.06 * 0.4, 1e-9));
    expect(level.isPassed, isFalse);
  });

  test('marks the crease and the top of the knee on the still', () {
    final evidence = judged(0).evidence!;

    expect(evidence.joint!.x, 0.70);
    expect(evidence.joint!.y, closeTo(0.60 - 0.17 * 0.4, 1e-9));
    expect(evidence.reference!.x, 0.30);
    expect(evidence.reference!.y, closeTo(0.60 - 0.11 * 0.4, 1e-9));
  });

  test('passes a crease clearly below the top of the knee', () {
    // Hip centre 6.4 cm below the knee's: crease 4 cm below the knee top.
    final deep = judged(0.064);

    expect(deep.marginMeters, closeTo(0.04, 1e-9));
    expect(deep.isPassed, isTrue);
  });

  test('measures the thigh on the pose when its flat length is unknown', () {
    expect(
      judged(0, thigh: null).marginMeters,
      closeTo(judged(0).marginMeters, 1e-9),
    );
  });
}
