import 'dart:math' as math;

import '../../../../core/constants/tracking_constants.dart';
import '../../../../domain/entities/exercise.dart';
import '../../../../domain/entities/rep.dart';
import '../pose_estimator.dart';
import 'depth_judge.dart';
import 'frame_geometry.dart';
import 'rep_segmentation.dart';
import 'tracked_point.dart';
import 'tracking_signal.dart';

/// Judges whole reps from everything seen around them.
///
/// A [DepthJudge] answers "is this skeleton deep enough?" for one frame. This class
/// decides which frames deserve to be asked, refuses when the skeleton is not believable,
/// and adds the rules that come from the bar rather than the body.
class RepJudge {
  RepJudge({
    required this.depthJudge,
    required this.movement,
    required this.geometry,
    required this.metersPerShortEdge,
    required this.poses,
    required this.plates,
    this.judgeDepthAtLockout = false,
  }) : _limbLengths = _usualLimbLengths(depthJudge.rule, poses, geometry),
       _fullLengths = _fullBoneLengths(depthJudge.rule, poses, geometry);

  final DepthJudge depthJudge;
  final MovementPattern movement;
  final FrameGeometry geometry;
  final double metersPerShortEdge;
  final bool judgeDepthAtLockout;

  /// Visible-side pose per frame, `null` where nobody was found.
  final List<PoseFrame?> poses;

  /// Tracked plate per frame, used to know which joints it hides.
  final List<PlateDetection?> plates;

  final Map<String, double> _limbLengths;

  /// Length of the judged bone and of the torso when they lie flat to the camera, per
  /// side; see [_rebuilt].
  final Map<String, double> _fullLengths;

  // ---------------------------------------------------------------------------
  // Depth
  // ---------------------------------------------------------------------------

  /// Why a depth measured within its error of the line is not called.
  static const String closeCallNote = 'Too close to call from this video.';

  /// Length of the judged bone when it lies flat to the camera (short-edge units): the
  /// longer side's, as turning away only ever shortens a bone.
  double? get _boneShortEdges {
    final lengths = <double>[
      ?_fullLengths['left bone'],
      ?_fullLengths['right bone'],
    ];
    return lengths.isEmpty ? null : lengths.reduce(math.max);
  }

  /// Length of the upper arm when it lies flat to the camera (short-edge units), for
  /// measuring a dip on the athlete's outline; `null` for other rules, or when the arm
  /// was never seen whole.
  double? get upperArmShortEdges {
    if (depthJudge.rule != DepthRule.upperArmBelowElbow) {
      return null;
    }
    final lengths = <double>[
      ?_fullLengths['left bone'],
      ?_fullLengths['right bone'],
    ];
    return lengths.isEmpty ? null : lengths.reduce(math.max);
  }

  /// [measured] decided again on the outline of the frame of [pose]: from the tops of
  /// the elbow and the shoulder a judge would compare, instead of the joints a pose
  /// model guessed. See `armTops`.
  DepthJudgement fromOutline(
    DepthJudgement measured,
    PoseFrame pose,
    ({JointMark elbowTop, JointMark shoulderTop}) tops,
  ) {
    final marginMeters =
        (geometry.vertical(tops.shoulderTop.y) -
            geometry.vertical(tops.elbowTop.y)) *
        metersPerShortEdge;
    return DepthJudgement(
      status: depthJudge.statusFor(marginMeters),
      rule: depthJudge.rule,
      marginMeters: marginMeters,
      confidence: math.max(
        measured.confidence,
        DepthTolerances.minimumJudgeConfidence,
      ),
      evidence: DepthEvidence(
        at: pose.timestamp,
        joint: tops.shoulderTop,
        reference: tops.elbowTop,
      ),
    );
  }

  DepthJudgement depth(SignalRun run, RepSegment segment) {
    final rule = depthJudge.rule;
    final unseeable = switch (rule) {
      DepthRule.barToChest =>
        'Chest contact cannot be seen from the side. Lockout and bar path are judged.',
      DepthRule.chinOverBar ||
      DepthRule.chestToBar => 'This rule is not judged automatically yet.',
      _ => null,
    };
    if (unseeable != null) {
      return DepthJudgement.unknown(rule, note: unseeable);
    }
    if (rule == DepthRule.none) {
      return DepthJudgement.unknown(rule);
    }

    // The bottom of the tracked point is not always the athlete's: a plate hanging from
    // a dip belt swings, and reaches its lowest a third of a second after the body. The
    // frames around the body's own bottom are always judged too.
    final bodyBottom = judgeDepthAtLockout ? null : _bodyBottom(run, segment);
    final window =
        judgeDepthAtLockout
              ? _framesNear(run, segment.endTimestamp, segment.endTimestamp)
              : <int>{
                  ..._framesNear(
                    run,
                    segment.arrivalTimestamp,
                    segment.bottomTimestamp,
                  ),
                  if (bodyBottom != null) ..._framesAround(bodyBottom),
                }.toList()
          ..sort();
    final judgements = <(int, DepthJudgement)>[];
    var hidden = 0;
    for (final frame in window) {
      final pose = poses[frame];
      final skeleton = pose == null ? _Skeleton.broken : _skeleton(pose);
      if (pose == null || skeleton == _Skeleton.broken) {
        continue;
      }
      if (_isBehindPlate(pose, plates[frame])) {
        hidden++;
        continue;
      }
      DepthJudgement judgeOf(PoseFrame pose) => depthJudge.judge(
        bottomPose: pose,
        geometry: geometry,
        scaleMetersPerShortEdge: metersPerShortEdge,
        boneShortEdges: _boneShortEdges,
      );
      if (skeleton == _Skeleton.believable) {
        final judgement = judgeOf(pose);
        if (judgement.confidence > 0) {
          judgements.add((frame, judgement));
        }
        continue;
      }

      // The judged bone looks short. At the bottom of a deep dip the upper arm hides the
      // shoulder, and the model then draws it on the arm next to the elbow: the margin
      // shrinks towards zero. Such a frame can hide depth but cannot invent it, so it may
      // prove a pass and nothing else. The shoulder is also rebuilt from the elbow and
      // the hip, which keep their place, and from the bones' lengths, which do not change.
      final witnesses =
          <DepthJudgement>[
            if (skeleton == _Skeleton.foreshortened) judgeOf(pose),
            if (_rebuilt(pose) case final rebuilt?)
              _discounted(judgeOf(rebuilt)),
          ].where(
            (judgement) =>
                judgement.confidence > 0 &&
                depthJudge.statusFor(judgement.marginMeters) ==
                    DepthStatus.passed,
          );
      if (witnesses.isNotEmpty) {
        judgements.add((
          frame,
          witnesses.reduce((a, b) => a.marginMeters >= b.marginMeters ? a : b),
        ));
      }
    }

    final lostNote =
        hidden > judgements.length || movement == MovementPattern.squat
        ? 'The plate or rack hid the joints at the bottom. Film from further back, '
              'at hip height, slightly behind the plate.'
        : 'The joints could not be followed at the bottom of this rep.';

    // Consecutive believable frames only: a median across a hole would mix the skeleton
    // before the model lost the athlete with the one after.
    //
    // A joint cannot jump either, so a jump also ends a stretch. A short stretch with a
    // jump at both ends is the model guessing (a hip that leapt onto the rack and back)
    // and is dropped, while the frames around it still count.
    final checksJumps = rule != DepthRule.fullLockout;
    final stretches = <List<DepthJudgement>>[];
    final jumpedInto = <bool>[];
    var previous = -2;
    var jumps = 0;
    for (final (frame, judgement) in judgements) {
      final jumped =
          checksJumps &&
          frame == previous + 1 &&
          (judgement.marginMeters - stretches.last.last.marginMeters).abs() >
              DepthTolerances.maximumMarginStepMeters;
      if (jumped) {
        jumps++;
        final island = stretches.last;
        if (jumpedInto.last &&
            island.length < DepthTolerances.guessedIslandFrames) {
          stretches.removeLast();
          jumpedInto.removeLast();
        }
      }
      if (frame != previous + 1 || jumped) {
        stretches.add(<DepthJudgement>[]);
        jumpedInto.add(jumped);
      }
      stretches.last.add(judgement);
      previous = frame;
    }
    stretches.removeWhere((stretch) => stretch.length < 3);
    if (stretches.isEmpty) {
      return DepthJudgement.unknown(
        rule,
        note: jumps > 0
            ? 'Body tracking was unstable at the bottom of this rep.'
            : lostNote,
      );
    }

    // Deepest position that held for a few frames; one stray frame cannot set it. The
    // frame it came from is the one in that median's window whose own margin it is:
    // that is the picture the athlete is shown as the call.
    var margin = double.negativeInfinity;
    DepthJudgement? decidingFrame;
    for (final stretch in stretches) {
      final medians = _median5(<double>[
        for (final j in stretch) j.marginMeters,
      ]);
      for (var i = 0; i < medians.length; i++) {
        if (medians[i] <= margin) {
          continue;
        }
        margin = medians[i];
        for (
          var k = math.max(0, i - 2);
          k < math.min(stretch.length, i + 3);
          k++
        ) {
          if (stretch[k].marginMeters == margin) {
            decidingFrame = stretch[k];
            break;
          }
        }
      }
    }
    final status = depthJudge.statusFor(margin);
    // An unclear call still shows the frame it got closest on, so the athlete can look.
    //
    // For a rule judged at the bottom, the frame shown is the deepest one by the rule's
    // own measure, which is not always the frame the verdict came from: see
    // [_deepestFrame].
    final evidence = bodyBottom == null
        ? decidingFrame?.evidence
        : _jointsAt(bodyBottom) ?? decidingFrame?.evidence;

    // Like a pass, a stretch the model held steady can be believed; a fail cannot be,
    // when the same skeleton jumped elsewhere at the bottom: the steady part may be the
    // wrong one (a hip drawn on the rack for half a second looks perfectly steady).
    if (status != DepthStatus.passed && jumps > 0) {
      return DepthJudgement.unknown(
        rule,
        note: 'Body tracking was unstable at the bottom of this rep.',
      ).copyWith(evidence: evidence);
    }

    if (status != DepthStatus.passed &&
        segment.isBottomUnseen &&
        !judgeDepthAtLockout) {
      return DepthJudgement.unknown(
        rule,
        note: 'The bottom of this rep was not filmed.',
      ).copyWith(evidence: evidence);
    }

    // Passing needs only to be seen once: going deeper afterwards cannot undo it. Failing
    // needs the whole bottom to have been seen, or the deepest part may be what is missing.
    if (status != DepthStatus.passed &&
        judgements.length <
            window.length * DepthTolerances.minimumBelievableShare) {
      return DepthJudgement.unknown(
        rule,
        note: lostNote,
      ).copyWith(evidence: evidence);
    }

    final confidences = <double>[for (final (_, j) in judgements) j.confidence]
      ..sort();
    return DepthJudgement(
      status: status,
      rule: rule,
      marginMeters: margin,
      confidence: confidences[confidences.length ~/ 2],
      note: status == DepthStatus.inconclusive ? closeCallNote : null,
      evidence: evidence,
    );
  }

  // ---------------------------------------------------------------------------
  // Lockout and bar path
  // ---------------------------------------------------------------------------

  List<LiftCheck> checks(SignalRun run, RepSegment segment) => <LiftCheck>[
    // A pull-up is finished at the top, and a deadlift's lockout is its depth rule.
    if (movement != MovementPattern.pullUp &&
        movement != MovementPattern.deadlift)
      _lockout(run, segment),
    // A shoulder landmark wobbles by more than the rule allows, so only a tracked plate
    // can prove the bar dropped.
    if (run.source == TrackedPointSource.plate) _steadyAscent(run, segment),
  ];

  LiftCheck _lockout(SignalRun run, RepSegment segment) {
    if (segment.isCutShort) {
      return const LiftCheck(
        kind: LiftCheckKind.lockout,
        status: DepthStatus.inconclusive,
        detail: 'The video ends before the rep does.',
      );
    }

    final onArms = switch (movement) {
      MovementPattern.dip || MovementPattern.muscleUp => true,
      _ => false,
    };
    if (onArms) {
      final angles = <double>[];
      for (final frame in _framesNear(
        run,
        segment.endTimestamp,
        segment.endTimestamp + const Duration(milliseconds: 300),
      )) {
        final pose = poses[frame];
        final angle = pose == null
            ? null
            : LockoutDepthJudge.elbowExtension(pose, geometry);
        if (angle != null) {
          angles.add(angle.value);
        }
      }
      if (angles.length >= 3) {
        final extension = _median5(angles).reduce(math.max);
        return LiftCheck(
          kind: LiftCheckKind.lockout,
          status: extension >= DepthTolerances.lockoutDegrees
              ? DepthStatus.passed
              : extension >= DepthTolerances.notLockedDegrees
              ? DepthStatus.inconclusive
              : DepthStatus.failed,
          detail: 'Elbows reached ${extension.round()}°.',
        );
      }
    }

    if (segment.startIndex >= segment.arrivalIndex) {
      return const LiftCheck(
        kind: LiftCheckKind.lockout,
        status: DepthStatus.inconclusive,
        detail: 'Lockout could not be measured.',
      );
    }

    // The lifter started locked out, so finishing at the same height means locked out
    // again. This needs only the bar, which is all a bench press leaves visible.
    final shortfall =
        run.positionsMeters[segment.startIndex] -
        run.positionsMeters[segment.endIndex];
    final centimetres = (shortfall.abs() * 100).round();
    return LiftCheck(
      kind: LiftCheckKind.lockout,
      status: shortfall <= DepthTolerances.lockoutHeightMeters
          ? DepthStatus.passed
          : shortfall <= DepthTolerances.notLockedHeightMeters
          ? DepthStatus.inconclusive
          : DepthStatus.failed,
      detail: shortfall <= DepthTolerances.lockoutHeightMeters
          ? 'Returned to the starting height.'
          : 'Finished $centimetres cm below the starting height.',
    );
  }

  static LiftCheck _steadyAscent(SignalRun run, RepSegment segment) {
    var highest = double.negativeInfinity;
    var drop = 0.0;
    for (var i = segment.bottomIndex; i <= segment.endIndex; i++) {
      final height = run.positionsMeters[i];
      highest = math.max(highest, height);
      drop = math.max(drop, highest - height);
    }
    final failed = drop >= DepthTolerances.ascentDropMeters;
    return LiftCheck(
      kind: LiftCheckKind.steadyAscent,
      status: failed ? DepthStatus.failed : DepthStatus.passed,
      detail: failed
          ? 'The load dropped ${(drop * 100).round()} cm on the way up.'
          : null,
    );
  }

  // ---------------------------------------------------------------------------
  // Which frames, and can they be believed
  // ---------------------------------------------------------------------------

  /// Analysed frames between two moments, widened by the judging window.
  /// The frame where the athlete's body was lowest during [segment]: the bottom of the
  /// rep, which is the picture shown of it.
  ///
  /// Taken from the joint that has to come down (the shoulder in a dip, the hip in a
  /// squat) on the side the camera sees: its lowest point is the bottom the rule is about.
  /// Not from the tracked point, which may be a plate swinging on a belt and bottoming
  /// out a third of a second after the body; nor from the hips in a dip, which sink as
  /// the torso tilts to press out. At the bottom of a deep dip the arm hides the shoulder
  /// and the model guesses it for several frames; a five-frame median steadies it, and
  /// on a flat bottom the first frame at the lowest is taken.
  ///
  /// Where the skeleton is not properly seen, the joint is the one the verdict uses,
  /// rebuilt from the bones: a hidden shoulder may be drawn up on the arm next to the
  /// elbow, which would put the bottom before it.
  ///
  /// Checked against recorded dips with three pose models: always inside the bottom
  /// that can be seen in the video, where the plate and the hips were up to 0.3 s late.
  int? _bodyBottom(SignalRun run, RepSegment segment) {
    final span = _framesNear(run, segment.startTimestamp, segment.endTimestamp);
    final heights = <int, double>{
      for (final frame in span)
        if (_lowJointY(_asJudged(poses[frame])) case final y?) frame: y,
    };
    if (heights.length < 3) {
      return null;
    }
    double steadied(int frame) {
      final values = <double>[
        for (var f = frame - 2; f <= frame + 2; f++)
          if (heights[f] case final y?) y,
      ]..sort();
      return values[(values.length - 1) ~/ 2];
    }

    int? lowest;
    var lowestY = double.negativeInfinity;
    for (final frame in heights.keys.toList()..sort()) {
      final y = steadied(frame);
      if (y > lowestY) {
        lowestY = y;
        lowest = frame;
      }
    }
    return lowest;
  }

  /// [pose] as the verdict sees it: as drawn when it is well seen, with the hidden joint
  /// rebuilt when not, and as drawn again when it cannot be rebuilt but is only short.
  PoseFrame? _asJudged(PoseFrame? pose) {
    if (pose == null) {
      return null;
    }
    final skeleton = _skeleton(pose);
    if (skeleton == _Skeleton.believable) {
      return pose;
    }
    return _rebuilt(pose) ??
        (skeleton == _Skeleton.foreshortened ? pose : null);
  }

  /// Height in the picture (larger is lower) of the joint that has to come down, over
  /// the sides seen.
  double? _lowJointY(PoseFrame? pose) {
    final names = switch (depthJudge.rule) {
      DepthRule.upperArmBelowElbow => const <String>[
        JointNames.leftShoulder,
        JointNames.rightShoulder,
      ],
      DepthRule.hipCreaseBelowKnee => const <String>[
        JointNames.leftHip,
        JointNames.rightHip,
      ],
      _ => const <String>[],
    };
    if (pose == null || names.isEmpty) {
      return null;
    }
    final seen = <double>[
      for (final name in names)
        if (pose.jointNamed(name) case final joint?
            when joint.confidence >= LandmarkTracking.minimumLikelihood)
          joint.y,
    ];
    return seen.isEmpty ? null : seen.reduce((a, b) => a + b) / seen.length;
  }

  /// Frames within a couple of frames of [frame], the ones judged around the body's
  /// bottom.
  List<int> _framesAround(int frame) => <int>[
    for (
      var f = frame - _aroundBottomFrames;
      f <= frame + _aroundBottomFrames;
      f++
    )
      if (f >= 0 && f < poses.length) f,
  ];

  static const int _aroundBottomFrames = 3;

  /// The joints the rule compares in [frame], for drawing on its picture.
  ///
  /// A well-seen skeleton is measured as it is. One whose arm (or thigh) looks short has
  /// its hidden joint rebuilt from the bones, as the verdict does; failing that, it is
  /// measured as drawn, and a frame with no usable skeleton is shown without joints.
  DepthEvidence? _jointsAt(int frame) {
    final pose = poses[frame];
    if (pose == null) {
      return null;
    }
    final skeleton = _skeleton(pose);
    final measured = _judgeOf(pose);
    if (skeleton == _Skeleton.believable && measured.evidence != null) {
      return measured.evidence;
    }
    if (_rebuilt(pose) case final rebuilt?) {
      if (_discounted(_judgeOf(rebuilt)).evidence case final evidence?) {
        return evidence;
      }
    }
    if (skeleton == _Skeleton.foreshortened && measured.evidence != null) {
      return measured.evidence;
    }
    return DepthEvidence(at: pose.timestamp);
  }

  DepthJudgement _judgeOf(PoseFrame pose) => depthJudge.judge(
    bottomPose: pose,
    geometry: geometry,
    scaleMetersPerShortEdge: metersPerShortEdge,
    boneShortEdges: _boneShortEdges,
  );

  List<int> _framesNear(SignalRun run, Duration from, Duration to) {
    final start = from - DepthTolerances.judgeWindow;
    final end = to + DepthTolerances.judgeWindow;
    // Frame indices are read off the run and then filled in, because the plate may be
    // missing in exactly the frames where the body is visible.
    int? first;
    int? last;
    for (final sample in run.samples) {
      if (sample.timestamp >= start && sample.timestamp <= end) {
        first ??= sample.frameIndex;
        last = sample.frameIndex;
      }
    }
    if (first == null || last == null) {
      return const <int>[];
    }
    return <int>[for (var i = first; i <= last && i < poses.length; i++) i];
  }

  static List<(String, String)> _limbsFor(DepthRule rule) => switch (rule) {
    DepthRule.hipCreaseBelowKnee => const <(String, String)>[
      ('hip', 'knee'),
      ('knee', 'ankle'),
    ],
    DepthRule.upperArmBelowElbow || DepthRule.fullLockout =>
      const <(String, String)>[('shoulder', 'elbow'), ('elbow', 'wrist')],
    _ => const <(String, String)>[],
  };

  static double? _limbLength(
    PoseFrame pose,
    String side,
    (String, String) limb,
    FrameGeometry geometry,
  ) {
    final a = pose.jointNamed('${side}_${limb.$1}');
    final b = pose.jointNamed('${side}_${limb.$2}');
    if (a == null ||
        b == null ||
        math.min(a.confidence, b.confidence) <
            DepthTolerances.minimumJudgeConfidence) {
      return null;
    }
    return geometry.distance(a.x, a.y, b.x, b.y);
  }

  static Map<String, double> _usualLimbLengths(
    DepthRule rule,
    List<PoseFrame?> poses,
    FrameGeometry geometry,
  ) {
    final result = <String, double>{};
    for (final side in const <String>['left', 'right']) {
      for (final limb in _limbsFor(rule)) {
        final lengths = <double>[
          for (final pose in poses)
            if (pose != null) ?_limbLength(pose, side, limb, geometry),
        ]..sort();
        if (lengths.isNotEmpty) {
          result['$side ${limb.$1}'] = lengths[lengths.length ~/ 2];
        }
      }
    }
    return result;
  }

  /// Whether the limbs have roughly the length they have in the rest of the clip.
  ///
  /// When a plate covers the torso the model squeezes the whole skeleton into whatever is
  /// left visible, at full confidence. Bones do not shrink, so that gives it away.
  ///
  /// The bone the rule is measured on (upper arm, thigh) is the exception: at the bottom
  /// of a dip or a squat it turns away from the camera and the model also tends to draw
  /// the shoulder or hip too close to the elbow or knee, so it looks a lot shorter than
  /// at the top. Such a frame is [_Skeleton.foreshortened], not broken, as long as the
  /// other bone (forearm, shin) still has its usual length.
  _Skeleton _skeleton(PoseFrame pose) {
    final rule = depthJudge.rule;
    final mayForeshorten =
        rule == DepthRule.hipCreaseBelowKnee ||
        rule == DepthRule.upperArmBelowElbow;
    var measured = 0;
    var foreshortened = false;
    var collapsed = false;
    for (final side in const <String>['left', 'right']) {
      final limbs = _limbsFor(rule);
      for (var i = 0; i < limbs.length; i++) {
        final limb = limbs[i];
        final usual = _limbLengths['$side ${limb.$1}'];
        final length = _limbLength(pose, side, limb, geometry);
        if (usual == null || usual <= 0 || length == null) {
          continue;
        }
        final ratio = length / usual;
        if (ratio > DepthTolerances.maximumLimbRatio) {
          return _Skeleton.broken;
        }
        if (ratio < DepthTolerances.minimumLimbRatio) {
          if (!mayForeshorten || i != 0) {
            return _Skeleton.broken;
          }
          collapsed |= ratio < DepthTolerances.minimumForeshortenedRatio;
          foreshortened = true;
        }
        measured++;
      }
    }
    if (measured == 0) {
      return _Skeleton.broken;
    }
    if (collapsed) {
      return _Skeleton.collapsed;
    }
    return foreshortened ? _Skeleton.foreshortened : _Skeleton.believable;
  }

  /// A rebuilt joint lands within a few centimetres of a well-seen one, either way, so
  /// it gets none of the benefit of the doubt a measured joint gets.
  static DepthJudgement _discounted(DepthJudgement judgement) => DepthJudgement(
    status: judgement.status,
    rule: judgement.rule,
    marginMeters: judgement.marginMeters - DepthTolerances.rebuiltJointMeters,
    confidence: judgement.confidence,
    // The frame and the joints it was judged on: at the bottom of a deep dip this is
    // often the deciding frame, and without it the still has nothing to draw.
    evidence: judgement.evidence,
  );

  /// The outer joint of the judged bone, put back where the bones say it must be.
  ///
  /// The shoulder is one upper arm from the elbow and one torso from the hip; for a
  /// squat the hip is one thigh from the knee and one torso from the shoulder. Of the
  /// two places that satisfy both, the one on the model's side of the line between the
  /// other two joints is kept. `null` when a joint is missing, the bones cannot meet, or
  /// the model's joint is too close to that line to tell the sides apart.
  PoseFrame? _rebuilt(PoseFrame pose) {
    final (outer, pivot, anchor) = switch (depthJudge.rule) {
      DepthRule.upperArmBelowElbow => ('shoulder', 'elbow', 'hip'),
      DepthRule.hipCreaseBelowKnee => ('hip', 'knee', 'shoulder'),
      _ => (null, null, null),
    };
    if (outer == null || pivot == null || anchor == null) {
      return null;
    }
    final joints = <Joint>[...pose.joints];
    var rebuilt = false;
    for (final side in const <String>['left', 'right']) {
      final o = pose.jointNamed('${side}_$outer');
      final p = pose.jointNamed('${side}_$pivot');
      final a = pose.jointNamed('${side}_$anchor');
      final bone = _fullLengths['$side bone'];
      final torso = _fullLengths['$side torso'];
      if (o == null ||
          p == null ||
          a == null ||
          bone == null ||
          torso == null ||
          math.min(p.confidence, a.confidence) <
              DepthTolerances.minimumJudgeConfidence) {
        continue;
      }
      // Short-edge units, so both axes measure the same.
      final px = geometry.horizontal(p.x), py = geometry.vertical(p.y);
      final ax = geometry.horizontal(a.x), ay = geometry.vertical(a.y);
      final ox = geometry.horizontal(o.x), oy = geometry.vertical(o.y);
      final dx = ax - px, dy = ay - py;
      final apart = math.sqrt(dx * dx + dy * dy);
      if (apart <= 0 ||
          apart >= bone + torso ||
          apart <= (bone - torso).abs()) {
        continue;
      }
      final along = (bone * bone - torso * torso + apart * apart) / (2 * apart);
      final across = math.sqrt(math.max(0, bone * bone - along * along));
      final ux = dx / apart, uy = dy / apart;
      // Which side of the pivot→anchor line the model put the joint on.
      final offset = (ox - px) * -uy + (oy - py) * ux;
      if (offset.abs() < bone * 0.1) {
        continue;
      }
      final sign = offset > 0 ? 1.0 : -1.0;
      final x = px + along * ux - sign * across * uy;
      final y = py + along * uy + sign * across * ux;
      final index = joints.indexWhere((joint) => joint.name == o.name);
      joints[index] = Joint(
        name: o.name,
        x: x / geometry.xSpanInShortEdges,
        y: y / geometry.ySpanInShortEdges,
        confidence: math.min(p.confidence, a.confidence),
      );
      rebuilt = true;
    }
    return rebuilt
        ? PoseFrame(timestamp: pose.timestamp, joints: joints)
        : null;
  }

  /// Bone lengths as seen when the bone lies flat to the camera: a high percentile,
  /// because turning away from the camera only ever shortens a bone.
  static Map<String, double> _fullBoneLengths(
    DepthRule rule,
    List<PoseFrame?> poses,
    FrameGeometry geometry,
  ) {
    final bones = switch (rule) {
      DepthRule.upperArmBelowElbow => const <String, (String, String)>{
        'bone': ('shoulder', 'elbow'),
        'torso': ('shoulder', 'hip'),
      },
      DepthRule.hipCreaseBelowKnee => const <String, (String, String)>{
        'bone': ('hip', 'knee'),
        'torso': ('shoulder', 'hip'),
      },
      _ => const <String, (String, String)>{},
    };
    final result = <String, double>{};
    for (final side in const <String>['left', 'right']) {
      for (final MapEntry(key: name, value: bone) in bones.entries) {
        final lengths = <double>[
          for (final pose in poses)
            if (pose != null) ?_limbLength(pose, side, bone, geometry),
        ]..sort();
        if (lengths.length >= DepthTolerances.minimumBoneSamples) {
          result['$side $name'] =
              lengths[((lengths.length - 1) * 0.75).round()];
        }
      }
    }
    return result;
  }

  bool _isBehindPlate(PoseFrame pose, PlateDetection? plate) {
    if (plate == null) {
      return false;
    }
    final joints = <String>{
      for (final limb in _limbsFor(depthJudge.rule).take(1)) ...<String>{
        limb.$1,
        limb.$2,
      },
    };
    for (final name in joints) {
      for (final side in const <String>['left', 'right']) {
        final joint = pose.jointNamed('${side}_$name');
        if (joint != null &&
            joint.confidence >= DepthTolerances.minimumJudgeConfidence &&
            geometry.distance(joint.x, joint.y, plate.centerX, plate.centerY) <
                plate.radiusFraction) {
          return true;
        }
      }
    }
    return false;
  }

  static List<double> _median5(List<double> values) {
    final result = <double>[];
    for (var i = 0; i < values.length; i++) {
      final window = values.sublist(
        math.max(0, i - 2),
        math.min(values.length, i + 3),
      )..sort();
      // The lower middle, so a two-value window at the edge cannot pick the extreme.
      result.add(window[(window.length - 1) ~/ 2]);
    }
    return result;
  }
}

/// How far one frame's skeleton can be trusted for depth.
enum _Skeleton {
  /// Every measured bone has its usual length.
  believable,

  /// The judged bone looks short: the frame can prove a pass, not a fail.
  foreshortened,

  /// The judged bone has all but vanished: the model put the outer joint next to the
  /// elbow or knee. Only a rebuilt joint can prove a pass.
  collapsed,

  /// The skeleton is not the athlete's.
  broken,
}
