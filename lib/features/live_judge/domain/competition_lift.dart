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
/// * **Muscle-up** — not in the ISF rules. It is judged like the pull-up: "Start!" from a
///   still dead hang, "Finish!" once the athlete is still above the bar with the arms
///   locked.
enum CompetitionLift {
  squat,
  bench,
  dip,
  pullUp,
  muscleUp;

  String get label => switch (this) {
    CompetitionLift.squat => 'Squat',
    CompetitionLift.bench => 'Bench press',
    CompetitionLift.dip => 'Dip',
    CompetitionLift.pullUp => 'Pull-up',
    CompetitionLift.muscleUp => 'Muscle-up',
  };

  /// The rulebook the commands follow, shown to the athlete.
  String get rulebook => switch (this) {
    CompetitionLift.squat || CompetitionLift.bench => 'Powerlifting commands',
    CompetitionLift.dip || CompetitionLift.pullUp => 'ISF streetlifting rules',
    CompetitionLift.muscleUp => 'Judged like an ISF pull-up',
  };

  /// The command that starts the attempt.
  String get startCommand => switch (this) {
    CompetitionLift.squat => 'Squat!',
    _ => 'Start!',
  };

  /// The command that ends a single attempt.
  String get endCommand => switch (this) {
    CompetitionLift.squat || CompetitionLift.bench => 'Rack!',
    _ => 'Finish!',
  };

  /// Whether the lift moves a barbell, whose plate the referee can follow.
  /// The command that ends a planned pause: the athlete may finish the rep.
  String get pauseCommand => switch (this) {
    CompetitionLift.bench => 'Press!',
    CompetitionLift.squat || CompetitionLift.dip => 'Up!',
    CompetitionLift.pullUp || CompetitionLift.muscleUp => 'Down!',
  };

  bool get isBarbell =>
      this == CompetitionLift.squat || this == CompetitionLift.bench;

  /// Whether the lift starts at the top and goes down first.
  bool get startsAtTop => switch (this) {
    CompetitionLift.squat || CompetitionLift.bench || CompetitionLift.dip => true,
    CompetitionLift.pullUp || CompetitionLift.muscleUp => false,
  };

  /// The exercise in the catalogue a recording of this lift is linked to.
  String get exerciseId => switch (this) {
    CompetitionLift.squat => 'barbell-back-squat',
    CompetitionLift.bench => 'barbell-bench-press',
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
