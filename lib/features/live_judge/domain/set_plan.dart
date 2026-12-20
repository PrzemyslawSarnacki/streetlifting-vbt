import 'competition_lift.dart';

/// How the athlete means to do the set: the pause, the lowering tempo and the reps.
///
/// "A 2-second paused bench for 3": [pause] 2 s, [reps] 3. The referee waits until the
/// bar has been still on the chest for 2 s, says "Press!", counts each rep, and says
/// "Rack!" after the third good one.
class SetPlan {
  const SetPlan({
    this.pause = Duration.zero,
    this.pauseAt = PausePoint.turn,
    this.lowering = Duration.zero,
    this.reps,
    this.setupTime = Duration.zero,
    this.deadliftFrom = DeadliftStart.floor,
  });

  factory SetPlan.fromJson(Map<String, dynamic> json) => SetPlan(
    pause: Duration(milliseconds: (json['pauseMs'] as num?)?.toInt() ?? 0),
    pauseAt: PausePoint.fromName(json['pauseAt'] as String?),
    lowering: Duration(
      milliseconds: (json['loweringMs'] as num?)?.toInt() ?? 0,
    ),
    reps: (json['reps'] as num?)?.toInt(),
    setupTime: Duration(milliseconds: (json['setupMs'] as num?)?.toInt() ?? 0),
    deadliftFrom: DeadliftStart.fromName(json['deadliftFrom'] as String?),
  );

  /// How long to hold still at [pauseAt] before the command to go on. Zero: no pause.
  final Duration pause;

  /// Where in the rep the pause is held.
  final PausePoint pauseAt;

  /// Time to place the phone and get to the bar before the referee starts watching.
  final Duration setupTime;

  /// Where the deadlift's bar starts: the floor, blocks, or pins above the knee.
  final DeadliftStart deadliftFrom;

  /// The least time the lowering should take, the first number of a tempo like 3-2-X.
  /// Zero: any speed.
  final Duration lowering;

  /// Good reps to do; `null` counts until the athlete stops.
  final int? reps;

  /// How much faster than [lowering] a rep may go down and still pass: the referee
  /// sees the movement start a little late, and the athlete counts in their head.
  static const Duration loweringSlack = Duration(milliseconds: 500);

  static const SetPlan free = SetPlan();

  bool get hasPause => pause > Duration.zero;
  bool get hasLowering => lowering > Duration.zero;
  bool get isFree => !hasPause && !hasLowering && reps == null;

  /// Whether [lift] can follow this plan: a muscle-up finishes at the top, so there is
  /// nothing to pause on, and its lowering is not part of the lift.
  static bool supportsTempo(CompetitionLift lift) =>
      lift != CompetitionLift.muscleUp;

  /// The plan as [lift] can follow it: a pause where the lift has no such point moves
  /// to the lift's first one.
  SetPlan forLift(CompetitionLift lift) {
    if (!supportsTempo(lift)) {
      return SetPlan(reps: reps, setupTime: setupTime);
    }
    final points = PausePoint.forLift(lift);
    final plan = lift == CompetitionLift.deadlift
        ? this
        : copyWith(deadliftFrom: DeadliftStart.floor);
    return points.contains(pauseAt)
        ? plan
        : plan.copyWith(pauseAt: points.first);
  }

  /// The plan in a few words: "2 s pause above the knee · 3 s down · 3 reps".
  String summaryFor(CompetitionLift lift) => <String>[
    if (lift == CompetitionLift.deadlift && deadliftFrom != DeadliftStart.floor)
      deadliftFrom.label,
    if (hasPause) '${_seconds(pause)} s pause ${pauseAt.where(lift)}',
    if (hasLowering) '${_seconds(lowering)} s down',
    if (reps != null) '$reps reps',
  ].join(' · ');

  SetPlan copyWith({
    Duration? pause,
    PausePoint? pauseAt,
    Duration? lowering,
    int? reps,
    bool clearReps = false,
    Duration? setupTime,
    DeadliftStart? deadliftFrom,
  }) => SetPlan(
    pause: pause ?? this.pause,
    pauseAt: pauseAt ?? this.pauseAt,
    lowering: lowering ?? this.lowering,
    reps: clearReps ? null : (reps ?? this.reps),
    setupTime: setupTime ?? this.setupTime,
    deadliftFrom: deadliftFrom ?? this.deadliftFrom,
  );

  Map<String, dynamic> toJson() => <String, dynamic>{
    'pauseMs': pause.inMilliseconds,
    'pauseAt': pauseAt.name,
    'loweringMs': lowering.inMilliseconds,
    'reps': ?reps,
    'setupMs': setupTime.inMilliseconds,
    'deadliftFrom': deadliftFrom.name,
  };

  static String _seconds(Duration value) {
    final seconds = value.inMilliseconds / 1000;
    return seconds == seconds.roundToDouble()
        ? seconds.toStringAsFixed(0)
        : seconds.toStringAsFixed(1);
  }
}

/// Where the deadlift's bar starts.
enum DeadliftStart {
  floor('From the floor'),

  /// Block pull: the bar on blocks, still below the knee.
  belowKnee('Blocks, below the knee'),

  /// Rack pull: the bar on the pins above the knee.
  aboveKnee('Rack pull, above the knee');

  const DeadliftStart(this.label);

  final String label;

  static DeadliftStart fromName(String? name) {
    for (final start in values) {
      if (start.name == name) return start;
    }
    return floor;
  }
}

/// Where in a rep a planned pause is held.
enum PausePoint {
  /// The turning point: the bottom of a squat, dip or bench, the top of a pull-up or
  /// deadlift.
  turn,

  /// The start position, between reps: a dead hang before each pull-up, the locked-out
  /// support before each dip.
  start,

  /// Deadlift: the bar just off the floor, below the knee.
  belowKnee,

  /// Deadlift: the bar just above the knee.
  aboveKnee;

  /// The pause points [lift] has, the usual one first.
  static List<PausePoint> forLift(CompetitionLift lift) => switch (lift) {
    CompetitionLift.squat || CompetitionLift.bench => const <PausePoint>[turn],
    CompetitionLift.deadlift => const <PausePoint>[aboveKnee, belowKnee],
    CompetitionLift.dip ||
    CompetitionLift.pullUp => const <PausePoint>[turn, start],
    CompetitionLift.muscleUp => const <PausePoint>[],
  };

  /// Where it is, in words: "at the bottom", "in the dead hang".
  String where(CompetitionLift lift) => switch (this) {
    turn => lift.startsAtTop ? 'at the bottom' : 'at the top',
    start => switch (lift) {
      CompetitionLift.pullUp => 'in the dead hang',
      CompetitionLift.dip => 'at lockout',
      _ => 'at the start',
    },
    belowKnee => 'below the knee',
    aboveKnee => 'above the knee',
  };

  /// What the referee says when the pause has been held: go on with the rep.
  String command(CompetitionLift lift) => switch (this) {
    turn => lift.pauseCommand,
    start => lift.startsAtTop ? 'Down!' : 'Up!',
    belowKnee || aboveKnee => 'Go!',
  };

  static PausePoint fromName(String? name) {
    for (final point in values) {
      if (point.name == name) return point;
    }
    return turn;
  }
}

/// How long one rep took: going down, held at the turning point, going up.
///
/// Physical directions, whatever the lift: a pull-up goes up first.
class RepTempo {
  const RepTempo({required this.down, required this.pause, required this.up});

  factory RepTempo.fromJson(Map<String, dynamic> json) => RepTempo(
    down: Duration(milliseconds: (json['downMs'] as num?)?.toInt() ?? 0),
    pause: Duration(milliseconds: (json['pauseMs'] as num?)?.toInt() ?? 0),
    up: Duration(milliseconds: (json['upMs'] as num?)?.toInt() ?? 0),
  );

  final Duration down;
  final Duration pause;
  final Duration up;

  /// "2.9 ↓ 2.1 ‖ 0.8 ↑", in seconds.
  String get label =>
      '${_tenths(down)} ↓  ${_tenths(pause)} ‖  ${_tenths(up)} ↑';

  Map<String, dynamic> toJson() => <String, dynamic>{
    'downMs': down.inMilliseconds,
    'pauseMs': pause.inMilliseconds,
    'upMs': up.inMilliseconds,
  };

  static String _tenths(Duration value) =>
      (value.inMilliseconds / 1000).toStringAsFixed(1);
}
