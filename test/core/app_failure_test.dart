import 'package:flutter_test/flutter_test.dart';
import 'package:lift_judge/core/error/app_failure.dart';

void main() {
  group('AppFailure.fromException', () {
    test('keeps a plain string message instead of replacing it', () {
      // The analysis pipeline reports actionable guidance as a String. Mapping it to
      // `unknown` used to surface "Something went wrong", which made every guidance
      // message — including the ones about a hand-marked plate — unreachable.
      final failure = AppFailure.fromException(
        'LiftJudge could not keep track of the plate you marked.',
      );

      expect(failure.kind, FailureKind.validation);
      expect(failure.userMessage, contains('plate you marked'));
      expect(failure.userMessage, isNot(contains('Something went wrong')));
    });

    test('passes an existing failure through unchanged', () {
      const original = AppFailure(
        kind: FailureKind.poseDetection,
        message: 'no pose',
      );

      expect(identical(AppFailure.fromException(original), original), isTrue);
    });

    test('ignores an empty string message', () {
      final failure = AppFailure.fromException('   ');
      expect(failure.kind, FailureKind.unknown);
    });
  });
}
