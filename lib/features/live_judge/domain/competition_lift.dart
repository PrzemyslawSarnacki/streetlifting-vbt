/// A lift the live referee can judge, with the commands of its rulebook.
///
/// ## Where the commands come from
///
/// * **Pull-up and dip** — ISF technical rules (edition 3.1, 10/12/2020), sections 2.2–2.5:
///   "Start!" once the athlete is in the starting position and stops moving, "Finish!" once
///   the body is motionless at the end. In a set for reps (multilift) the referee instead
///   counts each rep in the starting position — "One!", "Two!" — and repeats the previous
///   count with the fault for a rep that does not count: "Two! Elbows!".
/// * **Squat and bench** — the powerlifting commands: "Squat!" and "Rack!"; "Start!",
///   "Press!" and "Rack!".
/// * **Deadlift** — the powerlifting way: no start command (the lifter pulls when
///   ready), "Down!" once the bar is locked out and still; lowering before it is a no
///   lift.
/// * **Muscle-up** — not in the ISF rules. It is judged like the pull-up: "Start!" from a
///   still dead hang, "Finish!" once the athlete is still above the bar with the arms
///   locked.
enum CompetitionLift {
  squat,
  bench,
  deadlift,
  dip,
  pullUp,
  muscleUp;

  String get label => switch (this) {
    CompetitionLift.squat => 'Squat',
    CompetitionLift.bench => 'Bench press',
    CompetitionLift.deadlift => 'Deadlift',
    CompetitionLift.dip => 'Dip',
    CompetitionLift.pullUp => 'Pull-up',
    CompetitionLift.muscleUp => 'Muscle-up',
  };

  /// The rulebook the commands follow, shown to the athlete.
  String get rulebook => switch (this) {
    CompetitionLift.squat ||
    CompetitionLift.bench ||
    CompetitionLift.deadlift => 'Powerlifting commands',
    CompetitionLift.dip || CompetitionLift.pullUp => 'ISF streetlifting rules',
    CompetitionLift.muscleUp => 'Judged like an ISF pull-up',
  };

  /// The command that starts the attempt; empty for the deadlift, which has none.
  String get startCommand => switch (this) {
    CompetitionLift.squat => 'Squat!',
    CompetitionLift.deadlift => '',
    _ => 'Start!',
  };

  /// The command that ends a single attempt; empty for the deadlift, whose "Down!"
  /// comes at the top.
  String get endCommand => switch (this) {
    CompetitionLift.squat || CompetitionLift.bench => 'Rack!',
    CompetitionLift.deadlift => '',
    _ => 'Finish!',
  };

  /// Whether the lift moves a barbell, whose plate the referee can follow.
  /// The command at the turning point, after the hold there: the athlete may finish the
  /// rep. The deadlift's is its "Down!".
  String get pauseCommand => switch (this) {
    CompetitionLift.bench => 'Press!',
    CompetitionLift.squat || CompetitionLift.dip => 'Up!',
    CompetitionLift.pullUp ||
    CompetitionLift.muscleUp ||
    CompetitionLift.deadlift => 'Down!',
  };

  /// Whether the lift moves a barbell, whose plate the referee can follow.
  bool get isBarbell =>
      this == CompetitionLift.squat ||
      this == CompetitionLift.bench ||
      this == CompetitionLift.deadlift;

  /// What getting set looks like before the start: a walk-out (or unrack) moves the
  /// bar sideways, getting onto the dip bars lifts the shoulders, a hang begins with
  /// the hands coming up to the bar. After it, a
  /// short hold is enough; without it the referee waits longer, so standing in the rack
  /// or next to the bars is not taken for the start.
  SetupMove get setupMove => switch (this) {
    CompetitionLift.squat || CompetitionLift.bench => SetupMove.sideways,
    CompetitionLift.dip => SetupMove.up,
    CompetitionLift.pullUp || CompetitionLift.muscleUp => SetupMove.grip,
    CompetitionLift.deadlift => SetupMove.none,
  };

  /// Whether the lift starts at the top and goes down first.
  bool get startsAtTop => switch (this) {
    CompetitionLift.squat ||
    CompetitionLift.bench ||
    CompetitionLift.dip => true,
    CompetitionLift.pullUp ||
    CompetitionLift.muscleUp ||
    CompetitionLift.deadlift => false,
  };

  /// The exercise in the catalogue a recording of this lift is linked to.
  String get exerciseId => switch (this) {
    CompetitionLift.squat => 'barbell-back-squat',
    CompetitionLift.bench => 'barbell-bench-press',
    CompetitionLift.deadlift => 'barbell-deadlift',
    CompetitionLift.dip => 'streetlifting-weighted-dip',
    CompetitionLift.pullUp => 'streetlifting-weighted-pull-up',
    CompetitionLift.muscleUp => 'streetlifting-muscle-up',
  };

  /// How to film it so the referee can see what it judges.
  String get filmingTip => switch (this) {
    CompetitionLift.squat =>
      'Film from the side at hip height, the whole body in the picture.',
    CompetitionLift.bench =>
      'Film from the side at bench height, bar and arms in the picture.',
    CompetitionLift.deadlift =>
      'Film from the side at hip height, the plate and the whole body in the picture.',
    CompetitionLift.dip =>
      'Film from the side, shoulders and elbows clearly visible.',
    CompetitionLift.pullUp || CompetitionLift.muscleUp =>
      'Film from the side, from the hands on the bar down to the feet.',
  };

  static CompetitionLift? fromName(String? name) {
    for (final lift in values) {
      if (lift.name == name) {
        return lift;
      }
    }
    return null;
  }
}

/// The move that shows the athlete has got set: see [CompetitionLift.setupMove].
enum SetupMove {
  /// The bar carried sideways out of the rack (walk-out, unrack).
  sideways,

  /// The shoulders lifted onto the dip bars: until then the athlete stands on the floor.
  up,

  /// Hands off the bar, then hanging from it.
  grip,

  /// Nothing to wait for: the deadlift starts when the bar leaves the floor.
  none,
}

/// How the referee runs the set.
enum JudgingMode {
  /// One competition attempt: start command, end command, then the verdict.
  attempt,

  /// A set for reps, counted the ISF multilift way: "One!", "Two!", "Two! Elbows!".
  reps;

  String get label => switch (this) {
    JudgingMode.attempt => 'Single attempt',
    JudgingMode.reps => 'Count reps',
  };

  static JudgingMode fromName(String? name) =>
      name == JudgingMode.reps.name ? JudgingMode.reps : JudgingMode.attempt;
}
