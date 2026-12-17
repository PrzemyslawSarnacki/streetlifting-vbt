import 'dart:math' as math;

import '../../../../core/constants/tracking_constants.dart';
import '../pose_estimator.dart';
import 'frame_geometry.dart';
import 'tracked_point.dart';
import 'video_frame.dart';

/// Everything a strategy may look at when deciding where the tracked point is.
///
/// A single parameter object rather than four positional arguments: strategies are
/// user-swappable and the set of inputs will grow (Phase 4 adds a learned plate
/// model with a probability map).
class TrackingContext {
  const TrackingContext({
    required this.frame,
    required this.geometry,
    this.pose,
    this.plate,
  });

  final VideoFrame frame;
  final FrameGeometry geometry;

  /// Pose for this frame, or `null` when no person was detected.
  final PoseFrame? pose;

  /// Plate for this frame, or `null` when nothing plate-like was found.
  final PlateDetection? plate;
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

/// Bias introduced by using the tracked point as a velocity proxy.
enum TrackingBias {
  /// The point *is* the load (a barbell plate). Velocity is bar velocity.
  load,

  /// The point is a body landmark standing in for the bar. Velocity tracks the
  /// athlete, which is what VBT cares about for bodyweight movements, but for
  /// barbell lifts it assumes the bar stays fixed relative to the body segment.
  body,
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

/// Tracks a detected plate's centre.
///
/// Stateless by design: temporal stability is the [HybridTrackedPointStrategy]'s
/// concern, so this strategy stays trivially testable and reusable.
class PlateTrackedPointStrategy implements TrackedPointStrategy {
  const PlateTrackedPointStrategy();

  @override
  String get name => 'plate';

  @override
  TrackedPoint? resolve(TrackingContext context) {
    final plate = context.plate;
    if (plate == null) {
      return null;
    }
    if (plate.radiusFraction < PlateGeometry.minimumRadiusFraction ||
        plate.radiusFraction > PlateGeometry.maximumRadiusFraction) {
      return null;
    }
    return TrackedPoint(
      x: plate.centerX,
      y: plate.centerY,
      confidence: plate.confidence,
      source: TrackedPointSource.plate,
    );
  }
}

/// Prefers a plate, falls back to body landmarks, and never blends the two.
///
/// ## The three problems this solves
///
/// 1. **False plate locks.** A red exit sign is a saturated blob. Requiring
///    [PlateGeometry.stabilityFrames] consecutive consistent detections *and*
///    proximity to the athlete's body removes almost all of them, because a
///    fixture does not move with the lifter.
///
/// 2. **Mid-rep occlusion.** The athlete's torso crosses the plate at the bottom
///    of a squat. Dropping the lock for those few frames would punch a hole in the
///    signal precisely where the turnaround is measured, so a loss is tolerated
///    for [PlateGeometry.lostFrameTolerance] frames.
///
/// 3. **Offset jumps.** A plate centre and a shoulder midpoint are different
///    points. Splicing them changes the signal's *baseline*, which the segmenter
///    would read as a very fast rep. The strategy therefore reports the source on
///    every sample and lets the signal builder split on change; a rep that spans a
///    switch is discarded rather than reported with a wrong velocity.
///
/// The result is that the app either measures the bar with a known-size object or
/// measures the athlete with landmarks — never an average of the two.
class HybridTrackedPointStrategy implements TrackedPointStrategy {
  HybridTrackedPointStrategy({
    required this.landmarks,
    this.plateStrategy = const PlateTrackedPointStrategy(),
    this.preferPlate = true,
    this.trustedPlate = false,
  });

  /// Body-landmark fallback.
  final LandmarkTrackedPointStrategy landmarks;

  final PlateTrackedPointStrategy plateStrategy;

  /// When false the plate is ignored entirely (bodyweight movements).
  final bool preferPlate;

  /// Skips the stability and proximity gates for a plate the athlete marked by hand.
  ///
  /// Those gates exist to reject *false positives from an untrusted detector*: a red exit
  /// sign is saturated and round, so it needs three consistent frames and a position near
  /// the athlete before it is believed. A plate the athlete drew a circle around has
  /// already been verified by a human, and the search is gated to that circle, so applying
  /// the gates only rejects the object they asked for — a fast concentric that moves
  /// further between frames than [PlateGeometry.stabilityRadiusTolerance] allows, for
  /// instance.
  final bool trustedPlate;

  int _stablePlateFrames = 0;
  PlateDetection? _lastPlate;
  bool _lockedToPlate = false;
  int _framesSincePlateLost = 0;

  /// Whether the tracker is currently measuring the bar rather than the athlete.
  bool get isTrackingPlate => _lockedToPlate;

  @override
  String get name =>
      'hybrid(plate:${preferPlate ? 'on' : 'off'}, ${landmarks.name})';

  /// Which bias the currently preferred point carries.
  TrackingBias get bias =>
      _lockedToPlate ? TrackingBias.load : TrackingBias.body;

  @override
  TrackedPoint? resolve(TrackingContext context) {
    final bodyPoint = landmarks.resolve(context);

    if (!preferPlate) {
      return bodyPoint;
    }

    final plate = context.plate;
    final platePoint = plate == null ? null : plateStrategy.resolve(context);

    if (platePoint == null) {
      // No plate this frame. Hold the lock briefly so an occlusion does not
      // fragment a rep, then release it.
      if (_lockedToPlate && _framesSincePlateLost + 1 <= PlateGeometry.lostFrameTolerance) {
        _framesSincePlateLost++;
        return null;
      }
      _releaseLock();
      return bodyPoint;
    }

    _framesSincePlateLost = 0;
    _stablePlateFrames = plate!.isSamePlateAs(_lastPlate)
        ? _stablePlateFrames + 1
        : 1;
    _lastPlate = plate;

    if (trustedPlate) {
      _lockedToPlate = true;
      // No stability discount either: the discount exists to express doubt about a
      // detection that has only just appeared, and there is no doubt about a plate the
      // athlete pointed at.
      return platePoint;
    }

    final isStable = _stablePlateFrames >= PlateGeometry.stabilityFrames;
    final isNearBody = _isNearBody(plate, bodyPoint, context.geometry);

    if (_lockedToPlate) {
      // Already locked: keep using the plate as long as it is still plausible.
      if (isNearBody) {
        return _withStabilityConfidence(platePoint);
      }
      _releaseLock();
      return bodyPoint;
    }

    if (!isStable || !isNearBody) {
      return bodyPoint;
    }

    _lockedToPlate = true;
    return _withStabilityConfidence(platePoint);
  }

  /// Downgrades confidence for a plate that has only just appeared.
  TrackedPoint _withStabilityConfidence(TrackedPoint platePoint) {
    final missing =
        PlateGeometry.stabilityFrames - _stablePlateFrames.clamp(
          0,
          PlateGeometry.stabilityFrames,
        );
    final confidence = (platePoint.confidence -
            missing * PlateGeometry.stabilityPenalty)
        .clamp(0.0, 1.0);
    return TrackedPoint(
      x: platePoint.x,
      y: platePoint.y,
      confidence: confidence,
      source: TrackedPointSource.plate,
    );
  }

  /// Whether the plate is plausibly attached to the athlete in shot.
  ///
  /// Skipped when there is no body point: an athlete out of frame does not
  /// invalidate a plate, but there is then nothing to compare against.
  bool _isNearBody(
    PlateDetection plate,
    TrackedPoint? bodyPoint,
    FrameGeometry geometry,
  ) {
    if (bodyPoint == null) {
      return true;
    }
    final distance = geometry.distance(
      plate.centerX,
      plate.centerY,
      bodyPoint.x,
      bodyPoint.y,
    );
    return distance <= PlateGeometry.maximumDistanceFromBody;
  }

  void _releaseLock() {
    _lockedToPlate = false;
    _framesSincePlateLost = 0;
    _stablePlateFrames = 0;
    _lastPlate = null;
  }

  /// Clears temporal state between clips.
  void reset() => _releaseLock();
}
