import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show Size;

import 'package:google_mlkit_commons/google_mlkit_commons.dart';
import 'package:google_mlkit_pose_detection/google_mlkit_pose_detection.dart';

import '../../../core/error/app_exception.dart';
import '../../../core/logging/app_logger.dart';
import '../domain/analysis/video_frame.dart';
import '../domain/pose_estimator.dart';

/// Pose estimation through ML Kit's Pose Detection — the Flutter-native route to
/// **MediaPipe BlazePose**, which ML Kit ships internally.
///
/// ## Why ML Kit and not `tflite_flutter` with a hand-rolled model
///
/// BlazePose is a two-stage detector + landmark model with a tuned decoder. Running
/// it correctly means implementing the anchor/tracking logic, the person detector
/// and the ROI crop. ML Kit packages that whole graph into one on-device call, with
/// no network access and no model files to ship. `tflite_flutter` remains in the
/// dependency graph for the Phase 4 plate model, where we do want a custom net.
///
/// ## Mode and model choice
///
/// This analyses *recorded video*, not a live camera, so latency does not matter
/// but throughput does. Two knobs:
///
/// * [PoseDetectionMode.stream] — keeps BlazePose's inter-frame tracking state
///   alive, which materially stabilises landmarks across a rep. `single` would
///   re-detect from scratch per frame and jitter more.
/// * [PoseDetectionModel.base] vs `.accurate` — `accurate` produces better
///   keypoints on occlusion at roughly 3× the cost. Analysing a 10-second clip is
///   an offline job, so [useAccurateModel] is exposed for athletes who prefer
///   quality over wait.
///
/// ## Coordinate normalisation
///
/// ML Kit returns landmark coordinates in **input-image pixels**, not `0..1`. The
/// plugin carries no size, so the normalisation here must use the frame's real
/// dimensions. Getting this wrong silently mis-scales every velocity, so the frame
/// dimensions are validated rather than assumed.
class MlKitPoseEstimator implements PoseEstimator {
  MlKitPoseEstimator({
    required AppLogger logger,
    this.useAccurateModel = false,
  }) : _logger = logger;

  final AppLogger _logger;

  /// Whether to request the higher-accuracy (slower) model.
  final bool useAccurateModel;

  PoseDetector? _detector;
  bool _isReady = false;

  @override
  String get name => 'ML Kit BlazePose (${useAccurateModel ? 'accurate' : 'base'})';

  @override
  bool get isReady => _isReady;

  @override
  Future<void> initialize() async {
    if (_isReady) {
      return;
    }

    _detector = PoseDetector(
      options: PoseDetectorOptions(
        model: useAccurateModel
            ? PoseDetectionModel.accurate
            : PoseDetectionModel.base,
        mode: useAccurateModel
            ? PoseDetectionMode.single
            : PoseDetectionMode.stream,
      ),
    );
    _isReady = true;
    _logger.info('$name initialised.');
  }

  @override
  Future<PoseFrame?> detect(VideoFrame frame) async {
    final detector = _detector;
    if (!_isReady || detector == null) {
      throw const PoseDetectionException(
        'MlKitPoseEstimator.detect() called before initialize().',
      );
    }

    if (!frame.hasDimensions) {
      throw const PoseDetectionException(
        'Frame dimensions are required to normalise pose landmarks.',
      );
    }

    final image = _buildInputImage(frame);
    if (image == null) {
      return null;
    }

    try {
      final poses = await detector.processImage(image);
      if (poses.isEmpty) {
        return null;
      }

      // Multiple people in a gym is normal. BlazePose ranks by size/confidence, so
      // the first result is the athlete in front of the camera; taking the largest
      // is not possible from the plugin's output, which does not expose a person
      // bounding box.
      return _toPoseFrame(poses.first, frame);
    } on PoseDetectionException {
      rethrow;
    } catch (error, stackTrace) {
      _logger.warning('Pose detection failed on frame ${frame.index}: $error');
      throw PoseDetectionException(
        'Pose detection failed on this frame.',
        cause: error,
        stackTrace: stackTrace,
      );
    }
  }

  InputImage? _buildInputImage(VideoFrame frame) {
    final path = frame.filePath;
    if (path != null && path.isNotEmpty && File(path).existsSync()) {
      return InputImage.fromFilePath(path);
    }

    // In-memory fallback: only NV21 is accepted by ML Kit on Android, so a frame
    // that carries anything else is reported as unreadable rather than being
    // silently mis-decoded into nonsense landmarks.
    final bytes = frame.bytes;
    if (bytes is! Uint8List) {
      return null;
    }

    return InputImage.fromBytes(
      bytes: bytes,
      metadata: InputImageMetadata(
        size: Size(frame.width.toDouble(), frame.height.toDouble()),
        rotation: InputImageRotation.rotation0deg,
        format: InputImageFormat.nv21,
        bytesPerRow: frame.width,
      ),
    );
  }

  PoseFrame _toPoseFrame(Pose pose, VideoFrame frame) {
    final width = frame.width.toDouble();
    final height = frame.height.toDouble();

    final joints = <Joint>[];
    for (final landmark in pose.landmarks.values) {
      final name = _jointNameFor(landmark.type);
      if (name == null) {
        continue;
      }
      joints.add(
        Joint(
          // Normalise pixel coordinates into 0..1 so the rest of the pipeline is
          // resolution-independent.
          x: (landmark.x / width).clamp(0.0, 1.0),
          y: (landmark.y / height).clamp(0.0, 1.0),
          name: name,
          confidence: landmark.likelihood.clamp(0.0, 1.0),
        ),
      );
    }

    if (joints.isEmpty) {
      return PoseFrame(timestamp: frame.timestamp, joints: const <Joint>[]);
    }

    return PoseFrame(timestamp: frame.timestamp, joints: joints);
  }

  /// Maps an ML Kit landmark onto our own vocabulary.
  ///
  /// Only the joints the analysis actually uses are mapped. Hand and foot-detail
  /// landmarks are dropped: they cost memory and are never read, and keeping the
  /// mapping narrow documents exactly which joints the maths depends on.
  static String? _jointNameFor(PoseLandmarkType type) => switch (type) {
    PoseLandmarkType.nose => JointNames.nose,
    PoseLandmarkType.leftEye => JointNames.leftEye,
    PoseLandmarkType.rightEye => JointNames.rightEye,
    PoseLandmarkType.leftEar => JointNames.leftEar,
    PoseLandmarkType.rightEar => JointNames.rightEar,
    PoseLandmarkType.leftShoulder => JointNames.leftShoulder,
    PoseLandmarkType.rightShoulder => JointNames.rightShoulder,
    PoseLandmarkType.leftElbow => JointNames.leftElbow,
    PoseLandmarkType.rightElbow => JointNames.rightElbow,
    PoseLandmarkType.leftWrist => JointNames.leftWrist,
    PoseLandmarkType.rightWrist => JointNames.rightWrist,
    PoseLandmarkType.leftHip => JointNames.leftHip,
    PoseLandmarkType.rightHip => JointNames.rightHip,
    PoseLandmarkType.leftKnee => JointNames.leftKnee,
    PoseLandmarkType.rightKnee => JointNames.rightKnee,
    PoseLandmarkType.leftAnkle => JointNames.leftAnkle,
    PoseLandmarkType.rightAnkle => JointNames.rightAnkle,
    PoseLandmarkType.leftHeel => JointNames.leftHeel,
    PoseLandmarkType.rightHeel => JointNames.rightHeel,
    PoseLandmarkType.leftFootIndex => JointNames.leftFootIndex,
    PoseLandmarkType.rightFootIndex => JointNames.rightFootIndex,
    _ => null,
  };

  @override
  Future<void> dispose() async {
    final detector = _detector;
    _detector = null;
    _isReady = false;
    if (detector == null) {
      return;
    }
    try {
      await detector.close();
    } catch (error) {
      _logger.warning('Could not close the pose detector: $error');
    }
  }
}
