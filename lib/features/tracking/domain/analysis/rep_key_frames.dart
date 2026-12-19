import '../../../../domain/entities/exercise.dart';
import '../../../../domain/entities/rep.dart';

/// A moment of a rep that a referee looks at.
enum RepKeyFrame {
  /// The end of the descent: the bottom of a dip or a squat, the bar on the chest, a
  /// dead hang, the bar on the floor before a pull.
  bottom('Bottom'),

  /// Lockout: chin over the bar, the deadlift stood up.
  top('Top');

  const RepKeyFrame(this.label);

  final String label;
}

/// The moments worth a still for [movement], in the order a rep passes them.
///
/// Every lift shows the bottom. Lifts judged at the top (pull-up, muscle-up, deadlift)
/// show the top too: that is where their rule is decided, while the bottom shows the
/// dead hang or the start from the floor.
List<RepKeyFrame> keyFramesFor(MovementPattern movement) => switch (movement) {
  MovementPattern.squat ||
  MovementPattern.dip ||
  MovementPattern.benchPress => const <RepKeyFrame>[RepKeyFrame.bottom],
  MovementPattern.pullUp ||
  MovementPattern.muscleUp ||
  MovementPattern.deadlift => const <RepKeyFrame>[
    RepKeyFrame.bottom,
    RepKeyFrame.top,
  ],
};

/// When [rep] reached [frame], relative to the start of the (trimmed) video, like the
/// rep's own offsets.
///
/// The bottom is where the descent ended: the first moment at the bottom, before any
/// pause. That is the end of the eccentric phase, and on a paused rep every moment of
/// the pause is as deep. A rep with no descent (the first pull of a deadlift, a pull-up
/// from a dead hang) starts at the bottom.
Duration keyFrameOffset(Rep rep, RepKeyFrame frame) => switch (frame) {
  RepKeyFrame.bottom => _within(
    rep,
    rep.startOffset + rep.metrics.eccentricDuration,
  ),
  RepKeyFrame.top => rep.endOffset,
};

/// Keeps a time from a stored rep inside the rep, should its durations disagree.
Duration _within(Rep rep, Duration at) {
  if (at < rep.startOffset) return rep.startOffset;
  if (at > rep.endOffset) return rep.endOffset;
  return at;
}
