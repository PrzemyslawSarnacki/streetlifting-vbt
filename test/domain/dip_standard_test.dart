import 'package:flutter_test/flutter_test.dart';
import 'package:lift_judge/core/constants/tracking_constants.dart';
import 'package:lift_judge/domain/entities/depth_standard.dart';
import 'package:lift_judge/domain/entities/exercise.dart';
import 'package:lift_judge/domain/entities/rep.dart';
import 'package:lift_judge/features/tracking/domain/analysis/depth_judge.dart';
import 'package:lift_judge/features/tracking/domain/analysis/frame_geometry.dart';
import 'package:lift_judge/features/tracking/domain/pose_estimator.dart';

const FrameGeometry _geometry = FrameGeometry(width: 1080, height: 1920);
const double _scale = 2.0;

PoseFrame _pose(Map<String, (double x, double y, double conf)> joints) {
  return PoseFrame(
    timestamp: Duration.zero,
    joints: <Joint>[
      for (final entry in joints.entries)
        Joint(
          name: entry.key,
          x: entry.value.$1,
          y: entry.value.$2,
          confidence: entry.value.$3,
        ),
    ],
  );
}

/// Shoulders and elbows only — everything the dip judges read.
PoseFrame _dipPose({required double shoulderY, required double elbowY}) => _pose({
  JointNames.leftShoulder: (0.48, shoulderY, 0.95),
  JointNames.rightShoulder: (0.52, shoulderY, 0.95),
  JointNames.leftElbow: (0.48, elbowY, 0.95),
  JointNames.rightElbow: (0.52, elbowY, 0.95),
});

DepthJudgement _judge(
  PoseFrame pose, {
  DipDepthStandard standard = DipDepthStandard.upperArmBelowHorizontal,
}) {
  return UpperArmDepthJudge(standard: standard).judge(
    bottomPose: pose,
    geometry: _geometry,
    scaleMetersPerShortEdge: _scale,
  );
}

void main() {
  group('DipDepthStandard thresholds', () {
    test('parallel standard tolerates a hair above horizontal', () {
      // Negative = tolerance applied in the athlete's favour.
      expect(
        DipDepthStandard.upperArmBelowHorizontal.thresholdMeters(0.01),
        closeTo(-0.01, 1e-9),
      );
    });

    test('shoulder-below-elbow requires real extra depth', () {
      final parallel = DipDepthStandard.upperArmBelowHorizontal.thresholdMeters(0);
      final deep = DipDepthStandard.shoulderBelowElbow.thresholdMeters(0);

      expect(deep, greaterThan(parallel));
      // A drop a side judge can see, and not more: half an upper arm failed legal dips.
      expect(deep, closeTo(DepthTolerances.dipStrictDropMeters, 1e-9));
    });

    test('every standard has distinct copy', () {
      final labels = DipDepthStandard.values.map((s) => s.label).toSet();
      expect(labels, hasLength(DipDepthStandard.values.length));
    });
  });

  group('UpperArmDepthJudge under the parallel standard', () {
    const standard = DipDepthStandard.upperArmBelowHorizontal;

    test('passes when the shoulder is below the elbow', () {
      final judgement = _judge(
        _dipPose(shoulderY: 0.60, elbowY: 0.50),
        standard: standard,
      );

      expect(judgement.status, DepthStatus.passed);
      expect(judgement.marginMeters, greaterThan(0));
      expect(judgement.rule, DepthRule.upperArmBelowElbow);
    });

    test('passes at exact parallel (shoulder level with elbow)', () {
      expect(
        _judge(_dipPose(shoulderY: 0.50, elbowY: 0.50), standard: standard)
            .status,
        DepthStatus.passed,
      );
    });

    test('fails when the dip stops well high', () {
      final judgement = _judge(
        _dipPose(shoulderY: 0.40, elbowY: 0.50),
        standard: standard,
      );

      expect(judgement.status, DepthStatus.failed);
      expect(judgement.marginMeters, lessThan(0));
    });

    test('applies the tolerance to a barely-high dip', () {
      // ~3 mm above parallel: inside the 10 mm tolerance.
      expect(
        _judge(_dipPose(shoulderY: 0.4985, elbowY: 0.50), standard: standard)
            .status,
        DepthStatus.passed,
      );
    });

    test('is inconclusive without elbow landmarks', () {
      final judgement = _judge(
        _pose(<String, (double, double, double)>{
          JointNames.leftShoulder: (0.48, 0.60, 0.95),
          JointNames.rightShoulder: (0.52, 0.60, 0.95),
        }),
        standard: standard,
      );

      expect(judgement.status, DepthStatus.inconclusive);
    });

    test('is inconclusive for low-confidence landmarks', () {
      final judgement = _judge(
        _pose(<String, (double, double, double)>{
          JointNames.leftShoulder: (0.48, 0.60, 0.10),
          JointNames.rightShoulder: (0.52, 0.60, 0.10),
          JointNames.leftElbow: (0.48, 0.50, 0.95),
          JointNames.rightElbow: (0.52, 0.50, 0.95),
        }),
        standard: standard,
      );

      expect(judgement.status, DepthStatus.inconclusive);
    });
  });

  group('UpperArmDepthJudge under the stricter standard', () {
    const strict = DipDepthStandard.shoulderBelowElbow;

    test('fails a dip that only reaches parallel', () {
      // Level with the elbow passes the parallel standard but not this one.
      expect(_judge(_dipPose(shoulderY: 0.50, elbowY: 0.50)).status, DepthStatus.passed);
      expect(
        _judge(_dipPose(shoulderY: 0.50, elbowY: 0.50), standard: strict).status,
        DepthStatus.failed,
      );
    });

    test('passes when the shoulder drops clearly below the elbow', () {
      // 0.10 of frame height ≈ 0.178 short edges ≈ 0.36 m at scale 2.0.
      expect(
        _judge(_dipPose(shoulderY: 0.63, elbowY: 0.50), standard: strict).status,
        DepthStatus.passed,
      );
    });

    test('is stricter than parallel for the same pose', () {
      final parallel = _judge(
        // Shoulder about 1 mm below the elbow: parallel, nothing more.
        _dipPose(shoulderY: 0.5003, elbowY: 0.50),
        standard: DipDepthStandard.upperArmBelowHorizontal,
      );
      final deeper = _judge(
        _dipPose(shoulderY: 0.5003, elbowY: 0.50),
        standard: strict,
      );

      expect(parallel.status, DepthStatus.passed);
      expect(deeper.status, DepthStatus.failed);
      // The measured margin is identical; only the threshold differs.
      expect(deeper.marginMeters, closeTo(parallel.marginMeters, 1e-9));
    });
  });

  group('depthJudgeFor with a dip standard', () {
    PoseFrame dipPose() => _dipPose(shoulderY: 0.5003, elbowY: 0.50);

    test('propagates the standard to the dip judge', () {
      final parallel = depthJudgeFor(DepthRule.upperArmBelowElbow)
          .judge(
            bottomPose: dipPose(),
            geometry: _geometry,
            scaleMetersPerShortEdge: _scale,
          );
      final strict = depthJudgeFor(
        DepthRule.upperArmBelowElbow,
        dipStandard: DipDepthStandard.shoulderBelowElbow,
      ).judge(
        bottomPose: dipPose(),
        geometry: _geometry,
        scaleMetersPerShortEdge: _scale,
      );

      expect(parallel.status, DepthStatus.passed);
      expect(strict.status, DepthStatus.failed);
    });

    test('leaves the squat judge unaffected by the dip standard', () {
      final judgement = depthJudgeFor(
        DepthRule.hipCreaseBelowKnee,
        dipStandard: DipDepthStandard.shoulderBelowElbow,
      ).judge(
        bottomPose: _pose(<String, (double, double, double)>{
          JointNames.leftHip: (0.48, 0.75, 0.95),
          JointNames.rightHip: (0.52, 0.75, 0.95),
          JointNames.leftKnee: (0.48, 0.65, 0.95),
          JointNames.rightKnee: (0.52, 0.65, 0.95),
        }),
        geometry: _geometry,
        scaleMetersPerShortEdge: _scale,
      );

      expect(judgement.status, DepthStatus.passed);
    });
  });

  group('Squat depth margin reporting', () {
    const judge = HipCreaseDepthJudge();

    DepthJudgement judgePose({required double hipY, required double kneeY}) {
      return judge.judge(
        bottomPose: _pose(<String, (double, double, double)>{
          JointNames.leftHip: (0.48, hipY, 0.95),
          JointNames.rightHip: (0.52, hipY, 0.95),
          JointNames.leftKnee: (0.48, kneeY, 0.95),
          JointNames.rightKnee: (0.52, kneeY, 0.95),
        }),
        geometry: _geometry,
        scaleMetersPerShortEdge: _scale,
      );
    }

    test('reports a positive margin for a deep squat', () {
      // Hip 0.05 of frame height below the knee: justified margin.
      final deep = judgePose(hipY: 0.75, kneeY: 0.70);
      final parallel = judgePose(hipY: 0.70, kneeY: 0.70);

      expect(deep.status, DepthStatus.passed);
      expect(deep.marginMeters, greaterThan(parallel.marginMeters));
    });

    test('reports a negative margin for a high squat', () {
      final high = judgePose(hipY: 0.60, kneeY: 0.70);

      expect(high.status, DepthStatus.failed);
      expect(high.marginMeters, lessThan(0));
      // Roughly 0.10 frame height ≈ 0.36 m short at scale 2.0.
      expect(high.marginMeters.abs(), closeTo(0.36, 0.05));
    });
  });
}
