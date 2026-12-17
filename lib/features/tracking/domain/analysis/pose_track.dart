import '../../../../core/constants/tracking_constants.dart';
import '../pose_estimator.dart';
import 'frame_geometry.dart';
import 'joint_angles.dart';

/// A 2D point in video-normalised space (`0..1` per axis, origin top-left).
class NormalisedPoint {
  const NormalisedPoint(this.x, this.y);

  final double x;
  final double y;

  static NormalisedPoint lerp(NormalisedPoint a, NormalisedPoint b, double t) {
    return NormalisedPoint(
      a.x + (b.x - a.x) * t,
      a.y + (b.y - a.y) * t,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is NormalisedPoint && other.x == x && other.y == y;

  @override
  int get hashCode => Object.hash(x, y);

  @override
  String toString() =>
      'NormalisedPoint(${x.toStringAsFixed(3)}, ${y.toStringAsFixed(3)})';
}

/// The skeleton and joint angles at one instant of a clip.
///
/// Only the joints the overlay draws are retained: shoulders, elbows, wrists,
/// hips, knees, ankles, heels and foot indices. That is what makes an arm line
/// (`shoulder → elbow → wrist`) drawable without keeping the whole pose model's
/// 33 landmarks alive for every frame.
class PoseSnapshot {
  const PoseSnapshot({
    required this.timestamp,
    required this.joints,
    required this.angles,
  });

  /// Position inside the **trimmed** clip, matching [Rep.startOffset] and the
  /// player's timeline.
  final Duration timestamp;

  /// Normalised joint positions keyed by [JointNames].
  final Map<String, NormalisedPoint> joints;

  final JointAngles angles;

  bool get isEmpty => joints.isEmpty;

  NormalisedPoint? joint(String name) => joints[name];

  /// Linearly interpolates two snapshots for smooth slow-motion playback.
  ///
  /// Angles are taken from the nearer snapshot rather than interpolated: an
  /// angle is not a linear quantity, and a 179°→1° wrap would otherwise sweep a
  /// limb through the athlete's body.
  static PoseSnapshot lerp(PoseSnapshot a, PoseSnapshot b, double t) {
    final names = <String>{...a.joints.keys, ...b.joints.keys};
    final joints = <String, NormalisedPoint>{};
    for (final name in names) {
      final from = a.joints[name];
      final to = b.joints[name];
      if (from != null && to != null) {
        joints[name] = NormalisedPoint.lerp(from, to, t);
      } else {
        final single = from ?? to;
        if (single != null) {
          joints[name] = single;
        }
      }
    }

    return PoseSnapshot(
      timestamp: a.timestamp,
      joints: Map<String, NormalisedPoint>.unmodifiable(joints),
      angles: t < 0.5 ? a.angles : b.angles,
    );
  }
}

/// A decimated, time-indexed pose track for one analysed clip.
///
/// Stored on [AnalysisResult] so the player can draw the skeleton (including the
/// arms) and the charts can plot joint angles without re-decoding the video or
/// re-running the pose model.
class PoseTrack {
  const PoseTrack(this.snapshots);

  /// A track with no frames.
  static const PoseTrack empty = PoseTrack(<PoseSnapshot>[]);

  final List<PoseSnapshot> snapshots;

  bool get isEmpty => snapshots.isEmpty;

  bool get isNotEmpty => snapshots.isNotEmpty;

  Duration get duration =>
      snapshots.isEmpty ? Duration.zero : snapshots.last.timestamp;

  /// The snapshot at [position], interpolating between neighbours when they are
  /// close enough in time.
  ///
  /// A gap longer than [PoseOverlayStyle.maximumInterpolationGapMs] returns the
  /// nearer snapshot instead of inventing a pose across missing frames.
  PoseSnapshot? at(Duration position) {
    if (snapshots.isEmpty) {
      return null;
    }
    if (snapshots.length == 1) {
      return snapshots.first;
    }
    if (position <= snapshots.first.timestamp) {
      return snapshots.first;
    }
    if (position >= snapshots.last.timestamp) {
      return snapshots.last;
    }

    // Binary search for the last snapshot at or before [position].
    var low = 0;
    var high = snapshots.length - 1;
    while (low <= high) {
      final mid = (low + high) >> 1;
      if (snapshots[mid].timestamp <= position) {
        low = mid + 1;
      } else {
        high = mid - 1;
      }
    }

    final beforeIndex = (low - 1).clamp(0, snapshots.length - 1);
    final afterIndex = low.clamp(0, snapshots.length - 1);
    final before = snapshots[beforeIndex];
    final after = snapshots[afterIndex];

    final gapMs = (after.timestamp - before.timestamp).inMilliseconds;
    if (gapMs <= 0) {
      return before;
    }
    if (gapMs > PoseOverlayStyle.maximumInterpolationGapMs) {
      final distanceBefore =
          (position - before.timestamp).inMilliseconds.abs();
      final distanceAfter = (after.timestamp - position).inMilliseconds.abs();
      return distanceAfter < distanceBefore ? after : before;
    }

    final spanMicros =
        (after.timestamp - before.timestamp).inMicroseconds;
    final offsetMicros = (position - before.timestamp).inMicroseconds;
    final t = (offsetMicros / spanMicros).clamp(0.0, 1.0);
    return PoseSnapshot.lerp(before, after, t);
  }

  /// Shifts every timestamp by [delta], dropping anything that ends up before
  /// the start of the clip.
  ///
  /// Used after auto-trim: rep offsets move with the window, and an overlay that
  /// did not move would draw a pose from the wrong moment.
  PoseTrack shiftedBy(Duration delta) {
    if (delta == Duration.zero || snapshots.isEmpty) {
      return this;
    }
    final shifted = <PoseSnapshot>[];
    for (final snapshot in snapshots) {
      final timestamp = snapshot.timestamp - delta;
      if (timestamp.isNegative) {
        continue;
      }
      shifted.add(
        PoseSnapshot(
          timestamp: timestamp,
          joints: snapshot.joints,
          angles: snapshot.angles,
        ),
      );
    }
    return PoseTrack(List<PoseSnapshot>.unmodifiable(shifted));
  }
}

/// Builds a [PoseTrack] from the poses collected during analysis.
abstract final class PoseTrackBuilder {
  /// Joints the skeleton overlay draws. Wrists/elbows make the arm lines
  /// possible; heels and foot indices complete the lower body.
  static const List<String> trackedJoints = <String>[
    JointNames.leftShoulder,
    JointNames.rightShoulder,
    JointNames.leftElbow,
    JointNames.rightElbow,
    JointNames.leftWrist,
    JointNames.rightWrist,
    JointNames.leftHip,
    JointNames.rightHip,
    JointNames.leftKnee,
    JointNames.rightKnee,
    JointNames.leftAnkle,
    JointNames.rightAnkle,
    JointNames.leftHeel,
    JointNames.rightHeel,
    JointNames.leftFootIndex,
    JointNames.rightFootIndex,
  ];

  /// Builds a decimated track whose timestamps are relative to [trimStart].
  ///
  /// Three stages, in order:
  ///
  /// 1. **Extract** the drawable joints per frame, dropping low-confidence ones.
  /// 2. **De-spike** each joint with a temporal median-of-three across the *full*
  ///    sequence. Pose models intermittently teleport a wrist or elbow for a single
  ///    frame during a deep dip or a fast pull; the median removes the spike while
  ///    leaving genuine motion intact. This runs before decimation so a spike cannot be
  ///    the sample that survives.
  /// 3. **Decimate** and recompute angles from the cleaned joints, so the numbers the
  ///    charts show describe the same positions the skeleton draws.
  static PoseTrack build({
    required List<PoseFrame> poses,
    required FrameGeometry geometry,
    required Duration trimStart,
    int maximumSnapshots = PoseOverlayStyle.maximumSnapshotCount,
  }) {
    if (poses.isEmpty || !geometry.isKnown) {
      return PoseTrack.empty;
    }

    final ordered = List<PoseFrame>.of(poses)
      ..sort((a, b) => a.timestamp.compareTo(b.timestamp));

    // Stage 1: extract drawable joints.
    final jointMaps = <Map<String, _JointSample>>[];
    for (final pose in ordered) {
      final joints = <String, _JointSample>{};
      for (final name in trackedJoints) {
        final joint = pose.jointNamed(name);
        if (joint == null || !joint.isReliable) {
          continue;
        }
        joints[name] = _JointSample(
          x: joint.x.clamp(0.0, 1.0),
          y: joint.y.clamp(0.0, 1.0),
          confidence: joint.confidence,
        );
      }
      jointMaps.add(joints);
    }

    // Stage 2: temporal median-of-three per joint.
    _despike(jointMaps);

    // Stage 3: decimate, then rebuild poses to recompute angles.
    final indices = _decimatedIndices(jointMaps.length, maximumSnapshots);
    final snapshots = <PoseSnapshot>[];
    for (final index in indices) {
      final joints = jointMaps[index];
      if (joints.isEmpty) {
        continue;
      }

      final poseJoints = <Joint>[
        for (final entry in joints.entries)
          Joint(
            name: entry.key,
            x: entry.value.x,
            y: entry.value.y,
            confidence: entry.value.confidence,
          ),
      ];

      final relative = ordered[index].timestamp - trimStart;
      snapshots.add(
        PoseSnapshot(
          timestamp: relative.isNegative ? Duration.zero : relative,
          joints: Map<String, NormalisedPoint>.unmodifiable(
            <String, NormalisedPoint>{
              for (final entry in joints.entries)
                entry.key: NormalisedPoint(entry.value.x, entry.value.y),
            },
          ),
          angles: JointAngleCalculator.compute(
            pose: PoseFrame(
              timestamp: ordered[index].timestamp,
              joints: poseJoints,
            ),
            geometry: geometry,
          ),
        ),
      );
    }

    if (snapshots.isEmpty) {
      return PoseTrack.empty;
    }
    return PoseTrack(List<PoseSnapshot>.unmodifiable(snapshots));
  }

  /// Replaces a joint's single-frame teleport with the median of its neighbours.
  ///
  /// Applied per joint and only where all three consecutive samples exist, so a real
  /// gap is left as a gap rather than being bridged with invented positions.
  static void _despike(List<Map<String, _JointSample>> frames) {
    if (frames.length < 3) {
      return;
    }
    for (final name in trackedJoints) {
      for (var index = 1; index < frames.length - 1; index++) {
        final previous = frames[index - 1][name];
        final current = frames[index][name];
        final next = frames[index + 1][name];
        if (previous == null || current == null || next == null) {
          continue;
        }
        frames[index][name] = _JointSample(
          x: _median3(previous.x, current.x, next.x),
          y: _median3(previous.y, current.y, next.y),
          confidence: current.confidence,
        );
      }
    }
  }

  static double _median3(double a, double b, double c) {
    if (a > b) {
      final swap = a;
      a = b;
      b = swap;
    }
    if (b > c) {
      b = c;
    }
    return a > b ? a : b;
  }

  /// Indices evenly spanning [length], capped at [maximum].
  static List<int> _decimatedIndices(int length, int maximum) {
    if (length <= 0) {
      return const <int>[];
    }
    if (maximum <= 1 || length <= maximum) {
      return List<int>.generate(length, (index) => index);
    }
    final step = (length - 1) / (maximum - 1);
    final result = <int>[];
    var last = -1;
    for (var index = 0; index < maximum; index++) {
      final source = (index * step).round().clamp(0, length - 1);
      if (source == last) {
        continue;
      }
      last = source;
      result.add(source);
    }
    return result;
  }
}

/// A joint sample retained during track construction.
class _JointSample {
  const _JointSample({
    required this.x,
    required this.y,
    required this.confidence,
  });

  final double x;
  final double y;
  final double confidence;
}
