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
  }) : _limbLengths = _usualLimbLengths(depthJudge.rule, poses, geometry);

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

  // ---------------------------------------------------------------------------
  // Depth
  // ---------------------------------------------------------------------------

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

    final window = judgeDepthAtLockout
        ? _framesNear(run, segment.endTimestamp, segment.endTimestamp)
        : _framesNear(run, segment.arrivalTimestamp, segment.bottomTimestamp);
    final judgements = <(int, DepthJudgement)>[];
    var hidden = 0;
    for (final frame in window) {
      final pose = poses[frame];
      if (pose == null || !_isBelievable(pose)) {
        continue;
      }
      if (_isBehindPlate(pose, plates[frame])) {
        hidden++;
        continue;
      }
      final judgement = depthJudge.judge(
        bottomPose: pose,
        geometry: geometry,
        scaleMetersPerShortEdge: metersPerShortEdge,
      );
      if (judgement.confidence > 0) {
        judgements.add((frame, judgement));
      }
    }

    final lostNote = hidden > judgements.length || movement == MovementPattern.squat
        ? 'The plate or rack hid the joints at the bottom. Film from further back, '
              'at hip height, slightly behind the plate.'
        : 'The joints could not be followed at the bottom of this rep.';

    // Consecutive believable frames only: a median across a hole would mix the skeleton
    // before the model lost the athlete with the one after.
    final stretches = <List<DepthJudgement>>[];
    var previous = -2;
    for (final (frame, judgement) in judgements) {
      if (frame != previous + 1) {
        stretches.add(<DepthJudgement>[]);
      }
      stretches.last.add(judgement);
      previous = frame;
    }
    stretches.removeWhere((stretch) => stretch.length < 3);
    if (stretches.isEmpty) {
      return DepthJudgement.unknown(rule, note: lostNote);
    }

    // A joint cannot jump; a skeleton that does is being guessed.
    if (rule != DepthRule.fullLockout) {
      final steps = <double>[
        for (final stretch in stretches)
          for (var i = 1; i < stretch.length; i++)
            (stretch[i].marginMeters - stretch[i - 1].marginMeters).abs(),
      ]..sort();
      if (steps[((steps.length - 1) * 0.85).round()] >
          DepthTolerances.maximumMarginStepMeters) {
        return DepthJudgement.unknown(
          rule,
          note: 'Body tracking was unstable at the bottom of this rep.',
        );
      }
    }

    // Deepest position that held for a few frames; one stray frame cannot set it.
    final margin = <double>[
      for (final stretch in stretches)
        ..._median5(<double>[for (final j in stretch) j.marginMeters]),
    ].reduce(math.max);
    final status = depthJudge.statusFor(margin);

    if (status != DepthStatus.passed &&
        segment.isBottomUnseen &&
        !judgeDepthAtLockout) {
      return DepthJudgement.unknown(
        rule,
        note: 'The bottom of this rep was not filmed.',
      );
    }

    // Passing needs only to be seen once: going deeper afterwards cannot undo it. Failing
    // needs the whole bottom to have been seen, or the deepest part may be what is missing.
    if (status != DepthStatus.passed &&
        judgements.length <
            window.length * DepthTolerances.minimumBelievableShare) {
      return DepthJudgement.unknown(rule, note: lostNote);
    }

    final confidences = <double>[for (final (_, j) in judgements) j.confidence]
      ..sort();
    return DepthJudgement(
      status: status,
      rule: rule,
      marginMeters: margin,
      confidence: confidences[confidences.length ~/ 2],
      note: status == DepthStatus.inconclusive
          ? 'Too close to call from this video.'
          : null,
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
    return <int>[
      for (var i = first; i <= last && i < poses.length; i++) i,
    ];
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
  bool _isBelievable(PoseFrame pose) {
    var measured = 0;
    for (final side in const <String>['left', 'right']) {
      for (final limb in _limbsFor(depthJudge.rule)) {
        final usual = _limbLengths['$side ${limb.$1}'];
        final length = _limbLength(pose, side, limb, geometry);
        if (usual == null || usual <= 0 || length == null) {
          continue;
        }
        final ratio = length / usual;
        if (ratio < DepthTolerances.minimumLimbRatio ||
            ratio > DepthTolerances.maximumLimbRatio) {
          return false;
        }
        measured++;
      }
    }
    return measured > 0;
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
