import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../../core/theme/app_colors.dart';

/// Which framing guides to draw over the live preview.
enum GuidelineStyle {
  /// Full-body framing: the useful guide for squats, deadlifts and pull-ups —
  /// the athlete must fit head-to-heels, and the camera must be square to the
  /// movement plane.
  fullBody,

  /// Bar-path corridor: for bench press, where the bar travels through a narrow
  /// vertical band and depth is judged against the chest, not the floor.
  barPath,

  /// No guides. For tripod users who already framed the shot.
  off;

  String get label => switch (this) {
    GuidelineStyle.fullBody => 'Full body',
    GuidelineStyle.barPath => 'Bar path',
    GuidelineStyle.off => 'No guides',
  };

  GuidelineStyle get next => switch (this) {
    GuidelineStyle.fullBody => GuidelineStyle.barPath,
    GuidelineStyle.barPath => GuidelineStyle.off,
    GuidelineStyle.off => GuidelineStyle.fullBody,
  };
}

/// Non-interactive framing guides drawn on top of the camera preview.
///
/// Painting rather than stacking `Container`s keeps this to a single layer, so
/// it costs nothing per frame — important because the preview is already the
/// most expensive thing on screen.
class CameraGuidelinesOverlay extends StatelessWidget {
  const CameraGuidelinesOverlay({
    super.key,
    required this.style,
    this.isRecording = false,
  });

  final GuidelineStyle style;

  /// Recording tint: guides fade so the athlete can see the lift, not the UI.
  final bool isRecording;

  @override
  Widget build(BuildContext context) {
    if (style == GuidelineStyle.off) {
      return const SizedBox.expand();
    }

    return IgnorePointer(
      child: CustomPaint(
        painter: _GuidelinePainter(
          style: style,
          opacity: isRecording ? 0.35 : 0.9,
        ),
        child: const SizedBox.expand(),
      ),
    );
  }
}

class _GuidelinePainter extends CustomPainter {
  const _GuidelinePainter({required this.style, required this.opacity});

  final GuidelineStyle style;
  final double opacity;

  /// Fraction of the frame height a full-body shot should occupy, leaving a
  /// margin for framing error.
  static const double _bandTop = 0.10;
  static const double _bandBottom = 0.90;

  /// Horizontal inset of the safe framing box.
  static const double _sideInset = 0.08;

  @override
  void paint(Canvas canvas, Size size) {
    final linePaint = Paint()
      ..color = AppColors.textPrimary.withValues(alpha: 0.55 * opacity)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2;

    final accentPaint = Paint()
      ..color = AppColors.trace.withValues(alpha: 0.85 * opacity)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2
      ..strokeCap = StrokeCap.round;

    final shadePaint = Paint()
      ..color = Colors.black.withValues(alpha: 0.22 * opacity);

    switch (style) {
      case GuidelineStyle.fullBody:
        _paintFullBody(canvas, size, shadePaint, linePaint, accentPaint);
      case GuidelineStyle.barPath:
        _paintBarPath(canvas, size, shadePaint, linePaint, accentPaint);
      case GuidelineStyle.off:
        break;
    }
  }

  void _paintFullBody(
    Canvas canvas,
    Size size,
    Paint shadePaint,
    Paint linePaint,
    Paint accentPaint,
  ) {
    final top = size.height * _bandTop;
    final bottom = size.height * _bandBottom;
    final left = size.width * _sideInset;
    final right = size.width * (1 - _sideInset);

    // Dim everything outside the framing band so the athlete can see at a glance
    // whether their feet or head are about to leave the shot.
    canvas.drawRect(Rect.fromLTRB(0, 0, size.width, top), shadePaint);
    canvas.drawRect(
      Rect.fromLTRB(0, bottom, size.width, size.height),
      shadePaint,
    );

    // Corner brackets: reads as "frame" without boxing the subject in.
    const bracket = 26.0;
    final corners = <(Offset, Offset, Offset)>[
      (Offset(left, top), Offset(left + bracket, top), Offset(left, top + bracket)),
      (Offset(right, top), Offset(right - bracket, top), Offset(right, top + bracket)),
      (Offset(left, bottom), Offset(left + bracket, bottom), Offset(left, bottom - bracket)),
      (Offset(right, bottom), Offset(right - bracket, bottom), Offset(right, bottom - bracket)),
    ];
    for (final (corner, horizontal, vertical) in corners) {
      canvas.drawLine(corner, horizontal, accentPaint);
      canvas.drawLine(corner, vertical, accentPaint);
    }

    // Plumb line: keeps the camera square to the movement plane. Almost all
    // "the depth looked wrong" complaints are a camera that was rotated 10°.
    _drawDashedLine(
      canvas,
      Offset(size.width / 2, top),
      Offset(size.width / 2, bottom),
      linePaint,
      dash: 10,
      gap: 12,
    );

    // Floor line: gives the athlete a visual reference for standing height.
    final floorY = size.height * 0.92;
    canvas.drawLine(
      Offset(left, floorY),
      Offset(right, floorY),
      linePaint,
    );
  }

  void _paintBarPath(
    Canvas canvas,
    Size size,
    Paint shadePaint,
    Paint linePaint,
    Paint accentPaint,
  ) {
    // A tapered corridor: the bar moves roughly vertically, so a narrow band
    // around the centre line is the useful guide, wider at the bottom where the
    // bar starts on the chest.
    final centreX = size.width / 2;
    final topHalfWidth = size.width * 0.07;
    final bottomHalfWidth = size.width * 0.12;
    final top = size.height * 0.12;
    final bottom = size.height * 0.88;

    final corridor = Path()
      ..moveTo(centreX - topHalfWidth, top)
      ..lineTo(centreX + topHalfWidth, top)
      ..lineTo(centreX + bottomHalfWidth, bottom)
      ..lineTo(centreX - bottomHalfWidth, bottom)
      ..close();

    canvas.drawPath(corridor, accentPaint);

    // Clip shading to outside the corridor.
    final outside = Path()..addRect(Rect.fromLTWH(0, 0, size.width, size.height));
    final combined = Path.combine(PathOperation.difference, outside, corridor);
    canvas.drawPath(combined, shadePaint);

    _drawDashedLine(
      canvas,
      Offset(centreX, top),
      Offset(centreX, bottom),
      linePaint,
      dash: 8,
      gap: 10,
    );

    // Horizontal chest/bench reference near the bottom of the corridor.
    canvas.drawLine(
      Offset(centreX - bottomHalfWidth, bottom),
      Offset(centreX + bottomHalfWidth, bottom),
      linePaint,
    );
  }

  /// Draws a dashed segment by sampling the line — `PathMetric` is overkill for
  /// a straight line and allocates on every paint.
  void _drawDashedLine(
    Canvas canvas,
    Offset start,
    Offset end,
    Paint paint, {
    required double dash,
    required double gap,
  }) {
    final total = (end - start).distance;
    if (total <= 0) {
      return;
    }
    final direction = (end - start) / total;
    var travelled = 0.0;
    while (travelled < total) {
      final segmentEnd = math.min(travelled + dash, total);
      canvas.drawLine(
        start + direction * travelled,
        start + direction * segmentEnd,
        paint,
      );
      travelled = segmentEnd + gap;
    }
  }

  @override
  bool shouldRepaint(_GuidelinePainter oldDelegate) =>
      oldDelegate.style != style || oldDelegate.opacity != opacity;
}
