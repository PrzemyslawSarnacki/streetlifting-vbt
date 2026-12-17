import '../../../core/constants/analysis_constants.dart';
import 'analysis/video_frame.dart';

/// Canonical joint names used across the tracking pipeline.
///
/// Deliberately our own vocabulary (snake_case strings) rather than ML Kit's or
/// MediaPipe's enums: the analysis layer must not break when the pose backend
/// changes.
abstract final class JointNames {
  // Head — used only for whole-body scale calibration, never for tracking.
  static const String nose = 'nose';
  static const String leftEye = 'left_eye';
  static const String rightEye = 'right_eye';
  static const String leftEar = 'left_ear';
  static const String rightEar = 'right_ear';

  static const String leftShoulder = 'left_shoulder';
  static const String rightShoulder = 'right_shoulder';
  static const String leftElbow = 'left_elbow';
  static const String rightElbow = 'right_elbow';
  static const String leftWrist = 'left_wrist';
  static const String rightWrist = 'right_wrist';
  static const String leftHip = 'left_hip';
  static const String rightHip = 'right_hip';
  static const String leftKnee = 'left_knee';
  static const String rightKnee = 'right_knee';
  static const String leftAnkle = 'left_ankle';
  static const String rightAnkle = 'right_ankle';

  // Feet — the lower bound of the body-height measurement.
  static const String leftHeel = 'left_heel';
  static const String rightHeel = 'right_heel';
  static const String leftFootIndex = 'left_foot_index';
  static const String rightFootIndex = 'right_foot_index';
}

/// A body landmark in normalised image space.
///
/// `(0,0)` is the top-left of the analysed frame and `(1,1)` the bottom-right,
/// so coordinates are resolution-independent.
class Joint {
  const Joint({
    required this.name,
    required this.x,
    required this.y,
    required this.confidence,
  });

  final String name;
  final double x;
  final double y;

  /// Backend confidence, 0..1.
  final double confidence;

  /// Whether the tracking math may trust this keypoint.
  bool get isReliable => confidence >= TrackingLimits.keypointConfidence;

  @override
  String toString() =>
      'Joint($name, ${x.toStringAsFixed(3)}, ${y.toStringAsFixed(3)}, '
      '${confidence.toStringAsFixed(2)})';
}

/// One analysed frame.
class PoseFrame {
  const PoseFrame({
    required this.timestamp,
    required this.joints,
    this.bodyScaleMeters,
  });

  /// Monotonic timestamp of the frame inside the clip.
  final Duration timestamp;

  final List<Joint> joints;

  /// Best estimate of the athlete's torso length in metres.
  ///
  /// Used to convert pixels to metres when no known-size object (barbell,
  /// plate) is visible. `null` when the backend cannot estimate it.
  final double? bodyScaleMeters;

  Joint? jointNamed(String name) {
    for (final joint in joints) {
      if (joint.name == name) {
        return joint;
      }
    }
    return null;
  }

  bool hasReliableJoint(String name) => jointNamed(name)?.isReliable ?? false;

  @override
  String toString() => 'PoseFrame($timestamp, ${joints.length} joints)';
}

/// On-device pose estimation contract.
///
/// Three implementations share this interface:
/// * `MockPoseEstimator` — deterministic, no native code, used for tests/dev.
/// * `MlKitPoseEstimator` — MediaPipe BlazePose through ML Kit's Pose API.
/// * test doubles for the pipeline.
///
/// Taking a [VideoFrame] rather than loose bytes/length arguments is deliberate:
/// the frame already carries its timestamp, dimensions and (optionally) a file
/// path, which is what a real backend needs. A backend that only wants pixels can
/// still read [VideoFrame.bytes].
///
/// Robustness requirement: implementations must be safe to call from a single
/// consumer in order and must release native resources in [dispose].
abstract interface class PoseEstimator {
  /// Human-readable backend name, shown in Settings and on the Track screen.
  String get name;

  bool get isReady;

  Future<void> initialize();

  /// Runs detection on a single frame.
  ///
  /// Returns `null` when no person is detected in the frame — an expected and
  /// non-fatal outcome (occlusion, athlete out of frame during setup).
  Future<PoseFrame?> detect(VideoFrame frame);

  Future<void> dispose();
}
