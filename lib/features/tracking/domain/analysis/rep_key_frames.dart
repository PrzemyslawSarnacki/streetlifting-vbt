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
/// When the depth rule was decided on a frame of that moment, that frame is the one
/// shown: it is the call, and the joints it compared can be drawn on it. Otherwise the
/// bottom is where the descent ended, before any pause (the end of the eccentric phase),
/// and the top is lockout. A rep with no descent (the first pull of a deadlift, a
/// pull-up from a dead hang) starts at the bottom.
Duration keyFrameOffset(Rep rep, RepKeyFrame frame) {
  if (_decidedAt(rep, frame) case final at?) {
    return at;
  }
  return switch (frame) {
    RepKeyFrame.bottom => _within(
      rep,
      rep.startOffset + rep.metrics.eccentricDuration,
    ),
    RepKeyFrame.top => rep.endOffset,
  };
}

/// The two joints the depth rule compared, when [frame] of [rep] is the frame it was
/// decided on and the rule is a comparison of two heights; with the call and how far
/// apart the two were, in words.
({
  JointMark joint,
  JointMark reference,
  String jointLabel,
  String referenceLabel,
  DepthStatus status,
  String measurement,
})?
comparedJoints(Rep rep, RepKeyFrame frame) {
  if (_decidedAt(rep, frame) == null) {
    return null;
  }
  final evidence = rep.depth.evidence!;
  final joint = evidence.joint;
  final reference = evidence.reference;
  if (joint == null || reference == null) {
    return null;
  }
  final (jointLabel, referenceLabel) = switch (rep.depth.rule) {
    DepthRule.upperArmBelowElbow => ('Shoulder', 'Elbow'),
    DepthRule.hipCreaseBelowKnee => ('Hip crease', 'Top of knee'),
    _ => ('', ''),
  };
  if (jointLabel.isEmpty) {
    return null;
  }
  return (
    joint: joint,
    reference: reference,
    jointLabel: jointLabel,
    referenceLabel: referenceLabel,
    status: rep.depth.status,
    measurement: _measurement(
      rep.depth.marginMeters,
      jointLabel,
      referenceLabel[0].toLowerCase() + referenceLabel.substring(1),
    ),
  );
}

/// "Shoulder 2 cm below elbow": the margin is how far the joint went below the one it
/// is compared with, so it reads straight off the two lines.
String _measurement(double marginMeters, String joint, String reference) {
  final centimetres = (marginMeters * 100).abs().round();
  if (centimetres == 0) {
    return '$joint level with $reference';
  }
  final side = marginMeters > 0 ? 'below' : 'above';
  return '$joint $centimetres cm $side $reference';
}

/// When the depth rule was decided, if that was at [frame] of the rep.
Duration? _decidedAt(Rep rep, RepKeyFrame frame) {
  final evidence = rep.depth.evidence;
  if (evidence == null ||
      evidence.at < rep.startOffset ||
      evidence.at > rep.endOffset) {
    return null;
  }
  final atLockout = rep.depth.rule == DepthRule.fullLockout;
  return (frame == RepKeyFrame.top) == atLockout ? evidence.at : null;
}

/// Keeps a time from a stored rep inside the rep, should its durations disagree.
Duration _within(Rep rep, Duration at) {
  if (at < rep.startOffset) return rep.startOffset;
  if (at > rep.endOffset) return rep.endOffset;
  return at;
}
