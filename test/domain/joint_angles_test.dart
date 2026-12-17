import 'package:flutter_test/flutter_test.dart';
import 'package:lift_judge/features/tracking/domain/analysis/frame_geometry.dart';
import 'package:lift_judge/features/tracking/domain/analysis/joint_angles.dart';
import 'package:lift_judge/features/tracking/domain/analysis/pose_track.dart';
import 'package:lift_judge/features/tracking/domain/pose_estimator.dart';

/// Portrait 1080x1920: x spans 1 short edge, y spans 1.78 short edges.
const FrameGeometry _portrait = FrameGeometry(width: 1080, height: 1920);

void main() {
  group('JointAngleCalculator', () {
    test('a right angle at the middle point measures 90 degrees', () {
      final angle = JointAngleCalculator.angleBetween(
        const Joint(name: 'a', x: 0.4, y: 0.5, confidence: 0.9),
        const Joint(name: 'b', x: 0.5, y: 0.5, confidence: 0.9),
        const Joint(name: 'c', x: 0.5, y: 0.55, confidence: 0.9),
        _portrait,
      );

      expect(angle, isNotNull);
      expect(angle!, closeTo(90, 0.01));
    });

    test('a straight limb measures 180 degrees', () {
      final angle = JointAngleCalculator.angleBetween(
        const Joint(name: 'a', x: 0.2, y: 0.2, confidence: 0.9),
        const Joint(name: 'b', x: 0.5, y: 0.5, confidence: 0.9),
        const Joint(name: 'c', x: 0.8, y: 0.8, confidence: 0.9),
        _portrait,
      );

      expect(angle!, closeTo(180, 0.01));
    });

    test('inclination is 0 when upright and 90 when horizontal', () {
      final upright = JointAngleCalculator.inclinationBetween(
        const Joint(name: 'a', x: 0.5, y: 0.2, confidence: 0.9),
        const Joint(name: 'b', x: 0.5, y: 0.8, confidence: 0.9),
        _portrait,
      );
      final horizontal = JointAngleCalculator.inclinationBetween(
        const Joint(name: 'a', x: 0.2, y: 0.5, confidence: 0.9),
        const Joint(name: 'b', x: 0.8, y: 0.5, confidence: 0.9),
        _portrait,
      );

      expect(upright!, closeTo(0, 0.01));
      expect(horizontal!, closeTo(90, 0.01));
    });

    test('compute resolves an elbow from a pose', () {
      const pose = PoseFrame(
        timestamp: Duration.zero,
        joints: <Joint>[
          Joint(name: JointNames.leftShoulder, x: 0.4, y: 0.4, confidence: 0.9),
          Joint(name: JointNames.leftElbow, x: 0.4, y: 0.5, confidence: 0.9),
          Joint(name: JointNames.leftWrist, x: 0.5, y: 0.5, confidence: 0.9),
        ],
      );

      final angles = JointAngleCalculator.compute(
        pose: pose,
        geometry: _portrait,
      );

      expect(angles.leftElbow!, closeTo(90, 0.01));
      expect(angles.elbow!, closeTo(90, 0.01));
      // Unresolvable joints stay null rather than becoming zero.
      expect(angles.leftKnee, isNull);
    });

    test('low-confidence landmarks are ignored', () {
      const pose = PoseFrame(
        timestamp: Duration.zero,
        joints: <Joint>[
          Joint(name: JointNames.leftShoulder, x: 0.4, y: 0.4, confidence: 0.9),
          Joint(name: JointNames.leftElbow, x: 0.4, y: 0.5, confidence: 0.2),
          Joint(name: JointNames.leftWrist, x: 0.5, y: 0.5, confidence: 0.9),
        ],
      );

      final angles = JointAngleCalculator.compute(
        pose: pose,
        geometry: _portrait,
      );

      expect(angles.leftElbow, isNull);
    });

    test('trunk lean uses the shoulder and hip midpoints', () {
      // Both sides are individually tilted ~4°, but the midpoints are vertically aligned,
      // so the trunk is upright. Averaging the per-side angles (the old behaviour) would
      // report a lean that does not exist.
      const pose = PoseFrame(
        timestamp: Duration.zero,
        joints: <Joint>[
          Joint(name: JointNames.leftShoulder, x: 0.40, y: 0.30, confidence: 0.9),
          Joint(name: JointNames.rightShoulder, x: 0.60, y: 0.30, confidence: 0.9),
          Joint(name: JointNames.leftHip, x: 0.44, y: 0.60, confidence: 0.9),
          Joint(name: JointNames.rightHip, x: 0.56, y: 0.60, confidence: 0.9),
        ],
      );

      final angles = JointAngleCalculator.compute(
        pose: pose,
        geometry: _portrait,
      );

      expect(angles.trunk, isNotNull);
      expect(angles.trunk!, closeTo(0, 0.5));
      expect(angles.torso, angles.trunk);
    });
  });

  group('PoseTrack', () {
    PoseTrack trackAt(List<Duration> timestamps) {
      return PoseTrack(<PoseSnapshot>[
        for (var index = 0; index < timestamps.length; index++)
          PoseSnapshot(
            timestamp: timestamps[index],
            joints: <String, NormalisedPoint>{
              'left_wrist': NormalisedPoint(index.toDouble(), 0.5),
            },
            angles: JointAngles.empty,
          ),
      ]);
    }

    test('interpolates a pose between two close snapshots', () {
      final point = trackAt(const <Duration>[
        Duration.zero,
        Duration(milliseconds: 200),
      ]).at(const Duration(milliseconds: 100));

      expect(point, isNotNull);
      expect(point!.joint('left_wrist')!.x, closeTo(0.5, 0.01));
    });

    test('does not invent a pose across a long gap', () {
      final track = trackAt(const <Duration>[
        Duration.zero,
        Duration(seconds: 5),
      ]);

      // 400 ms is nearer the first snapshot than the one five seconds later.
      final near = track.at(const Duration(milliseconds: 400));
      expect(near!.joint('left_wrist')!.x, 0.0);
    });

    test('shiftedBy moves timestamps and drops pre-window frames', () {
      final shifted = trackAt(const <Duration>[
        Duration.zero,
        Duration(seconds: 1),
      ]).shiftedBy(const Duration(milliseconds: 500));

      expect(shifted.snapshots.length, 1);
      expect(
        shifted.snapshots.first.timestamp,
        const Duration(milliseconds: 500),
      );
    });
  });

  group('PoseTrackBuilder', () {
    test('retains the arm chain so the overlay can draw it', () {
      const pose = PoseFrame(
        timestamp: Duration(seconds: 1),
        joints: <Joint>[
          Joint(name: JointNames.leftShoulder, x: 0.4, y: 0.4, confidence: 0.9),
          Joint(name: JointNames.leftElbow, x: 0.45, y: 0.5, confidence: 0.9),
          Joint(name: JointNames.leftWrist, x: 0.5, y: 0.6, confidence: 0.9),
          Joint(name: JointNames.leftHip, x: 0.45, y: 0.6, confidence: 0.9),
          Joint(name: JointNames.leftKnee, x: 0.45, y: 0.75, confidence: 0.9),
        ],
      );

      final track = PoseTrackBuilder.build(
        poses: const <PoseFrame>[pose],
        geometry: _portrait,
        trimStart: const Duration(seconds: 1),
      );

      expect(track.snapshots, hasLength(1));
      final snapshot = track.snapshots.first;
      expect(snapshot.timestamp, Duration.zero);
      expect(snapshot.joint(JointNames.leftElbow), isNotNull);
      expect(snapshot.joint(JointNames.leftWrist), isNotNull);
      expect(snapshot.angles.leftElbow, isNotNull);
    });

    test('removes a single-frame joint teleport', () {
      // The middle frame puts the wrist far away for one sample — the classic deep-dip
      // glitch that made the drawn arm jump.
      PoseFrame poseAt(int seconds, double wristX) => PoseFrame(
        timestamp: Duration(seconds: seconds),
        joints: <Joint>[
          Joint(
            name: JointNames.leftWrist,
            x: wristX,
            y: 0.5,
            confidence: 0.9,
          ),
        ],
      );

      final track = PoseTrackBuilder.build(
        poses: <PoseFrame>[
          poseAt(0, 0.40),
          poseAt(1, 0.95),
          poseAt(2, 0.42),
        ],
        geometry: _portrait,
        trimStart: Duration.zero,
      );

      expect(track.snapshots, hasLength(3));
      final middle = track.snapshots[1].joint(JointNames.leftWrist);
      expect(middle, isNotNull);
      expect(middle!.x, closeTo(0.42, 0.001));
    });
  });
}
