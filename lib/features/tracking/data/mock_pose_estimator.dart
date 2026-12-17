import 'dart:math' as math;

import '../../../core/error/app_exception.dart';
import '../domain/analysis/video_frame.dart';
import '../domain/pose_estimator.dart';

/// Deterministic, dependency-free [PoseEstimator].
///
/// Produces a believable synthetic squat cycle. Its purpose is to let the whole
/// pipeline (providers → screen → future analysis) run on any device and in CI
/// without native libraries, while remaining fully deterministic so tests and
/// golden files are stable.
class MockPoseEstimator implements PoseEstimator {
  MockPoseEstimator({this.cycle = const Duration(milliseconds: 1500)});

  /// Duration of one full down-up cycle.
  final Duration cycle;

  bool _isReady = false;

  @override
  String get name => 'Mock pose engine';

  @override
  bool get isReady => _isReady;

  @override
  Future<void> initialize() async {
    _isReady = true;
  }

  @override
  Future<PoseFrame?> detect(VideoFrame frame) async {
    if (!_isReady) {
      throw const PoseDetectionException(
        'MockPoseEstimator.detect() called before initialize().',
      );
    }

    final timestamp = frame.timestamp;

    // 0.0 = bottom of the squat, 1.0 = standing tall.
    final cycleMs = cycle.inMilliseconds;
    final phase = (timestamp.inMilliseconds % cycleMs) / cycleMs;
    final extension = (math.sin(phase * 2 * math.pi - math.pi / 2) + 1) / 2;

    final hipY = 0.50 + (1 - extension) * 0.16;
    final shoulderY = hipY - 0.18;
    final kneeY = 0.68;

    return PoseFrame(
      timestamp: timestamp,
      bodyScaleMeters: 0.55,
      joints: <Joint>[
        Joint(
          name: JointNames.leftShoulder,
          x: 0.455,
          y: shoulderY,
          confidence: 0.97,
        ),
        Joint(
          name: JointNames.rightShoulder,
          x: 0.545,
          y: shoulderY,
          confidence: 0.97,
        ),
        Joint(
          name: JointNames.leftElbow,
          x: 0.44,
          y: shoulderY + 0.09,
          confidence: 0.95,
        ),
        Joint(
          name: JointNames.rightElbow,
          x: 0.56,
          y: shoulderY + 0.09,
          confidence: 0.95,
        ),
        Joint(
          name: JointNames.leftWrist,
          x: 0.45,
          y: shoulderY + 0.04,
          confidence: 0.93,
        ),
        Joint(
          name: JointNames.rightWrist,
          x: 0.55,
          y: shoulderY + 0.04,
          confidence: 0.93,
        ),
        Joint(name: JointNames.leftHip, x: 0.46, y: hipY, confidence: 0.96),
        Joint(name: JointNames.rightHip, x: 0.54, y: hipY, confidence: 0.96),
        Joint(name: JointNames.leftKnee, x: 0.44, y: kneeY, confidence: 0.95),
        Joint(name: JointNames.rightKnee, x: 0.56, y: kneeY, confidence: 0.95),
        Joint(name: JointNames.leftAnkle, x: 0.44, y: 0.92, confidence: 0.94),
        Joint(name: JointNames.rightAnkle, x: 0.56, y: 0.92, confidence: 0.94),
      ],
    );
  }

  @override
  Future<void> dispose() async {
    _isReady = false;
  }
}
