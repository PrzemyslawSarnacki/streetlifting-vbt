import 'dart:math' as math;

import 'gray_image.dart';

/// Where the camera has moved to, relative to the first frame.
///
/// Offsets are in **short-edge units**: how far a fixed object has shifted in the image.
class CameraOffset {
  const CameraOffset(this.dx, this.dy, {this.step = 0});

  static const CameraOffset zero = CameraOffset(0, 0);

  final double dx;
  final double dy;

  /// Movement since the previous frame.
  final double step;
}

/// Measures camera movement between consecutive frames.
///
/// A phone leaning on a bottle gets bumped, and someone walking past picks it up to
/// reposition it. Every object in the picture then shifts together, which without this
/// correction is indistinguishable from the bar moving: one real set reported a 0.98 m dip
/// because the phone was nudged between reps.
///
/// The frame is divided into blocks, each block is matched against the previous frame, and
/// the **median** shift is taken. The lifter covers a minority of the blocks, so the
/// median describes the room, not the athlete.
class CameraMotionEstimator {
  GrayImage? _previous;
  double _x = 0;
  double _y = 0;

  static const int _blockSize = 16;
  static const int _searchRadius = 10;

  /// Blocks flatter than this have nothing to match on.
  static const double _minimumTexture = 6;

  /// Shifts below this many thumbnail pixels are treated as a still camera, so a tripod
  /// clip accumulates no drift at all.
  static const double _stillThreshold = 0.35;

  /// Share of motionless blocks that proves the camera itself did not move.
  static const double _stillBlockShare = 0.25;

  CameraOffset add(GrayImage? frame) {
    final previous = _previous;
    if (frame == null) {
      return CameraOffset(_x, _y);
    }
    _previous = frame;
    if (previous == null ||
        previous.width != frame.width ||
        previous.height != frame.height) {
      return CameraOffset(_x, _y);
    }

    final shiftsX = <double>[];
    final shiftsY = <double>[];
    for (
      var by = _searchRadius;
      by + _blockSize + _searchRadius < frame.height;
      by += _blockSize
    ) {
      for (
        var bx = _searchRadius;
        bx + _blockSize + _searchRadius < frame.width;
        bx += _blockSize
      ) {
        final match = _match(previous, frame, bx, by);
        if (match != null) {
          shiftsX.add(match.$1);
          shiftsY.add(match.$2);
        }
      }
    }
    if (shiftsX.length < 6) {
      return CameraOffset(_x, _y);
    }

    // A large plate or a lifter close to the lens can fill half the picture. Their blocks
    // move, but if a fair share of the frame has not moved at all then the room is still
    // and so is the camera.
    var still = 0;
    for (var i = 0; i < shiftsX.length; i++) {
      if (shiftsX[i].abs() < _stillThreshold && shiftsY[i].abs() < _stillThreshold) {
        still++;
      }
    }
    if (still >= shiftsX.length * _stillBlockShare) {
      return CameraOffset(_x, _y);
    }

    final dx = _median(shiftsX);
    final dy = _median(shiftsY);
    final length = math.sqrt(dx * dx + dy * dy);
    if (length < _stillThreshold) {
      return CameraOffset(_x, _y);
    }
    final shortEdge = math.min(frame.width, frame.height);
    _x += dx / shortEdge;
    _y += dy / shortEdge;
    return CameraOffset(_x, _y, step: length / shortEdge);
  }

  /// Best sub-pixel shift of one block from [a] to [b], or `null` for a flat block.
  (double, double)? _match(GrayImage a, GrayImage b, int bx, int by) {
    final w = a.width;
    var gradientX = 0.0;
    var gradientY = 0.0;
    for (var y = 0; y < _blockSize; y++) {
      for (var x = 0; x < _blockSize; x++) {
        final i = (by + y) * w + bx + x;
        gradientX += (a.data[i + 1] - a.data[i]).abs();
        gradientY += (a.data[i + w] - a.data[i]).abs();
      }
    }
    const area = _blockSize * _blockSize;
    // Both directions are needed: a wall edge alone cannot say how far it slid along
    // itself.
    if (math.min(gradientX, gradientY) / area < _minimumTexture / 2) {
      return null;
    }

    double cost(int sx, int sy, double limit) {
      var total = 0.0;
      for (var y = 0; y < _blockSize; y += 2) {
        for (var x = 0; x < _blockSize; x++) {
          total +=
              (a.data[(by + y) * w + bx + x] -
                      b.data[(by + y + sy) * w + bx + x + sx])
                  .abs();
        }
        if (total > limit) {
          return double.infinity;
        }
      }
      return total;
    }

    var best = cost(0, 0, double.infinity);
    var bestX = 0;
    var bestY = 0;
    // A still camera is the overwhelmingly common case; skip the search when the block is
    // already a near-perfect match.
    if (best / (area / 2) < 1.5) {
      return (0, 0);
    }
    for (var sy = -_searchRadius; sy <= _searchRadius; sy++) {
      for (var sx = -_searchRadius; sx <= _searchRadius; sx++) {
        final value = cost(sx, sy, best);
        if (value < best) {
          best = value;
          bestX = sx;
          bestY = sy;
        }
      }
    }

    double refine(double before, double after) {
      final curvature = before + after - 2 * best;
      return !curvature.isFinite || curvature <= 0
          ? 0
          : ((before - after) / (2 * curvature)).clamp(-0.5, 0.5);
    }

    if (bestX.abs() == _searchRadius || bestY.abs() == _searchRadius) {
      return (bestX.toDouble(), bestY.toDouble());
    }
    const none = double.infinity;
    return (
      bestX + refine(cost(bestX - 1, bestY, none), cost(bestX + 1, bestY, none)),
      bestY + refine(cost(bestX, bestY - 1, none), cost(bestX, bestY + 1, none)),
    );
  }

  static double _median(List<double> values) {
    values.sort();
    final middle = values.length ~/ 2;
    return values.length.isOdd
        ? values[middle]
        : (values[middle - 1] + values[middle]) / 2;
  }
}
