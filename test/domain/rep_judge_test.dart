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

/// A side-view dip arm: the elbow stays put and the shoulder is [shoulderAbove] metres
/// over it. [armScale] shortens the arm the way a lost skeleton does.
PoseFrame _dip(int index, double shoulderAbove, {double armScale = 1}) {
  final up = shoulderAbove * armScale;
  final across = math.sqrt(math.max(0, math.pow(_arm * armScale, 2) - up * up));
  double x(double metres) => 0.4 + metres / 2;
  double y(double metres) => _elbowHeight - metres / 2 * 1080 / 1920;
  Joint joint(String name, double px, double py) =>
      Joint(name: name, x: px, y: py, confidence: 0.95);
  return PoseFrame(
    timestamp: Duration(microseconds: (index * 1e6 / 30).round()),
    joints: <Joint>[
      joint(JointNames.leftShoulder, x(across), y(up)),
      joint(JointNames.leftElbow, x(0), y(0)),
      joint(JointNames.leftWrist, x(0), y(-_arm)),
    ],
  );
}

/// One 3 s dip whose shoulder ends [bottom] metres above the elbow.
({DepthJudgement depth, List<LiftCheck> checks}) _judge(
  double bottom, {
  double Function(int index)? armScale,
  double Function(int index)? barAt,
  double lockoutLoss = 0,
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
        _dip(i, above(i), armScale: armScale?.call(i) ?? 1),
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
