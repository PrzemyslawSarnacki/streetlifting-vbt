import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../../core/constants/media_constants.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_spacing.dart';

/// A two-handle trim scrubber.
///
/// ## Why there is no filmstrip
///
/// A thumbnail strip needs a video decoder to extract frames (Phase 3). Faking
/// it with a static gradient is honest; drawing eight decoded thumbnails per clip
/// on a mid-range phone costs more than it returns, and the scrubber still
/// previews the *actual* frame because the screen seeks the player while the
/// handle moves. So the feedback the athlete needs — "is this where the rep
/// starts?" — is real, not a poster frame.
///
/// ## Interaction model
///
/// One gesture surface, not three separate hit targets. On pan-down the widget
/// picks the nearest handle, then drags it; tapping the empty track seeks. That
/// avoids the classic two-handle failure mode where a 22 px handle inside a
/// 40 px-wide selection is unhittable.
class TrimTimeline extends StatefulWidget {
  const TrimTimeline({
    super.key,
    required this.start,
    required this.end,
    required this.position,
    required this.onStartChanged,
    required this.onEndChanged,
    required this.onSeek,
    this.onInteractionStart,
    this.onInteractionEnd,
    this.enabled = true,
  });

  /// Selection start as a fraction of the clip (`0..1`).
  final double start;

  /// Selection end as a fraction of the clip (`0..1`).
  final double end;

  /// Playhead as a fraction of the clip (`0..1`).
  final double position;

  final ValueChanged<double> onStartChanged;
  final ValueChanged<double> onEndChanged;
  final ValueChanged<double>? onSeek;

  /// Called when a drag or tap begins, before any value changes.
  ///
  /// The screen uses this to reset its seek throttle, so the very first movement of a
  /// new drag shows a frame immediately instead of waiting out the previous drag's
  /// cooldown.
  final VoidCallback? onInteractionStart;

  /// Called when a drag ends or is cancelled.
  ///
  /// The screen uses this to issue one final, exact seek: intermediate previews are
  /// rate-limited and may have skipped the handle's true resting position.
  final VoidCallback? onInteractionEnd;

  final bool enabled;

  @override
  State<TrimTimeline> createState() => _TrimTimelineState();
}

/// Which handle the current drag owns.
enum _Handle { start, end }

class _TrimTimelineState extends State<TrimTimeline> {
  _Handle? _dragging;

  static const double _trackHeight = 64;

  /// Handle hit width, larger than the painted handle.
  static const double _handleHitWidth =
      TrimmingLimits.handleWidth + TrimmingLimits.handleHitPadding;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth.clamp(
          _handleHitWidth * 2,
          double.infinity,
        );

        return SizedBox(
          height: _trackHeight + AppSpacing.md,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: widget.enabled
                ? (details) => _handleTap(details.localPosition.dx, width)
                : null,
            onHorizontalDragStart: widget.enabled
                ? (details) => _handleDragStart(details.localPosition.dx, width)
                : null,
            onHorizontalDragUpdate: widget.enabled
                ? (details) => _handleDragUpdate(details.localPosition.dx, width)
                : null,
            onHorizontalDragEnd: widget.enabled
                ? (_) {
                    setState(() => _dragging = null);
                    widget.onInteractionEnd?.call();
                  }
                : null,
            onHorizontalDragCancel: widget.enabled
                ? () {
                    setState(() => _dragging = null);
                    widget.onInteractionEnd?.call();
                  }
                : null,
            child: CustomPaint(
              size: Size(width, _trackHeight + AppSpacing.md),
              painter: _TimelinePainter(
                start: widget.start.clamp(0.0, 1.0),
                end: widget.end.clamp(0.0, 1.0),
                position: widget.position.clamp(0.0, 1.0),
                enabled: widget.enabled,
                activeHandle: _dragging,
              ),
            ),
          ),
        );
      },
    );
  }

  double _fractionAt(double dx, double width) =>
      (dx / width).clamp(0.0, 1.0);

  void _handleTap(double dx, double width) {
    widget.onInteractionStart?.call();
    final fraction = _fractionAt(dx, width);
    // Inside the selection a tap means "show me that frame"; outside it means
    // "start the selection here", which is the faster way to trim.
    if (fraction >= widget.start && fraction <= widget.end) {
      widget.onSeek?.call(fraction);
      widget.onInteractionEnd?.call();
      return;
    }
    if (fraction < widget.start) {
      widget.onStartChanged(math.max(0, math.min(fraction, widget.end)));
    } else {
      widget.onEndChanged(math.min(1, math.max(fraction, widget.start)));
    }
    widget.onInteractionEnd?.call();
  }

  void _handleDragStart(double dx, double width) {
    widget.onInteractionStart?.call();
    final fraction = _fractionAt(dx, width);
    // Choose the nearer handle; tie-break towards start so a fresh drag at the
    // very beginning always grabs the in-point.
    final distanceToStart = (fraction - widget.start).abs();
    final distanceToEnd = (fraction - widget.end).abs();
    setState(() {
      _dragging = distanceToStart <= distanceToEnd ? _Handle.start : _Handle.end;
    });
    _applyDrag(fraction, width);
  }

  void _handleDragUpdate(double dx, double width) {
    _applyDrag(_fractionAt(dx, width), width);
  }

  void _applyDrag(double fraction, double width) {
    final minimumGap = TrimmingLimits.minimumHandleGap / width;
    switch (_dragging) {
      case _Handle.start:
        widget.onStartChanged(
          math.min(fraction, widget.end - minimumGap).clamp(0.0, 1.0),
        );
      case _Handle.end:
        widget.onEndChanged(
          math.max(fraction, widget.start + minimumGap).clamp(0.0, 1.0),
        );
      case null:
        break;
    }
  }
}

class _TimelinePainter extends CustomPainter {
  const _TimelinePainter({
    required this.start,
    required this.end,
    required this.position,
    required this.enabled,
    required this.activeHandle,
  });

  final double start;
  final double end;
  final double position;
  final bool enabled;
  final _Handle? activeHandle;

  static const double _handleRadius = 4;
  static const double _trackTop = AppSpacing.xs;

  @override
  void paint(Canvas canvas, Size size) {
    final trackHeight = size.height - AppSpacing.md;
    final trackRect = RRect.fromRectAndRadius(
      Rect.fromLTWH(0, _trackTop, size.width, trackHeight),
      const Radius.circular(AppRadius.sm),
    );

    // Base track: a subtle gradient so the empty state still reads as "video".
    canvas.drawRRect(
      trackRect,
      Paint()
        ..shader = const LinearGradient(
          colors: <Color>[AppColors.surfaceHigh, AppColors.surface],
        ).createShader(trackRect.outerRect),
    );

    final startX = start * size.width;
    final endX = end * size.width;
    final selectionRect = Rect.fromLTRB(
      startX,
      _trackTop,
      math.max(endX, startX + 1),
      _trackTop + trackHeight,
    );

    final accent = enabled ? AppColors.accent : AppColors.textMuted;

    // Selected region.
    canvas.drawRect(
      selectionRect,
      Paint()..color = accent.withValues(alpha: 0.22),
    );

    // Dim the discarded regions so the *kept* part is the figure, not the ground.
    final dim = Paint()..color = Colors.black.withValues(alpha: 0.45);
    canvas.drawRect(
      Rect.fromLTRB(0, _trackTop, startX, _trackTop + trackHeight),
      dim,
    );
    canvas.drawRect(
      Rect.fromLTRB(endX, _trackTop, size.width, _trackTop + trackHeight),
      dim,
    );

    // Playhead.
    final playheadX = position * size.width;
    canvas.drawLine(
      Offset(playheadX, _trackTop - 2),
      Offset(playheadX, _trackTop + trackHeight + 2),
      Paint()
        ..color = AppColors.textPrimary.withValues(alpha: 0.9)
        ..strokeWidth = 2,
    );

    _paintHandle(canvas, startX, trackHeight, accent, _Handle.start);
    _paintHandle(canvas, endX, trackHeight, accent, _Handle.end);
  }

  void _paintHandle(
    Canvas canvas,
    double x,
    double trackHeight,
    Color color,
    _Handle handle,
  ) {
    final isActive = activeHandle == handle;
    final width = TrimmingLimits.handleWidth;
    final rect = Rect.fromLTWH(
      x - width / 2,
      _trackTop,
      width,
      trackHeight,
    );
    final rrect = RRect.fromRectAndRadius(
      rect,
      const Radius.circular(_handleRadius),
    );

    canvas.drawRRect(
      rrect,
      Paint()..color = isActive ? color : color.withValues(alpha: 0.9),
    );

    // Grip lines: a tiny affordance that says "drag me" without an icon.
    final grip = Paint()
      ..color = AppColors.ink.withValues(alpha: 0.55)
      ..strokeWidth = 1.6
      ..strokeCap = StrokeCap.round;
    final centreY = _trackTop + trackHeight / 2;
    for (final offset in <double>[-4, 0, 4]) {
      canvas.drawLine(
        Offset(x + offset, centreY - 8),
        Offset(x + offset, centreY + 8),
        grip,
      );
    }
  }

  @override
  bool shouldRepaint(_TimelinePainter oldDelegate) =>
      oldDelegate.start != start ||
      oldDelegate.end != end ||
      oldDelegate.position != position ||
      oldDelegate.enabled != enabled ||
      oldDelegate.activeHandle != activeHandle;
}
