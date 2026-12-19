import 'competition_lift.dart';

/// How the athlete means to do the set: the pause, the lowering tempo and the reps.
///
/// "A 2-second paused bench for 3": [pause] 2 s, [reps] 3. The referee waits until the
/// bar has been still on the chest for 2 s, says "Press!", counts each rep, and says
/// "Rack!" after the third good one.
class SetPlan {
  const SetPlan({
    this.pause = Duration.zero,
    this.lowering = Duration.zero,
    this.reps,
  });

  factory SetPlan.fromJson(Map<String, dynamic> json) => SetPlan(
    pause: Duration(milliseconds: (json['pauseMs'] as num?)?.toInt() ?? 0),
    lowering: Duration(milliseconds: (json['loweringMs'] as num?)?.toInt() ?? 0),
    reps: (json['reps'] as num?)?.toInt(),
  );

  /// How long to hold still at the turning point (the bottom, or the top of a
  /// pull-up) before the command to finish the rep. Zero: no pause.
  final Duration pause;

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

  /// The plan as [lift] can follow it.
  SetPlan forLift(CompetitionLift lift) =>
      supportsTempo(lift) ? this : SetPlan(reps: reps);

  /// The plan in a few words: "2 s pause · 3 s down · 3 reps".
  String get summary => <String>[
    if (hasPause) '${_seconds(pause)} s pause',
    if (hasLowering) '${_seconds(lowering)} s down',
    if (reps != null) '$reps reps',
  ].join(' · ');

  SetPlan copyWith({
    Duration? pause,
    Duration? lowering,
    int? reps,
    bool clearReps = false,
  }) => SetPlan(
    pause: pause ?? this.pause,
    lowering: lowering ?? this.lowering,
    reps: clearReps ? null : (reps ?? this.reps),
  );

  Map<String, dynamic> toJson() => <String, dynamic>{
    'pauseMs': pause.inMilliseconds,
    'loweringMs': lowering.inMilliseconds,
    'reps': ?reps,
  };

  static String _seconds(Duration value) {
    final seconds = value.inMilliseconds / 1000;
    return seconds == seconds.roundToDouble()
        ? seconds.toStringAsFixed(0)
        : seconds.toStringAsFixed(1);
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
