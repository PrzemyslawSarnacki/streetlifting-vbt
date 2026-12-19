import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:lift_judge/domain/entities/exercise.dart';
import 'package:lift_judge/domain/entities/rep.dart';
import 'package:lift_judge/features/tracking/domain/analysis/body_side.dart';
import 'package:lift_judge/features/tracking/domain/analysis/depth_judge.dart';
import 'package:lift_judge/features/tracking/domain/analysis/rep_judge.dart';
import 'package:lift_judge/features/tracking/domain/analysis/rep_segmentation.dart';
import 'package:lift_judge/features/tracking/domain/analysis/tracked_point.dart';
import 'package:lift_judge/features/tracking/domain/pose_estimator.dart';

import '../support/signal_fixtures.dart';

const double _arm = 0.30; // upper arm and forearm, metres
const double _elbowHeight = 0.5; // of the frame

const double _torso = 0.50; // shoulder to hip, metres

/// A side-view dip arm: the elbow stays put and the shoulder is [shoulderAbove] metres
/// over it. [armScale] draws the shoulder that much closer to the elbow, the way a lost
/// skeleton does, and [shoulderLift] moves only the drawn shoulder up. With [withHip]
/// the hip is where the real shoulder puts it, one torso straight below.
PoseFrame _dip(
  int index,
  double shoulderAbove, {
  double armScale = 1,
  double shoulderLift = 0,
  bool withHip = false,
}) {
  final across = math.sqrt(
    math.max(0, _arm * _arm - shoulderAbove * shoulderAbove),
  );
  double x(double metres) => 0.4 + metres / 2;
  double y(double metres) => _elbowHeight - metres / 2 * 1080 / 1920;
  Joint joint(String name, double px, double py) =>
      Joint(name: name, x: px, y: py, confidence: 0.95);
  return PoseFrame(
    timestamp: Duration(microseconds: (index * 1e6 / 30).round()),
    joints: <Joint>[
      joint(
        JointNames.leftShoulder,
        x(across * armScale),
        y(shoulderAbove * armScale + shoulderLift),
      ),
      joint(JointNames.leftElbow, x(0), y(0)),
      joint(JointNames.leftWrist, x(0), y(-_arm)),
      if (withHip)
        joint(JointNames.leftHip, x(across), y(shoulderAbove - _torso)),
    ],
  );
}

/// One 3 s dip whose shoulder ends [bottom] metres above the elbow.
({DepthJudgement depth, List<LiftCheck> checks}) _judge(
  double bottom, {
  double Function(int index)? armScale,
  double Function(int index)? shoulderLift,
  double Function(int index)? barAt,
  double lockoutLoss = 0,
  bool withHip = false,
}) {
  double above(int i) {
    final phase = 0.5 - 0.5 * math.cos(2 * math.pi * i / 90);
    final top = i > 45 ? _arm - lockoutLoss : _arm;
    return top + (bottom - top) * phase;
  }

  final run = buildRun(
    sampleCount: 91,
    source: TrackedPointSource.plate,
    positionAt: barAt ?? above,
  );
  final segment = AmplitudeRepSegmenter.instance
      .segment(run, minimumAmplitudeMeters: 0.1)
      .first;
  final judge = RepJudge(
    depthJudge: depthJudgeFor(DepthRule.upperArmBelowElbow),
    movement: MovementPattern.dip,
    geometry: portraitGeometry,
    metersPerShortEdge: 2,
    poses: <PoseFrame?>[
      for (var i = 0; i < 91; i++)
        _dip(
          i,
          above(i),
          armScale: armScale?.call(i) ?? 1,
          shoulderLift: shoulderLift?.call(i) ?? 0,
          withHip: withHip,
        ),
    ],
    plates: List<PlateDetection?>.filled(91, null),
  );
  return (depth: judge.depth(run, segment), checks: judge.checks(run, segment));
}

DepthStatus _status(List<LiftCheck> checks, LiftCheckKind kind) =>
    checks.singleWhere((check) => check.kind == kind).status;

void main() {
  group('RepJudge depth', () {
    test('passes a deep dip, fails a high one', () {
      expect(_judge(-0.04).depth.status, DepthStatus.passed);
      expect(_judge(0.08).depth.status, DepthStatus.failed);
    });

    test('records the frame the depth was decided on and its joints', () {
      // The shoulder is deepest at frame 45, 1.5 s in.
      final evidence = _judge(-0.04).depth.evidence!;

      expect(evidence.at.inMilliseconds, closeTo(1500, 70));
      // Below the elbow: further down the picture.
      expect(evidence.joint!.y, greaterThan(evidence.reference!.y));
      expect(evidence.reference!.y, closeTo(_elbowHeight, 1e-9));
    });

    test('shows the body at its bottom when the plate bottoms out later', () {
      // A plate on a dip belt swings and lags the body: here by half a second. The
      // shoulder is deepest at frame 45, 1.5 s in; the plate at 2.0 s.
      double plate(int i) {
        final j = math.max(0, i - 15);
        final phase = 0.5 - 0.5 * math.cos(2 * math.pi * j / 90);
        return _arm + (-0.04 - _arm) * phase;
      }

      final evidence = _judge(-0.04, barAt: plate).depth.evidence!;

      expect(evidence.at.inMilliseconds, closeTo(1500, 70));
      expect(evidence.joint!.y, greaterThan(evidence.reference!.y));
    });

    test('does not guess when it is within measuring error', () {
      final depth = _judge(0.03).depth;

      expect(depth.status, DepthStatus.inconclusive);
      expect(depth.note, contains('close'));
    });

    test('ignores a skeleton whose arm collapsed', () {
      final depth = _judge(
        0.08,
        armScale: (index) => index > 34 && index < 56 ? 0.4 : 1,
      ).depth;

      expect(depth.status, DepthStatus.inconclusive);
      expect(depth.note, isNotNull);
    });

    bool bottom(int index) => index > 34 && index < 56;

    test('a short-looking upper arm proves a deep dip', () {
      // The shoulder is drawn too close to the elbow, but still below it.
      expect(
        _judge(-0.06, armScale: (i) => bottom(i) ? 0.6 : 1).depth.status,
        DepthStatus.passed,
      );
    });

    test('a short-looking upper arm cannot fail a dip', () {
      final depth = _judge(0.08, armScale: (i) => bottom(i) ? 0.6 : 1).depth;

      expect(depth.status, isNot(DepthStatus.failed));
      expect(depth.status, isNot(DepthStatus.passed));
    });

    test('rebuilds a shoulder hidden behind the arm from the elbow and hip', () {
      // The model draws the shoulder on the arm, next to the elbow and level with it.
      final depth = _judge(
        -0.08,
        armScale: (i) => bottom(i) ? 0.2 : 1,
        shoulderLift: (i) => bottom(i) ? 0.03 : 0,
        withHip: true,
      ).depth;

      expect(depth.status, DepthStatus.passed);
      expect(depth.marginMeters, greaterThan(0.03));
      // Decided on a rebuilt shoulder, and that frame is still recorded: without it the
      // still of the bottom has no lines.
      final evidence = depth.evidence!;
      expect(evidence.at.inMilliseconds, closeTo(1500, 200));
      expect(evidence.joint!.y, greaterThan(evidence.reference!.y));
    });

    test('a rebuilt shoulder does not pass a shallow dip', () {
      for (final shoulderAbove in <double>[0.08, 0.02]) {
        final depth = _judge(
          shoulderAbove,
          armScale: (i) => bottom(i) ? 0.2 : 1,
          withHip: true,
        ).depth;

        expect(
          depth.status,
          isNot(DepthStatus.passed),
          reason: '$shoulderAbove',
        );
      }
    });

    test('does not fail a dip on a skeleton that jumped', () {
      final depth = _judge(
        0.08,
        shoulderLift: (i) =>
            (i >= 38 && i <= 40) || (i >= 48 && i <= 50) ? -0.15 : 0,
      ).depth;

      expect(depth.status, DepthStatus.inconclusive);
      expect(depth.note, contains('unstable'));
      // Unclear, but the closest frame can still be looked at.
      expect(depth.evidence, isNotNull);
    });

    test('drops frames where the shoulder leapt away and back', () {
      final depth = _judge(
        -0.04,
        shoulderLift: (i) =>
            (i >= 38 && i <= 40) || (i >= 48 && i <= 50) ? 0.15 : 0,
      ).depth;

      expect(depth.status, DepthStatus.passed);
    });
  });

  group('RepJudge checks', () {
    test('passes a clean rep on both rules', () {
      final checks = _judge(-0.02).checks;

      expect(_status(checks, LiftCheckKind.lockout), DepthStatus.passed);
      expect(_status(checks, LiftCheckKind.steadyAscent), DepthStatus.passed);
    });

    test('fails a rep finished on bent arms', () {
      final checks = _judge(-0.02, lockoutLoss: 0.12).checks;

      expect(_status(checks, LiftCheckKind.lockout), DepthStatus.failed);
    });

    test('fails a load that drops on the way up', () {
      final checks = _judge(
        -0.02,
        barAt: (i) =>
            squatPositionAt(i / 30.0001, romMeters: 0.32) -
            (i > 62 && i < 76 ? 0.11 * math.sin(math.pi * (i - 62) / 14) : 0),
      ).checks;

      expect(_status(checks, LiftCheckKind.steadyAscent), DepthStatus.failed);
    });
  });

  group('BodySideSelector', () {
    Joint joint(String name, double confidence) =>
        Joint(name: name, x: 0.5, y: 0.5, confidence: confidence);

    test('keeps the side the camera sees and drops the invented one', () {
      final pose = PoseFrame(
        timestamp: Duration.zero,
        joints: <Joint>[
          for (final limb in <String>['shoulder', 'elbow', 'wrist', 'knee'])
            for (final (side, confidence) in <(String, double)>[
              ('left', 0.15),
              ('right', 0.98),
            ])
              joint('${side}_$limb', confidence),
        ],
      );
      final side = BodySideSelector.select(<PoseFrame>[pose, pose, pose]);
      final visible = BodySideSelector.visible(pose, side);

      expect(side, BodySide.right);
      final names = visible.joints.map((joint) => joint.name);
      expect(names, contains(JointNames.rightElbow));
      expect(names, isNot(contains(JointNames.leftShoulder)));
    });
  });
}
