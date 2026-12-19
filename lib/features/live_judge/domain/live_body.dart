import 'dart:math' as math;

import '../../tracking/domain/pose_estimator.dart';

/// A joint position in the live frame. `x` and `y` are in the same unit (y down), so
/// angles and distances are true to the picture.
typedef LivePoint = ({double x, double y});

/// What the live referee reads from one pose: one side of the body, the side the model
/// sees best, and the angles at the joints.
///
/// The pose must come in *isotropic* coordinates: both axes divided by the same length.
/// Dividing x by the width and y by the height, as the offline pipeline does, would bend
/// every angle on a portrait frame.
class LiveBody {
  const LiveBody._({
    required this.shoulder,
    required this.elbow,
    required this.wrist,
    required this.hip,
    required this.knee,
    required this.ankle,
    required this.nose,
    required this.torso,
  });

  /// Joints below this confidence are treated as unseen.
  static const double minimumConfidence = 0.5;

  /// Reads [frame], or returns `null` when not even the shoulder and hip are seen.
  static LiveBody? from(PoseFrame frame) {
    final joints = <String, Joint>{
      for (final joint in frame.joints)
        if (joint.confidence >= minimumConfidence) joint.name: joint,
    };
    LivePoint? at(String name) {
      final joint = joints[name];
      return joint == null ? null : (x: joint.x, y: joint.y);
    }

    double score(List<String> names) => names.fold(
      0,
      (sum, name) => sum + (joints[name]?.confidence ?? 0),
    );

    // The side nearer the camera: the one whose chain the model is surest of.
    final armLeft =
        score(const <String>[
          JointNames.leftShoulder,
          JointNames.leftElbow,
          JointNames.leftWrist,
        ]) >=
        score(const <String>[
          JointNames.rightShoulder,
          JointNames.rightElbow,
          JointNames.rightWrist,
        ]);
    final legLeft =
        score(const <String>[
          JointNames.leftHip,
          JointNames.leftKnee,
          JointNames.leftAnkle,
        ]) >=
        score(const <String>[
          JointNames.rightHip,
          JointNames.rightKnee,
          JointNames.rightAnkle,
        ]);

    final shoulder =
        at(armLeft ? JointNames.leftShoulder : JointNames.rightShoulder) ??
        at(armLeft ? JointNames.rightShoulder : JointNames.leftShoulder);
    final hip =
        at(legLeft ? JointNames.leftHip : JointNames.rightHip) ??
        at(legLeft ? JointNames.rightHip : JointNames.leftHip);
    if (shoulder == null || hip == null) {
      return null;
    }
    final torso = _distance(shoulder, hip);
    if (torso <= 0) {
      return null;
    }

    return LiveBody._(
      shoulder: shoulder,
      elbow: at(armLeft ? JointNames.leftElbow : JointNames.rightElbow),
      wrist: at(armLeft ? JointNames.leftWrist : JointNames.rightWrist),
      hip: hip,
      knee: at(legLeft ? JointNames.leftKnee : JointNames.rightKnee),
      ankle: at(legLeft ? JointNames.leftAnkle : JointNames.rightAnkle),
      nose: at(JointNames.nose),
      torso: torso,
    );
  }

  final LivePoint shoulder;
  final LivePoint? elbow;
  final LivePoint? wrist;
  final LivePoint hip;
  final LivePoint? knee;
  final LivePoint? ankle;
  final LivePoint? nose;

  /// Shoulder to hip, in frame units: the ruler everything else is measured with.
  final double torso;

  /// Angle at the elbow, degrees; 180 is a straight arm.
  double? get elbowAngle => _angle(shoulder, elbow, wrist);

  /// Angle at the knee, degrees; 180 is a straight leg.
  double? get kneeAngle => _angle(hip, knee, ankle);

  /// Angle at the hip, degrees; 180 is standing straight.
  double? get hipAngle => _angle(shoulder, hip, knee);

  static double _distance(LivePoint a, LivePoint b) =>
      math.sqrt(math.pow(a.x - b.x, 2) + math.pow(a.y - b.y, 2));

  static double? _angle(LivePoint? a, LivePoint? b, LivePoint? c) {
    if (a == null || b == null || c == null) {
      return null;
    }
    final ab = _distance(a, b);
    final cb = _distance(c, b);
    if (ab <= 0 || cb <= 0) {
      return null;
    }
    final cosine =
        ((a.x - b.x) * (c.x - b.x) + (a.y - b.y) * (c.y - b.y)) / (ab * cb);
    return math.acos(cosine.clamp(-1.0, 1.0)) * 180 / math.pi;
  }
}
