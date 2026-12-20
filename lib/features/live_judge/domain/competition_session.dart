import 'competition_lift.dart';
import 'judge_call.dart';

/// What the referee is judging for.
enum SessionKind {
  /// Any set: attempts or reps, pauses, tempo, rep targets, variations.
  training,

  /// A meet: single attempts with the full commands and a clock to start, one lifter
  /// after another.
  competition;

  String get label => switch (this) {
    SessionKind.training => 'Training',
    SessionKind.competition => 'Competition',
  };
}

/// One judged competition attempt. Whose attempt it was and at what weight is kept
/// by the meet's own software; the referee numbers attempts in the order it judged
/// them, so each matches its VAR recording.
class JudgedAttempt {
  const JudgedAttempt({
    required this.number,
    required this.lift,
    required this.good,
    this.fault,
    this.clipId,
  });

  /// 1 for the first attempt judged in this competition, then 2, 3, …
  final int number;
  final CompetitionLift lift;
  final bool good;
  final JudgeFault? fault;

  /// The VAR recording of the attempt, once saved.
  final String? clipId;

  JudgedAttempt withClip(String clipId) => JudgedAttempt(
    number: number,
    lift: lift,
    good: good,
    fault: fault,
    clipId: clipId,
  );
}

/// The attempts judged at a competition, oldest first: any number of lifters, any
/// number of attempts each.
class CompetitionSession {
  const CompetitionSession({this.attempts = const <JudgedAttempt>[]});

  final List<JudgedAttempt> attempts;

  /// The number the next attempt gets.
  int get next => attempts.isEmpty ? 1 : attempts.last.number + 1;

  JudgedAttempt? get last => attempts.isEmpty ? null : attempts.last;

  int get goodLifts => attempts.where((attempt) => attempt.good).length;
  int get noLifts => attempts.length - goodLifts;

  CompetitionSession record({
    required CompetitionLift lift,
    required bool good,
    JudgeFault? fault,
  }) => CompetitionSession(
    attempts: <JudgedAttempt>[
      ...attempts,
      JudgedAttempt(number: next, lift: lift, good: good, fault: fault),
    ],
  );

  /// Links attempt [number]'s VAR recording.
  CompetitionSession withClip(int number, String clipId) => CompetitionSession(
    attempts: <JudgedAttempt>[
      for (final attempt in attempts)
        attempt.number == number ? attempt.withClip(clipId) : attempt,
    ],
  );
}
