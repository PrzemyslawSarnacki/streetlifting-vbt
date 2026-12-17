import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:lift_judge/domain/entities/lift_set.dart';
import 'package:lift_judge/domain/entities/rep.dart';

import '../support/fixtures.dart';

void main() {
  group('LiftSet', () {
    test('derives rep count, volume and aggregate metrics', () {
      final set = buildLiftSet(weightKg: 120);

      expect(set.repCount, 2);
      expect(set.volumeKg, closeTo(240, 1e-9));
      expect(set.aggregateMetrics.meanConcentricVelocity, closeTo(0.80, 1e-9));
    });

    test('requires at least one judged rep before the set counts as valid', () {
      final inconclusive = buildLiftSet(
        reps: <Rep>[
          buildRep(status: DepthStatus.inconclusive),
          buildRep(status: DepthStatus.inconclusive),
        ],
      );
      final mixed = buildLiftSet(
        reps: <Rep>[
          buildRep(status: DepthStatus.passed),
          buildRep(status: DepthStatus.failed),
        ],
      );
      final allValid = buildLiftSet(
        reps: <Rep>[buildRep(), buildRep(index: 1)],
      );

      expect(inconclusive.areAllRepsValid, isFalse);
      expect(mixed.areAllRepsValid, isFalse);
      expect(allValid.areAllRepsValid, isTrue);
    });

    test('round-trips through JSON with nested reps', () {
      final set = buildLiftSet().copyWith(
        note: 'felt heavy',
        rpe: 9,
        isWarmup: false,
        videoPath: '/tmp/set.mp4',
      );

      final encoded = jsonEncode(set.toJson());
      final decoded = LiftSet.fromJson(
        jsonDecode(encoded) as Map<String, dynamic>,
      );

      expect(decoded, set);
    });

    test('falls back to safe values when JSON is corrupt', () {
      final set = LiftSet.fromJson(<String, dynamic>{
        'id': 42,
        'exerciseName': null,
        'performedAt': 'not-a-date',
        'weightKg': 'heavy',
        'reps': 'nope',
      });

      expect(set.id, '42');
      expect(set.exerciseName, 'Unknown lift');
      expect(set.weightKg, 0);
      expect(set.reps, isEmpty);
      expect(set.performedAt.year, 1970);
    });
  });

  group('Rep', () {
    test('duration is the difference between offsets', () {
      final rep = buildRep(
        startOffset: const Duration(milliseconds: 200),
        endOffset: const Duration(milliseconds: 1200),
      );

      expect(rep.duration, const Duration(milliseconds: 1000));
      expect(rep.isDepthValid, isTrue);
    });
  });
}
