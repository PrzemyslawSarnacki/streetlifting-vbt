import 'dart:math' as math;

import '../../../../core/constants/tracking_constants.dart';
import 'camera_motion.dart';
import 'frame_geometry.dart';
import 'plate_perspective.dart';
import 'plate_region.dart';
import 'tracked_point.dart';

/// One frame's input to [PlateTrackBuilder].
class PlateTrackFrame {
  const PlateTrackFrame({
    required this.timestamp,
    required this.candidates,
    this.camera = CameraOffset.zero,
  });

  final Duration timestamp;
  final List<PlateDetection> candidates;
  final CameraOffset camera;
}

/// The same circle followed through the clip.
class PlateTrack {
  const PlateTrack({
    required this.detections,
    required this.travelInRadii,
    required this.score,
    required this.perspective,
  });

  /// One entry per frame; `null` where the plate was not seen.
  final List<PlateDetection?> detections;

  /// Vertical range covered, in plate radii. A 450 mm plate on a dip travels ~1.5.
  final double travelInRadii;

  final double score;

  /// Apparent plate size against image height, for converting pixels to metres.
  final PlatePerspective perspective;

  int get detectedCount => detections.where((item) => item != null).length;

  double get coverage =>
      detections.isEmpty ? 0 : detectedCount / detections.length;
}

/// Decides which of the circles found in each frame is the plate being lifted.
///
/// Looking at the whole clip at once makes an unreliable per-frame question easy:
///
/// 1. Candidates are linked into paths that a real plate could follow — limited speed,
///    nearly constant size — by dynamic programming, so a frame where the plate ranked
///    fifth still contributes the right circle.
/// 2. Paths are ranked by how well their rim was seen **and how far they travelled
///    vertically**. Plates on a rack, ceiling lights and machine pads score zero on the
///    second part no matter how round they are.
abstract final class PlateTrackBuilder {
  /// The best moving circle, or `null` when nothing plate-like moved.
  ///
  /// With [region] set, only a path that passes through the circle the athlete drew is
  /// accepted — at any point of the clip, because the marker does not say which frame it
  /// was drawn on.
  static PlateTrack? build(
    List<PlateTrackFrame> frames, {
    required FrameGeometry geometry,
    PlateRegion? region,
  }) {
    final tracks = candidates(frames, geometry: geometry, region: region);
    return tracks.isEmpty ? null : tracks.first;
  }

  /// Every acceptable path, best first.
  static List<PlateTrack> candidates(
    List<PlateTrackFrame> frames, {
    required FrameGeometry geometry,
    PlateRegion? region,
  }) {
    if (frames.length < 3 || !geometry.isKnown) {
      return const <PlateTrack>[];
    }
    final nodes = <List<_Node>>[
      for (final frame in frames)
        <_Node>[
          for (final plate in frame.candidates)
            _Node(
              plate,
              geometry.horizontal(plate.centerX) - frame.camera.dx,
              geometry.vertical(plate.centerY) - frame.camera.dy,
            ),
        ],
    ];

    _discountScenery(frames, nodes);

    final tracks = <PlateTrack>[];
    for (var pass = 0; pass < PlateGeometry.maximumTrackCandidates; pass++) {
      final rough = _bestPath(frames, nodes);
      if (rough.length < 3) {
        break;
      }
      // First pass: what does this object look like? Second pass: where is it, now that
      // its size at every height is known? Knowing the size is what stops the path
      // borrowing a hip or a machine part while the plate is briefly hidden.
      final centre = geometry.vertical(0.5);
      final size = _fit(rough, centre);
      var path = _bestPath(frames, nodes, size: size);
      if (path.length < 3) {
        path = rough;
      }
      final track = _toTrack(frames.length, path, _fit(path, centre));
      _suppress(nodes, rough);
      _suppress(nodes, path);

      if (region != null && !_passesThrough(path, region, geometry)) {
        continue;
      }
      if (region == null &&
          (track.travelInRadii < PlateGeometry.minimumTrackTravelRadii ||
              track.coverage < PlateGeometry.minimumTrackCoverage)) {
        continue;
      }
      tracks.add(track);
    }
    tracks.sort((a, b) => b.score.compareTo(a.score));
    return tracks;
  }

  /// Lowers the evidence of circles that stay in the same spot for seconds at a time.
  ///
  /// A rounded machine leg is seen in the same place in nearly every frame. Without this
  /// a path could ride the plate down, hop onto the machine and wait there for the set to
  /// finish, because staying still is the cheapest link there is.
  ///
  /// Measured in a window around each frame rather than over the clip, so it still works
  /// when the phone was moved halfway through.
  static void _discountScenery(
    List<PlateTrackFrame> frames,
    List<List<_Node>> nodes,
  ) {
    const cell = 0.02;
    final seconds = (frames.last.timestamp - frames.first.timestamp).inMicroseconds /
        Duration.microsecondsPerSecond;
    final half = seconds <= 0
        ? nodes.length
        : (PlateGeometry.sceneryWindowSeconds * (nodes.length - 1) / seconds).round();
    (int, int, int) key(_Node node) => (
      (node.x / cell).floor(),
      (node.y / cell).floor(),
      (math.log(node.plate.radiusFraction) / 0.10).floor(),
    );
    final framesByCell = <(int, int, int), Set<int>>{};
    for (var t = 0; t < nodes.length; t++) {
      for (final node in nodes[t]) {
        (framesByCell[key(node)] ??= <int>{}).add(t);
      }
    }
    for (var t = 0; t < nodes.length; t++) {
      // Near the ends the window slides inwards instead of shrinking, so a hold at the
      // start of a clip is not mistaken for scenery.
      final from = math.max(0, math.min(t - half, nodes.length - 1 - 2 * half));
      final to = math.min(nodes.length - 1, math.max(t + half, 2 * half));
      for (final node in nodes[t]) {
        final (kx, ky, kr) = key(node);
        final seen = <int>{};
        for (var dx = -1; dx <= 1; dx++) {
          for (var dy = -1; dy <= 1; dy++) {
            for (var dr = -1; dr <= 1; dr++) {
              for (final frame
                  in framesByCell[(kx + dx, ky + dy, kr + dr)] ?? const <int>{}) {
                if (frame >= from && frame <= to) {
                  seen.add(frame);
                }
              }
            }
          }
        }
        final share = seen.length / (to - from + 1);
        final excess = ((share - PlateGeometry.sceneryShareStart) /
                (PlateGeometry.sceneryShareFull - PlateGeometry.sceneryShareStart))
            .clamp(0.0, 1.0);
        node.evidence =
            node.plate.confidence - excess * PlateGeometry.sceneryPenalty;
      }
    }
  }

  /// Highest-scoring chain of nodes (frame index, node).
  ///
  /// With [size] known, circles of the wrong size are ignored and the plate may stay
  /// hidden for longer.
  static List<(int, _Node)> _bestPath(
    List<PlateTrackFrame> frames,
    List<List<_Node>> nodes, {
    PlatePerspective? size,
  }) {
    final longestGap = size == null
        ? PlateGeometry.maximumTrackGapFrames
        : PlateGeometry.maximumRelinkGapFrames;
    _Node? bestEnd;
    var bestEndFrame = 0;
    for (var t = 0; t < nodes.length; t++) {
      for (final node in nodes[t]) {
        node.total = 0;
        node.previous = null;
        node.usable = !node.used;
        var sizeCost = 0.0;
        if (size != null) {
          final error = math
              .log(node.plate.radiusFraction / size.radiusAt(node.y))
              .abs();
          node.usable = node.usable && error <= PlateGeometry.trackSizeTolerance;
          sizeCost = 0.5 * error;
        }
        if (!node.usable) {
          continue;
        }
        for (
          var gap = 1;
          gap <= longestGap && t - gap >= 0;
          gap++
        ) {
          final seconds =
              (frames[t].timestamp - frames[t - gap].timestamp).inMicroseconds /
              Duration.microsecondsPerSecond;
          for (final other in nodes[t - gap]) {
            if (!other.usable || other.total <= node.total) {
              continue;
            }
            final cost = _linkCost(other, node, seconds);
            if (cost == null) {
              continue;
            }
            final value = other.total - cost - 0.03 * (gap - 1);
            if (value > node.total) {
              node.total = value;
              node.previous = other;
              node.previousFrame = t - gap;
            }
          }
        }
        node.total +=
            node.evidence -
            (size == null
                ? PlateGeometry.trackConfidenceBias
                : PlateGeometry.knownSizeConfidenceBias) -
            sizeCost;
        if (bestEnd == null || node.total > bestEnd.total) {
          bestEnd = node;
          bestEndFrame = t;
        }
      }
    }

    final path = <(int, _Node)>[];
    var cursor = bestEnd;
    var frame = bestEndFrame;
    while (cursor != null) {
      path.add((frame, cursor));
      frame = cursor.previousFrame;
      cursor = cursor.previous;
    }
    return path.reversed.toList();
  }

  /// Cost of calling two circles the same plate, or `null` when physically impossible.
  static double? _linkCost(_Node a, _Node b, double seconds) {
    final radius = (a.plate.radiusFraction + b.plate.radiusFraction) / 2;
    final distance =
        math.sqrt(math.pow(a.x - b.x, 2) + math.pow(a.y - b.y, 2)) / radius;
    final reach = math.min(
      PlateGeometry.maximumTrackSpeedRadii * seconds + 0.12,
      PlateGeometry.maximumTrackJumpRadii,
    );
    if (distance > reach) {
      return null;
    }
    final growth =
        math.log(b.plate.radiusFraction / a.plate.radiusFraction).abs();
    if (growth > PlateGeometry.maximumTrackGrowth) {
      return null;
    }
    return 0.4 * distance * distance + 3.0 * growth;
  }

  static PlatePerspective _fit(List<(int, _Node)> path, double centreY) =>
      PlatePerspective.fit(<(double, double)>[
        for (final (_, node) in path) (node.y, node.plate.radiusFraction),
      ], centreY: centreY);

  static PlateTrack _toTrack(
    int length,
    List<(int, _Node)> path,
    PlatePerspective perspective,
  ) {
    final detections = List<PlateDetection?>.filled(length, null);
    final heights = <double>[];
    final radii = <double>[];
    for (final (frame, node) in path) {
      // Rim support is low for a half-hidden plate even when the path proves it is the
      // plate, so belonging to the path is what earns the confidence.
      detections[frame] = PlateDetection(
        centerX: node.plate.centerX,
        centerY: node.plate.centerY,
        radiusFraction: node.plate.radiusFraction,
        confidence: (0.6 + 0.7 * node.plate.confidence).clamp(
          0.0,
          PlateGeometry.confidentDetectionScore,
        ),
      );
      heights.add(node.y);
      radii.add(node.plate.radiusFraction);
    }
    heights.sort();
    radii.sort();
    double at(List<double> sorted, double f) =>
        sorted[((sorted.length - 1) * f).round()];
    final travel = (at(heights, 0.97) - at(heights, 0.03)) / at(radii, 0.5);
    final movement = (travel / PlateGeometry.fullTrackTravelRadii).clamp(0.0, 1.0);
    return PlateTrack(
      detections: detections,
      travelInRadii: travel,
      score: path.last.$2.total * movement,
      perspective: perspective,
    );
  }

  /// Removes a path and its near-duplicates so the next pass finds a different object.
  static void _suppress(List<List<_Node>> nodes, List<(int, _Node)> path) {
    for (final (frame, node) in path) {
      for (final other in nodes[frame]) {
        final distance = math.sqrt(
          math.pow(other.x - node.x, 2) + math.pow(other.y - node.y, 2),
        );
        if (distance < 0.15 * node.plate.radiusFraction &&
            (other.plate.radiusFraction / node.plate.radiusFraction - 1).abs() <
                0.15) {
          other.used = true;
        }
      }
    }
  }

  static bool _passesThrough(
    List<(int, _Node)> path,
    PlateRegion region,
    FrameGeometry geometry,
  ) {
    for (final (_, node) in path) {
      final ratio = node.plate.radiusFraction / region.radiusFraction;
      // People draw generously, so the plate may be much smaller than the circle.
      if (ratio > 0.33 &&
          ratio < 1.5 &&
          region.contains(
            node.plate.centerX,
            node.plate.centerY,
            aspectRatio: geometry.aspectRatio,
          )) {
        return true;
      }
    }
    return false;
  }
}

class _Node {
  _Node(this.plate, this.x, this.y);

  final PlateDetection plate;

  /// Camera-corrected centre in short-edge units.
  final double x;
  final double y;

  /// Rim support after the scenery discount.
  double evidence = 0;

  double total = 0;
  _Node? previous;
  int previousFrame = 0;
  bool used = false;
  bool usable = true;
}
