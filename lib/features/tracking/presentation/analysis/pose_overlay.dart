import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../../core/constants/tracking_constants.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../domain/entities/exercise.dart';
import '../../../../domain/entities/rep.dart';
import '../../domain/analysis/live_squat_marks.dart';
import '../../domain/analysis/pose_track.dart';
import '../../domain/analysis/rep_key_frames.dart';
import '../../domain/pose_estimator.dart';
import 'compared_joints_painter.dart';
import 'rep_verdict_strip.dart';

/// Draws over the video what the referee looks at, for the lift being judged.
///
/// ## What is drawn
///
/// * **The call, where it was made.** Around each rep's bottom, the two points the depth
///   rule compared (the hip crease and the top of the knee; the top of the shoulder and
///   the top of the elbow, taken from the outline) with a line through each and how
///   far apart they were: the same marks as the rep's still.
/// * **Squat depth as it happens.** Through a squat, the hip crease and the top of the
///   knee, placed as the judge places them, so the crease can be seen passing the line.
///   Not for dips: the joints' centres are what misjudged a dip, so a dip shows only
///   its call, taken from the outline.
/// * **The lockout angle, where lockout is an angle** (dips, muscle-ups), at the top of
///   each rep, coloured against the angles the judge uses.
/// * **A quiet skeleton** of the side nearer the camera, so it can be seen what was
///   tracked. Nothing else: an angle no rule reads is decoration.
///
/// ## Coordinate space
///
/// Positions are fractions of the upright frame, and this widget is stacked inside the
/// video's `AspectRatio` box, so multiplying by the paint size lands them on the frame.
class PoseOverlay extends StatefulWidget {
  const PoseOverlay({
    super.key,
    required this.track,
    required this.position,
    required this.reps,
    required this.movement,
    required this.depthRule,
    required this.aspectRatio,
  });

  final PoseTrack track;

  /// Playback position relative to the trimmed clip, like the reps' offsets.
  final Duration position;

  final List<Rep> reps;
  final MovementPattern movement;
  final DepthRule depthRule;

  /// Width over height of the upright video.
  final double aspectRatio;

  @override
  State<PoseOverlay> createState() => _PoseOverlayState();
}

class _PoseOverlayState extends State<PoseOverlay> {
  LiveSquatMarks? _squat;

  @override
  void initState() {
    super.initState();
    _measure();
  }

  @override
  void didUpdateWidget(PoseOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.track, widget.track) ||
        oldWidget.depthRule != widget.depthRule ||
        oldWidget.aspectRatio != widget.aspectRatio) {
      _measure();
    }
  }

  /// The thigh is measured once per clip, not per frame.
  void _measure() {
    _squat = widget.depthRule == DepthRule.hipCreaseBelowKnee
        ? LiveSquatMarks.of(widget.track, aspectRatio: widget.aspectRatio)
        : null;
  }

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: CustomPaint(
        painter: _RefereePainter(
          track: widget.track,
          position: widget.position,
          reps: widget.reps,
          movement: widget.movement,
          squat: _squat,
          labelStyle: Theme.of(context).textTheme.labelSmall,
        ),
        child: const SizedBox.expand(),
      ),
    );
  }
}

class _RefereePainter extends CustomPainter {
  _RefereePainter({
    required this.track,
    required this.position,
    required this.reps,
    required this.movement,
    required this.squat,
    required this.labelStyle,
  });

  final PoseTrack track;
  final Duration position;
  final List<Rep> reps;
  final MovementPattern movement;
  final LiveSquatMarks? squat;
  final TextStyle? labelStyle;

  /// How long around a rep's bottom its call stays on screen: long enough to read at
  /// full speed, short enough not to sit over the next rep.
  static const Duration callWindow = Duration(milliseconds: 350);

  /// The live squat marks show once the crease is within this many thigh lengths of
  /// the top of the knee: about the lower third of a squat.
  static const double nearDepthThighs = 0.5;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) {
      return;
    }
    final scale =
        (math.min(size.width, size.height) /
                PoseOverlayStyle.referenceShortEdgePx)
            .clamp(
              PoseOverlayStyle.minimumScale,
              PoseOverlayStyle.maximumScale,
            );

    final snapshot = track.at(position);
    final near = snapshot == null || snapshot.isEmpty
        ? null
        : _nearSide(snapshot);
    if (snapshot != null && near != null) {
      _paintSkeleton(canvas, size, snapshot, near, scale);
    }

    final call = _callNow();
    if (call != null) {
      final (rep, joints) = call;
      ComparedJointsPainter(joints, labelStyle: labelStyle).paint(canvas, size);
      _paintBadge(
        canvas,
        size,
        'Rep ${rep.index + 1} · ${joints.measurement}',
        depthStatusColor(joints.status),
        scale,
      );
      return;
    }

    final inRep = _repNow();
    if (snapshot == null || inRep == null) {
      return;
    }
    // Only near the bottom: standing up, a knee line says nothing.
    if (squat?.at(snapshot) case final marks?
        when marks.heightInThighs < nearDepthThighs) {
      _paintSquatMarks(canvas, size, marks, scale);
    }
    if ((movement == MovementPattern.dip ||
            movement == MovementPattern.muscleUp) &&
        near != null &&
        _atLockout(inRep)) {
      _paintLockout(canvas, size, snapshot, near, scale);
    }
  }

  /// The rep whose call is on screen now, with the points it compared.
  (Rep, CompareJoints)? _callNow() {
    for (final rep in reps) {
      final joints = comparedJoints(rep, RepKeyFrame.bottom);
      if (joints == null) continue;
      final at = keyFrameOffset(rep, RepKeyFrame.bottom);
      if ((position - at).abs() <= callWindow) {
        return (rep, joints);
      }
    }
    return null;
  }

  Rep? _repNow() {
    for (final rep in reps) {
      if (position >= rep.startOffset && position <= rep.endOffset) {
        return rep;
      }
    }
    return null;
  }

  /// The end of the ascent, where the elbows have to be straight.
  bool _atLockout(Rep rep) =>
      position >= rep.endOffset - const Duration(milliseconds: 250);

  // ---------------------------------------------------------------------------
  // Skeleton
  // ---------------------------------------------------------------------------

  /// The side with more joints seen: the one facing the camera.
  static _Side? _nearSide(PoseSnapshot snapshot) {
    int seen(_Side side) =>
        side.all.where((n) => snapshot.joint(n) != null).length;
    final left = seen(_Side.left), right = seen(_Side.right);
    if (left == 0 && right == 0) return null;
    return left >= right ? _Side.left : _Side.right;
  }

  void _paintSkeleton(
    Canvas canvas,
    Size size,
    PoseSnapshot snapshot,
    _Side side,
    double scale,
  ) {
    Offset? at(String name) => switch (snapshot.joint(name)) {
      final p? => Offset(p.x * size.width, p.y * size.height),
      null => null,
    };
    final bone = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = PoseOverlayStyle.boneStrokeWidth * scale * 0.6
      ..color = AppColors.textPrimary.withValues(alpha: 0.45);
    for (final chain in side.chains) {
      for (var i = 0; i + 1 < chain.length; i++) {
        final a = at(chain[i]), b = at(chain[i + 1]);
        if (a != null && b != null) canvas.drawLine(a, b, bone);
      }
    }
    final dot = Paint()..color = AppColors.textPrimary.withValues(alpha: 0.6);
    for (final name in side.all) {
      if (at(name) case final p?) {
        canvas.drawCircle(p, PoseOverlayStyle.jointRadius * scale * 0.55, dot);
      }
    }
  }

  // ---------------------------------------------------------------------------
  // Squat depth, live
  // ---------------------------------------------------------------------------

  void _paintSquatMarks(
    Canvas canvas,
    Size size,
    ({
      NormalisedPoint crease,
      NormalisedPoint kneeTop,
      bool below,
      double heightInThighs,
    })
    marks,
    double scale,
  ) {
    final knee = Offset(
      marks.kneeTop.x * size.width,
      marks.kneeTop.y * size.height,
    );
    final crease = Offset(
      marks.crease.x * size.width,
      marks.crease.y * size.height,
    );
    final color = marks.below ? AppColors.success : AppColors.danger;

    // The line the crease has to pass, from the knee back under the hip.
    final from = math.min(knee.dx, crease.dx) - 24 * scale;
    final to = math.max(knee.dx, crease.dx) + 24 * scale;
    canvas.drawLine(
      Offset(from, knee.dy),
      Offset(to, knee.dy),
      Paint()
        ..color = AppColors.danger.withValues(alpha: 0.9)
        ..strokeWidth = 2 * scale,
    );
    canvas.drawCircle(knee, 3.5 * scale, Paint()..color = AppColors.danger);
    canvas
      ..drawCircle(crease, 6 * scale, Paint()..color = color)
      ..drawCircle(
        crease,
        6 * scale,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5 * scale
          ..color = AppColors.ink,
      );
  }

  // ---------------------------------------------------------------------------
  // Lockout
  // ---------------------------------------------------------------------------

  void _paintLockout(
    Canvas canvas,
    Size size,
    PoseSnapshot snapshot,
    _Side side,
    double scale,
  ) {
    final (shoulder, elbow, wrist) = side.arm;
    final a = snapshot.joint(shoulder),
        b = snapshot.joint(elbow),
        c = snapshot.joint(wrist);
    if (a == null || b == null || c == null) return;
    // In pixels, so the angle is right on a portrait frame.
    final ax = (a.x - b.x) * size.width, ay = (a.y - b.y) * size.height;
    final cx = (c.x - b.x) * size.width, cy = (c.y - b.y) * size.height;
    final lengths = math.sqrt(ax * ax + ay * ay) * math.sqrt(cx * cx + cy * cy);
    if (lengths < 1e-6) return;
    final angle =
        math.acos(((ax * cx + ay * cy) / lengths).clamp(-1.0, 1.0)) *
        180 /
        math.pi;
    final (color, words) = angle >= DepthTolerances.lockoutDegrees
        ? (AppColors.success, 'locked')
        : angle >= DepthTolerances.notLockedDegrees
        ? (AppColors.warning, 'nearly')
        : (AppColors.danger, 'not locked');

    final at = Offset(b.x * size.width, b.y * size.height);
    final arm = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = PoseOverlayStyle.boneStrokeWidth * scale
      ..color = color;
    canvas
      ..drawLine(Offset(a.x * size.width, a.y * size.height), at, arm)
      ..drawLine(at, Offset(c.x * size.width, c.y * size.height), arm);
    _paintTag(
      canvas,
      at + Offset(8 * scale, -8 * scale),
      '${angle.round()}° $words',
      color,
      scale,
    );
  }

  // ---------------------------------------------------------------------------
  // Labels
  // ---------------------------------------------------------------------------

  void _paintBadge(
    Canvas canvas,
    Size size,
    String text,
    Color color,
    double scale,
  ) {
    final painter = _text(text, scale, maxWidth: size.width - 24 * scale);
    final pad = 6 * scale;
    final box = Rect.fromLTWH(
      12 * scale,
      size.height - painter.height - pad * 2 - 12 * scale,
      painter.width + pad * 2,
      painter.height + pad * 2,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(box, Radius.circular(6 * scale)),
      Paint()..color = color,
    );
    painter.paint(canvas, box.topLeft + Offset(pad, pad));
  }

  void _paintTag(
    Canvas canvas,
    Offset anchor,
    String text,
    Color color,
    double scale,
  ) {
    final painter = _text(text, scale);
    final pad = 4 * scale;
    final box = Rect.fromLTWH(
      anchor.dx,
      anchor.dy - painter.height - pad * 2,
      painter.width + pad * 2,
      painter.height + pad * 2,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(box, Radius.circular(4 * scale)),
      Paint()..color = color,
    );
    painter.paint(canvas, box.topLeft + Offset(pad, pad));
  }

  TextPainter _text(String text, double scale, {double? maxWidth}) =>
      TextPainter(
        text: TextSpan(
          text: text,
          style: TextStyle(
            fontSize: PoseOverlayStyle.angleLabelFontSize * scale,
            fontWeight: FontWeight.w700,
            color: AppColors.ink,
          ),
        ),
        textDirection: TextDirection.ltr,
        maxLines: 2,
      )..layout(maxWidth: maxWidth ?? double.infinity);

  @override
  bool shouldRepaint(covariant _RefereePainter old) =>
      old.position != position ||
      !identical(old.track, track) ||
      !identical(old.reps, reps) ||
      old.squat != squat ||
      old.movement != movement;
}

/// One side of the body: its arm and its leg.
enum _Side {
  left(
    JointNames.leftShoulder,
    JointNames.leftElbow,
    JointNames.leftWrist,
    JointNames.leftHip,
    JointNames.leftKnee,
    JointNames.leftAnkle,
  ),
  right(
    JointNames.rightShoulder,
    JointNames.rightElbow,
    JointNames.rightWrist,
    JointNames.rightHip,
    JointNames.rightKnee,
    JointNames.rightAnkle,
  );

  const _Side(
    this.shoulder,
    this.elbow,
    this.wrist,
    this.hip,
    this.knee,
    this.ankle,
  );

  final String shoulder, elbow, wrist, hip, knee, ankle;

  (String, String, String) get arm => (shoulder, elbow, wrist);

  List<List<String>> get chains => <List<String>>[
    <String>[wrist, elbow, shoulder, hip, knee, ankle],
  ];

  List<String> get all => <String>[shoulder, elbow, wrist, hip, knee, ankle];
}
