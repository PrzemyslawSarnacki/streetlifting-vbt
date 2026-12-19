import 'dart:typed_data';

import '../../tracking/domain/analysis/tracked_point.dart';
import '../../tracking/domain/pose_estimator.dart';
import 'judge_call.dart';

/// Pixel layout of a live camera frame.
enum LiveFrameFormat {
  /// Android: the luma plane, then interleaved chroma.
  nv21,

  /// iOS: four bytes a pixel.
  bgra8888,
}

/// One frame from the camera, as it came off the sensor.
///
/// The camera package stays out of the referee: this is all the pose model and the plate
/// search need.
class LiveCameraFrame {
  const LiveCameraFrame({
    required this.bytes,
    required this.width,
    required this.height,
    required this.bytesPerRow,
    required this.format,
    required this.rotationDegrees,
    required this.timestamp,
  });

  final Uint8List bytes;

  /// Size of the buffer, in the sensor's orientation.
  final int width;
  final int height;
  final int bytesPerRow;
  final LiveFrameFormat format;

  /// Clockwise rotation that makes the picture upright: 0, 90, 180 or 270.
  final int rotationDegrees;

  /// Time since judging started.
  final Duration timestamp;

  bool get isSideways => rotationDegrees == 90 || rotationDegrees == 270;

  /// Width and height of the upright picture.
  int get uprightWidth => isSideways ? height : width;
  int get uprightHeight => isSideways ? width : height;

  /// The unit live coordinates are measured in: the long side of the picture. Pose and
  /// plate both use it, so their distances compare.
  int get longSide => width > height ? width : height;
}

/// Finds the body in a live frame.
abstract interface class LivePoseEstimator {
  Future<void> initialize();

  /// The pose in isotropic coordinates (pixels over [LiveCameraFrame.longSide], y down,
  /// upright), or `null` when nobody was found.
  Future<PoseFrame?> detect(LiveCameraFrame frame);

  Future<void> dispose();
}

/// Looks for plate rims in a live frame.
abstract interface class LivePlateFinder {
  /// The candidates, normalised to the upright picture.
  Future<List<PlateDetection>> find(LiveCameraFrame frame);
}

/// Says the referee's calls out loud.
abstract interface class RefereeVoice {
  Future<void> initialize();
  Future<void> say(String text);
  Future<void> stop();
}

/// Where the referee's calls on a recording are kept: the athlete's VAR.
abstract interface class JudgeLogRepository {
  Future<JudgeLog?> forClip(String clipId);
  Future<void> save(JudgeLog log);
  Future<void> delete(String clipId);
}
