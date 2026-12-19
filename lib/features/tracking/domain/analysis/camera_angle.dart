import 'dart:math' as math;

import '../../../../core/constants/tracking_constants.dart';
import '../../../../domain/entities/exercise.dart';
import '../../../../domain/entities/rep.dart';
import '../pose_estimator.dart';
import 'frame_geometry.dart';
import 'rep_judge.dart';

/// Whether the camera filmed the athlete from the side, as depth is judged.
///
/// Seen from the side, the two hips lie one behind the other and so do the two
/// shoulders. The further round the camera is, the further apart they are across the
/// picture. A camera at an angle also puts the near knee (or elbow) closer to the lens
/// than the hip (or shoulder), and perspective then moves one against the other by a
/// few centimetres: as much as a close depth call is decided by.
abstract final class CameraAngle {
  /// How far apart the left and right hips and shoulders are across the picture, as a
  /// share of the torso's length: the median over the clip, hips and shoulders
  /// averaged. `null` when too few frames show both sides confidently.
  ///
  /// Recorded side-on dips and squats came out at 0.01–0.13, whichever pose model;
  /// a squat filmed from the front-left at 0.22–0.27.
  static double? sideSpread(Iterable<PoseFrame> poses, FrameGeometry geometry) {
    final spreads = <double>[];
    for (final pose in poses) {
      final joints = <Joint>[
        for (final name in const <String>[
          JointNames.leftHip,
          JointNames.rightHip,
          JointNames.leftShoulder,
          JointNames.rightShoulder,
        ])
          if (pose.jointNamed(name) case final joint?
              when joint.confidence >= DepthTolerances.minimumJudgeConfidence)
            joint,
      ];
      if (joints.length < 4) {
        continue;
      }
      final [leftHip, rightHip, leftShoulder, rightShoulder] = joints;
      final hipX = geometry.horizontal((leftHip.x + rightHip.x) / 2);
      final hipY = geometry.vertical((leftHip.y + rightHip.y) / 2);
      final shoulderX = geometry.horizontal(
        (leftShoulder.x + rightShoulder.x) / 2,
      );
      final shoulderY = geometry.vertical(
        (leftShoulder.y + rightShoulder.y) / 2,
      );
      final torso = math.sqrt(
        math.pow(hipX - shoulderX, 2) + math.pow(hipY - shoulderY, 2),
      );
      if (torso <= 0) {
        continue;
      }
      final hips = geometry.horizontal((leftHip.x - rightHip.x).abs());
      final shoulders = geometry.horizontal(
        (leftShoulder.x - rightShoulder.x).abs(),
      );
      spreads.add((hips + shoulders) / 2 / torso);
    }
    if (spreads.length < _minimumFrames) {
      return null;
    }
    spreads.sort();
    return spreads[spreads.length ~/ 2];
  }

  /// A [sideSpread] above this is a camera at an angle to the athlete.
  static const double obliqueSpread = 0.17;

  /// Depth calls closer than this to the line are not made from a camera at an angle.
  static const double closeCallMeters = 0.05;

  static const int _minimumFrames = 10;

  static const String obliqueNote =
      'The camera is at an angle to the athlete, which shifts depth by a few '
      'centimetres, so this one is too close to call. Film from the side, at hip '
      'height.';

  /// [depth] made unclear when the camera was at an angle ([sideSpread] above
  /// [obliqueSpread]) and the call was within [closeCallMeters] of the line. A call
  /// already too close to measure gets the angle as its reason, the likelier one. The
  /// measurement and its frame are kept, so the still still shows what was seen.
  static DepthJudgement judged(DepthJudgement depth, double? spread) {
    final judgedByHeight =
        depth.rule == DepthRule.hipCreaseBelowKnee ||
        depth.rule == DepthRule.upperArmBelowElbow;
    if (!judgedByHeight ||
        spread == null ||
        spread <= obliqueSpread ||
        (depth.isInconclusive && depth.note != RepJudge.closeCallNote) ||
        depth.marginMeters.abs() >= closeCallMeters) {
      return depth;
    }
    return depth.copyWith(status: DepthStatus.inconclusive, note: obliqueNote);
  }
}
