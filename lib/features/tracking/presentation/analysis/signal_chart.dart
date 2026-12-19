import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../domain/analysis/analysis_result.dart';
import '../../domain/analysis/joint_angles.dart';

/// Which series the movement-timeline chart is plotting.
enum SignalChartMetric { velocity, displacement, knee, elbow, hip, torso, shoulder }

extension SignalChartMetricInfo on SignalChartMetric {
  String get label => switch (this) {
    SignalChartMetric.velocity => 'Velocity',
    SignalChartMetric.displacement => 'Displacement',
    SignalChartMetric.knee => 'Knee angle',
    SignalChartMetric.elbow => 'Elbow angle',
    SignalChartMetric.hip => 'Hip angle',
    SignalChartMetric.torso => 'Torso lean',
    SignalChartMetric.shoulder => 'Shoulder angle',
  };

  String get unit => switch (this) {
    SignalChartMetric.velocity => 'm/s',
    SignalChartMetric.displacement => 'm',
    _ => '°',
  };

  int get decimals => switch (this) {
    SignalChartMetric.velocity || SignalChartMetric.displacement => 2,
    _ => 0,
  };

  Color get color => switch (this) {
    SignalChartMetric.velocity => AppColors.warning,
    SignalChartMetric.displacement => AppColors.traceAlt,
    _ => AppColors.trace,
  };

  /// The joint this metric plots, or `null` for the tracked-point series.
  JointMetric? get joint => switch (this) {
    SignalChartMetric.knee => JointMetric.knee,
    SignalChartMetric.elbow => JointMetric.elbow,
    SignalChartMetric.hip => JointMetric.hip,
    SignalChartMetric.shoulder => JointMetric.shoulder,
    SignalChartMetric.torso => JointMetric.torso,
    SignalChartMetric.velocity || SignalChartMetric.displacement => null,
  };
}

/// A KineticAI-style movement timeline for the analysed clip.
///
/// One canvas line chart, switchable between velocity, displacement and the four
/// joint angles, with grid lines, autoscaled Y, gaps broken rather than bridged,
/// and a dashed playhead. Tapping the chart seeks the video, so the numbers and
/// the frame stay linked.
class SignalChart extends StatefulWidget {
  const SignalChart({
    super.key,
    required this.result,
    required this.position,
    this.onSeekRequested,
    this.height = 156,
  });

  final AnalysisResult result;

  /// Playback position relative to the trimmed clip, for the playhead.
  final Duration position;

  final ValueChanged<Duration>? onSeekRequested;

  final double height;

  @override
  State<SignalChart> createState() => _SignalChartState();
}

class _SignalChartState extends State<SignalChart> {
  SignalChartMetric _metric = SignalChartMetric.velocity;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final points = _series(_metric);
    final hasData = points.any(
      (point) => point.value != null && point.value!.isFinite,
    );
    final window = _window(points);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Row(
          children: <Widget>[
            Text('Movement timeline', style: textTheme.titleSmall),
            const Spacer(),
            Text(_metric.unit, style: textTheme.labelSmall),
          ],
        ),
        const SizedBox(height: AppSpacing.sm),
        SizedBox(
          height: 34,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: <Widget>[
                for (final metric in SignalChartMetric.values)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: _MetricChip(
                      label: metric.label,
                      selected: metric == _metric,
                      onTap: () => setState(() => _metric = metric),
                    ),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: AppSpacing.sm),
        SizedBox(
          height: widget.height,
          child: hasData
              ? LayoutBuilder(
                  builder: (context, constraints) {
                    final size = Size(
                      constraints.maxWidth,
                      constraints.maxHeight,
                    );
                    return GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTapDown: (details) =>
                          _seek(details.localPosition.dx, size.width, window),
                      child: CustomPaint(
                        size: size,
                        painter: _SignalPainter(
                          points: points,
                          start: window.start,
                          end: window.end,
                          playhead: _seconds(widget.position),
                          color: _metric.color,
                          decimals: _metric.decimals,
                        ),
                      ),
                    );
                  },
                )
              : const _ChartPlaceholder(),
        ),
      ],
    );
  }

  void _seek(double dx, double width, ({double start, double end}) window) {
    final onSeek = widget.onSeekRequested;
    if (onSeek == null || width <= 0) {
      return;
    }
    final fraction = (dx / width).clamp(0.0, 1.0);
    final seconds = window.start + fraction * (window.end - window.start);
    onSeek(Duration(microseconds: (seconds * 1000000).round()));
  }

  /// Builds the selected series.
  ///
  /// Angle series retain `null` samples so the painter can break the line across
  /// frames where the pose model lost the joint, instead of drawing a straight
  /// line through a gap that never happened.
  List<_ChartPoint> _series(SignalChartMetric metric) {
    final result = widget.result;

    if (metric == SignalChartMetric.velocity ||
        metric == SignalChartMetric.displacement) {
      final motion = result.motionSeries;
      if (motion.isEmpty) {
        return const <_ChartPoint>[];
      }
      if (metric == SignalChartMetric.displacement) {
        final base = motion.first.positionMeters;
        return <_ChartPoint>[
          for (final sample in motion)
            _ChartPoint(_seconds(sample.timestamp), sample.positionMeters - base),
        ];
      }
      return <_ChartPoint>[
        for (final sample in motion)
          _ChartPoint(_seconds(sample.timestamp), sample.velocityMps),
      ];
    }

    final joint = metric.joint;
    if (joint == null || result.poseTrack.isEmpty) {
      return const <_ChartPoint>[];
    }
    return <_ChartPoint>[
      for (final snapshot in result.poseTrack.snapshots)
        _ChartPoint(_seconds(snapshot.timestamp), snapshot.angles.valueFor(joint)),
    ];
  }

  /// X-axis domain: the whole trimmed clip, so the chart does not jump as the
  /// selected metric changes.
  ({double start, double end}) _window(List<_ChartPoint> points) {
    final clipSeconds =
        widget.result.clip.trimmedDuration.inMicroseconds /
        Duration.microsecondsPerSecond;
    if (clipSeconds > 0) {
      return (start: 0.0, end: clipSeconds);
    }
    if (points.isEmpty) {
      return (start: 0.0, end: 1.0);
    }
    final start = points.first.seconds;
    final end = points.last.seconds;
    return (start: start, end: end > start ? end : start + 1);
  }

  static double _seconds(Duration value) =>
      value.inMicroseconds / Duration.microsecondsPerSecond;
}

class _MetricChip extends StatelessWidget {
  const _MetricChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return InkWell(
      borderRadius: BorderRadius.circular(AppRadius.pill),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: selected
              ? AppColors.accent.withValues(alpha: 0.16)
              : AppColors.surfaceHigh,
          borderRadius: BorderRadius.circular(AppRadius.pill),
          border: Border.all(
            color: selected ? AppColors.accent : AppColors.outlineSoft,
          ),
        ),
        child: Text(
          label,
          style: textTheme.labelSmall?.copyWith(
            color: selected ? AppColors.accent : AppColors.textSecondary,
          ),
        ),
      ),
    );
  }
}

class _ChartPlaceholder extends StatelessWidget {
  const _ChartPlaceholder();

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.md),
      ),
      child: Center(
        child: Text(
          'No reliable samples for this metric.',
          style: Theme.of(context).textTheme.labelSmall,
        ),
      ),
    );
  }
}

class _ChartPoint {
  const _ChartPoint(this.seconds, this.value);

  final double seconds;
  final double? value;
}

class _SignalPainter extends CustomPainter {
  _SignalPainter({
    required this.points,
    required this.start,
    required this.end,
    required this.playhead,
    required this.color,
    required this.decimals,
  });

  final List<_ChartPoint> points;
  final double start;
  final double end;
  final double playhead;
  final Color color;
  final int decimals;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty || end <= start) {
      return;
    }

    final background = RRect.fromRectAndRadius(
      Offset.zero & size,
      const Radius.circular(AppRadius.sm),
    );
    canvas.drawRRect(
      background,
      Paint()..color = AppColors.surfaceHigh.withValues(alpha: 0.45),
    );

    final grid = Paint()
      ..color = AppColors.outlineSoft
      ..strokeWidth = 1;
    for (var index = 0; index < 4; index++) {
      final y = size.height * index / 3;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), grid);
    }

    var low = double.infinity;
    var high = double.negativeInfinity;
    for (final point in points) {
      final value = point.value;
      if (value == null || !value.isFinite) {
        continue;
      }
      low = math.min(low, value);
      high = math.max(high, value);
    }
    if (!low.isFinite || !high.isFinite) {
      return;
    }
    if ((high - low).abs() < 1e-6) {
      final padding = high.abs() * 0.1 + 0.5;
      low -= padding;
      high += padding;
    }

    final path = Path();
    var started = false;
    for (final point in points) {
      final value = point.value;
      if (value == null || !value.isFinite) {
        started = false;
        continue;
      }
      final fraction = ((point.seconds - start) / (end - start)).clamp(0.0, 1.0);
      final x = fraction * size.width;
      final y = size.height - ((value - low) / (high - low)) * size.height;
      if (!started) {
        path.moveTo(x, y);
        started = true;
      } else {
        path.lineTo(x, y);
      }
    }

    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..color = color,
    );

    _paintValueLabel(canvas, high, 2, size);
    _paintValueLabel(canvas, low, size.height - 14, size);

    if (playhead >= start && playhead <= end) {
      final x = ((playhead - start) / (end - start)) * size.width;
      _paintDashedLine(
        canvas,
        Offset(x, 0),
        Offset(x, size.height),
        Paint()
          ..color = AppColors.textPrimary.withValues(alpha: 0.65)
          ..strokeWidth = 1,
      );
    }
  }

  void _paintValueLabel(Canvas canvas, double value, double top, Size size) {
    final painter = TextPainter(
      text: TextSpan(
        text: value.toStringAsFixed(decimals),
        style: const TextStyle(fontSize: 10, color: AppColors.textMuted),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    painter.paint(canvas, Offset(4, top.clamp(0, size.height - painter.height)));
  }

  void _paintDashedLine(Canvas canvas, Offset from, Offset to, Paint paint) {
    const dash = 3.0;
    const gap = 3.0;
    final total = (to - from).distance;
    if (total <= 0) {
      return;
    }
    final direction = (to - from) / total;
    var travelled = 0.0;
    while (travelled < total) {
      final segmentEnd = math.min(travelled + dash, total);
      canvas.drawLine(
        from + direction * travelled,
        from + direction * segmentEnd,
        paint,
      );
      travelled += dash + gap;
    }
  }

  @override
  bool shouldRepaint(covariant _SignalPainter oldDelegate) =>
      oldDelegate.playhead != playhead ||
      oldDelegate.start != start ||
      oldDelegate.end != end ||
      oldDelegate.color != color ||
      oldDelegate.decimals != decimals ||
      !identical(oldDelegate.points, points);
}
