import 'dart:math' as math;

import '../../../../core/constants/tracking_constants.dart';
import '../../../../domain/entities/depth_standard.dart';
import '../../../../domain/entities/exercise.dart';
import '../../../../domain/entities/rep.dart';
import '../pose_estimator.dart';
import 'frame_geometry.dart';
import 'joint_angles.dart';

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
  /// reported in centimetres the athlete can act on. [boneShortEdges] is the length of
  /// the judged bone when it lies flat to the camera (the thigh for a squat), for rules
  /// that measure from a surface of the limb rather than its joints.
  DepthJudgement judge({
    required PoseFrame bottomPose,
    required FrameGeometry geometry,
    required double scaleMetersPerShortEdge,
    double? boneShortEdges,
  });

  /// The verdict for a margin, so a margin gathered over several frames is called by the
  /// same thresholds as a single one.
  DepthStatus statusFor(double marginMeters);
}

/// Three-way call around a pass line; see [DepthTolerances].
DepthStatus _call(double marginMeters, double passLineMeters) {
  if (marginMeters >= passLineMeters) {
    return DepthStatus.passed;
  }
  return marginMeters >= passLineMeters - DepthTolerances.uncertaintyMeters
      ? DepthStatus.inconclusive
      : DepthStatus.failed;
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
  DepthRule.none => InconclusiveDepthJudge(rule),
};

/// Squat: the hip crease must reach or pass the top of the knee.
///
/// ## The measurement
///
/// In a side view, "hip crease below knee" reduces to comparing the vertical
/// position of the hip joint with that of the knee joint — the trademark of a
/// legal powerlifting squat. The caller removes the hidden side of the body first (see
/// `BodySideSelector`); both sides are averaged only when both were really seen.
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
    double? boneShortEdges,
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

    // The rule is about surfaces, not joints: the top of the thigh at the hip (the hip
    // crease) against the top of the knee. Each lies above its joint's centre by a
    // share of the thigh's length, more at the hip, where the thigh is thick and the
    // ball of the femur sits deep, than at the knee. Up in the picture, since the thigh
    // is about level at the bottom. The thigh is the one seen flat in the clip: here it
    // may point at the camera and look short.
    final thigh =
        boneShortEdges ?? geometry.distance(hip.x, hip.y, knee.x, knee.y);
    final crease = JointMark(
      hip.x,
      hip.y - thigh * creaseAboveHip / geometry.ySpanInShortEdges,
    );
    final kneeTop = JointMark(
      knee.x,
      knee.y - thigh * kneeTopAboveKnee / geometry.ySpanInShortEdges,
    );

    // Short-edge units with "up" positive, matching the velocity signal.
    final creaseHeight = -geometry.vertical(crease.y);
    final kneeTopHeight = -geometry.vertical(kneeTop.y);

    // Positive when the crease is *below* the top of the knee.
    final marginMeters =
        (kneeTopHeight - creaseHeight) * scaleMetersPerShortEdge;

    return DepthJudgement(
      status: statusFor(marginMeters),
      rule: rule,
      marginMeters: marginMeters,
      confidence: confidence,
      evidence: DepthEvidence(
        at: bottomPose.timestamp,
        joint: crease,
        reference: kneeTop,
      ),
    );
  }

  /// How far the hip crease lies above the centre of the hip joint, and the top of the
  /// knee above the centre of the knee, as shares of the thigh's length (hip to knee
  /// centres) with the thigh level: about 7.5 cm and 5 cm on a 43 cm thigh, from the
  /// depth of the femoral head under the groin and of the knee joint under the
  /// kneecap. An athlete's own build moves each by a centimetre or two.
  static const double creaseAboveHip = 0.17;
  static const double kneeTopAboveKnee = 0.11;

  @override
  DepthStatus statusFor(double marginMeters) =>
      _call(marginMeters, -DepthTolerances.squatParallelMeters);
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
    double? boneShortEdges,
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

    return DepthJudgement(
      status: statusFor(marginMeters),
      rule: rule,
      marginMeters: marginMeters,
      confidence: confidence,
      evidence: _evidence(bottomPose, joint: shoulder, reference: elbow),
    );
  }

  @override
  DepthStatus statusFor(double marginMeters) =>
      _call(marginMeters, standard.thresholdMeters(toleranceMeters));
}

/// Lockout: the elbows must be straight at the end of the concentric phase.
///
/// Uses the interior elbow angle rather than a positional comparison, because
/// lockout is an *articulation* property: it must hold whether the athlete is
/// standing, hanging or mid-air.
class LockoutDepthJudge implements DepthJudge {
  const LockoutDepthJudge({
    this.minimumExtensionDegrees = DepthTolerances.lockoutDegrees,
  });

  /// Interior elbow angle treated as locked out.
  ///
  /// Well short of 180° because pose keypoints on a visibly straight arm measure
  /// 160–179° on real footage.
  final double minimumExtensionDegrees;

  @override
  DepthRule get rule => DepthRule.fullLockout;

  @override
  DepthJudgement judge({
    required PoseFrame bottomPose,
    required FrameGeometry geometry,
    required double scaleMetersPerShortEdge,
    double? boneShortEdges,
  }) {
    // Deliberately evaluated on the *end* pose by the caller; this judge reads
    // whichever pose it is handed, so the pipeline passes the lockout frame.
    final angle = elbowExtension(bottomPose, geometry);
    if (angle == null) {
      return DepthJudgement.unknown(rule);
    }

    final extension = angle.value;
    return DepthJudgement(
      status: statusFor((extension - minimumExtensionDegrees) / 100),
      rule: rule,
      // Convert the angular shortfall into an approximate positional margin so the
      // UI has a single, consistent "how far off" number.
      marginMeters: (extension - minimumExtensionDegrees) / 100,
      confidence: angle.confidence,
      evidence: DepthEvidence(at: bottomPose.timestamp),
    );
  }

  @override
  DepthStatus statusFor(double marginMeters) {
    final extension = minimumExtensionDegrees + marginMeters * 100;
    if (extension >= minimumExtensionDegrees) {
      return DepthStatus.passed;
    }
    return extension >= DepthTolerances.notLockedDegrees
        ? DepthStatus.inconclusive
        : DepthStatus.failed;
  }

  /// Interior elbow angle of the better-seen arm, in degrees.
  ///
  /// Goes through [JointAngleCalculator] because landmarks are normalised per axis: on a
  /// portrait clip, an angle taken from raw coordinates is tens of degrees off.
  static ({double value, double confidence})? elbowExtension(
    PoseFrame pose,
    FrameGeometry geometry,
  ) {
    ({double value, double confidence})? best;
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
      if (confidence < DepthTolerances.minimumJudgeConfidence ||
          (best != null && best.confidence >= confidence)) {
        continue;
      }
      final angle = JointAngleCalculator.angleBetween(
        shoulder,
        elbow,
        wrist,
        geometry,
      );
      if (angle != null) {
        best = (value: angle, confidence: confidence);
      }
    }
    return best;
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
    double? boneShortEdges,
  }) => DepthJudgement.unknown(rule);

  @override
  DepthStatus statusFor(double marginMeters) => DepthStatus.inconclusive;
}

/// The frame and the two joints a height comparison was made on.
///
/// The time is the frame's own time in the clip; the pipeline makes it relative to the
/// trim, like the rep offsets.
DepthEvidence _evidence(
  PoseFrame pose, {
  required Joint joint,
  required Joint reference,
}) => DepthEvidence(
  at: pose.timestamp,
  joint: JointMark(joint.x, joint.y),
  reference: JointMark(reference.x, reference.y),
);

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
  final left =
      rawLeft != null &&
          rawLeft.confidence >= LandmarkTracking.minimumLikelihood
      ? rawLeft
      : null;
  final right =
      rawRight != null &&
          rawRight.confidence >= LandmarkTracking.minimumLikelihood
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
