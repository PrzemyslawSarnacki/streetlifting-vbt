import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../../core/constants/tracking_constants.dart';
import '../../../../core/theme/app_colors.dart';
import '../../domain/analysis/pose_track.dart';
import '../../domain/pose_estimator.dart';

/// Draws the 2D body skeleton (including the arms) over the video.
///
/// ## What is drawn
///
/// * **Bones**, split into a left chain (lime) and a right chain (teal) like the
///   KineticAI overlay. The arms — `shoulder → elbow → wrist` — are drawn heavier
///   because they are what athletes inspect in presses, dips and pull-ups.
/// * **Joint markers** for shoulders, elbows, wrists, hips, knees and feet.
/// * **Elbow and knee angle labels**, so a bent arm or a squat depth can be read
///   straight off the picture.
///
/// ## Coordinate space
///
/// The snapshot coordinates are video-normalised, and this widget is stacked inside
/// the video's `AspectRatio` box, so multiplying by the paint size maps them exactly
/// onto the rendered frame. Poses are interpolated across the playhead for smooth
/// slow motion.
class PoseOverlay extends StatelessWidget {
  const PoseOverlay({
    super.key,
    required this.track,
    required this.position,
    this.showAngles = true,
  });

  final PoseTrack track;

  /// Playback position relative to the trimmed clip.
  final Duration position;

  /// Whether joint-angle labels are drawn next to the elbows and knees.
  final bool showAngles;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: CustomPaint(
        painter: _PosePainter(
          track: track,
          position: position,
          showAngles: showAngles,
        ),
        child: const SizedBox.expand(),
      ),
    );
  }
}

class _PosePainter extends CustomPainter {
  _PosePainter({
    required this.track,
    required this.position,
    required this.showAngles,
  });

  final PoseTrack track;
  final Duration position;
  final bool showAngles;

  /// The arm chains drawn for each side.
  ///
  /// The **trunk** is drawn between the shoulder midpoint and the hip midpoint (in
  /// [paint]), not left-shoulder-to-left-hip. In a side view the far shoulder and far hip
  /// are inferred and sit a hand's width off, so connecting left-to-left and
  /// right-to-right drew a crossed, tilted torso even when the athlete was upright.
  ///
  /// Arms are `shoulder → elbow → wrist` on the **dominant side**, so a half-visible far
  /// arm does not flicker onto the torso.
  static const List<String> _leftArm = <String>[
    JointNames.leftShoulder,
    JointNames.leftElbow,
    JointNames.leftWrist,
  ];
  static const List<String> _rightArm = <String>[
    JointNames.rightShoulder,
    JointNames.rightElbow,
    JointNames.rightWrist,
  ];

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) {
      return;
    }

    final snapshot = track.at(position);
    if (snapshot == null || snapshot.isEmpty) {
      return;
    }

    final scale = (math.min(size.width, size.height) /
            PoseOverlayStyle.referenceShortEdgePx)
        .clamp(
      PoseOverlayStyle.minimumScale,
      PoseOverlayStyle.maximumScale,
    );

    final projection = _Projection(snapshot, size);
    final dominantLeft = _dominantSideIsLeft(snapshot);

    _paintTrunk(canvas, projection, scale);
    _paintLegs(canvas, projection, scale);
    _paintArms(canvas, projection, scale, dominantLeft: dominantLeft);
    _paintJoints(canvas, projection, scale);
    if (showAngles) {
      _paintAngleLabels(canvas, projection, scale, dominantLeft: dominantLeft);
    }
  }

  /// Whether the left side of the body has more visible joints than the right.
  ///
  /// Occluded joints are already absent from the snapshot, so counting is enough.
  /// Ties favour the left, matching MediaPipe's index convention.
  static bool _dominantSideIsLeft(PoseSnapshot snapshot) {
    const left = <String>[
      JointNames.leftShoulder,
      JointNames.leftElbow,
      JointNames.leftWrist,
      JointNames.leftHip,
      JointNames.leftKnee,
      JointNames.leftAnkle,
    ];
    const right = <String>[
      JointNames.rightShoulder,
      JointNames.rightElbow,
      JointNames.rightWrist,
      JointNames.rightHip,
      JointNames.rightKnee,
      JointNames.rightAnkle,
    ];
    var leftCount = 0;
    var rightCount = 0;
    for (final name in left) {
      if (snapshot.joint(name) != null) leftCount++;
    }
    for (final name in right) {
      if (snapshot.joint(name) != null) rightCount++;
    }
    return leftCount >= rightCount;
  }

  void _paintTrunk(Canvas canvas, _Projection projection, double scale) {
    final shoulderMid = projection.midpoint(
      JointNames.leftShoulder,
      JointNames.rightShoulder,
    );
    final hipMid = projection.midpoint(JointNames.leftHip, JointNames.rightHip);
    if (shoulderMid == null || hipMid == null) {
      return;
    }

    canvas.drawLine(
      shoulderMid,
      hipMid,
      _bonePaint(
        color: AppColors.trace,
        width: PoseOverlayStyle.boneStrokeWidth * scale,
        alpha: 0.85,
      ),
    );
  }

  void _paintLegs(Canvas canvas, _Projection projection, double scale) {
    const chains = <(String, String, String, String, String)>[
      (
        JointNames.leftHip,
        JointNames.leftKnee,
        JointNames.leftAnkle,
        JointNames.leftHeel,
        JointNames.leftFootIndex,
      ),
      (
        JointNames.rightHip,
        JointNames.rightKnee,
        JointNames.rightAnkle,
        JointNames.rightHeel,
        JointNames.rightFootIndex,
      ),
    ];
    for (final (hip, knee, ankle, heel, toe) in chains) {
      final isLeft = hip.startsWith('left');
      final paint = _bonePaint(
        color: isLeft ? AppColors.trace : AppColors.traceAlt,
        width: PoseOverlayStyle.boneStrokeWidth * scale,
        alpha: 0.8,
      );
      projection.segment(canvas, hip, knee, paint);
      projection.segment(canvas, knee, ankle, paint);
      projection.segment(canvas, ankle, heel, paint);
      projection.segment(canvas, ankle, toe, paint);
      projection.segment(canvas, heel, toe, paint);
    }
  }

  void _paintArms(
    Canvas canvas,
    _Projection projection,
    double scale, {
    required bool dominantLeft,
  }) {
    final dominant = dominantLeft ? _leftArm : _rightArm;
    if (dominant.every(projection.has)) {
      final paint = _bonePaint(
        color: AppColors.trace,
        width: PoseOverlayStyle.boneStrokeWidth *
            scale *
            PoseOverlayStyle.armStrokeBoost,
        alpha: 0.95,
      );
      projection.segment(canvas, dominant[0], dominant[1], paint);
      projection.segment(canvas, dominant[1], dominant[2], paint);
    }

    // The other arm only when it is fully visible: a half-occluded far arm is exactly
    // what appeared to "jump" onto the torso.
    final other = dominantLeft ? _rightArm : _leftArm;
    if (other.every(projection.has)) {
      final paint = _bonePaint(
        color: AppColors.traceAlt,
        width: PoseOverlayStyle.boneStrokeWidth * scale,
        alpha: 0.7,
      );
      projection.segment(canvas, other[0], other[1], paint);
      projection.segment(canvas, other[1], other[2], paint);
    }
  }

  void _paintJoints(Canvas canvas, _Projection projection, double scale) {
    final radius = PoseOverlayStyle.jointRadius * scale;
    final fill = Paint()..color = AppColors.textPrimary;
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(1, scale)
      ..color = AppColors.ink.withValues(alpha: 0.85);

    for (final offset in projection.allPoints()) {
      canvas.drawCircle(offset, radius, fill);
      canvas.drawCircle(offset, radius, stroke);
    }

    // Mark the two midpoints that anchor the trunk line.
    for (final midpoint in <Offset?>[
      projection.midpoint(JointNames.leftShoulder, JointNames.rightShoulder),
      projection.midpoint(JointNames.leftHip, JointNames.rightHip),
    ]) {
      if (midpoint == null) {
        continue;
      }
      canvas.drawCircle(midpoint, radius * 0.8, fill);
      canvas.drawCircle(midpoint, radius * 0.8, stroke);
    }
  }

  void _paintAngleLabels(
    Canvas canvas,
    _Projection projection,
    double scale, {
    required bool dominantLeft,
  }) {
    final arm = dominantLeft ? _leftArm : _rightArm;
    final elbowAngle = projection.angleAt(arm[0], arm[1], arm[2]);
    final elbowPoint = projection.at(arm[1]);
    if (elbowAngle != null && elbowPoint != null) {
      _paintLabel(canvas, elbowPoint, '${elbowAngle.round()}°', scale);
    }

    final hip = dominantLeft ? JointNames.leftHip : JointNames.rightHip;
    final knee = dominantLeft ? JointNames.leftKnee : JointNames.rightKnee;
    final ankle = dominantLeft ? JointNames.leftAnkle : JointNames.rightAnkle;
    final kneeAngle = projection.angleAt(hip, knee, ankle);
    final kneePoint = projection.at(knee);
    if (kneeAngle != null && kneePoint != null) {
      _paintLabel(canvas, kneePoint, '${kneeAngle.round()}°', scale);
    }
  }

  static Paint _bonePaint({
    required Color color,
    required double width,
    required double alpha,
  }) {
    return Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..color = color.withValues(alpha: alpha);
  }

  void _paintLabel(
    Canvas canvas,
    Offset anchor,
    String text,
    double scale,
  ) {
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          fontSize: PoseOverlayStyle.angleLabelFontSize * scale,
          fontWeight: FontWeight.w700,
          color: AppColors.warning,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();

    final padding = 3 * scale;
    final rect = Rect.fromLTWH(
      anchor.dx + 6 * scale,
      anchor.dy - painter.height - 6 * scale,
      painter.width + padding * 2,
      painter.height + padding * 2,
    );

    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, Radius.circular(4 * scale)),
      Paint()..color = Colors.black.withValues(alpha: 0.62),
    );
    painter.paint(canvas, Offset(rect.left + padding, rect.top + padding));
  }

  @override
  bool shouldRepaint(covariant _PosePainter oldDelegate) =>
      oldDelegate.position != position ||
      oldDelegate.showAngles != showAngles ||
      !identical(oldDelegate.track, track);
}

/// Maps one snapshot's normalised joints onto the paint box.
///
/// Keeping the `size` and the snapshot together is what lets the painter compute a
/// joint angle in *pixel* space: the landmarks have already been scaled by the frame
/// width and height, so the resulting angle is aspect-correct without a geometry
/// conversion.
class _Projection {
  _Projection(this.snapshot, this.size);

  final PoseSnapshot snapshot;
  final Size size;

  Offset? at(String name) {
    final point = snapshot.joint(name);
    if (point == null) {
      return null;
    }
    return Offset(point.x * size.width, point.y * size.height);
  }

  bool has(String name) => snapshot.joint(name) != null;

  /// Every drawable joint in the snapshot, projected into the paint box.
  Iterable<Offset> allPoints() sync* {
    for (final name in snapshot.joints.keys) {
      final offset = at(name);
      if (offset != null) {
        yield offset;
      }
    }
  }

  /// Midpoint of two joints, tolerating one missing side.
  Offset? midpoint(String leftName, String rightName) {
    final left = at(leftName);
    final right = at(rightName);
    if (left == null && right == null) {
      return null;
    }
    if (left != null && right != null) {
      return Offset((left.dx + right.dx) / 2, (left.dy + right.dy) / 2);
    }
    return left ?? right;
  }

  /// Draws a bone if both endpoints exist.
  void segment(Canvas canvas, String fromName, String toName, Paint paint) {
    final from = at(fromName);
    final to = at(toName);
    if (from == null || to == null) {
      return;
    }
    canvas.drawLine(from, to, paint);
  }

  /// Interior angle at [middleName], in degrees, or `null` if a point is missing.
  double? angleAt(String firstName, String middleName, String lastName) {
    final a = at(firstName);
    final b = at(middleName);
    final c = at(lastName);
    if (a == null || b == null || c == null) {
      return null;
    }

    final bax = a.dx - b.dx;
    final bay = a.dy - b.dy;
    final bcx = c.dx - b.dx;
    final bcy = c.dy - b.dy;
    final magnitude =
        math.sqrt(bax * bax + bay * bay) * math.sqrt(bcx * bcx + bcy * bcy);
    if (magnitude < 1e-7) {
      return null;
    }
    final cosine = ((bax * bcx + bay * bcy) / magnitude).clamp(-1.0, 1.0);
    return math.acos(cosine) * 180 / math.pi;
  }
}
