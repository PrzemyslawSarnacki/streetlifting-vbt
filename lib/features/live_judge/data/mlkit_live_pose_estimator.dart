import 'dart:ui' show Size;

import 'package:google_mlkit_pose_detection/google_mlkit_pose_detection.dart';

import '../../../core/logging/app_logger.dart';
import '../../tracking/domain/pose_estimator.dart';
import '../domain/live_ports.dart';

/// ML Kit pose detection on camera frames, for the live referee.
///
/// * **Stream mode**: the model keeps tracking the athlete between frames, which is both
///   faster and steadier than finding them afresh each time.
/// * **The camera's own buffer**: NV21 or BGRA goes to ML Kit as it is, with the rotation
///   that makes it upright, so no frame is converted or copied in Dart.
/// * **Model**: `accurate` by default. The base model loses the upper arm or thigh at the
///   bottom of a rep, which is exactly where depth is judged; [fast] trades that for speed.
class MlKitLivePoseEstimator implements LivePoseEstimator {
  MlKitLivePoseEstimator({required AppLogger logger, this.fast = false})
    : _logger = logger;

  final AppLogger _logger;
  final bool fast;
  PoseDetector? _detector;

  @override
  Future<void> initialize() async {
    _detector ??= PoseDetector(
      options: PoseDetectorOptions(
        model: fast ? PoseDetectionModel.base : PoseDetectionModel.accurate,
        mode: PoseDetectionMode.stream,
      ),
    );
  }

  @override
  Future<PoseFrame?> detect(LiveCameraFrame frame) async {
    final detector = _detector;
    if (detector == null) {
      return null;
    }
    final image = InputImage.fromBytes(
      bytes: frame.bytes,
      metadata: InputImageMetadata(
        size: Size(frame.width.toDouble(), frame.height.toDouble()),
        rotation:
            InputImageRotationValue.fromRawValue(frame.rotationDegrees) ??
            InputImageRotation.rotation0deg,
        format: frame.format == LiveFrameFormat.nv21
            ? InputImageFormat.nv21
            : InputImageFormat.bgra8888,
        bytesPerRow: frame.bytesPerRow,
      ),
    );
    final List<Pose> poses;
    try {
      poses = await detector.processImage(image);
    } on Object catch (error) {
      _logger.warning('Live pose detection failed: $error');
      return null;
    }
    if (poses.isEmpty) {
      return null;
    }
    // Landmarks come in pixels of the upright picture. Both axes are divided by the same
    // length, so angles stay true.
    final unit = frame.longSide.toDouble();
    return PoseFrame(
      timestamp: frame.timestamp,
      joints: <Joint>[
        for (final landmark in poses.first.landmarks.values)
          if (_names[landmark.type] case final name?)
            Joint(
              name: name,
              x: landmark.x / unit,
              y: landmark.y / unit,
              confidence: landmark.likelihood.clamp(0.0, 1.0),
            ),
      ],
    );
  }

  static const Map<PoseLandmarkType, String> _names =
      <PoseLandmarkType, String>{
        PoseLandmarkType.nose: JointNames.nose,
        PoseLandmarkType.leftShoulder: JointNames.leftShoulder,
        PoseLandmarkType.rightShoulder: JointNames.rightShoulder,
        PoseLandmarkType.leftElbow: JointNames.leftElbow,
        PoseLandmarkType.rightElbow: JointNames.rightElbow,
        PoseLandmarkType.leftWrist: JointNames.leftWrist,
        PoseLandmarkType.rightWrist: JointNames.rightWrist,
        PoseLandmarkType.leftHip: JointNames.leftHip,
        PoseLandmarkType.rightHip: JointNames.rightHip,
        PoseLandmarkType.leftKnee: JointNames.leftKnee,
        PoseLandmarkType.rightKnee: JointNames.rightKnee,
        PoseLandmarkType.leftAnkle: JointNames.leftAnkle,
        PoseLandmarkType.rightAnkle: JointNames.rightAnkle,
      };

  @override
  Future<void> dispose() async {
    final detector = _detector;
    _detector = null;
    try {
      await detector?.close();
    } on Object catch (error) {
      _logger.warning('Could not close the live pose detector: $error');
    }
  }
}
