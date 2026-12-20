import 'package:flutter_test/flutter_test.dart';
import 'package:lift_judge/features/live_judge/domain/competition_card.dart';
import 'package:lift_judge/features/live_judge/domain/competition_lift.dart';
import 'package:lift_judge/features/live_judge/domain/judge_call.dart';

void main() {
  test('three attempts: declared weights, results, the best good one', () {
    var card = const CompetitionCard()
        .declare(1, 100)
        .declare(2, 105)
        .declare(3, 110);
    expect(card.next, 1);
    expect(card.nextKg, 100);

    card = card
        .record(const AttemptResult(good: true, kg: 100))
        .record(const AttemptResult(good: true, kg: 105))
        .record(
          const AttemptResult(good: false, kg: 110, fault: JudgeFault.depth),
        );
    expect(card.isOver, isTrue);
    expect(card.nextKg, isNull);
    expect(card.best, 105);

    // A fourth is not recorded.
    expect(card.record(const AttemptResult(good: true, kg: 120)).best, 105);
  });

  test('the VAR is linked to its attempt', () {
    final card = const CompetitionCard()
        .record(const AttemptResult(good: true))
        .record(const AttemptResult(good: false))
        .withClip(2, 'clip');
    expect(card.results.first.clipId, isNull);
    expect(card.results.last.clipId, 'clip');
    expect(card.results.last.good, isFalse);
  });

  test('the total adds each lift’s best', () {
    expect(
      competitionTotal(const <CompetitionLift, CompetitionCard>{}),
      isNull,
    );
    final cards = <CompetitionLift, CompetitionCard>{
      CompetitionLift.pullUp: const CompetitionCard().record(
        const AttemptResult(good: true, kg: 45),
      ),
      CompetitionLift.dip: const CompetitionCard()
          .record(const AttemptResult(good: true, kg: 80))
          .record(const AttemptResult(good: false, kg: 85)),
      CompetitionLift.squat: const CompetitionCard().record(
        const AttemptResult(good: false, kg: 150),
      ),
    };
    expect(competitionTotal(cards), 125);
  });
}
