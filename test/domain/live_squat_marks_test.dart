import 'package:flutter_test/flutter_test.dart';
import 'package:lift_judge/features/tracking/domain/analysis/depth_judge.dart';
import 'package:lift_judge/features/tracking/domain/analysis/frame_geometry.dart';
import 'package:lift_judge/features/tracking/domain/analysis/joint_angles.dart';
import 'package:lift_judge/features/tracking/domain/analysis/live_squat_marks.dart';
import 'package:lift_judge/features/tracking/domain/analysis/pose_track.dart';
import 'package:lift_judge/features/tracking/domain/pose_estimator.dart';

/// A portrait 720×1280 squat seen from the left: hip and knee at [hipY] and 0.70.
PoseSnapshot _snapshot(double hipY, {int ms = 0}) => PoseSnapshot(
  timestamp: Duration(milliseconds: ms),
  joints: <String, NormalisedPoint>{
    JointNames.leftHip: NormalisedPoint(0.55, hipY),
    JointNames.leftKnee: const NormalisedPoint(0.30, 0.70),
  },
  angles: JointAngles.empty,
);

void main() {
  const aspect = 720 / 1280;
  // Thigh lying flat: 0.25 of the width = 0.25 short edges.
  final track = PoseTrack(<PoseSnapshot>[
    for (var i = 0; i < 10; i++) _snapshot(0.70, ms: i * 33),
  ]);

  test('places the crease and the top of the knee as the judge does', () {
    final pose = _snapshot(0.72);
    final marks = LiveSquatMarks.of(track, aspectRatio: aspect)!.at(pose)!;

    const geometry = FrameGeometry(width: 720, height: 1280);
    final judged = const HipCreaseDepthJudge().judge(
      bottomPose: PoseFrame(
        timestamp: Duration.zero,
        joints: <Joint>[
          for (final e in pose.joints.entries)
            Joint(name: e.key, x: e.value.x, y: e.value.y, confidence: 0.99),
        ],
      ),
      geometry: geometry,
      scaleMetersPerShortEdge: 0.9,
      boneShortEdges: 0.25,
    );

    expect(marks.crease.y, closeTo(judged.evidence!.joint!.y, 1e-9));
    expect(marks.kneeTop.y, closeTo(judged.evidence!.reference!.y, 1e-9));
    expect(marks.below, judged.marginMeters > 0);
  });

  test('says how far above the knee the crease is, in thighs', () {
    final marks = LiveSquatMarks.of(track, aspectRatio: aspect)!;

    // Hip level with the knee: crease 0.17 − 0.11 = 0.06 thigh above the line.
    expect(marks.at(_snapshot(0.70))!.heightInThighs, closeTo(0.06, 1e-9));
    expect(marks.at(_snapshot(0.70))!.below, isFalse);
    // Hip a thigh's 0.2 (0.05 short edges = 0.028 of the height) under the knee.
    expect(marks.at(_snapshot(0.70 + 0.05 * aspect))!.below, isTrue);
  });

  test('needs a hip and a knee', () {
    expect(LiveSquatMarks.of(PoseTrack.empty, aspectRatio: aspect), isNull);
    final marks = LiveSquatMarks.of(track, aspectRatio: aspect)!;
    expect(
      marks.at(
        PoseSnapshot(
          timestamp: Duration.zero,
          joints: const <String, NormalisedPoint>{
            JointNames.leftHip: NormalisedPoint(0.5, 0.5),
          },
          angles: JointAngles.empty,
        ),
      ),
      isNull,
    );
  });
}
