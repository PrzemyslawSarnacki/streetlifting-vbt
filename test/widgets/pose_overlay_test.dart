import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lift_judge/domain/entities/exercise.dart';
import 'package:lift_judge/domain/entities/rep.dart';
import 'package:lift_judge/features/tracking/domain/analysis/joint_angles.dart';
import 'package:lift_judge/features/tracking/domain/analysis/pose_track.dart';
import 'package:lift_judge/features/tracking/presentation/analysis/pose_overlay.dart';

import '../support/fixtures.dart';

/// A side-on body that sinks and rises over a second.
PoseTrack _track() => PoseTrack(<PoseSnapshot>[
  for (var ms = 0; ms <= 1000; ms += 50)
    () {
      final sink = 0.1 * (1 - ((ms - 500).abs() / 500));
      return PoseSnapshot(
        timestamp: Duration(milliseconds: ms),
        joints: <String, NormalisedPoint>{
          'left_shoulder': NormalisedPoint(0.5, 0.35 + sink),
          'left_elbow': NormalisedPoint(0.6, 0.45 + sink / 2),
          'left_wrist': const NormalisedPoint(0.6, 0.55),
          'left_hip': NormalisedPoint(0.55, 0.60 + sink),
          'left_knee': const NormalisedPoint(0.35, 0.70),
          'left_ankle': const NormalisedPoint(0.40, 0.90),
        },
        angles: JointAngles.empty,
      );
    }(),
]);

void main() {
  final rep = buildRep(endOffset: const Duration(milliseconds: 1000)).copyWith(
    depth: const DepthJudgement(
      status: DepthStatus.passed,
      rule: DepthRule.hipCreaseBelowKnee,
      marginMeters: 0.02,
      confidence: 0.9,
      evidence: DepthEvidence(
        at: Duration(milliseconds: 500),
        joint: JointMark(0.55, 0.69),
        reference: JointMark(0.35, 0.67),
      ),
    ),
  );

  for (final (movement, rule) in <(MovementPattern, DepthRule)>[
    (MovementPattern.squat, DepthRule.hipCreaseBelowKnee),
    (MovementPattern.dip, DepthRule.upperArmBelowElbow),
    (MovementPattern.muscleUp, DepthRule.fullLockout),
    (MovementPattern.benchPress, DepthRule.barToChest),
  ]) {
    testWidgets('paints a ${movement.name} through a rep', (tester) async {
      for (var ms = 0; ms <= 1100; ms += 100) {
        await tester.pumpWidget(
          MaterialApp(
            home: SizedBox(
              width: 360,
              height: 640,
              child: PoseOverlay(
                track: _track(),
                position: Duration(milliseconds: ms),
                reps: <Rep>[rep],
                movement: movement,
                depthRule: rule,
                aspectRatio: 9 / 16,
              ),
            ),
          ),
        );
        expect(tester.takeException(), isNull, reason: '$ms ms');
      }
    });
  }
}
