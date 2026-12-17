import 'package:flutter_test/flutter_test.dart';
import 'package:lift_judge/domain/entities/lift_set.dart';
import 'package:lift_judge/domain/entities/rep.dart';
import 'package:lift_judge/domain/repositories/lift_set_query.dart';

import '../support/fixtures.dart';

final DateTime _now = DateTime(2024, 6, 1, 12);

LiftSet setAt({
  required String id,
  required DateTime performedAt,
  String exerciseId = 'barbell-back-squat',
  String exerciseName = 'Barbell Back Squat',
  double weightKg = 100,
  String? note,
  int reps = 3,
  List<DepthStatus> depths = const <DepthStatus>[],
}) {
  return buildLiftSet(
    id: id,
    exerciseId: exerciseId,
    exerciseName: exerciseName,
    performedAt: performedAt,
    weightKg: weightKg,
    reps: <Rep>[
      for (var index = 0; index < reps; index++)
        buildRep(
          index: index,
          status: index < depths.length ? depths[index] : DepthStatus.passed,
        ),
    ],
  ).copyWith(note: note);
}

void main() {
  group('LiftSetQuery.matches', () {
    test('matches everything with no criteria', () {
      const query = LiftSetQuery();
      final set = setAt(id: 'a', performedAt: _now);

      expect(query.matches(set, _now), isTrue);
      expect(query.hasActiveFilters, isFalse);
      expect(query.activeFilterCount, 0);
    });

    test('filters by exercise', () {
      final query = const LiftSetQuery(exerciseIds: <String>{'dip'});
      final dip = setAt(
        id: 'a',
        performedAt: _now,
        exerciseId: 'dip',
        exerciseName: 'Weighted Dip',
      );
      final squat = setAt(id: 'b', performedAt: _now);

      expect(query.matches(dip, _now), isTrue);
      expect(query.matches(squat, _now), isFalse);
    });

    test('filters by date range relative to now', () {
      final query = const LiftSetQuery(dateRange: LogDateRange.lastSevenDays);
      final recent = setAt(
        id: 'a',
        performedAt: _now.subtract(const Duration(days: 3)),
      );
      final old = setAt(
        id: 'b',
        performedAt: _now.subtract(const Duration(days: 10)),
      );

      expect(query.matches(recent, _now), isTrue);
      expect(query.matches(old, _now), isFalse);
    });

    test('the all-time range includes everything', () {
      const query = LiftSetQuery();
      final ancient = setAt(id: 'a', performedAt: DateTime(1999));

      expect(query.matches(ancient, _now), isTrue);
    });

    test('filters by load bounds inclusively', () {
      const query = LiftSetQuery(minimumWeightKg: 100, maximumWeightKg: 120);

      expect(query.matches(setAt(id: 'a', performedAt: _now, weightKg: 100), _now), isTrue);
      expect(query.matches(setAt(id: 'b', performedAt: _now, weightKg: 120), _now), isTrue);
      expect(query.matches(setAt(id: 'c', performedAt: _now, weightKg: 99), _now), isFalse);
      expect(query.matches(setAt(id: 'd', performedAt: _now, weightKg: 121), _now), isFalse);
    });

    test('searches exercise names case-insensitively', () {
      const query = LiftSetQuery(searchText: 'SQUAT');
      final squat = setAt(id: 'a', performedAt: _now);

      expect(query.matches(squat, _now), isTrue);
      expect(query.matches(setAt(id: 'b', performedAt: _now, exerciseName: 'Dip'), _now), isFalse);
    });

    test('searches notes case-insensitively', () {
      const query = LiftSetQuery(searchText: 'belt');
      final withNote = setAt(
        id: 'a',
        performedAt: _now,
        note: 'Felt strong, added Belt',
      );
      final withoutNote = setAt(id: 'b', performedAt: _now);

      expect(query.matches(withNote, _now), isTrue);
      expect(query.matches(withoutNote, _now), isFalse);
    });

    test('ignores a whitespace-only search', () {
      const query = LiftSetQuery(searchText: '   ');

      expect(query.matches(setAt(id: 'a', performedAt: _now), _now), isTrue);
      expect(query.hasActiveFilters, isFalse);
    });

    test('depth=passed needs every judged rep to pass', () {
      const query = LiftSetQuery(depthFilter: DepthFilter.passed);

      expect(
        query.matches(
          setAt(id: 'a', performedAt: _now, depths: <DepthStatus>[
            DepthStatus.passed,
            DepthStatus.passed,
          ]),
          _now,
        ),
        isTrue,
      );
      expect(
        query.matches(
          setAt(id: 'b', performedAt: _now, depths: <DepthStatus>[
            DepthStatus.passed,
            DepthStatus.failed,
          ]),
          _now,
        ),
        isFalse,
      );
    });

    test('depth=failed needs at least one failure', () {
      const query = LiftSetQuery(depthFilter: DepthFilter.failed);

      expect(
        query.matches(
          setAt(id: 'a', performedAt: _now, depths: <DepthStatus>[
            DepthStatus.passed,
            DepthStatus.failed,
          ]),
          _now,
        ),
        isTrue,
      );
      expect(
        query.matches(
          setAt(id: 'b', performedAt: _now, depths: <DepthStatus>[DepthStatus.passed]),
          _now,
        ),
        isFalse,
      );
    });

    test('an inconclusive rep is not counted as a failure', () {
      // "Could not judge" asks the athlete to refilm; "too high" asks them to squat
      // deeper. Conflating them would hide sets behind a filter they do not belong in.
      const failed = LiftSetQuery(depthFilter: DepthFilter.failed);
      // A single rep, so the set contains *only* an unjudgeable rep.
      final inconclusive = setAt(
        id: 'a',
        performedAt: _now,
        reps: 1,
        depths: <DepthStatus>[DepthStatus.inconclusive],
      );

      expect(failed.matches(inconclusive, _now), isFalse);
      expect(const LiftSetQuery(depthFilter: DepthFilter.passed).matches(inconclusive, _now), isFalse);
    });

    test('combines criteria with AND', () {
      const query = LiftSetQuery(
        exerciseIds: <String>{'dip'},
        minimumWeightKg: 40,
        dateRange: LogDateRange.lastSevenDays,
      );

      expect(
        query.matches(
          setAt(
            id: 'a',
            performedAt: _now,
            exerciseId: 'dip',
            exerciseName: 'Weighted Dip',
            weightKg: 50,
          ),
          _now,
        ),
        isTrue,
      );
      // Right exercise, right date, wrong load.
      expect(
        query.matches(
          setAt(
            id: 'b',
            performedAt: _now,
            exerciseId: 'dip',
            exerciseName: 'Weighted Dip',
            weightKg: 20,
          ),
          _now,
        ),
        isFalse,
      );
    });
  });

  group('LiftSetQuery.apply', () {
    final sets = <LiftSet>[
      setAt(id: 'a', performedAt: DateTime(2024, 1, 1)),
      setAt(id: 'b', performedAt: DateTime(2024, 3, 1)),
      setAt(id: 'c', performedAt: DateTime(2024, 2, 1)),
    ];

    test('sorts newest first by default', () {
      final result = const LiftSetQuery().apply(sets, _now);

      expect(result.map((set) => set.id), <String>['b', 'c', 'a']);
    });

    test('sorts oldest first when asked', () {
      final result = const LiftSetQuery(oldestFirst: true).apply(sets, _now);

      expect(result.map((set) => set.id), <String>['a', 'c', 'b']);
    });

    test('pages with offset and limit', () {
      final firstPage = const LiftSetQuery(limit: 2).apply(sets, _now);
      final secondPage =
          const LiftSetQuery(limit: 2, offset: 2).apply(sets, _now);

      expect(firstPage.map((set) => set.id), <String>['b', 'c']);
      expect(secondPage.map((set) => set.id), <String>['a']);
    });

    test('treats a limit of zero as no limit', () {
      expect(const LiftSetQuery(limit: 0).apply(sets, _now), hasLength(3));
    });

    test('an offset past the end returns nothing rather than throwing', () {
      expect(const LiftSetQuery(offset: 99).apply(sets, _now), isEmpty);
    });
  });

  group('copyWith', () {
    test('clears the search explicitly', () {
      const query = LiftSetQuery(searchText: 'squat');

      expect(query.copyWith(searchText: 'dip').searchText, 'dip');
      expect(query.copyWith(clearSearch: true).searchText, isNull);
      // Omitting the argument keeps the value.
      expect(query.copyWith(dateRange: LogDateRange.all).searchText, 'squat');
    });

    test('clears weight bounds explicitly, since null is a valid bound', () {
      const query = LiftSetQuery(minimumWeightKg: 50, maximumWeightKg: 150);

      expect(query.copyWith(clearMinimumWeight: true).minimumWeightKg, isNull);
      expect(query.copyWith(clearMaximumWeight: true).maximumWeightKg, isNull);
      expect(query.copyWith(minimumWeightKg: 60).minimumWeightKg, 60);
    });

    test('cleared() drops filters but keeps paging', () {
      const query = LiftSetQuery(
        exerciseIds: <String>{'dip'},
        searchText: 'x',
        dateRange: LogDateRange.lastSevenDays,
        limit: 20,
      );

      final cleared = query.cleared();
      expect(cleared.hasActiveFilters, isFalse);
      expect(cleared.limit, 20);
    });
  });

  group('activeFilterCount', () {
    test('counts each independently controlled criterion once', () {
      expect(const LiftSetQuery().activeFilterCount, 0);
      expect(
        const LiftSetQuery(
          minimumWeightKg: 50,
          maximumWeightKg: 100,
        ).activeFilterCount,
        1,
        reason: 'both bounds belong to a single load filter',
      );
      expect(
        const LiftSetQuery(
          exerciseIds: <String>{'a'},
          searchText: 'x',
          dateRange: LogDateRange.lastThirtyDays,
          depthFilter: DepthFilter.passed,
          minimumWeightKg: 10,
        ).activeFilterCount,
        5,
      );
    });
  });

  group('LogDateRange.cutoff', () {
    test('all time has no cutoff', () {
      expect(LogDateRange.all.cutoff(_now), isNull);
    });

    test('windows are relative to the supplied now', () {
      expect(
        LogDateRange.lastSevenDays.cutoff(_now),
        _now.subtract(const Duration(days: 7)),
      );
    });
  });
}
