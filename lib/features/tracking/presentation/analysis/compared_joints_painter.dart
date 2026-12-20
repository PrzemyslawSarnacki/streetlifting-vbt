import 'package:flutter/material.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../domain/entities/rep.dart';

/// The joints a depth rule compared, as [comparedJoints] gives them.
typedef CompareJoints = ({
  JointMark joint,
  JointMark reference,
  String jointLabel,
  String referenceLabel,
  DepthStatus status,
  String measurement,
});

/// Paints a level line through each compared joint, so the heights can be compared by
/// eye: the shoulder against the elbow in a dip, the hip against the knee in a squat.
class ComparedJointsPainter extends CustomPainter {
  ComparedJointsPainter(this.joints, {required this.labelStyle});

  final CompareJoints joints;

  /// Labels are drawn only when there is room for them.
  final TextStyle? labelStyle;

  static const Color jointColor = AppColors.success;
  static const Color referenceColor = AppColors.danger;

  @override
  void paint(Canvas canvas, Size size) {
    void line(JointMark mark, Color color, String label, {required bool left}) {
      final y = mark.y * size.height;
      final paint = Paint()
        ..color = color
        ..strokeWidth = 1.5;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
      canvas.drawCircle(Offset(mark.x * size.width, y), 3.5, paint);

      final style = labelStyle;
      if (style == null) {
        return;
      }
      final text = TextPainter(
        text: TextSpan(
          text: label,
          style: style.copyWith(
            color: AppColors.ink,
            fontWeight: FontWeight.w600,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      const pad = EdgeInsets.symmetric(horizontal: 6, vertical: 2);
      final box = Rect.fromLTWH(
        left ? 4 : size.width - text.width - pad.horizontal - 4,
        y - text.height - pad.vertical - 3,
        text.width + pad.horizontal,
        text.height + pad.vertical,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(box, const Radius.circular(4)),
        Paint()..color = color,
      );
      text.paint(canvas, box.topLeft + Offset(pad.left, pad.top));
    }

    // Green for the joint that has to come down, red for the one it has to pass: green
    // under red is a rep.
    line(joints.joint, jointColor, joints.jointLabel, left: true);
    line(joints.reference, referenceColor, joints.referenceLabel, left: false);
  }

  @override
  bool shouldRepaint(ComparedJointsPainter oldDelegate) =>
      oldDelegate.joints != joints || oldDelegate.labelStyle != labelStyle;
}
