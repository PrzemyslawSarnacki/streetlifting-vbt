import 'dart:math' as math;

import '../../../../domain/entities/rep.dart';

/// Where a person is in one picture: one value per pixel, row by row, of how sure the
/// segmenter is that the pixel shows the person.
class PersonMask {
  const PersonMask({
    required this.width,
    required this.height,
    required this.confidences,
  });

  final int width;
  final int height;
  final List<double> confidences;

  /// Confidence above which a pixel counts as the person.
  static const double threshold = 0.5;

  bool covers(int x, int y) =>
      x >= 0 &&
      y >= 0 &&
      x < width &&
      y < height &&
      confidences[y * width + x] > threshold;
}

/// The highest point of the elbow and of the shoulder, as a judge sees them on the
/// outline of the athlete in the bottom of a dip.
///
/// The dip rule is judged by eye on the outline: the top of the upper arm where it
/// meets the shoulder must come down to the top of the elbow. At that moment the arm is
/// folded across the body, the shoulder is hidden behind it and pose models guess its
/// joint, often well inside the torso; the outline, though, stays sharp. So the
/// joints are used only for what they get right there: roughly where the elbow is
/// across the picture, which way the arm runs, and how long it is (measured on frames
/// where it is seen whole). The heights come from the outline:
///
/// * the elbow's highest point is the top of the outline above the elbow;
/// * the shoulder's is the point of the outline's top edge one upper arm along from
///   it, towards the body.
///
/// `null` when the outline does not show the arm: the mask missing the elbow, no top
/// edge near it, or the edge ending or breaking off before an upper arm's length.
({JointMark elbowTop, JointMark shoulderTop})? armTops({
  required PersonMask mask,
  required JointMark elbow,
  required JointMark shoulder,
  required double wristY,
  required double upperArmShortEdges,
}) {
  final pixelsPerShortEdge = math.min(mask.width, mask.height).toDouble();
  final arm = upperArmShortEdges * pixelsPerShortEdge;
  if (arm < 4) {
    return null;
  }
  final ex = (elbow.x * mask.width).round();
  final ey = (elbow.y * mask.height).round();
  final towardsBody = shoulder.x >= elbow.x ? 1 : -1;

  // The edge is looked for between an arm above the elbow and the hands, so neither
  // another person higher up nor the legs below are taken for it.
  final top = math.max(0, ey - arm.round());
  final bottom = math.min(
    mask.height - 1,
    math.max(ey + 2, (wristY * mask.height).round()),
  );
  int? edge(int x) {
    if (x < 0 || x >= mask.width) {
      return null;
    }
    for (var y = top; y <= bottom; y++) {
      if (mask.covers(x, y)) {
        return y;
      }
    }
    return null;
  }

  // The mask has to show the arm at the elbow: a frame where the segmenter lost it
  // would otherwise put the elbow's top on whatever lies behind.
  var seen = false;
  for (var y = math.max(0, ey - (arm * 0.25).round()); y <= ey + 2; y++) {
    for (var x = ex - 3; x <= ex + 3; x++) {
      if (mask.covers(x, y)) {
        seen = true;
        break;
      }
    }
    if (seen) break;
  }
  if (!seen) {
    return null;
  }

  // The elbow's own end of the arm: mostly away from the body, since towards it the
  // top edge is already the upper arm.
  int? elbowX;
  int? elbowY;
  final away = (arm * 0.3).round();
  final towards = (arm * 0.1).round();
  final from = towardsBody > 0 ? ex - away : ex - towards;
  final to = towardsBody > 0 ? ex + towards : ex + away;
  for (var x = from; x <= to; x++) {
    final y = edge(x);
    if (y != null && (elbowY == null || y < elbowY)) {
      elbowX = x;
      elbowY = y;
    }
  }
  if (elbowX == null || elbowY == null) {
    return null;
  }

  // An arm's top edge is smooth; a step of more than this between neighbouring
  // columns is the edge falling off the arm onto something else.
  final maximumStep = math.max(2, (arm * 0.15).round());
  var previous = elbowY;
  for (var x = elbowX; x >= 0 && x < mask.width; x += towardsBody) {
    final y = edge(x);
    if (y == null || (y - previous).abs() > maximumStep) {
      // The outline broke off: the arm is not whole in this mask.
      return null;
    }
    previous = y;
    final dx = (x - elbowX).toDouble(), dy = (y - elbowY).toDouble();
    if (math.sqrt(dx * dx + dy * dy) >= arm) {
      return (
        elbowTop: JointMark(elbowX / mask.width, elbowY / mask.height),
        shoulderTop: JointMark(x / mask.width, y / mask.height),
      );
    }
  }
  return null;
}
