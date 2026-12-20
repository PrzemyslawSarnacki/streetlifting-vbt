import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import '../../../core/constants/tracking_constants.dart';
import '../../tracking/data/circle_plate_detector.dart';
import '../../tracking/domain/analysis/gray_image.dart';
import '../../tracking/domain/analysis/tracked_point.dart';
import '../domain/live_ports.dart';

/// The offline rim search, on live frames, off the UI thread.
///
/// Only the brightness is needed, so only that is copied to the worker: the NV21 luma
/// plane as it is, or the BGRA pixels for iOS. The worker shrinks it to the rim search's
/// size, searches, and turns the candidates upright.
class IsolateLivePlateFinder implements LivePlateFinder {
  @override
  Future<List<PlateDetection>> find(LiveCameraFrame frame) {
    final lumaBytes = frame.format == LiveFrameFormat.nv21
        ? frame.height * frame.bytesPerRow
        : frame.bytes.length;
    final bytes = Uint8List.sublistView(
      frame.bytes,
      0,
      math.min(lumaBytes, frame.bytes.length),
    );
    final job = _Job(
      bytes: TransferableTypedData.fromList(<Uint8List>[bytes]),
      width: frame.width,
      height: frame.height,
      bytesPerRow: frame.bytesPerRow,
      isBgra: frame.format == LiveFrameFormat.bgra8888,
      rotation: frame.rotationDegrees,
    );
    return Isolate.run(() => _searchLive(job));
  }
}

class _Job {
  const _Job({
    required this.bytes,
    required this.width,
    required this.height,
    required this.bytesPerRow,
    required this.isBgra,
    required this.rotation,
  });

  final TransferableTypedData bytes;
  final int width;
  final int height;
  final int bytesPerRow;
  final bool isBgra;
  final int rotation;
}

List<PlateDetection> _searchLive(_Job job) {
  final bytes = job.bytes.materialize().asUint8List();
  final gray = shrinkLuma(
    bytes,
    width: job.width,
    height: job.height,
    bytesPerRow: job.bytesPerRow,
    isBgra: job.isBgra,
    shortEdge: PlateGeometry.rimAnalysisShortEdgePx,
  );
  return <PlateDetection>[
    for (final candidate in CirclePlateDetector.scanGray(gray).candidates)
      upright(candidate, job.rotation),
  ];
}

/// Box-averaged brightness of a camera buffer, with a short edge near [shortEdge].
GrayImage shrinkLuma(
  Uint8List bytes, {
  required int width,
  required int height,
  required int bytesPerRow,
  required bool isBgra,
  required int shortEdge,
}) {
  final factor = math.max(1, (math.min(width, height) / shortEdge).floor());
  final outWidth = width ~/ factor;
  final outHeight = height ~/ factor;
  final data = Float32List(outWidth * outHeight);
  final area = factor * factor;
  for (var y = 0; y < outHeight; y++) {
    for (var x = 0; x < outWidth; x++) {
      var sum = 0;
      for (var dy = 0; dy < factor; dy++) {
        final row = (y * factor + dy) * bytesPerRow;
        for (var dx = 0; dx < factor; dx++) {
          final column = x * factor + dx;
          if (isBgra) {
            final at = row + column * 4;
            sum +=
                (bytes[at] * 29 + bytes[at + 1] * 150 + bytes[at + 2] * 77) >>
                8;
          } else {
            sum += bytes[row + column];
          }
        }
      }
      data[y * outWidth + x] = sum / area;
    }
  }
  return GrayImage(width: outWidth, height: outHeight, data: data);
}

/// [candidate] found in the sensor's orientation, moved into the upright picture.
PlateDetection upright(PlateDetection candidate, int rotation) {
  final (x, y) = switch (rotation) {
    90 => (1 - candidate.centerY, candidate.centerX),
    180 => (1 - candidate.centerX, 1 - candidate.centerY),
    270 => (candidate.centerY, 1 - candidate.centerX),
    _ => (candidate.centerX, candidate.centerY),
  };
  return PlateDetection(
    centerX: x,
    centerY: y,
    radiusFraction: candidate.radiusFraction,
    confidence: candidate.confidence,
  );
}
