import 'package:flutter/material.dart';

import '../../../../core/constants/tracking_constants.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/widgets/velocity_zone_pill.dart';
import '../../../../domain/entities/rep.dart';
import '../../domain/analysis/analysis_result.dart';

/// Draws the measured movement path on top of the video.
///
/// ## What is drawn, and why
///
/// * **Every rep** as a thin muted line, so the athlete sees consistency across a
///   set at a glance — a set where the lines fan out is a set with a bar-path
///   problem, and that is visible immediately.
/// * **The rep under the playhead** in the colour of its velocity zone, thicker.
///   This is the key link between the numbers and the movement: the same colour the
///   log uses for "speed" work, painted on the actual path.
/// * **The turnaround** of each rep as a dot, because that is where depth is
///   judged and it is the point athletes most often want to freeze on.
/// * **A marker** at the interpolated position for the current playback time.
///
/// ## Coordinate space
///
/// Path points are stored in **video-normalised** coordinates, and this painter
/// scales them by the size it is given. Because the video is laid out inside an
/// `AspectRatio` box, that size is exactly the displayed video rect — so the path
/// stays locked to the image across every screen size and orientation, without
/// re-deriving the projection.
class PathOverlay extends StatelessWidget {
  const PathOverlay({
    super.key,
    required this.result,
    required this.position,
  });

  final AnalysisResult result;

  /// Current playback position, relative to the *trimmed* clip.
  final Duration position;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: CustomPaint(
        painter: _PathPainter(result: result, position: position),
        child: const SizedBox.expand(),
      ),
    );
  }
}

class _PathPainter extends CustomPainter {
  _PathPainter({required this.result, required this.position});

  final AnalysisResult result;
  final Duration position;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) {
      return;
    }

    final activeIndex = _activeRepIndex();

    for (var index = 0; index < result.reps.length; index++) {
      final rep = result.reps[index];
      if (rep.barPath.length < 2) {
        continue;
      }

      final isActive = index == activeIndex;
      final color = velocityZoneColor(rep.metrics.zone);
      final path = _buildPath(rep, size);

      if (isActive) {
        // A soft under-stroke keeps the line readable over a busy background.
        canvas.drawPath(
          path,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = PathOverlayStyle.strokeWidth + 4
            ..strokeCap = StrokeCap.round
            ..strokeJoin = StrokeJoin.round
            ..color = Colors.black.withValues(alpha: 0.35),
        );
      }

      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = isActive
              ? PathOverlayStyle.strokeWidth
              : PathOverlayStyle.strokeWidth * 0.6
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..color = color.withValues(
            alpha: isActive
                ? PathOverlayStyle.completedOpacity
                : PathOverlayStyle.pendingOpacity,
          ),
      );

      _paintTurnaround(canvas, rep, size, color, isActive: isActive);
    }

    if (activeIndex != null) {
      _paintMarker(canvas, result.reps[activeIndex], size);
    }
  }

  /// Index of the rep whose time window contains [position].
  int? _activeRepIndex() {
    for (var index = 0; index < result.reps.length; index++) {
      final rep = result.reps[index];
      if (position >= rep.startOffset && position <= rep.endOffset) {
        return index;
      }
    }
    return null;
  }

  Path _buildPath(Rep rep, Size size) {
    final path = Path();
    final points = _decimated(rep.barPath);

    for (var index = 0; index < points.length; index++) {
      final point = points[index];
      final dx = point.x * size.width;
      final dy = point.y * size.height;
      if (index == 0) {
        path.moveTo(dx, dy);
      } else {
        path.lineTo(dx, dy);
      }
    }
    return path;
  }

  /// Reduces a path to at most [PathOverlayStyle.maximumPathPoints] vertices.
  ///
  /// Drawing thousands of segments per frame is pointless — the shape is already
  /// smooth — and on a mid-range phone it is the difference between a fluid overlay
  /// and a stuttering one. Sampling evenly (rather than taking the first N points)
  /// preserves the full extent of the rep.
  static List<BarPathPoint> _decimated(List<BarPathPoint> points) {
    final maximum = PathOverlayStyle.maximumPathPoints;
    if (points.length <= maximum) {
      return points;
    }
    final step = points.length / maximum;
    return <BarPathPoint>[
      for (var index = 0; index < maximum; index++)
        points[(index * step).floor().clamp(0, points.length - 1)],
      points.last,
    ];
  }

  /// Marks the lowest point of the rep, i.e. where depth is judged.
  void _paintTurnaround(
    Canvas canvas,
    Rep rep,
    Size size,
    Color color, {
    required bool isActive,
  }) {
    final path = rep.barPath;
    if (path.isEmpty) {
      return;
    }

    var lowest = path.first;
    for (final point in path) {
      // Larger normalised y is lower in the frame.
      if (point.y > lowest.y) {
        lowest = point;
      }
    }

    canvas.drawCircle(
      Offset(lowest.x * size.width, lowest.y * size.height),
      isActive ? 4.5 : 3,
      Paint()..color = color.withValues(alpha: isActive ? 0.95 : 0.5),
    );
  }

  /// Draws the current position along the active rep's path.
  void _paintMarker(Canvas canvas, Rep rep, Size size) {
    final point = _positionAt(rep);
    if (point == null) {
      return;
    }

    final offset = Offset(point.x * size.width, point.y * size.height);
    final color = velocityZoneColor(rep.metrics.zone);

    canvas.drawCircle(
      offset,
      PathOverlayStyle.markerRadius + 3,
      Paint()..color = Colors.black.withValues(alpha: 0.3),
    );
    canvas.drawCircle(
      offset,
      PathOverlayStyle.markerRadius,
      Paint()..color = color,
    );
    canvas.drawCircle(
      offset,
      PathOverlayStyle.markerRadius,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = AppColors.textPrimary,
    );
  }

  /// Interpolates the path point at the current playback time.
  ///
  /// Linear interpolation between samples matters at 0.25× playback: the playhead
  /// advances less than one sample per frame, so a nearest-sample marker would
  /// visibly step while the video glides.
  BarPathPoint? _positionAt(Rep rep) {
    final path = rep.barPath;
    if (path.isEmpty) {
      return null;
    }

    final seconds =
        (position - rep.startOffset).inMicroseconds /
        Duration.microsecondsPerSecond;

    if (seconds <= path.first.timestampSeconds) {
      return path.first;
    }
    if (seconds >= path.last.timestampSeconds) {
      return path.last;
    }

    for (var index = 1; index < path.length; index++) {
      final previous = path[index - 1];
      final current = path[index];
      if (seconds <= current.timestampSeconds) {
        final span = current.timestampSeconds - previous.timestampSeconds;
        final t = span <= 0 ? 0.0 : (seconds - previous.timestampSeconds) / span;
        return BarPathPoint(
          x: previous.x + (current.x - previous.x) * t,
          y: previous.y + (current.y - previous.y) * t,
          timestampSeconds: seconds,
        );
      }
    }
    return path.last;
  }

  @override
  bool shouldRepaint(_PathPainter oldDelegate) =>
      oldDelegate.position != position || !identical(oldDelegate.result, result);
}
