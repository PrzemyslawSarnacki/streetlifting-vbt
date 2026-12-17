import 'package:path/path.dart' as p;

import '../../../../core/constants/tracking_constants.dart';

/// A single vertex to paint onto the exported video.
///
/// Coordinates are **normalised 0..1**, origin top-left, matching the coordinate
/// system the analysis pipeline produces. Keeping them normalised means the exporter
/// does not need to know the video's pixel dimensions until it builds the filter, so
/// the same request works for a 720p and a 4K clip.
class OverlayPoint {
  const OverlayPoint({
    required this.x,
    required this.y,
    required this.timestampSeconds,
  });

  final double x;
  final double y;
  final double timestampSeconds;

  OverlayPoint clamp() => OverlayPoint(
    x: x.clamp(0.0, 1.0),
    y: y.clamp(0.0, 1.0),
    timestampSeconds: timestampSeconds < 0 ? 0 : timestampSeconds,
  );
}

/// A request to burn the tracked bar path into a copy of the clip.
class OverlayExportRequest {
  const OverlayExportRequest({
    required this.sourcePath,
    required this.outputPath,
    required this.points,
    required this.durationSeconds,
  });

  final String sourcePath;
  final String outputPath;

  /// Full path across all reps, in clip time.
  final List<OverlayPoint> points;

  /// Length of the clip; used to cap trail `enable` expressions so a malformed
  /// timestamp cannot produce a filter FFmpeg rejects.
  final double durationSeconds;

  /// Points reduced to a renderable count.
  ///
  /// The FFmpeg filter chain draws one box per point; a few thousand boxes makes the
  /// command string enormous and the encode crawl. [PathOverlayStyle.maximumPathPoints]
  /// is the cap, and sampling evenly keeps the *shape* of the path — which is what the
  /// viewer reads — rather than its sampling density.
  List<OverlayPoint> get renderablePoints {
    final valid = points
        .where((point) => point.timestampSeconds.isFinite)
        .map((point) => point.clamp())
        .toList(growable: false);
    if (valid.length <= PathOverlayStyle.maximumPathPoints) {
      return valid;
    }
    final stride = valid.length / PathOverlayStyle.maximumPathPoints;
    final sampled = <OverlayPoint>[];
    for (var index = 0; index < PathOverlayStyle.maximumPathPoints; index++) {
      sampled.add(valid[(index * stride).floor().clamp(0, valid.length - 1)]);
    }
    return sampled;
  }

  bool get isExportable =>
      points.isNotEmpty && durationSeconds > 0 && sourcePath.isNotEmpty;
}

/// Outcome of an overlay export.
class OverlayExportResult {
  const OverlayExportResult({
    required this.outputPath,
    required this.pointsDrawn,
    required this.backendName,
  });

  final String outputPath;
  final int pointsDrawn;
  final String backendName;
}

/// Contract for burning analysis overlays into a video file.
///
/// Separated from the exporter implementation for the same reason the pose estimator
/// is: the UI must be able to render a "not available in this build" state without
/// importing FFmpeg, and tests must be able to exercise the filter-string construction
/// without a device.
abstract interface class OverlayVideoExporter {
  String get backendName;

  bool get isAvailable;

  Future<OverlayExportResult> export(OverlayExportRequest request);
}

/// Builds the FFmpeg `-vf` filter expression for a set of overlay points.
///
/// ## How the trail is produced
///
/// Each point becomes a filled `drawbox` guarded by `enable='gte(t,T)'`. Nothing draws
/// before its timestamp, so at time *t* the visible boxes are exactly the path traced so
/// far. That yields an accumulating trail with a single filter — no compositing pass, no
/// second input, and the result plays correctly in any viewer.
///
/// `drawline` would be the obvious choice but is not available in the FFmpeg builds
/// shipped with `ffmpeg-kit-flutter`; overlapping boxes at full resolution are visually
/// indistinguishable from a stroke once the box size is set from the stroke width.
///
/// This is a pure function so the string can be asserted in a unit test — the part of
/// video export most likely to break silently.
String buildOverlayFilter({
  required List<OverlayPoint> points,
  required int width,
  required int height,
}) {
  if (points.isEmpty || width <= 0 || height <= 0) {
    return 'null';
  }

  // Scale the logical stroke width into video pixels so the overlay has the same
  // visual weight on a 720p analysis pass and a 4K export.
  final shortestEdge = width < height ? width : height;
  final boxSize = (PathOverlayStyle.strokeWidth / 360 * shortestEdge)
      .round()
      .clamp(2, 40);
  final half = boxSize ~/ 2;

  final filters = <String>[];
  for (final point in points) {
    final x = (point.x * width).round() - half;
    final y = (point.y * height).round() - half;
    final start = point.timestampSeconds.toStringAsFixed(3);
    filters.add(
      "drawbox=x=$x:y=$y:w=$boxSize:h=$boxSize"
      ":color=0xC9F24D@0.9:t=fill:enable='gte(t,$start)'",
    );
  }
  return filters.join(',');
}

/// Exporter that refuses to run, used when FFmpeg export is disabled.
///
/// Fails with a typed reason instead of throwing a raw platform error, so the UI can
/// explain *why* rather than showing a stack trace.
class UnavailableOverlayVideoExporter implements OverlayVideoExporter {
  const UnavailableOverlayVideoExporter();

  @override
  String get backendName => 'Disabled';

  @override
  bool get isAvailable => false;

  @override
  Future<OverlayExportResult> export(OverlayExportRequest request) async {
    throw const OverlayExportUnavailableException(
      'Overlay video export is turned off in this build.',
    );
  }
}

/// Path an overlay export should be written to.
///
/// Placed next to the source clip so exports live with their video and are removed by
/// the same "erase local data" path. The timestamp matters: exporting the same set twice
/// must not silently overwrite the first file, because the athlete may have shared it
/// already.
///
/// Pure and free of FFmpeg so the presentation layer can name the file without importing
/// the exporter implementation.
String overlayOutputPathFor(String sourcePath, DateTime now) {
  String two(int value) => value.toString().padLeft(2, '0');
  final stamp =
      '${now.year}${two(now.month)}${two(now.day)}'
      '-${two(now.hour)}${two(now.minute)}${two(now.second)}';
  return p.join(
    p.dirname(sourcePath),
    '${p.basenameWithoutExtension(sourcePath)}_overlay_$stamp.mp4',
  );
}

/// Thrown when overlay export cannot be performed.
class OverlayExportUnavailableException implements Exception {
  const OverlayExportUnavailableException(this.message);

  final String message;

  @override
  String toString() => message;
}
