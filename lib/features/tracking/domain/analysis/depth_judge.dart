import 'dart:math' as math;

import '../../../../core/constants/tracking_constants.dart';
import '../../../../domain/entities/depth_standard.dart';
import '../../../../domain/entities/exercise.dart';
import '../../../../domain/entities/rep.dart';
import '../pose_estimator.dart';
import 'frame_geometry.dart';

export '../../../../domain/entities/depth_standard.dart';

/// Applies one movement's range-of-motion rule to a single pose.
///
/// ## Why this is separate from velocity tracking
///
/// Velocity comes from a single tracked point over time; depth is a *geometric
/// comparison between two body landmarks in one frame*. They use different inputs
/// and fail for different reasons — a plate can give excellent velocity and no
/// depth at all, because a plate says nothing about hip position. Keeping them
/// apart means the app can report "0.62 m/s, depth unclear" honestly instead of
/// inferring one from the other.
abstract interface class DepthJudge {
  /// The rule this judge implements.
  DepthRule get rule;

  /// Judges [bottomPose] — the pose at the turnaround of the rep.
  ///
  /// [scaleMetersPerShortEdge] is the clip's calibration, so margins can be
  /// reported in centimetres the athlete can act on.
  DepthJudgement judge({
    required PoseFrame bottomPose,
    required FrameGeometry geometry,
    required double scaleMetersPerShortEdge,
  });
}

/// Resolves a judge for a rule.
///
/// [dipStandard] is threaded through so the athlete's chosen dip standard reaches
/// the judge without every caller having to know which rule maps to which judge.
///
/// Unknown rules resolve to [InconclusiveDepthJudge] rather than throwing: a custom
/// exercise with a rule this build does not understand should lose only its depth
/// verdict, not its velocity data.
DepthJudge depthJudgeFor(
  DepthRule rule, {
  DipDepthStandard dipStandard = DipDepthStandard.upperArmBelowHorizontal,
}) => switch (rule) {
  DepthRule.hipCreaseBelowKnee => const HipCreaseDepthJudge(),
  DepthRule.upperArmBelowElbow => UpperArmDepthJudge(standard: dipStandard),
  DepthRule.fullLockout => const LockoutDepthJudge(),
  DepthRule.barToChest ||
  DepthRule.chinOverBar ||
  DepthRule.chestToBar ||
  DepthRule.none => const InconclusiveDepthJudge(),
};

/// Squat: the hip crease must reach or pass the top of the knee.
///
/// ## The measurement
///
/// In a side view, "hip crease below knee" reduces to comparing the vertical
/// position of the hip joint with that of the knee joint — the trademark of a
/// legal powerlifting squat. The hip is taken as the midpoint of both hips and the
/// knee as the midpoint of both knees, because a side view hides one side and a
/// single-side keypoint would inherit that side's projection error.
///
/// A tolerance of [DepthTolerances.squatParallelMeters] is applied in the athlete's
/// favour. Depth judgement from a phone camera has centimetre-scale uncertainty;
/// calling a visibly parallel squat "high" over 3 mm would destroy trust in every
/// other number the app reports.
class HipCreaseDepthJudge implements DepthJudge {
  const HipCreaseDepthJudge();

  @override
  DepthRule get rule => DepthRule.hipCreaseBelowKnee;

  @override
  DepthJudgement judge({
    required PoseFrame bottomPose,
    required FrameGeometry geometry,
    required double scaleMetersPerShortEdge,
  }) {
    final hip = _pair(bottomPose, JointNames.leftHip, JointNames.rightHip);
    final knee = _pair(bottomPose, JointNames.leftKnee, JointNames.rightKnee);

    if (hip == null || knee == null) {
      return DepthJudgement.unknown(rule);
    }

    final confidence = math.min(hip.confidence, knee.confidence);
    if (confidence < DepthTolerances.minimumJudgeConfidence) {
      return DepthJudgement.unknown(rule);
    }

    // Short-edge units with "up" positive, matching the velocity signal.
    final hipHeight = -geometry.vertical(hip.y);
    final kneeHeight = -geometry.vertical(knee.y);

    // Positive when the hip is *below* the knee.
    final marginShortEdges = kneeHeight - hipHeight;
    final marginMeters = marginShortEdges * scaleMetersPerShortEdge;

    final status = marginMeters >= -DepthTolerances.squatParallelMeters
        ? DepthStatus.passed
        : DepthStatus.failed;

    return DepthJudgement(
      status: status,
      rule: rule,
      marginMeters: marginMeters,
      confidence: confidence,
    );
  }
}

/// Dip: the upper arm must descend to at least horizontal at the turnaround.
///
/// Measured shoulder-vs-elbow rather than by elbow flexion, because flexion alone
/// cannot distinguish a shoulder that genuinely dipped from one held artificially
/// high. The exact depth threshold is delegated to [DipDepthStandard] so the
/// standing the athlete competes under is a setting, not a code change.
class UpperArmDepthJudge implements DepthJudge {
  const UpperArmDepthJudge({
    this.standard = DipDepthStandard.upperArmBelowHorizontal,
    this.toleranceMeters = DepthTolerances.dipDepthMeters,
  });

  /// Which dip standard to apply.
  final DipDepthStandard standard;

  /// Extra depth credited in the athlete's favour (metres).
  final double toleranceMeters;

  @override
  DepthRule get rule => DepthRule.upperArmBelowElbow;

  @override
  DepthJudgement judge({
    required PoseFrame bottomPose,
    required FrameGeometry geometry,
    required double scaleMetersPerShortEdge,
  }) {
    final shoulder = _pair(
      bottomPose,
      JointNames.leftShoulder,
      JointNames.rightShoulder,
    );
    final elbow = _pair(
      bottomPose,
      JointNames.leftElbow,
      JointNames.rightElbow,
    );

    if (shoulder == null || elbow == null) {
      return DepthJudgement.unknown(rule);
    }

    final confidence = math.min(shoulder.confidence, elbow.confidence);
    if (confidence < DepthTolerances.minimumJudgeConfidence) {
      return DepthJudgement.unknown(rule);
    }

    final shoulderHeight = -geometry.vertical(shoulder.y);
    final elbowHeight = -geometry.vertical(elbow.y);

    // Positive when the shoulder is *below* the elbow. Because the upper arm runs
    // from shoulder to elbow, "shoulder level with the elbow" is the same thing as
    // "upper arm horizontal" — so every standard is a threshold on this margin.
    final marginMeters =
        (elbowHeight - shoulderHeight) * scaleMetersPerShortEdge;

    final status = marginMeters >= standard.thresholdMeters(toleranceMeters)
        ? DepthStatus.passed
        : DepthStatus.failed;

    return DepthJudgement(
      status: status,
      rule: rule,
      marginMeters: marginMeters,
      confidence: confidence,
    );
  }
}

/// Lockout: the elbows must be straight at the end of the concentric phase.
///
/// Uses the interior elbow angle rather than a positional comparison, because
/// lockout is an *articulation* property: it must hold whether the athlete is
/// standing, hanging or mid-air.
class LockoutDepthJudge implements DepthJudge {
  const LockoutDepthJudge({this.minimumExtensionDegrees = 165});

  /// Interior elbow angle treated as locked out.
  ///
  /// 165° rather than 180° because pose keypoints on a straight arm still carry a
  /// few degrees of noise, and 180° is unreachable in practice.
  final double minimumExtensionDegrees;

  @override
  DepthRule get rule => DepthRule.fullLockout;

  @override
  DepthJudgement judge({
    required PoseFrame bottomPose,
    required FrameGeometry geometry,
    required double scaleMetersPerShortEdge,
  }) {
    // Deliberately evaluated on the *end* pose by the caller; this judge reads
    // whichever pose it is handed, so the pipeline passes the lockout frame.
    final angle = _elbowAngle(bottomPose);
    if (angle == null) {
      return DepthJudgement.unknown(rule);
    }

    final extension = angle.value;
    return DepthJudgement(
      status: extension >= minimumExtensionDegrees
          ? DepthStatus.passed
          : DepthStatus.failed,
      rule: rule,
      // Convert the angular shortfall into an approximate positional margin so the
      // UI has a single, consistent "how far off" number.
      marginMeters: (extension - minimumExtensionDegrees) / 100,
      confidence: angle.confidence,
    );
  }

  ({double value, double confidence})? _elbowAngle(PoseFrame pose) {
    for (final side in <(String, String, String)>[
      (JointNames.leftShoulder, JointNames.leftElbow, JointNames.leftWrist),
      (JointNames.rightShoulder, JointNames.rightElbow, JointNames.rightWrist),
    ]) {
      final shoulder = pose.jointNamed(side.$1);
      final elbow = pose.jointNamed(side.$2);
      final wrist = pose.jointNamed(side.$3);
      if (shoulder == null || elbow == null || wrist == null) {
        continue;
      }
      final confidence = math.min(
        math.min(shoulder.confidence, elbow.confidence),
        wrist.confidence,
      );
      if (confidence < DepthTolerances.minimumJudgeConfidence) {
        continue;
      }
      return (
        value: _interiorAngle(shoulder.x, shoulder.y, elbow.x, elbow.y, wrist.x, wrist.y),
        confidence: confidence,
      );
    }
    return null;
  }

  /// Angle at the middle vertex, in degrees.
  static double _interiorAngle(
    double ax,
    double ay,
    double bx,
    double by,
    double cx,
    double cy,
  ) {
    final v1x = ax - bx;
    final v1y = ay - by;
    final v2x = cx - bx;
    final v2y = cy - by;

    final dot = v1x * v2x + v1y * v2y;
    final magnitude = math.sqrt(v1x * v1x + v1y * v1y) *
        math.sqrt(v2x * v2x + v2y * v2y);
    if (magnitude == 0) {
      return 0;
    }
    final cosine = (dot / magnitude).clamp(-1.0, 1.0);
    return math.acos(cosine) * 180 / math.pi;
  }
}

/// Fallback judge for rules this build cannot measure.
///
/// Always `inconclusive`, never `passed`: an unmeasurable rule must not silently
/// grant the athlete a white light.
class InconclusiveDepthJudge implements DepthJudge {
  const InconclusiveDepthJudge([this.rule = DepthRule.none]);

  @override
  final DepthRule rule;

  @override
  DepthJudgement judge({
    required PoseFrame bottomPose,
    required FrameGeometry geometry,
    required double scaleMetersPerShortEdge,
  }) => DepthJudgement.unknown(rule);
}

/// Averages a bilateral landmark pair, tolerating one missing side.
///
/// The same rule as the landmark tracker: averaging halves single-side projection
/// error, and accepting one side keeps coverage high in a side view.
/// Returns a [Joint] so callers get a single confidence value.
Joint? _pair(PoseFrame pose, String leftName, String rightName) {
  final rawLeft = pose.jointNamed(leftName);
  final rawRight = pose.jointNamed(rightName);

  // Nullable locals so the compiler can promote them (see the tracker's version of
  // this helper for the same reasoning).
  final left = rawLeft != null && rawLeft.confidence >= LandmarkTracking.minimumLikelihood
      ? rawLeft
      : null;
  final right =
      rawRight != null && rawRight.confidence >= LandmarkTracking.minimumLikelihood
          ? rawRight
          : null;

  if (left == null && right == null) {
    return null;
  }

  if (left != null && right != null) {
    return Joint(
      name: '$leftName+$rightName',
      x: (left.x + right.x) / 2,
      y: (left.y + right.y) / 2,
      confidence: math.min(left.confidence, right.confidence) * 0.98,
    );
  }

  final single = (left ?? right)!;
  return Joint(
    name: single.name,
    x: single.x,
    y: single.y,
    confidence: single.confidence * 0.85,
  );
}
