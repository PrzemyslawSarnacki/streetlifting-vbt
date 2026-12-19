import 'dart:math' as math;

import '../../../domain/entities/depth_standard.dart';
import '../../tracking/domain/pose_estimator.dart';
import 'competition_lift.dart';
import 'judge_call.dart';
import 'live_body.dart';
import 'live_plate_tracker.dart';
import 'set_plan.dart';

/// Thresholds of the live referee. Lengths are in torso lengths (shoulder to hip, about
/// 50 cm), so they hold at any distance from the camera.
abstract final class RefereeTuning {
  /// How long the athlete must be still before a command.
  static const Duration holdStill = Duration(milliseconds: 400);

  /// How far the measured point may wander and still count as still.
  static const double stillRange = 0.05;

  /// Travel from the start position that starts a rep (about 4 cm).
  static const double moveStart = 0.08;

  /// Travel under which the athlete is still at the start position (about 1.5 cm).
  static const double leftStart = 0.03;

  /// Travel a movement must reach to be judged as an attempt (about 10 cm, under half
  /// a dip); anything smaller is ignored.
  static const double minimumAttempt = 0.20;

  /// Shortest movement judged as an attempt. A real rep takes over a second.
  static const Duration minimumRep = Duration(milliseconds: 400);

  /// Travel back from the deepest (or highest) point that means the way back has begun.
  static const double turnBack = 0.08;

  /// Travel against the direction of the way back that is a double move (about 5 cm).
  static const double doubleMove = 0.10;

  /// A frame past the target (depth, chin over the bar) counts when the frame before it
  /// was within this much of it: a real position, not one frame of a pose that jumped.
  static const double targetJump = 0.15;

  /// How long the athlete may wait back near the start without locking out before the
  /// rep is called without a lockout.
  static const Duration lockoutWait = Duration(milliseconds: 1500);

  /// How long the pose may be lost mid-rep before the rep is abandoned.
  static const Duration lostAfter = Duration(seconds: 2);

  /// How long after an attempt the athlete must be out of the start position for the
  /// referee to get ready for the next one.
  static const Duration rearmAfter = Duration(seconds: 2);

  /// Weight of the newest pose in the smoothing; the rest is the previous estimate.
  static const double smoothing = 0.6;

  /// Elbow angle of a locked arm, degrees.
  static const double lockedElbow = 150;

  /// Knee angle of a locked leg, degrees.
  static const double lockedKnee = 158;

  /// Squat: how far the hip may be above the knee and still pass (2 cm, as the analysis).
  static const double squatTolerance = 0.04;

  /// Dip: the same tolerance for the shoulder above the elbow.
  static const double dipTolerance = 0.04;

  /// Dip, strict standard: how far the shoulder must drop below the elbow (3 cm).
  static const double dipStrictDrop = 0.06;

  /// Pull-up: the chin is this far below the nose, and the top of the bar this far
  /// above the wrists. The pose model has no chin or bar.
  static const double noseToChin = 0.16;
  static const double wristToBar = 0.08;

  /// How far into the rep a hold counts as the pause at the turning point (about 12 cm):
  /// not a stall on the way.
  static const double pauseDepth = 3 * moveStart;

  /// Muscle-up: how far the shoulders must be above the hands to be over the bar.
  static const double overTheBar = 0.10;
}

/// What the referee measured on one pose, for diagnostics.
typedef RefereeTrace = ({
  double travel,
  double? elbow,
  double? knee,
  double? hip,
  bool inStart,
  bool target,
  bool still,
});

/// Where the referee is in the set.
enum RefereePhase {
  /// Waiting for the athlete to take the start position and be still.
  waiting,

  /// The start command was given; waiting for the rep to begin.
  ready,

  /// A rep is under way.
  lifting,

  /// Muscle-up counted at the top; waiting for the athlete to hang again.
  returning,

  /// The attempt is over; waiting for the athlete to leave the start position.
  done,
}

/// A referee that watches poses as they come and gives the calls of the rulebook.
///
/// Feed it every pose with [observe]; it returns what to say now. It needs no video and
/// no clock of its own, so a recorded pose sequence plays back exactly as it would live.
///
/// ## What it judges
///
/// * **The start**: the start position of the lift (locked legs for the squat, locked arms
///   for the rest, hanging or supported as the lift needs), held still.
/// * **The target**: squat depth (hip at the knee or below), dip depth (shoulder at the
///   elbow or below, or clearly below with the strict standard), chin over the bar,
///   shoulders over the bar for the muscle-up.
/// * **The finish**: back in the start position and still (muscle-up: still above the bar
///   with the arms locked). A rep that settles without locking out is called after
///   [RefereeTuning.lockoutWait].
/// * **Double move**: going back the way the rep came during the return.
/// * **Bench pause**: "Press!" once the bar is still at the bottom; pressing before it is
///   a no lift.
/// * **The set plan** ([SetPlan]): a pause held at the turning point before the command
///   ("Press!", "Up!", "Down!"), moving early being "Pause!"; a lowering tempo, going
///   down too fast being "Tempo!"; and a rep target, after which the set is racked.
///   Every judged rep carries its measured [RepTempo].
///
/// The squat and the bench follow the plate when one is given: the pose model loses a
/// lying athlete for whole seconds, and the rack hides a squatter's hips. The plate's
/// diameter (45 cm) is about a torso length, so the same thresholds apply. The squat's
/// depth is still read from the hip and the knee.
///
/// In a set for reps a rep counts as soon as the athlete is back in the start position;
/// the ISF referee waits for stillness, but in training the next rep starts at once.
///
/// It does not judge swaying, kipping, body tilt, grip or touching the equipment: one
/// camera's pose is not reliable enough for those.
class LiveReferee {
  LiveReferee({
    required this.lift,
    required this.mode,
    this.dipStandard = DipDepthStandard.upperArmBelowHorizontal,
    SetPlan plan = SetPlan.free,
  }) : plan = plan.forLift(lift);

  final CompetitionLift lift;
  final JudgingMode mode;
  final DipDepthStandard dipStandard;

  /// The pause, tempo and reps asked for.
  final SetPlan plan;

  RefereePhase _phase = RefereePhase.waiting;
  RefereePhase get phase => _phase;

  /// Reps counted (reps mode) or attempts judged (attempt mode).
  int get count => _count;
  int _count = 0;

  /// Attempts started, in attempt mode.
  int _attempt = 0;

  /// What the athlete should do now, for the screen.
  String get prompt => _prompt;
  String _prompt = 'Step into the picture';

  /// What the last usable pose measured, for diagnostics.
  RefereeTrace? lastTrace;

  final Map<String, Joint> _smoothed = <String, Joint>{};
  final List<({Duration at, double value})> _track =
      <({Duration at, double value})>[];

  /// The ruler of the newest frame, for stillness before the set's ruler is fixed.
  double _frameRuler = 1;

  /// The last moment the athlete was at the start position: where a rep began.
  Duration? _atOriginAt;

  Duration? _lastSeen;
  Duration? _outOfPositionSince;
  Duration? _unlockedSince;
  Duration? _repStartedAt;
  double? _previousMargin;

  // The reference for the current set.
  bool _onPlate = false;
  double _ruler = 0;
  double _origin = 0;

  // The current rep.
  double _furthest = 0;
  double _closest = 0;
  bool _returning = false;
  bool _reached = false;
  bool _doubleMove = false;
  bool _commandGiven = false;
  bool _movedEarly = false;
  /// When the rep got to its turning point, give or take [RefereeTuning.stillRange].
  Duration _furthestAt = Duration.zero;
  double _furthestMarked = 0;
  Duration? _pauseFrom;
  double _pauseTravel = 0;
  Duration? _returnAt;
  Duration? _backAt;

  /// Reads one pose, and the plate when it was found, and returns the calls to make now.
  List<JudgeCall> observe(PoseFrame frame, {PlateSighting? plate}) {
    final at = frame.timestamp;
    final raw = LiveBody.from(frame);
    final body = LiveBody.from(_smooth(frame));
    final view = _View(
      body: body,
      raw: raw,
      plate: lift.isBarbell ? plate : null,
    );
    if (!_canJudge(view)) {
      final lastSeen = _lastSeen;
      if (_phase == RefereePhase.lifting &&
          lastSeen != null &&
          at - lastSeen > RefereeTuning.lostAfter) {
        _phase = RefereePhase.waiting;
        _track.clear();
      }
      _previousMargin = null;
      _prompt = lift.isBarbell
          ? 'Keep the plate and the body in the picture'
          : 'Step into the picture';
      return const <JudgeCall>[];
    }
    _lastSeen = at;
    _remember(at, view);

    final calls = switch (_phase) {
      RefereePhase.waiting => _waitForStart(at, view),
      RefereePhase.ready => _waitForMove(at, view),
      RefereePhase.lifting => _followRep(at, view),
      RefereePhase.returning => _waitForHang(at, view),
      RefereePhase.done => _waitForNextAttempt(at, view),
    };
    lastTrace = (
      travel: _phase == RefereePhase.waiting ? 0 : _travel(view),
      elbow: body?.elbowAngle,
      knee: body?.kneeAngle,
      hip: body?.hipAngle,
      inStart: _inStartPosition(view),
      target: (_previousMargin ?? -1) >= 0,
      still: _isStill(at),
    );
    return calls;
  }

  // ---------------------------------------------------------------------------
  // Phases
  // ---------------------------------------------------------------------------

  List<JudgeCall> _waitForStart(Duration at, _View view) {
    if (!_inStartPosition(view)) {
      _prompt = _startHint;
      return const <JudgeCall>[];
    }
    if (!_isStill(at)) {
      _prompt = 'Hold still…';
      return const <JudgeCall>[];
    }
    _ruler = _rulerOf(view);
    _origin = _anchor(view);
    _atOriginAt = at;
    _onPlate = view.plate != null;
    _phase = RefereePhase.ready;
    _attempt++;
    _prompt = mode == JudgingMode.reps ? 'Go — reps are counted' : 'Go';
    return <JudgeCall>[
      JudgeCall(
        at: at,
        kind: JudgeCallKind.command,
        text: lift.startCommand,
        rep: mode == JudgingMode.attempt ? _attempt : null,
      ),
    ];
  }

  List<JudgeCall> _waitForMove(Duration at, _View view) {
    final travel = _travel(view);
    if (travel.abs() < RefereeTuning.leftStart) {
      _atOriginAt = at;
    }
    if (travel > RefereeTuning.moveStart) {
      // The rep began when the athlete left the start, a frame or two before it showed.
      final left = _atOriginAt;
      _beginRep(left != null && at - left < RefereeTuning.holdStill ? left : at);
      return _followRep(at, view);
    }
    // Settling in the start position moves the reference with the athlete.
    if (_isStill(at) && _inStartPosition(view)) {
      _origin = _anchor(view);
    }
    return const <JudgeCall>[];
  }

  void _beginRep(Duration at) {
    _repStartedAt = at;
    _phase = RefereePhase.lifting;
    _furthest = 0;
    _closest = double.infinity;
    _returning = false;
    _reached = false;
    _doubleMove = false;
    _commandGiven = false;
    _movedEarly = false;
    _furthestAt = at;
    _furthestMarked = 0;
    _pauseFrom = null;
    _pauseTravel = 0;
    _returnAt = null;
    _backAt = null;
    _unlockedSince = null;
    _prompt = '';
  }

  List<JudgeCall> _followRep(Duration at, _View view) {
    final travel = _travel(view);
    if (_targetSeen(view)) {
      _reached = true;
    }
    if (lift == CompetitionLift.muscleUp) {
      return _followMuscleUp(at, view, travel);
    }

    final calls = <JudgeCall>[];
    if (travel > _furthestMarked + RefereeTuning.stillRange) {
      _furthestAt = at;
      _furthestMarked = travel;
    }
    _furthest = math.max(_furthest, travel);
    if (!_returning && travel < _furthest - RefereeTuning.turnBack) {
      _returning = true;
      _returnAt = at;
      _closest = travel;
      if (_waitsForCommand && !_commandGiven) {
        _movedEarly = true;
      }
    }

    if (!_returning) {
      calls.addAll(_holdAtTurn(at, travel));
      return calls;
    }
    if (_backAt == null && _inStartPosition(view)) {
      _backAt = at;
    }

    _closest = math.min(_closest, travel);
    final nearStart = _closest < _furthest * 0.35;
    if (travel > _closest + RefereeTuning.doubleMove) {
      if (nearStart) {
        // Back up near the start and straight into the next rep without locking out.
        calls.addAll(_finishRep(at, view, lockedOut: false));
        if (_phase == RefereePhase.ready) {
          _beginRep(at);
          _furthest = travel;
        }
        return calls;
      }
      _doubleMove = true;
      _closest = travel;
    }

    final settled = mode == JudgingMode.reps || _isStill(at);
    if (_inStartPosition(view) && settled) {
      calls.addAll(_finishRep(at, view, lockedOut: true));
      return calls;
    }
    // Back near the start and settled, but the arms or knees never lock.
    if (travel < _furthest * 0.35 && _isStill(at)) {
      _unlockedSince ??= at;
      if (at - _unlockedSince! >= RefereeTuning.lockoutWait) {
        calls.addAll(_finishRep(at, view, lockedOut: false));
      }
    } else {
      _unlockedSince = null;
    }
    return calls;
  }

  /// Times the hold at the turning point, and gives the command when it was long enough.
  List<JudgeCall> _holdAtTurn(Duration at, double travel) {
    if (_furthest <= RefereeTuning.pauseDepth) {
      return const <JudgeCall>[];
    }
    // Moving on from where the hold began (deeper, usually) starts it again.
    if (_pauseFrom != null &&
        (travel - _pauseTravel).abs() > 2 * RefereeTuning.stillRange) {
      _pauseFrom = null;
    }
    if (_pauseFrom == null && _isStill(at)) {
      // Stillness is seen once it has lasted; it began that long ago.
      final began = at - RefereeTuning.holdStill;
      _pauseFrom = began > _furthestAt ? began : _furthestAt;
      _pauseTravel = travel;
    }
    final from = _pauseFrom;
    if (!_waitsForCommand || _commandGiven || from == null) {
      return const <JudgeCall>[];
    }
    final needed = plan.hasPause ? plan.pause : RefereeTuning.holdStill;
    if (at - from < needed) {
      _prompt = 'Pause…';
      return const <JudgeCall>[];
    }
    _commandGiven = true;
    _prompt = '';
    return <JudgeCall>[
      JudgeCall(at: at, kind: JudgeCallKind.command, text: lift.pauseCommand),
    ];
  }

  /// Whether the rep waits for a command at the turning point: a planned pause, or the
  /// competition bench.
  bool get _waitsForCommand =>
      plan.hasPause ||
      (lift == CompetitionLift.bench && mode == JudgingMode.attempt);

  /// How long the rep that ends at [at] took.
  RepTempo _tempoOf(Duration at) {
    final started = _repStartedAt ?? at;
    final turned = _returnAt ?? at;
    final back = _backAt ?? at;
    final pauseFrom = _pauseFrom;
    final first = _furthestAt - started;
    final pause = pauseFrom == null || turned < pauseFrom
        ? Duration.zero
        : turned - pauseFrom;
    final second = back > turned ? back - turned : Duration.zero;
    return lift.startsAtTop
        ? RepTempo(down: first, pause: pause, up: second)
        : RepTempo(down: second, pause: pause, up: first);
  }

  List<JudgeCall> _followMuscleUp(Duration at, _View view, double travel) {
    _furthest = math.max(_furthest, travel);
    final body = view.body;
    if (_reached && body != null && _elbowLocked(body) && _isStill(at)) {
      return _finishRep(at, view, lockedOut: true);
    }
    // Back down to the hang without finishing at the top.
    if (_furthest > 3 * RefereeTuning.moveStart &&
        travel < _furthest * 0.35 &&
        _isStill(at)) {
      return _finishRep(at, view, lockedOut: !_reached);
    }
    return const <JudgeCall>[];
  }

  List<JudgeCall> _waitForHang(Duration at, _View view) {
    if (_inStartPosition(view)) {
      _origin = _anchor(view);
      _phase = RefereePhase.ready;
    }
    return const <JudgeCall>[];
  }

  List<JudgeCall> _waitForNextAttempt(Duration at, _View view) {
    if (_inStartPosition(view)) {
      _outOfPositionSince = null;
      return const <JudgeCall>[];
    }
    _outOfPositionSince ??= at;
    if (at - _outOfPositionSince! >= RefereeTuning.rearmAfter) {
      _outOfPositionSince = null;
      _phase = RefereePhase.waiting;
      _ruler = 0;
      if (mode == JudgingMode.reps) {
        // A new set.
        _count = 0;
      }
      _prompt = _startHint;
    }
    return const <JudgeCall>[];
  }

  /// Judges the rep that just ended and says so.
  List<JudgeCall> _finishRep(
    Duration at,
    _View view, {
    required bool lockedOut,
  }) {
    // Too small or too quick to be an attempt: a shuffle in the start position, or the
    // pose jumping for a frame.
    final started = _repStartedAt;
    if (!_reached &&
        (_furthest < RefereeTuning.minimumAttempt ||
            (started != null && at - started < RefereeTuning.minimumRep))) {
      _phase = RefereePhase.ready;
      _origin = _anchor(view);
      return const <JudgeCall>[];
    }
    final tempo = _tempoOf(at);
    final fault = !_reached
        ? _targetFault
        : _movedEarly
        ? (plan.hasPause ? JudgeFault.pause : JudgeFault.press)
        : _tooFast(tempo)
        ? JudgeFault.tempo
        : _doubleMove
        ? JudgeFault.doubleMove
        : !lockedOut
        ? _lockFault
        : null;
    final good = fault == null;

    if (mode == JudgingMode.reps) {
      if (good) {
        _count++;
      }
      final number = _spoken(_count);
      // Only a real lockout is the new top; a rep that turned short of it is not.
      if (lockedOut) {
        _origin = _anchor(view);
      }
      _phase = lift == CompetitionLift.muscleUp
          ? RefereePhase.returning
          : RefereePhase.ready;
      _prompt = good ? '' : fault.word;
      final calls = <JudgeCall>[
        JudgeCall(
          at: at,
          kind: JudgeCallKind.count,
          text: good ? '$number!' : '$number! ${fault.word}',
          rep: _count + (good ? 0 : 1),
          isGood: good,
          fault: fault,
          tempo: tempo,
        ),
      ];
      final target = plan.reps;
      if (good && target != null && _count >= target) {
        _phase = RefereePhase.done;
        _prompt = 'Set done — $_count of $target';
        calls.add(
          JudgeCall(at: at, kind: JudgeCallKind.command, text: lift.endCommand),
        );
      }
      return calls;
    }

    _count++;
    _phase = RefereePhase.done;
    _prompt = good ? 'Good lift' : 'No lift — ${fault.word}';
    return <JudgeCall>[
      JudgeCall(
        at: at,
        kind: JudgeCallKind.command,
        text: lift.endCommand,
        rep: _attempt,
      ),
      JudgeCall(
        at: at,
        kind: JudgeCallKind.verdict,
        text: good ? 'Good lift!' : 'No lift! ${fault.word}',
        rep: _attempt,
        isGood: good,
        fault: fault,
        tempo: tempo,
      ),
    ];
  }

  /// Whether the rep was lowered faster than the plan asks.
  bool _tooFast(RepTempo tempo) =>
      plan.hasLowering && tempo.down < plan.lowering - SetPlan.loweringSlack;

  // ---------------------------------------------------------------------------
  // The lift's rules
  // ---------------------------------------------------------------------------

  /// Whether the frame shows what this lift is judged on.
  bool _canJudge(_View view) {
    if (view.plate != null) {
      // The squat's depth is still read from the hip and the knee.
      return lift == CompetitionLift.bench || view.body?.knee != null;
    }
    // A set measured on the plate cannot switch to the hands half-way.
    if (_onPlate && _phase != RefereePhase.waiting) {
      return false;
    }
    final body = view.body;
    if (body == null) {
      return false;
    }
    return switch (lift) {
      CompetitionLift.squat => body.knee != null,
      CompetitionLift.pullUp =>
        body.elbow != null && body.wrist != null && body.nose != null,
      _ => body.elbow != null && body.wrist != null,
    };
  }

  bool _elbowLocked(LiveBody body) =>
      (body.elbowAngle ?? 0) >= RefereeTuning.lockedElbow;

  bool _inStartPosition(_View view) {
    final body = view.body;
    if (lift == CompetitionLift.bench && view.plate != null) {
      // On the bench the arms are not trusted: on the example clips the model put the
      // elbow at 174° with the bar on the chest. The bar must be back up.
      return _phase == RefereePhase.waiting ||
          _travel(view) < 1.5 * RefereeTuning.moveStart;
    }
    if (body == null) {
      return false;
    }
    final wrist = body.wrist;
    switch (lift) {
      case CompetitionLift.squat:
        final standing =
            (body.kneeAngle ?? 0) >= RefereeTuning.lockedKnee &&
            (body.hipAngle ?? 180) >= 150;
        // On the plate, the bar must also be back up: the pose of a squatter under a
        // rack can look straight-legged for a frame.
        return standing &&
            (view.plate == null ||
                _phase == RefereePhase.waiting ||
                _travel(view) < 1.5 * RefereeTuning.moveStart);
      case CompetitionLift.bench:
        // Lying down, arms straight up: the hands far from the shoulders.
        return _elbowLocked(body) &&
            wrist != null &&
            _gap(body.shoulder, wrist) > 0.6 * body.torso;
      case CompetitionLift.dip:
        return _elbowLocked(body) &&
            wrist != null &&
            wrist.y > body.shoulder.y &&
            (body.kneeAngle ?? 180) >= 140;
      case CompetitionLift.pullUp:
      case CompetitionLift.muscleUp:
        // Hanging: the hands well above the shoulders.
        return _elbowLocked(body) &&
            wrist != null &&
            body.shoulder.y - wrist.y > 0.4 * body.torso;
    }
  }

  /// Whether the target is past, on a pose that did not jump to get there.
  bool _targetSeen(_View view) {
    final margin = _targetMargin(view);
    final previous = _previousMargin;
    _previousMargin = margin;
    if (margin == null || margin < 0 || previous == null) {
      return false;
    }
    return previous >= 0 || margin - previous <= RefereeTuning.targetJump;
  }

  /// How far past the target the rep is, in rulers; negative short of it.
  ///
  /// Read from the unsmoothed pose: the bottom of a quick rep lasts a couple of frames,
  /// and smoothing would average it away.
  double? _targetMargin(_View view) {
    if (lift == CompetitionLift.bench) {
      return _travel(view) - 3 * RefereeTuning.moveStart;
    }
    final body = view.raw ?? view.body;
    if (body == null) {
      return null;
    }
    final ruler = _ruler > 0 ? _ruler : body.torso;
    switch (lift) {
      case CompetitionLift.squat:
        final knee = body.knee;
        return knee == null
            ? null
            : (body.hip.y - knee.y) / ruler + RefereeTuning.squatTolerance;
      case CompetitionLift.dip:
        final elbow = body.elbow;
        final needed = switch (dipStandard) {
          DipDepthStandard.upperArmBelowHorizontal =>
            -RefereeTuning.dipTolerance,
          DipDepthStandard.shoulderBelowElbow => RefereeTuning.dipStrictDrop,
        };
        return elbow == null
            ? null
            : (body.shoulder.y - elbow.y) / ruler - needed;
      case CompetitionLift.pullUp:
        final nose = body.nose;
        final wrist = body.wrist;
        if (nose == null || wrist == null) {
          return null;
        }
        final chin = nose.y / ruler + RefereeTuning.noseToChin;
        final bar = wrist.y / ruler - RefereeTuning.wristToBar;
        return bar - chin;
      case CompetitionLift.muscleUp:
        final wrist = body.wrist;
        return wrist == null
            ? null
            : (wrist.y - body.shoulder.y) / ruler - RefereeTuning.overTheBar;
      case CompetitionLift.bench:
        return null;
    }
  }

  JudgeFault get _targetFault => switch (lift) {
    CompetitionLift.squat => JudgeFault.depth,
    CompetitionLift.dip => JudgeFault.angle,
    CompetitionLift.pullUp => JudgeFault.chin,
    CompetitionLift.muscleUp => JudgeFault.transition,
    CompetitionLift.bench => JudgeFault.press,
  };

  JudgeFault get _lockFault =>
      lift == CompetitionLift.squat ? JudgeFault.knees : JudgeFault.elbows;

  String get _startHint => switch (lift) {
    CompetitionLift.squat => 'Stand tall, knees locked',
    CompetitionLift.bench => 'Arms locked, bar over the shoulders',
    CompetitionLift.dip => 'Support on the bars, arms locked',
    CompetitionLift.pullUp || CompetitionLift.muscleUp =>
      'Hang with the arms straight',
  };

  /// The point whose travel is the rep: the plate on a barbell lift, else the hands for
  /// the bench and the shoulders for the rest.
  double _anchor(_View view) {
    final plate = view.plate;
    if (plate != null) {
      return plate.y;
    }
    final body = view.body!;
    return lift == CompetitionLift.bench
        ? (body.wrist?.y ?? body.shoulder.y)
        : body.shoulder.y;
  }

  /// The length distances are measured in: a torso, or the plate's diameter.
  double _rulerOf(_View view) {
    final plate = view.plate;
    return plate != null ? 2 * plate.radius : view.body!.torso;
  }

  /// How far the rep has gone from the start, in rulers, positive into the rep.
  double _travel(_View view) {
    final ruler = _ruler > 0 ? _ruler : _rulerOf(view);
    final moved = (_anchor(view) - _origin) / ruler;
    return lift.startsAtTop ? moved : -moved;
  }

  // ---------------------------------------------------------------------------
  // Signal
  // ---------------------------------------------------------------------------

  /// Smooths each joint over time, so one jittery frame neither starts nor ends a rep.
  PoseFrame _smooth(PoseFrame frame) {
    const weight = RefereeTuning.smoothing;
    final joints = <Joint>[];
    for (final joint in frame.joints) {
      final previous = _smoothed[joint.name];
      final next =
          previous == null || joint.confidence < LiveBody.minimumConfidence
          ? joint
          : Joint(
              name: joint.name,
              x: weight * joint.x + (1 - weight) * previous.x,
              y: weight * joint.y + (1 - weight) * previous.y,
              confidence: joint.confidence,
            );
      if (next.confidence >= LiveBody.minimumConfidence) {
        _smoothed[joint.name] = next;
      }
      joints.add(next);
    }
    return PoseFrame(timestamp: frame.timestamp, joints: joints);
  }

  void _remember(Duration at, _View view) {
    // Raw positions: dividing each by its own frame's torso would make the torso's
    // wobble look like movement.
    _frameRuler = _rulerOf(view);
    _track.add((at: at, value: _anchor(view)));
    final from = at - RefereeTuning.holdStill;
    while (_track.length > 2 && _track[1].at <= from) {
      _track.removeAt(0);
    }
  }

  /// Whether the anchor has stayed put for [RefereeTuning.holdStill].
  bool _isStill(Duration at) {
    if (_track.length < 3 ||
        at - _track.first.at < RefereeTuning.holdStill * 0.75) {
      return false;
    }
    var low = double.infinity;
    var high = double.negativeInfinity;
    for (final sample in _track) {
      low = math.min(low, sample.value);
      high = math.max(high, sample.value);
    }
    final ruler = _ruler > 0 ? _ruler : _frameRuler;
    return (high - low) / ruler < RefereeTuning.stillRange;
  }

  static double _gap(LivePoint a, LivePoint b) =>
      math.sqrt(math.pow(a.x - b.x, 2) + math.pow(a.y - b.y, 2));

  static const List<String> _numbers = <String>[
    'Zero', 'One', 'Two', 'Three', 'Four', 'Five', 'Six', 'Seven', 'Eight', 'Nine',
    'Ten', 'Eleven', 'Twelve', 'Thirteen', 'Fourteen', 'Fifteen', 'Sixteen',
    'Seventeen', 'Eighteen', 'Nineteen', 'Twenty',
  ];

  static String _spoken(int count) =>
      count < _numbers.length ? _numbers[count] : '$count';
}

/// What one frame shows: the smoothed pose, the raw pose, and the plate.
class _View {
  const _View({required this.body, required this.raw, required this.plate});

  final LiveBody? body;
  final LiveBody? raw;
  final PlateSighting? plate;
}
