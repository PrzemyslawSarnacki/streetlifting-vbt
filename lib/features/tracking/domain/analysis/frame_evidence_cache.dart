import '../pose_estimator.dart';
import 'tracked_point.dart';

/// What one pass over a clip found in each frame, kept for the next pass.
///
/// The quick pass that finds the reps looks at every other frame of the set; the
/// analysis that follows needs all of them. Frames are recognised by their pixels
/// ([FrameGlance.fingerprint]) rather than by time, so a frame is only reused when it is
/// exactly the same picture, whatever rounding the decoder did.
class FrameEvidenceCache {
  FrameEvidenceCache({required this.clipId});

  /// The clip the frames belong to.
  final String clipId;

  final Map<int, CachedFrame> _frames = <int, CachedFrame>{};

  /// Frames held.
  int get length => _frames.length;

  bool get isEmpty => _frames.isEmpty;

  /// Frames reused by the last pass that read from this cache.
  int reused = 0;

  void store(int fingerprint, CachedFrame frame) => _frames[fingerprint] = frame;

  CachedFrame? lookup(int fingerprint) => _frames[fingerprint];
}

/// One frame's pose and plate candidates.
class CachedFrame {
  const CachedFrame({
    required this.pose,
    required this.candidates,
    required this.searchedForPlates,
  });

  final PoseFrame? pose;
  final List<PlateDetection> candidates;

  /// Whether the plate search ran; when it did not, [candidates] is empty by choice.
  final bool searchedForPlates;
}
