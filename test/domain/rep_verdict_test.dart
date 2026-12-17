import 'package:flutter_test/flutter_test.dart';
import 'package:lift_judge/domain/entities/exercise.dart';
import 'package:lift_judge/domain/entities/metrics.dart';
import 'package:lift_judge/domain/entities/rep.dart';

Rep _rep(
  DepthStatus depth, {
  DepthRule rule = DepthRule.upperArmBelowElbow,
  List<DepthStatus> checks = const <DepthStatus>[],
}) => Rep(
  index: 0,
  metrics: Metrics.empty,
  depth: DepthJudgement(status: depth, rule: rule, note: 'why'),
  checks: <LiftCheck>[
    for (final (index, status) in checks.indexed)
      LiftCheck(kind: LiftCheckKind.values[index], status: status, detail: 'x'),
  ],
);

void main() {
  const passed = DepthStatus.passed;
  const failed = DepthStatus.failed;
  const unclear = DepthStatus.inconclusive;

  group('Rep.verdict', () {
    test('passes only when every rule was met', () {
      expect(_rep(passed, checks: [passed, passed]).verdict, passed);
      expect(_rep(passed, checks: [passed, unclear]).verdict, unclear);
    });

    test('one broken rule fails the rep, even if depth is unclear', () {
      expect(_rep(passed, checks: [failed]).verdict, failed);
      expect(_rep(unclear, checks: [passed, failed]).verdict, failed);
      expect(_rep(failed, checks: [passed, passed]).verdict, failed);
    });

    test('hidden depth is unclear, never good', () {
      expect(_rep(unclear, checks: [passed, passed]).verdict, unclear);
    });

    test('a lift without a depth rule is judged on the other rules', () {
      expect(_rep(unclear, rule: DepthRule.none).verdict, unclear);
      expect(
        _rep(unclear, rule: DepthRule.none, checks: [passed]).verdict,
        passed,
      );
    });

    test('checks and notes survive storage', () {
      final rep = _rep(passed, checks: [passed, failed]);

      expect(Rep.fromJson(rep.toJson()), rep);
    });

    test('reps stored before checks existed still load', () {
      final json = _rep(passed).toJson()..remove('checks');

      expect(Rep.fromJson(json).verdict, passed);
    });
  });
}
