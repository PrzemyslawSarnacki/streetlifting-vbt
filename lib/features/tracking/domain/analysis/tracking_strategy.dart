import 'dart:math' as math;

import '../../../../core/constants/tracking_constants.dart';
import '../pose_estimator.dart';
import 'frame_geometry.dart';
import 'tracked_point.dart';

/// Everything a strategy may look at when deciding where the tracked point is.
///
/// A single parameter object rather than four positional arguments: strategies are
/// user-swappable and the set of inputs will grow (Phase 4 adds a learned plate
/// model with a probability map).
class TrackingContext {
  const TrackingContext({
    required this.geometry,
    this.pose,
  });

  final FrameGeometry geometry;

  /// Pose for this frame, or `null` when no person was detected.
  final PoseFrame? pose;
}

/// Where the tracked point comes from for one frame.
abstract interface class TrackedPointStrategy {
  /// Short name for diagnostics, e.g. `landmarks(shoulders,hips)`.
  String get name;

  /// Resolves the tracked point, or `null` when this frame cannot be measured.
  ///
  /// Returning `null` is a valid, expected answer — a frame where the athlete is
  /// fully occluded has no tracked point, and inventing one from a stale value
  /// would corrupt the velocity curve.
  TrackedPoint? resolve(TrackingContext context);
}

/// Tracks a bilateral body-landmark midpoint, with an ordered fallback chain.
///
/// ## Why a chain rather than one joint
///
/// Squats are filmed from the side, so the far shoulder is routinely hidden by the
/// near one, and a rack upright can hide both. A strategy bound to a single joint
/// produces a signal full of holes at exactly the moments that matter (the
/// turnaround). Walking a preference list keeps coverage high without ever
/// inventing a position.
///
/// The midpoint of a bilateral pair is used rather than one side because a single
/// side-pose keypoint inherits the projection error of that side; averaging halves
/// it and tolerates one limb being lost.
class LandmarkTrackedPointStrategy implements TrackedPointStrategy {
  const LandmarkTrackedPointStrategy({
    required this.preference,
    this.minimumLikelihood = LandmarkTracking.minimumLikelihood,
  });

  /// Sources to try, most preferred first.
  final List<TrackedPointSource> preference;

  /// Minimum per-landmark likelihood for a source to be used.
  final double minimumLikelihood;

  /// Torso-first chain: the default for barbell squats and dips.
  ///
  /// Deliberately **shoulders then hips only**. The wrists used to be a third fallback,
  /// but in a deep dip or at the bottom of a squat the shoulders and hips both drop out
  /// of confidence for a few frames — and the wrist was then tracked instead. That is an
  /// *arm*, not the load, and it moves on a different path, so the app reported a velocity
  /// for a limb and the marker visibly jumped onto the arm. Losing the frame (which the
  /// signal builder bridges) is far better than measuring the wrong body part.
  static const LandmarkTrackedPointStrategy torsoFirst =
      LandmarkTrackedPointStrategy(
        preference: <TrackedPointSource>[
          TrackedPointSource.shoulders,
          TrackedPointSource.hips,
        ],
      );

  /// Hip-first chain: for movements where the shoulders are wrapped around a
  /// bench or blocked by equipment.
  static const LandmarkTrackedPointStrategy hipsFirst =
      LandmarkTrackedPointStrategy(
        preference: <TrackedPointSource>[
          TrackedPointSource.hips,
          TrackedPointSource.shoulders,
          TrackedPointSource.wrists,
        ],
      );

  /// Wrist-first chain: for movements where the load is held in the hands.
  ///
  /// On a bench press the bar is in the hands and the torso is pinned to the bench,
  /// so the wrists are the *only* landmark that reliably follows the bar. Hips are
  /// actively wrong here — a leg drive lifts them an inch, which a hip-tracking
  /// profile happily reports as bar travel.
  static const LandmarkTrackedPointStrategy wristsFirst =
      LandmarkTrackedPointStrategy(
        preference: <TrackedPointSource>[
          TrackedPointSource.wrists,
          TrackedPointSource.elbows,
          TrackedPointSource.shoulders,
        ],
      );

  /// Elbow-first chain: the upper-arm reference, used when the elbows are the most
  /// visible joints in frame.
  ///
  /// Note that depth judging does not depend on this: `UpperArmDepthJudge` reads the
  /// elbow and shoulder landmarks straight from the pose regardless of which point the
  /// velocity signal follows. A dip therefore tracks its plate for velocity while still
  /// judging depth at the elbow.
  static const LandmarkTrackedPointStrategy elbowsFirst =
      LandmarkTrackedPointStrategy(
        preference: <TrackedPointSource>[
          TrackedPointSource.elbows,
          TrackedPointSource.shoulders,
          TrackedPointSource.wrists,
        ],
      );

  @override
  String get name =>
      'landmarks(${preference.map((source) => source.name).join(',')})';

  @override
  TrackedPoint? resolve(TrackingContext context) {
    final pose = context.pose;
    if (pose == null) {
      return null;
    }

    for (final source in preference) {
      final point = _fromLandmarks(pose, source, context.geometry);
      if (point != null) {
        return point;
      }
    }
    return null;
  }

  TrackedPoint? _fromLandmarks(
    PoseFrame pose,
    TrackedPointSource source,
    FrameGeometry geometry,
  ) {
    // Captured as nullable locals so the compiler can promote them: `leftOk` would
    // otherwise be an opaque boolean and `left.x` would not be safe.
    final (leftName, rightName) = _jointsFor(source);
    final rawLeft = pose.jointNamed(leftName);
    final rawRight = pose.jointNamed(rightName);

    final left = rawLeft != null && rawLeft.confidence >= minimumLikelihood
        ? rawLeft
        : null;
    final right = rawRight != null && rawRight.confidence >= minimumLikelihood
        ? rawRight
        : null;

    if (left == null && right == null) {
      return null;
    }

    // One reliable side is enough, at reduced confidence, because a side-view
    // squat legitimately loses the far side to self-occlusion.
    final confidence = left != null && right != null
        ? math.min(left.confidence, right.confidence) *
              LandmarkTracking.bilateralAverageConfidenceFactor
        : (left ?? right)!.confidence * 0.7;

    final x = left != null && right != null
        ? (left.x + right.x) / 2
        : (left ?? right)!.x;
    final y = left != null && right != null
        ? (left.y + right.y) / 2
        : (left ?? right)!.y;

    return TrackedPoint(
      x: x,
      y: y,
      confidence: confidence.clamp(0.0, 1.0),
      source: source,
    );
  }

  static (String left, String right) _jointsFor(TrackedPointSource source) =>
      switch (source) {
        TrackedPointSource.shoulders => (
          JointNames.leftShoulder,
          JointNames.rightShoulder,
        ),
        TrackedPointSource.hips => (JointNames.leftHip, JointNames.rightHip),
        TrackedPointSource.wrists => (
          JointNames.leftWrist,
          JointNames.rightWrist,
        ),
        TrackedPointSource.elbows => (
          JointNames.leftElbow,
          JointNames.rightElbow,
        ),
        // A plate has no landmark equivalent; the chain skips it.
        TrackedPointSource.plate => (
          JointNames.leftShoulder,
          JointNames.rightShoulder,
        ),
      };
}
