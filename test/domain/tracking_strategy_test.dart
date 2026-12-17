import 'package:flutter_test/flutter_test.dart';
import 'package:lift_judge/domain/entities/exercise.dart';
import 'package:lift_judge/domain/entities/rep.dart';
import 'package:lift_judge/features/tracking/domain/analysis/depth_judge.dart';
import 'package:lift_judge/features/tracking/domain/analysis/frame_geometry.dart';
import 'package:lift_judge/features/tracking/domain/analysis/tracked_point.dart';
import 'package:lift_judge/features/tracking/domain/analysis/tracking_strategy.dart';
import 'package:lift_judge/features/tracking/domain/analysis/video_frame.dart';
import 'package:lift_judge/features/tracking/domain/pose_estimator.dart';

const FrameGeometry _geometry = FrameGeometry(width: 1080, height: 1920);
const double _scale = 2.0;

VideoFrame _frame() => const VideoFrame(
  index: 0,
  timestamp: Duration.zero,
  width: 1080,
  height: 1920,
);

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

/// A complete, reliable side-view pose with configurable hip height.
PoseFrame _squatPose({double hipY = 0.60, double kneeY = 0.70}) => _pose({
  JointNames.leftShoulder: (0.48, 0.35, 0.95),
  JointNames.rightShoulder: (0.52, 0.35, 0.95),
  JointNames.leftHip: (0.48, hipY, 0.95),
  JointNames.rightHip: (0.52, hipY, 0.95),
  JointNames.leftKnee: (0.48, kneeY, 0.95),
  JointNames.rightKnee: (0.52, kneeY, 0.95),
  JointNames.leftElbow: (0.47, 0.45, 0.9),
  JointNames.rightElbow: (0.53, 0.45, 0.9),
  JointNames.leftWrist: (0.47, 0.50, 0.9),
  JointNames.rightWrist: (0.53, 0.50, 0.9),
});

void main() {
  group('LandmarkTrackedPointStrategy', () {
    const strategy = LandmarkTrackedPointStrategy.torsoFirst;

    test('prefers the shoulders when they are reliable', () {
      final point = strategy.resolve(
        TrackingContext(frame: _frame(), geometry: _geometry, pose: _squatPose()),
      );

      expect(point, isNotNull);
      expect(point!.source, TrackedPointSource.shoulders);
      expect(point.x, closeTo(0.5, 1e-9));
      expect(point.y, closeTo(0.35, 1e-9));
    });

    test('falls back to the hips when the shoulders are occluded', () {
      final pose = _pose({
        JointNames.leftShoulder: (0.48, 0.35, 0.10),
        JointNames.rightShoulder: (0.52, 0.35, 0.10),
        JointNames.leftHip: (0.48, 0.60, 0.95),
        JointNames.rightHip: (0.52, 0.60, 0.95),
      });

      final point = strategy.resolve(
        TrackingContext(frame: _frame(), geometry: _geometry, pose: pose),
      );

      expect(point!.source, TrackedPointSource.hips);
      expect(point.y, closeTo(0.60, 1e-9));
    });

    test('uses one reliable side at reduced confidence', () {
      final both = strategy.resolve(
        TrackingContext(frame: _frame(), geometry: _geometry, pose: _squatPose()),
      );
      final single = strategy.resolve(
        TrackingContext(
          frame: _frame(),
          geometry: _geometry,
          pose: _pose({
            JointNames.leftShoulder: (0.48, 0.35, 0.95),
            JointNames.rightShoulder: (0.52, 0.35, 0.10),
          }),
        ),
      );

      expect(single, isNotNull);
      expect(single!.source, TrackedPointSource.shoulders);
      expect(single.confidence, lessThan(both!.confidence));
    });

    test('returns nothing when every preferred landmark is unreliable', () {
      final pose = _pose({
        JointNames.leftShoulder: (0.48, 0.35, 0.05),
        JointNames.rightShoulder: (0.52, 0.35, 0.05),
      });

      expect(
        strategy.resolve(
          TrackingContext(frame: _frame(), geometry: _geometry, pose: pose),
        ),
        isNull,
      );
    });

    test('returns nothing without a pose', () {
      expect(
        strategy.resolve(TrackingContext(frame: _frame(), geometry: _geometry)),
        isNull,
      );
    });

    test('names the chain for diagnostics', () {
      expect(strategy.name, contains('shoulders'));
    });
  });

  group('PlateTrackedPointStrategy', () {
    const strategy = PlateTrackedPointStrategy();

    test('resolves a plausible plate', () {
      final point = strategy.resolve(
        TrackingContext(
          frame: _frame(),
          geometry: _geometry,
          plate: const PlateDetection(
            centerX: 0.5,
            centerY: 0.4,
            radiusFraction: 0.12,
            confidence: 0.9,
          ),
        ),
      );

      expect(point, isNotNull);
      expect(point!.source, TrackedPointSource.plate);
    });

    test('rejects a plate smaller than the localisation floor', () {
      final point = strategy.resolve(
        TrackingContext(
          frame: _frame(),
          geometry: _geometry,
          plate: const PlateDetection(
            centerX: 0.5,
            centerY: 0.4,
            radiusFraction: 0.01,
            confidence: 0.9,
          ),
        ),
      );

      expect(point, isNull);
    });
  });

  group('HybridTrackedPointStrategy', () {
    HybridTrackedPointStrategy build({bool preferPlate = true}) =>
        HybridTrackedPointStrategy(
          landmarks: LandmarkTrackedPointStrategy.torsoFirst,
          preferPlate: preferPlate,
        );

    const nearPlate = PlateDetection(
      centerX: 0.50,
      centerY: 0.40,
      radiusFraction: 0.12,
      confidence: 0.9,
    );

    const farPlate = PlateDetection(
      centerX: 0.05,
      centerY: 0.05,
      radiusFraction: 0.12,
      confidence: 0.9,
    );

    TrackingContext contextWith({PlateDetection? plate}) => TrackingContext(
      frame: _frame(),
      geometry: _geometry,
      pose: _squatPose(),
      plate: plate,
    );

    test('uses landmarks when no plate is present', () {
      final tracker = build();
      final point = tracker.resolve(contextWith());

      expect(point!.source, TrackedPointSource.shoulders);
      expect(tracker.isTrackingPlate, isFalse);
    });

    test('ignores a plate on the first frame', () {
      final tracker = build();
      final point = tracker.resolve(contextWith(plate: nearPlate));

      expect(point!.source, TrackedPointSource.shoulders);
    });

    test('locks on after the plate is stable for several frames', () {
      final tracker = build();

      tracker.resolve(contextWith(plate: nearPlate));
      tracker.resolve(contextWith(plate: nearPlate));

      final locked = tracker.resolve(contextWith(plate: nearPlate));

      expect(locked!.source, TrackedPointSource.plate);
      expect(tracker.isTrackingPlate, isTrue);
    });

    test('never locks onto a plate far from the athlete', () {
      final tracker = build();

      for (var frame = 0; frame < 10; frame++) {
        final point = tracker.resolve(contextWith(plate: farPlate));
        expect(point!.source, TrackedPointSource.shoulders);
      }
      expect(tracker.isTrackingPlate, isFalse);
    });

    test('tolerates a brief plate loss without emitting a jump', () {
      final tracker = build();
      for (var frame = 0; frame < 3; frame++) {
        tracker.resolve(contextWith(plate: nearPlate));
      }
      expect(tracker.isTrackingPlate, isTrue);

      // Two frames of occlusion: the tracker returns null rather than switching
      // source, so no offset jump enters the signal.
      final firstGap = tracker.resolve(contextWith());
      final secondGap = tracker.resolve(contextWith());

      expect(firstGap, isNull);
      expect(secondGap, isNull);
      expect(tracker.isTrackingPlate, isTrue);

      final recovered = tracker.resolve(contextWith(plate: nearPlate));
      expect(recovered!.source, TrackedPointSource.plate);
    });

    test('releases the lock after a long occlusion', () {
      final tracker = build();
      for (var frame = 0; frame < 3; frame++) {
        tracker.resolve(contextWith(plate: nearPlate));
      }

      late TrackedPoint? point;
      for (var frame = 0; frame < 10; frame++) {
        point = tracker.resolve(contextWith());
      }

      expect(tracker.isTrackingPlate, isFalse);
      expect(point!.source, TrackedPointSource.shoulders);
    });

    test('ignores the plate entirely when disabled', () {
      final tracker = build(preferPlate: false);

      for (var frame = 0; frame < 10; frame++) {
        final point = tracker.resolve(contextWith(plate: nearPlate));
        expect(point!.source, TrackedPointSource.shoulders);
      }
      expect(tracker.isTrackingPlate, isFalse);
    });

    test('downgrades confidence while the plate is still stabilising', () {
      final tracker = build();
      final first = tracker.resolve(contextWith(plate: nearPlate));
      tracker.resolve(contextWith(plate: nearPlate));
      final third = tracker.resolve(contextWith(plate: nearPlate));

      expect(first!.confidence, greaterThan(third!.confidence));
    });

    test('reset clears the lock', () {
      final tracker = build();
      for (var frame = 0; frame < 3; frame++) {
        tracker.resolve(contextWith(plate: nearPlate));
      }
      expect(tracker.isTrackingPlate, isTrue);

      tracker.reset();

      expect(tracker.isTrackingPlate, isFalse);
      expect(tracker.resolve(contextWith(plate: nearPlate))!.source,
          TrackedPointSource.shoulders);
    });
  });

  group('HipCreaseDepthJudge', () {
    const judge = HipCreaseDepthJudge();

    DepthJudgement judgePose({double hipY = 0.60, double kneeY = 0.70}) =>
        judge.judge(
          bottomPose: _squatPose(hipY: hipY, kneeY: kneeY),
          geometry: _geometry,
          scaleMetersPerShortEdge: _scale,
        );

    test('passes when the hip is below the knee', () {
      final judgement = judgePose(hipY: 0.75, kneeY: 0.68);

      expect(judgement.status, DepthStatus.passed);
      expect(judgement.marginMeters, greaterThan(0));
    });

    test('fails when the hip stays above the knee', () {
      final judgement = judgePose(hipY: 0.60, kneeY: 0.72);

      expect(judgement.status, DepthStatus.failed);
      expect(judgement.marginMeters, lessThan(0));
    });

    test('passes at exact parallel', () {
      expect(judgePose(hipY: 0.70, kneeY: 0.70).status, DepthStatus.passed);
    });

    test('applies the parallel tolerance in the athlete favour', () {
      // 5 mm high: inside the 10 mm tolerance.
      final judgement = judgePose(hipY: 0.6995, kneeY: 0.70);

      expect(judgement.status, DepthStatus.passed);
    });

    test('is inconclusive without the required landmarks', () {
      final judgement = judge.judge(
        bottomPose: _pose({
          JointNames.leftShoulder: (0.48, 0.35, 0.95),
          JointNames.rightShoulder: (0.52, 0.35, 0.95),
        }),
        geometry: _geometry,
        scaleMetersPerShortEdge: _scale,
      );

      expect(judgement.status, DepthStatus.inconclusive);
    });

    test('reports the rule it applied', () {
      expect(judgePose().rule, DepthRule.hipCreaseBelowKnee);
    });
  });

  group('UpperArmDepthJudge', () {
    const judge = UpperArmDepthJudge();

    PoseFrame dipPose({double shoulderY = 0.55, double elbowY = 0.50}) => _pose({
      JointNames.leftShoulder: (0.48, shoulderY, 0.95),
      JointNames.rightShoulder: (0.52, shoulderY, 0.95),
      JointNames.leftElbow: (0.48, elbowY, 0.95),
      JointNames.rightElbow: (0.52, elbowY, 0.95),
    });

    test('passes when the shoulder is below the elbow', () {
      final judgement = judge.judge(
        bottomPose: dipPose(shoulderY: 0.60, elbowY: 0.50),
        geometry: _geometry,
        scaleMetersPerShortEdge: _scale,
      );

      expect(judgement.status, DepthStatus.passed);
      expect(judgement.rule, DepthRule.upperArmBelowElbow);
    });

    test('fails when the dip stops high', () {
      final judgement = judge.judge(
        bottomPose: dipPose(shoulderY: 0.45, elbowY: 0.50),
        geometry: _geometry,
        scaleMetersPerShortEdge: _scale,
      );

      expect(judgement.status, DepthStatus.failed);
    });
  });

  group('LockoutDepthJudge', () {
    const judge = LockoutDepthJudge();

    PoseFrame armPose({required double wristY}) => _pose({
      JointNames.leftShoulder: (0.5, 0.30, 0.95),
      JointNames.leftElbow: (0.5, 0.45, 0.95),
      JointNames.leftWrist: (0.5, wristY, 0.95),
    });

    test('passes a straight arm', () {
      final judgement = judge.judge(
        bottomPose: armPose(wristY: 0.60),
        geometry: _geometry,
        scaleMetersPerShortEdge: _scale,
      );

      expect(judgement.status, DepthStatus.passed);
    });

    test('fails a bent arm', () {
      final judgement = judge.judge(
        bottomPose: armPose(wristY: 0.32),
        geometry: _geometry,
        scaleMetersPerShortEdge: _scale,
      );

      expect(judgement.status, DepthStatus.failed);
    });
  });

  group('depthJudgeFor', () {
    test('maps each supported rule', () {
      expect(depthJudgeFor(DepthRule.hipCreaseBelowKnee), isA<HipCreaseDepthJudge>());
      expect(depthJudgeFor(DepthRule.upperArmBelowElbow), isA<UpperArmDepthJudge>());
      expect(depthJudgeFor(DepthRule.fullLockout), isA<LockoutDepthJudge>());
    });

    test('falls back to inconclusive for unsupported rules', () {
      for (final rule in <DepthRule>[
        DepthRule.barToChest,
        DepthRule.chinOverBar,
        DepthRule.chestToBar,
        DepthRule.none,
      ]) {
        final judgement = depthJudgeFor(rule).judge(
          bottomPose: _squatPose(),
          geometry: _geometry,
          scaleMetersPerShortEdge: _scale,
        );
        expect(judgement.status, DepthStatus.inconclusive, reason: rule.name);
      }
    });

    test('never grants a pass for an unsupported rule', () {
      expect(
        depthJudgeFor(DepthRule.barToChest)
            .judge(
              bottomPose: _squatPose(),
              geometry: _geometry,
              scaleMetersPerShortEdge: _scale,
            )
            .isPassed,
        isFalse,
      );
    });
  });
}
