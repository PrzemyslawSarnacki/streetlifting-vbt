import 'competition_lift.dart';
import 'judge_call.dart';

/// What the referee is judging for.
enum SessionKind {
  /// Any set: attempts or reps, pauses, tempo, rep targets, variations.
  training,

  /// A meet: three single attempts per lift, the full commands, a clock to start.
  competition;

  String get label => switch (this) {
    SessionKind.training => 'Training',
    SessionKind.competition => 'Competition',
  };
}

/// One judged competition attempt.
class AttemptResult {
  const AttemptResult({required this.good, this.fault, this.kg, this.clipId});

  final bool good;
  final JudgeFault? fault;

  /// The weight declared for the attempt, if one was.
  final double? kg;

  /// The VAR recording of the attempt, once saved.
  final String? clipId;

  AttemptResult withClip(String clipId) =>
      AttemptResult(good: good, fault: fault, kg: kg, clipId: clipId);
}

/// A lifter's three attempts at one lift: what was declared and how each went.
class CompetitionCard {
  const CompetitionCard({
    this.declared = const <double?>[null, null, null],
    this.results = const <AttemptResult>[],
  });

  /// Attempts per lift.
  static const int attempts = 3;

  /// The weight declared for each attempt, first to third.
  final List<double?> declared;
  final List<AttemptResult> results;

  /// The number of the next attempt, 1 to 3.
  int get next => results.length + 1;

  bool get isOver => results.length >= attempts;

  /// The weight declared for the next attempt.
  double? get nextKg => isOver ? null : declared[results.length];

  /// The heaviest good attempt with a weight.
  double? get best {
    double? best;
    for (final result in results) {
      final kg = result.kg;
      if (result.good && kg != null && (best == null || kg > best)) {
        best = kg;
      }
    }
    return best;
  }

  /// Declares [kg] for [attempt] (1 to 3); `null` clears it.
  CompetitionCard declare(int attempt, double? kg) => CompetitionCard(
    declared: <double?>[
      for (var i = 0; i < attempts; i++) i == attempt - 1 ? kg : declared[i],
    ],
    results: results,
  );

  CompetitionCard record(AttemptResult result) => isOver
      ? this
      : CompetitionCard(
          declared: declared,
          results: <AttemptResult>[...results, result],
        );

  /// Links [attempt]'s VAR recording.
  CompetitionCard withClip(int attempt, String clipId) => CompetitionCard(
    declared: declared,
    results: <AttemptResult>[
      for (final (index, result) in results.indexed)
        index == attempt - 1 ? result.withClip(clipId) : result,
    ],
  );
}

/// The sum of each lift's best attempt; `null` until one has a good weighed attempt.
double? competitionTotal(Map<CompetitionLift, CompetitionCard> cards) {
  double? total;
  for (final card in cards.values) {
    final best = card.best;
    if (best != null) {
      total = (total ?? 0) + best;
    }
  }
  return total;
}
