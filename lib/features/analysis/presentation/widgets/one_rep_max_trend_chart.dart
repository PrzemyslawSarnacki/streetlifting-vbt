import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/utils/formatters.dart';
import '../../domain/one_rep_max_history.dart';

/// The estimated 1RM after each training day, with its likely range as a band.
class OneRepMaxTrendChart extends StatelessWidget {
  const OneRepMaxTrendChart({super.key, required this.history});

  final List<OneRepMaxAt> history;

  static const double height = 120;

  @override
  Widget build(BuildContext context) {
    final labels = Theme.of(context).textTheme.labelSmall;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        SizedBox(
          height: height,
          child: CustomPaint(painter: _TrendPainter(history)),
        ),
        const SizedBox(height: 4),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: <Widget>[
            Text(Formatters.date(history.first.day), style: labels),
            Text(Formatters.date(history.last.day), style: labels),
          ],
        ),
      ],
    );
  }
}

class _TrendPainter extends CustomPainter {
  _TrendPainter(this.history);

  final List<OneRepMaxAt> history;

  @override
  void paint(Canvas canvas, Size size) {
    final low = history.map((h) => h.lowKg).reduce(math.min);
    final high = history.map((h) => h.highKg).reduce(math.max);
    final pad = math.max(2.5, (high - low) * 0.1);
    final bottom = low - pad, top = high + pad;
    final first = history.first.day, last = history.last.day;
    final days = math.max(1, last.difference(first).inHours / 24);

    Offset at(DateTime day, double kg) => Offset(
      history.length == 1
          ? size.width / 2
          : day.difference(first).inHours / 24 / days * size.width,
      size.height - (kg - bottom) / (top - bottom) * size.height,
    );

    // Gridlines with their loads, every round step.
    final step = _niceStep((top - bottom) / 3);
    final grid = Paint()
      ..color = AppColors.outlineSoft
      ..strokeWidth = 1;
    for (var kg = (bottom / step).ceil() * step; kg < top; kg += step) {
      final y = at(first, kg).dy;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), grid);
      (TextPainter(
        text: TextSpan(
          text: '${kg.round()}',
          style: const TextStyle(color: AppColors.textMuted, fontSize: 10),
        ),
        textDirection: TextDirection.ltr,
      )..layout()).paint(canvas, Offset(2, y - 12));
    }

    final band = Path()
      ..moveTo(
        at(first, history.first.highKg).dx,
        at(first, history.first.highKg).dy,
      );
    for (final h in history) {
      final p = at(h.day, h.highKg);
      band.lineTo(p.dx, p.dy);
    }
    for (final h in history.reversed) {
      final p = at(h.day, h.lowKg);
      band.lineTo(p.dx, p.dy);
    }
    canvas.drawPath(
      band..close(),
      Paint()..color = AppColors.traceMuted.withValues(alpha: 0.22),
    );

    final line = Path();
    for (final (i, h) in history.indexed) {
      final p = at(h.day, h.estimateKg);
      i == 0 ? line.moveTo(p.dx, p.dy) : line.lineTo(p.dx, p.dy);
    }
    canvas.drawPath(
      line,
      Paint()
        ..color = AppColors.trace
        ..strokeWidth = 2
        ..style = PaintingStyle.stroke,
    );
    for (final h in history) {
      canvas.drawCircle(
        at(h.day, h.estimateKg),
        2.5,
        Paint()..color = AppColors.trace,
      );
    }
  }

  static double _niceStep(double raw) {
    for (final step in <double>[2.5, 5, 10, 20, 25, 50, 100]) {
      if (step >= raw) return step;
    }
    return 200;
  }

  @override
  bool shouldRepaint(_TrendPainter old) => old.history != history;
}
