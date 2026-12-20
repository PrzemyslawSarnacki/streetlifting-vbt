import 'package:flutter_test/flutter_test.dart';
import 'package:lift_judge/features/live_judge/domain/competition_lift.dart';
import 'package:lift_judge/features/live_judge/domain/competition_session.dart';
import 'package:lift_judge/features/live_judge/domain/judge_call.dart';

void main() {
  test('numbers attempts in the order judged, with no limit', () {
    var session = const CompetitionSession();
    expect(session.next, 1);
    expect(session.last, isNull);
    for (var i = 0; i < 7; i++) {
      session = session.record(
        lift: CompetitionLift.squat,
        good: i.isEven,
        fault: i.isEven ? null : JudgeFault.depth,
      );
    }
    expect(session.attempts.map((a) => a.number), <int>[1, 2, 3, 4, 5, 6, 7]);
    expect(session.next, 8);
    expect(session.goodLifts, 4);
    expect(session.noLifts, 3);
    expect(session.last!.good, isTrue);
  });

  test('links a recording to its attempt', () {
    final session = const CompetitionSession()
        .record(lift: CompetitionLift.dip, good: true)
        .record(lift: CompetitionLift.dip, good: false)
        .withClip(2, 'clip-2');
    expect(session.attempts.first.clipId, isNull);
    expect(session.attempts.last.clipId, 'clip-2');
    expect(session.attempts.last.good, isFalse);
  });
}
