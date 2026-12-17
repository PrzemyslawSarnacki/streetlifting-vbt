import 'package:flutter/material.dart';

import '../../../../core/constants/tracking_constants.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/widgets/velocity_zone_pill.dart';
import '../../../../domain/entities/lift_set.dart';
import '../../../../domain/entities/rep.dart';

/// A static rendering of a logged set's bar path.
///
/// ## Why a separate painter from the live overlay
///
/// The live `PathOverlay` animates against a video and needs a playhead. A logged set
/// has no video on this screen and no position to track, so it wants a different thing:
/// *every* rep drawn at once so the athlete can see whether the reps stack or drift.
/// Reusing the live painter would mean faking a playhead and colouring one rep at
/// random.
///
/// ## Reading the chart
///
/// * **Vertical axis = measured ROM.** The path is normalised to fill the box, so the
///   chart shows shape, not absolute metres — the numbers for that are in the metric
///   tiles, and a chart that also had to be metrically exact would be mostly empty
///   space.
/// * **Horizontal drift is real.** Sideways movement is bar drift, and it is measured
///   at the same scale as the vertical travel, so a visibly slanted line means the bar
///   really did wander.
/// * **Colour = velocity zone**, matching the pill in the header.
class BarPathChart extends StatelessWidget {
  const BarPathChart({super.key, required this.liftSet, this.height = 200});

  final LiftSet liftSet;
  final double height;

  /// Reps that actually have a drawable path.
  List<Rep> get _plottable =>
      liftSet.reps.where((rep) => rep.barPath.length >= 2).toList(growable: false);

  @override
  Widget build(BuildContext context) {
    final reps = _plottable;

    if (reps.isEmpty) {
      return _Placeholder(height: height);
    }

    return SizedBox(
      height: height,
      width: double.infinity,
      child: CustomPaint(painter: _BarPathPainter(reps)),
    );
  }
}

class _Placeholder extends StatelessWidget {
  const _Placeholder({required this.height});

  final double height;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: height,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(AppSpacing.md),
        ),
        child: Center(
          child: Text(
            'No path was recorded for this set.',
            style: Theme.of(context).textTheme.labelSmall,
          ),
        ),
      ),
    );
  }
}

class _BarPathPainter extends CustomPainter {
  _BarPathPainter(this.reps);

  final List<Rep> reps;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) {
      return;
    }

    final bounds = _bounds();
    if (bounds == null) {
      return;
    }

    // Inset so a path that touches the extreme of its range is not clipped.
    final inset = PathOverlayStyle.strokeWidth * 2;
    final usable = Rect.fromLTWH(
      inset,
      inset,
      (size.width - inset * 2).clamp(1, size.width),
      (size.height - inset * 2).clamp(1, size.height),
    );

    final strokeWidth = PathOverlayStyle.strokeWidth;

    for (var index = 0; index < reps.length; index++) {
      final rep = reps[index];
      final color = velocityZoneColor(rep.metrics.zone);
      final paint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..color = color.withValues(
          alpha: PathOverlayStyle.completedOpacity * _repAlpha(index),
        );

      final path = Path();
      for (var point = 0; point < rep.barPath.length; point++) {
        final projected = _project(
          rep.barPath[point],
          bounds,
          usable,
        );
        if (point == 0) {
          path.moveTo(projected.dx, projected.dy);
        } else {
          path.lineTo(projected.dx, projected.dy);
        }
      }
      canvas.drawPath(path, paint);

      // Mark the turnaround: the point depth is judged at, and the one athletes
      // most often want to look at.
      final bottom = _lowestPoint(rep, bounds, usable);
      if (bottom != null) {
        canvas.drawCircle(
          bottom,
          PathOverlayStyle.markerRadius * 0.55,
          Paint()..color = color,
        );
      }
    }
  }

  /// Older reps fade slightly so a 10-rep set does not become a single blob.
  double _repAlpha(int index) {
    if (reps.length <= 1) {
      return 1;
    }
    return 0.55 + 0.45 * (index / (reps.length - 1));
  }

  /// Combined bounding box across every rep, with a little padding.
  ///
  /// Computed across the whole set rather than per rep so all reps share one scale —
  /// per-rep normalisation would make a 20 cm rep look identical to a 60 cm one.
  Rect? _bounds() {
    var minX = double.infinity;
    var maxX = double.negativeInfinity;
    var minY = double.infinity;
    var maxY = double.negativeInfinity;

    for (final rep in reps) {
      for (final point in rep.barPath) {
        if (point.x < minX) minX = point.x;
        if (point.x > maxX) maxX = point.x;
        if (point.y < minY) minY = point.y;
        if (point.y > maxY) maxY = point.y;
      }
    }

    if (!minX.isFinite || !maxX.isFinite || !minY.isFinite || !maxY.isFinite) {
      return null;
    }
    // A perfectly vertical path has zero width; give it a sliver so the projection
    // does not divide by zero.
    final width = (maxX - minX).abs() < 1e-6 ? 1e-6 : maxX - minX;
    final height = (maxY - minY).abs() < 1e-6 ? 1e-6 : maxY - minY;
    return Rect.fromLTWH(minX, minY, width, height);
  }

  /// Maps a normalised path point into the paint box.
  ///
  /// Y is flipped because path coordinates grow downward (image space) while the chart
  /// should show the bar rising.
  Offset _project(BarPathPoint point, Rect bounds, Rect usable) {
    final nx = (point.x - bounds.left) / bounds.width;
    final ny = (point.y - bounds.top) / bounds.height;
    return Offset(
      usable.left + nx * usable.width,
      usable.bottom - ny * usable.height,
    );
  }

  Offset? _lowestPoint(Rep rep, Rect bounds, Rect usable) {
    if (rep.barPath.isEmpty) {
      return null;
    }
    var lowest = rep.barPath.first;
    for (final point in rep.barPath) {
      if (point.y > lowest.y) {
        lowest = point;
      }
    }
    return _project(lowest, bounds, usable);
  }

  @override
  bool shouldRepaint(covariant _BarPathPainter oldDelegate) =>
      oldDelegate.reps != reps;
}
