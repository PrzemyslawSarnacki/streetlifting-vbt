import 'dart:math' as math;

import '../../../../core/constants/tracking_constants.dart';
import '../pose_estimator.dart';
import 'frame_geometry.dart';

/// Joint angles that can be plotted or summarised.
///
/// These mirror the metrics the KineticAI reference app derives from a 33-point
/// pose: three-point interior angles (elbow, knee, hip, shoulder) plus two
/// segment inclinations from vertical (torso, forearm). Everything is degrees.
enum JointMetric { knee, elbow, hip, shoulder, torso, forearm }

extension JointMetricInfo on JointMetric {
  /// Short label for chips, tables and chart legends.
  String get label => switch (this) {
    JointMetric.knee => 'Knee',
    JointMetric.elbow => 'Elbow',
    JointMetric.hip => 'Hip',
    JointMetric.shoulder => 'Shoulder',
    JointMetric.torso => 'Torso lean',
    JointMetric.forearm => 'Forearm',
  };

  /// All angles are degrees, including the inclinations.
  String get unit => '°';

  /// Whether larger values mean "more extended" for this joint.
  bool get higherIsMoreExtended =>
      this != JointMetric.torso && this != JointMetric.forearm;
}

/// The measured angles at one instant.
///
/// Left and right sides are kept separately (a side view hides one of them) and
/// blended on demand. A `null` side means the pose model could not resolve that
/// limb with enough confidence, never "zero degrees".
class JointAngles {
  const JointAngles({
    this.leftElbow,
    this.rightElbow,
    this.leftKnee,
    this.rightKnee,
    this.leftHip,
    this.rightHip,
    this.leftShoulder,
    this.rightShoulder,
    this.leftTorso,
    this.rightTorso,
    this.leftForearm,
    this.rightForearm,
    this.trunk,
  });

  /// No angles were measurable in the frame.
  static const JointAngles empty = JointAngles();

  final double? leftElbow;
  final double? rightElbow;
  final double? leftKnee;
  final double? rightKnee;
  final double? leftHip;
  final double? rightHip;
  final double? leftShoulder;
  final double? rightShoulder;
  final double? leftTorso;
  final double? rightTorso;
  final double? leftForearm;
  final double? rightForearm;

  /// Trunk inclination from vertical, computed from the **shoulder and hip midpoints**.
  ///
  /// Averaging the two per-side torso angles is wrong whenever one side is occluded:
  /// the far shoulder is inferred and can sit a hand's width away, which tilts a
  /// perfectly upright trunk by 15–20°. Measuring between the midpoints halves that
  /// projection error and is what makes "torso lean" trustworthy in a side view.
  final double? trunk;

  /// Bilateral elbow flexion (0° = fully bent, 180° = straight).
  double? get elbow => _blend(leftElbow, rightElbow);

  /// Bilateral knee flexion.
  double? get knee => _blend(leftKnee, rightKnee);

  /// Bilateral hip angle (shoulder–hip–knee).
  double? get hip => _blend(leftHip, rightHip);

  /// Bilateral shoulder angle (hip–shoulder–elbow).
  double? get shoulder => _blend(leftShoulder, rightShoulder);

  /// Trunk inclination from vertical, preferring the midpoint measurement.
  double? get torso => trunk ?? _blend(leftTorso, rightTorso);

  /// Mean forearm inclination from vertical.
  double? get forearm => _blend(leftForearm, rightForearm);

  bool get isEmpty => valueFor(JointMetric.elbow) == null &&
      valueFor(JointMetric.knee) == null &&
      valueFor(JointMetric.hip) == null &&
      valueFor(JointMetric.shoulder) == null &&
      valueFor(JointMetric.torso) == null &&
      valueFor(JointMetric.forearm) == null;

  /// The blended value for [metric], or `null` when neither side is reliable.
  double? valueFor(JointMetric metric) => switch (metric) {
    JointMetric.knee => knee,
    JointMetric.elbow => elbow,
    JointMetric.hip => hip,
    JointMetric.shoulder => shoulder,
    JointMetric.torso => torso,
    JointMetric.forearm => forearm,
  };

  /// Averages the two sides, or returns whichever one exists.
  static double? _blend(double? left, double? right) {
    if (left != null && right != null) {
      return (left + right) / 2;
    }
    return left ?? right;
  }
}

/// Computes aspect-corrected 2D joint angles from one pose.
///
/// ## Why aspect correction matters
///
/// Landmarks are normalised per axis, but the frame is usually not square. Without
/// weighting `x` by the frame's aspect ratio, a 90° elbow filmed on a portrait clip
/// measures as ~70°. Every angle below therefore converts to [FrameGeometry]'s
/// short-edge plane before doing trigonometry — exactly what the KineticAI engine
/// does with `aspect = width / height`.
abstract final class JointAngleCalculator {
  /// Computes every angle the pose supports, `null` where it does not.
  static JointAngles compute({
    required PoseFrame pose,
    required FrameGeometry geometry,
  }) {
    if (!geometry.isKnown) {
      return JointAngles.empty;
    }

    return JointAngles(
      leftElbow: _angle(
        pose,
        JointNames.leftShoulder,
        JointNames.leftElbow,
        JointNames.leftWrist,
        geometry,
      ),
      rightElbow: _angle(
        pose,
        JointNames.rightShoulder,
        JointNames.rightElbow,
        JointNames.rightWrist,
        geometry,
      ),
      leftKnee: _angle(
        pose,
        JointNames.leftHip,
        JointNames.leftKnee,
        JointNames.leftAnkle,
        geometry,
      ),
      rightKnee: _angle(
        pose,
        JointNames.rightHip,
        JointNames.rightKnee,
        JointNames.rightAnkle,
        geometry,
      ),
      leftHip: _angle(
        pose,
        JointNames.leftShoulder,
        JointNames.leftHip,
        JointNames.leftKnee,
        geometry,
      ),
      rightHip: _angle(
        pose,
        JointNames.rightShoulder,
        JointNames.rightHip,
        JointNames.rightKnee,
        geometry,
      ),
      leftShoulder: _angle(
        pose,
        JointNames.leftHip,
        JointNames.leftShoulder,
        JointNames.leftElbow,
        geometry,
      ),
      rightShoulder: _angle(
        pose,
        JointNames.rightHip,
        JointNames.rightShoulder,
        JointNames.rightElbow,
        geometry,
      ),
      leftTorso: _inclination(
        pose,
        JointNames.leftShoulder,
        JointNames.leftHip,
        geometry,
      ),
      rightTorso: _inclination(
        pose,
        JointNames.rightShoulder,
        JointNames.rightHip,
        geometry,
      ),
      trunk: _trunkInclination(pose, geometry),
      leftForearm: _inclination(
        pose,
        JointNames.leftElbow,
        JointNames.leftWrist,
        geometry,
      ),
      rightForearm: _inclination(
        pose,
        JointNames.rightElbow,
        JointNames.rightWrist,
        geometry,
      ),
    );
  }

  /// Interior angle at [middle], in degrees, or `null` if a point is unreliable.
  static double? angleBetween(
    Joint? first,
    Joint? middle,
    Joint? last,
    FrameGeometry geometry,
  ) {
    if (first == null || middle == null || last == null) {
      return null;
    }

    final bax = geometry.horizontal(first.x) - geometry.horizontal(middle.x);
    final bay = geometry.vertical(first.y) - geometry.vertical(middle.y);
    final bcx = geometry.horizontal(last.x) - geometry.horizontal(middle.x);
    final bcy = geometry.vertical(last.y) - geometry.vertical(middle.y);

    final magnitude = math.sqrt(bax * bax + bay * bay) *
        math.sqrt(bcx * bcx + bcy * bcy);
    if (magnitude < 1e-7) {
      return null;
    }

    final cosine = ((bax * bcx + bay * bcy) / magnitude).clamp(-1.0, 1.0);
    return math.acos(cosine) * 180 / math.pi;
  }

  /// Angle from vertical in degrees: 0° is upright, 90° is horizontal.
  static double? inclinationBetween(
    Joint? first,
    Joint? second,
    FrameGeometry geometry,
  ) {
    if (first == null || second == null) {
      return null;
    }
    final dx =
        (geometry.horizontal(first.x) - geometry.horizontal(second.x)).abs();
    final dy = (geometry.vertical(first.y) - geometry.vertical(second.y)).abs();
    if (dx == 0 && dy == 0) {
      return null;
    }
    return math.atan2(dx, dy) * 180 / math.pi;
  }

  static double? _angle(
    PoseFrame pose,
    String first,
    String middle,
    String last,
    FrameGeometry geometry,
  ) {
    return angleBetween(
      _reliable(pose, first),
      _reliable(pose, middle),
      _reliable(pose, last),
      geometry,
    );
  }

  static double? _inclination(
    PoseFrame pose,
    String first,
    String second,
    FrameGeometry geometry,
  ) {
    return inclinationBetween(
      _reliable(pose, first),
      _reliable(pose, second),
      geometry,
    );
  }

  /// Trunk inclination from the shoulder and hip midpoints.
  static double? _trunkInclination(PoseFrame pose, FrameGeometry geometry) {
    final shoulders = _midpoint(
      _reliable(pose, JointNames.leftShoulder),
      _reliable(pose, JointNames.rightShoulder),
    );
    final hips = _midpoint(
      _reliable(pose, JointNames.leftHip),
      _reliable(pose, JointNames.rightHip),
    );
    if (shoulders == null || hips == null) {
      return null;
    }
    return inclinationBetween(
      Joint(
        name: 'shoulder_midpoint',
        x: shoulders.x,
        y: shoulders.y,
        confidence: 1,
      ),
      Joint(name: 'hip_midpoint', x: hips.x, y: hips.y, confidence: 1),
      geometry,
    );
  }

  /// Midpoint of two joints, tolerating one missing side.
  static ({double x, double y})? _midpoint(Joint? left, Joint? right) {
    if (left == null && right == null) {
      return null;
    }
    if (left != null && right != null) {
      return (x: (left.x + right.x) / 2, y: (left.y + right.y) / 2);
    }
    final single = (left ?? right)!;
    return (x: single.x, y: single.y);
  }

  static Joint? _reliable(PoseFrame pose, String name) {
    final joint = pose.jointNamed(name);
    if (joint == null ||
        joint.confidence < LandmarkTracking.minimumLikelihood) {
      return null;
    }
    return joint;
  }
}
