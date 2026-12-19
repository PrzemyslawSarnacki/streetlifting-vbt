import 'package:flutter_test/flutter_test.dart';
import 'package:lift_judge/domain/entities/exercise.dart';
import 'package:lift_judge/domain/entities/rep.dart';
import 'package:lift_judge/features/tracking/domain/analysis/camera_angle.dart';
import 'package:lift_judge/features/tracking/domain/analysis/frame_geometry.dart';
import 'package:lift_judge/features/tracking/domain/analysis/rep_judge.dart';
import 'package:lift_judge/features/tracking/domain/pose_estimator.dart';

/// A standing athlete, 720 × 1280, whose left and right hips and shoulders are [apart]
/// of the frame's width apart: about 0 from the side, more as the camera comes round.
List<PoseFrame> _standing(double apart) => <PoseFrame>[
  for (var i = 0; i < 20; i++)
    PoseFrame(
      timestamp: Duration(milliseconds: i * 33),
      joints: <Joint>[
        Joint(
          name: JointNames.leftShoulder,
          x: 0.5 - apart / 2,
          y: 0.30,
          confidence: 0.9,
        ),
        Joint(
          name: JointNames.rightShoulder,
          x: 0.5 + apart / 2,
          y: 0.30,
          confidence: 0.9,
        ),
        Joint(
          name: JointNames.leftHip,
          x: 0.5 - apart / 2,
          y: 0.50,
          confidence: 0.9,
        ),
        Joint(
          name: JointNames.rightHip,
          x: 0.5 + apart / 2,
          y: 0.50,
          confidence: 0.9,
        ),
      ],
    ),
];

void main() {
  const geometry = FrameGeometry(width: 720, height: 1280);
  // The torso is 0.20 of 1280 px: 256 px, 0.356 of the short edge.

  group('sideSpread', () {
    test('is small from the side', () {
      expect(CameraAngle.sideSpread(_standing(0.01), geometry), lessThan(0.05));
    });

    test('grows as the camera comes round', () {
      // 0.08 of 720 px is 58 px apart, against a 256 px torso.
      expect(
        CameraAngle.sideSpread(_standing(0.08), geometry),
        closeTo(58 / 256, 0.01),
      );
    });

    test('is unknown when the far side is not seen', () {
      final oneSided = <PoseFrame>[
        for (final pose in _standing(0.08))
          PoseFrame(
            timestamp: pose.timestamp,
            joints: <Joint>[
              for (final joint in pose.joints)
                if (!joint.name.startsWith('right')) joint,
            ],
          ),
      ];

      expect(CameraAngle.sideSpread(oneSided, geometry), isNull);
    });
  });

  group('judged', () {
    const close = DepthJudgement(
      status: DepthStatus.failed,
      rule: DepthRule.hipCreaseBelowKnee,
      marginMeters: -0.02,
      confidence: 0.9,
      evidence: DepthEvidence(at: Duration(seconds: 1)),
    );

    test('does not make a close call from a camera at an angle', () {
      final judged = CameraAngle.judged(close, 0.23);

      expect(judged.isInconclusive, isTrue);
      expect(judged.note, CameraAngle.obliqueNote);
      // What was measured, and where, still shows on the still.
      expect(judged.marginMeters, close.marginMeters);
      expect(judged.evidence, close.evidence);
    });

    test('gives the angle as the reason a close call was not made', () {
      final unclear = close.copyWith(
        status: DepthStatus.inconclusive,
        note: RepJudge.closeCallNote,
      );

      expect(CameraAngle.judged(unclear, 0.23).note, CameraAngle.obliqueNote);
    });

    test('keeps the reason when the joints were lost', () {
      final lost = close.copyWith(
        status: DepthStatus.inconclusive,
        note: 'The joints could not be followed at the bottom of this rep.',
      );

      expect(CameraAngle.judged(lost, 0.23), lost);
    });

    test('keeps a clear call from a camera at an angle', () {
      final deep = close.copyWith(
        status: DepthStatus.passed,
        marginMeters: 0.09,
      );

      expect(CameraAngle.judged(deep, 0.23), deep);
    });

    test('keeps a close call from the side, or when the angle is unknown', () {
      expect(CameraAngle.judged(close, 0.08), close);
      expect(CameraAngle.judged(close, null), close);
    });

    test('leaves rules not judged by height alone', () {
      final lockout = close.copyWith(rule: DepthRule.fullLockout);

      expect(CameraAngle.judged(lockout, 0.23), lockout);
    });
  });
}
