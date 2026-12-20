import 'dart:math' as math;

import '../pose_estimator.dart';
import 'depth_judge.dart';
import 'pose_track.dart';

/// The two surfaces the squat rule compares, for any frame of the video: the hip
/// crease and the top of the knee, placed as [HipCreaseDepthJudge] places them.
///
/// Positions are fractions of the upright frame, like the pose track's. The thigh is
/// measured once over the whole clip (its longer, flat-to-camera length), as the judge
/// does, so the marks do not shrink when the thigh points at the camera.
class LiveSquatMarks {
  LiveSquatMarks._(this._thighShortEdges, this._aspectRatio);

  /// `null` when the thigh was never seen.
  static LiveSquatMarks? of(PoseTrack track, {required double aspectRatio}) {
    final lengths = <double>[];
    final sx = aspectRatio >= 1 ? aspectRatio : 1.0;
    final sy = aspectRatio >= 1 ? 1.0 : 1 / aspectRatio;
    for (final snapshot in track.snapshots) {
      for (final (hip, knee) in _sides) {
        final h = snapshot.joint(hip), k = snapshot.joint(knee);
        if (h == null || k == null) continue;
        final dx = (h.x - k.x) * sx, dy = (h.y - k.y) * sy;
        lengths.add(math.sqrt(dx * dx + dy * dy));
      }
    }
    if (lengths.length < 5) {
      return null;
    }
    lengths.sort();
    return LiveSquatMarks._(
      lengths[(lengths.length * 0.75).floor().clamp(0, lengths.length - 1)],
      aspectRatio,
    );
  }

  final double _thighShortEdges;
  final double _aspectRatio;

  /// The crease and the top of the knee in [snapshot]; `null` when no side shows both
  /// a hip and a knee. Both sides are averaged when both were seen, as the judge does
  /// (the track keeps only joints that were seen). [heightInThighs] is how far the
  /// crease is above the top of the knee, in thigh lengths: negative below it.
  ({
    NormalisedPoint crease,
    NormalisedPoint kneeTop,
    bool below,
    double heightInThighs,
  })?
  at(PoseSnapshot snapshot) {
    var count = 0;
    var hx = 0.0, hy = 0.0, kx = 0.0, ky = 0.0;
    for (final (hip, knee) in _sides) {
      final h = snapshot.joint(hip), k = snapshot.joint(knee);
      if (h == null || k == null) continue;
      count++;
      hx += h.x;
      hy += h.y;
      kx += k.x;
      ky += k.y;
    }
    if (count == 0) {
      return null;
    }
    // Height of the frame in short edges: the offsets are shares of the thigh.
    final ySpan = _aspectRatio >= 1 ? 1.0 : 1 / _aspectRatio;
    final crease = NormalisedPoint(
      hx / count,
      hy / count -
          _thighShortEdges * HipCreaseDepthJudge.creaseAboveHip / ySpan,
    );
    final kneeTop = NormalisedPoint(
      kx / count,
      ky / count -
          _thighShortEdges * HipCreaseDepthJudge.kneeTopAboveKnee / ySpan,
    );
    return (
      crease: crease,
      kneeTop: kneeTop,
      below: crease.y > kneeTop.y,
      heightInThighs: (kneeTop.y - crease.y) * ySpan / _thighShortEdges,
    );
  }

  static const List<(String, String)> _sides = <(String, String)>[
    (JointNames.leftHip, JointNames.leftKnee),
    (JointNames.rightHip, JointNames.rightKnee),
  ];
}
