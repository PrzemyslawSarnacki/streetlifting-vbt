import 'package:flutter/material.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../domain/entities/load_velocity_profile.dart';

/// Scatter of logged sets with the fitted line drawn through them.
///
/// ## Reading this chart
///
/// * **Dots** are real sets: their load on the x-axis, the mean concentric velocity they
///   achieved on the y-axis.
/// * **The line** is the fit the app uses to convert a velocity into a percentage of
///   1RM.
/// * **The hollow marker** on the line is the predicted 1RM — where the line crosses the
///   movement's minimum velocity threshold.
///
/// Showing the measured points *and* the fit together is the point of the screen: a line
/// that misses its own dots is a profile the athlete should not trust, and no numeric
/// R² ever communicates that as quickly.
///
/// The y-axis grows downward in image space but upward here, and the x-axis carries
/// kilograms, so this painter does its own projection rather than reusing the cell-space
/// helpers used elsewhere.
class VelocityProfileChart extends StatelessWidget {
  const VelocityProfileChart({
    super.key,
    required this.profile,
    this.height = 220,
  });

  final LoadVelocityProfile profile;
  final double height;

  @override
  Widget build(BuildContext context) {
    if (profile.points.isEmpty) {
      return SizedBox(
        height: height,
        child: Center(
          child: Text(
            'No sets logged for this lift yet.',
            style: Theme.of(context).textTheme.labelSmall,
          ),
        ),
      );
    }

    return SizedBox(
      height: height,
      width: double.infinity,
      child: CustomPaint(painter: _ProfilePainter(profile)),
    );
  }
}

class _ProfilePainter extends CustomPainter {
  _ProfilePainter(this.profile);

  final LoadVelocityProfile profile;

  /// Fractions of the box reserved for the axis labels.
  static const double _leftGutter = 34;
  static const double _bottomGutter = 22;
  static const double _topPad = 10;
  static const double _rightPad = 10;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) {
      return;
    }

    final plot = Rect.fromLTRB(
      _leftGutter,
      _topPad,
      (size.width - _rightPad).clamp(_leftGutter + 1, size.width),
      (size.height - _bottomGutter).clamp(_topPad + 1, size.height),
    );

    final (minLoad, maxLoad, maxVelocity) = _extents();
    final loadSpan = (maxLoad - minLoad).abs() < 1e-6 ? 1.0 : maxLoad - minLoad;

    Offset project(double load, double velocity) {
      final nx = (load - minLoad) / loadSpan;
      final ny = maxVelocity <= 0 ? 0.0 : velocity / maxVelocity;
      return Offset(
        plot.left + nx.clamp(0.0, 1.0) * plot.width,
        plot.bottom - ny.clamp(0.0, 1.0) * plot.height,
      );
    }

    _paintAxes(canvas, plot, minLoad, maxLoad, maxVelocity);

    // Fitted line across the measured load range, plus a little beyond the 1RM so the
    // crossing point is visible rather than sitting on the edge.
    final oneRepMax = profile.estimatedOneRepMaxKg;
    final lineMaxLoad = oneRepMax == null
        ? maxLoad
        : (oneRepMax * 1.05).clamp(maxLoad, maxLoad * 1.5);
    final lineStartVelocity = profile.velocityAt(minLoad);
    final lineEndVelocity = profile.velocityAt(lineMaxLoad);

    if (lineStartVelocity != null && lineEndVelocity != null) {
      canvas.drawLine(
        project(minLoad, lineStartVelocity),
        project(lineMaxLoad, lineEndVelocity),
        Paint()
          ..color = AppColors.trace
          ..strokeWidth = 2
          ..style = PaintingStyle.stroke,
      );
    }

    // Measured sets.
    for (final point in profile.points) {
      final offset = project(point.loadKg, point.meanVelocity);
      canvas
        ..drawCircle(
          offset,
          5,
          Paint()..color = AppColors.traceAlt.withValues(alpha: 0.25),
        )
        ..drawCircle(offset, 2.8, Paint()..color = AppColors.traceAlt);
    }

    // Predicted 1RM.
    if (oneRepMax != null) {
      final crossing = project(
        oneRepMax,
        profile.minimumVelocityThreshold,
      );
      canvas
        ..drawCircle(crossing, 6, Paint()..color = AppColors.traceMuted)
        ..drawCircle(
          crossing,
          6,
          Paint()
            ..color = AppColors.background
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.5,
        );
    }
  }

  void _paintAxes(
    Canvas canvas,
    Rect plot,
    double minLoad,
    double maxLoad,
    double maxVelocity,
  ) {
    final axisPaint = Paint()
      ..color = AppColors.outlineSoft
      ..strokeWidth = 1;

    canvas
      ..drawLine(plot.bottomLeft, plot.bottomRight, axisPaint)
      ..drawLine(plot.bottomLeft, plot.topLeft, axisPaint);

    // Two gridlines are enough to read the chart without turning it into graph paper.
    for (var step = 1; step <= 2; step++) {
      final y = plot.bottom - plot.height * step / 3;
      canvas.drawLine(
        Offset(plot.left, y),
        Offset(plot.right, y),
        axisPaint..color = AppColors.outlineSoft.withValues(alpha: 0.5),
      );
    }

    _label(canvas, '${minLoad.round()}', Offset(plot.left, plot.bottom + 4));
    _label(
      canvas,
      '${maxLoad.round()} kg',
      Offset(plot.right, plot.bottom + 4),
      alignRight: true,
    );
    _label(
      canvas,
      maxVelocity.toStringAsFixed(1),
      Offset(plot.left - 6, plot.top - 4),
      alignRight: true,
    );
  }

  void _label(
    Canvas canvas,
    String text,
    Offset anchor, {
    bool alignRight = false,
  }) {
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: const TextStyle(color: AppColors.textMuted, fontSize: 9),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    painter.paint(
      canvas,
      Offset(
        alignRight ? anchor.dx - painter.width : anchor.dx,
        anchor.dy,
      ),
    );
  }

  (double, double, double) _extents() {
    var minLoad = double.infinity;
    var maxLoad = double.negativeInfinity;
    var maxVelocity = 0.0;

    for (final point in profile.points) {
      if (point.loadKg < minLoad) minLoad = point.loadKg;
      if (point.loadKg > maxLoad) maxLoad = point.loadKg;
      if (point.meanVelocity > maxVelocity) maxVelocity = point.meanVelocity;
    }

    if (!minLoad.isFinite || !maxLoad.isFinite) {
      return (0, 1, 1);
    }

    // Pad the load axis by a tenth so the outermost dots are not clipped by the frame.
    final pad = (maxLoad - minLoad) * 0.1;
    // `.clamp` returns `num` under strict-casts; loads cannot be negative.
    final paddedMin = (minLoad - pad).clamp(0.0, double.infinity).toDouble();
    return (paddedMin, maxLoad + pad, maxVelocity * 1.1);
  }

  @override
  bool shouldRepaint(covariant _ProfilePainter oldDelegate) =>
      oldDelegate.profile != profile;
}
