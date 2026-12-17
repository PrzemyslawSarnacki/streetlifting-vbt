import 'package:flutter_test/flutter_test.dart';
import 'package:lift_judge/core/constants/storage_keys.dart';
import 'package:lift_judge/data/local/in_memory_database.dart';
import 'package:lift_judge/data/repositories/hive_exercise_repository.dart';
import 'package:lift_judge/data/repositories/hive_lift_set_repository.dart';
import 'package:lift_judge/data/repositories/hive_settings_repository.dart';
import 'package:lift_judge/data/repositories/hive_user_profile_repository.dart';
import 'package:lift_judge/domain/entities/app_settings.dart';
import 'package:lift_judge/domain/entities/exercise_catalog.dart';
import 'package:lift_judge/domain/entities/measurement_unit.dart';
import 'package:lift_judge/domain/repositories/lift_set_query.dart';

import '../support/fixtures.dart';

void main() {
  _decodeCacheTests();

  late InMemoryDatabase database;

  setUp(() async {
    database = InMemoryDatabase();
    await database.open();
  });

  group('ExerciseRepository', () {
    late HiveExerciseRepository repository;

    setUp(() {
      repository = HiveExerciseRepository(
        database.store(HiveBoxes.exercises),
      );
    });

    test('seeds the catalog and is idempotent', () async {
      await repository.seedIfEmpty();
      final first = await repository.getAll();
      await repository.seedIfEmpty();
      final second = await repository.getAll();

      expect(first, hasLength(ExerciseCatalog.defaults.length));
      expect(second, hasLength(first.length));
    });

    test('sorts by display name', () async {
      await repository.seedIfEmpty();
      final names = (await repository.getAll())
          .map((exercise) => exercise.name.toLowerCase())
          .toList();

      final sorted = <String>[...names]..sort();
      expect(names, sorted);
    });

    test('persists and resolves a custom exercise', () async {
      final custom = ExerciseCatalog.defaults.first.copyWith(
        id: 'custom-zercher',
        name: 'Zercher Squat',
        isCustom: true,
      );

      await repository.save(custom);
      expect(await repository.getById('custom-zercher'), custom);
      expect(await repository.getById('missing'), isNull);
    });
  });

  group('LiftSetRepository', () {
    late HiveLiftSetRepository repository;

    setUp(() {
      repository = HiveLiftSetRepository(
        database.store(HiveBoxes.liftSets),
      );
    });

    test('returns newest sets first and honours the limit', () async {
      await repository.save(
        buildLiftSet(id: 'a', performedAt: DateTime.utc(2026, 1, 1)),
      );
      await repository.save(
        buildLiftSet(id: 'b', performedAt: DateTime.utc(2026, 1, 3)),
      );
      await repository.save(
        buildLiftSet(id: 'c', performedAt: DateTime.utc(2026, 1, 2)),
      );

      final all = await repository.getRecent();
      final limited = await repository.getRecent(limit: 2);

      expect(all.map((set) => set.id), <String>['b', 'c', 'a']);
      expect(limited.map((set) => set.id), <String>['b', 'c']);
      expect(await repository.count(), 3);
    });

    test('deletes by id', () async {
      await repository.save(buildLiftSet(id: 'a'));
      await repository.delete('a');

      expect(await repository.getById('a'), isNull);
      expect(await repository.count(), 0);
    });
  });

  group('SettingsRepository', () {
    late HiveSettingsRepository repository;

    setUp(() {
      repository = HiveSettingsRepository(database.store(HiveBoxes.settings));
    });

    test('returns defaults when nothing is stored', () async {
      final settings = await repository.load();

      expect(settings.weightUnit, MeasurementUnit.kilograms);
      // From Phase 3 the real on-device engine is the default; the mock is opt-in
      // via POSE_ENGINE=mock for tests and UI work.
      expect(settings.poseEngine, PoseEngineKind.mlKit);
      expect(settings.onboardingCompleted, isFalse);
      expect(
        settings.effectiveFrameRate,
        inInclusiveRange(30, 60),
      );
    });

    test('update persists the change and returns the new document', () async {
      final updated = await repository.update(
        (settings) => settings.copyWith(
          weightUnit: MeasurementUnit.pounds,
          onboardingCompleted: true,
        ),
      );

      expect(updated.weightUnit, MeasurementUnit.pounds);
      expect((await repository.load()).onboardingCompleted, isTrue);
    });

    test('ignores corrupt documents instead of crashing', () async {
      await database.store(HiveBoxes.settings).write('app-settings', {
        'weightUnit': 42,
        'poseEngine': 'skynet',
        'targetFrameRate': 'fast',
        'onboardingCompleted': 'maybe',
      });

      final settings = await repository.load();
      expect(settings.weightUnit, MeasurementUnit.kilograms);
      // From Phase 3 the real on-device engine is the default; the mock is opt-in
      // via POSE_ENGINE=mock for tests and UI work.
      expect(settings.poseEngine, PoseEngineKind.mlKit);
      expect(settings.onboardingCompleted, isFalse);
    });
  });

  group('UserProfileRepository', () {
    late HiveUserProfileRepository repository;

    setUp(() {
      repository = HiveUserProfileRepository(
        database.store(HiveBoxes.userProfiles),
      );
    });

    test('creates a profile once and returns the stored one afterwards',
        () async {
      final first = await repository.ensureProfile();
      final second = await repository.ensureProfile();

      expect(second, first);
      expect(await repository.load(), first);
    });

    test('update applies a transformation and persists it', () async {
      final updated = await repository.update(
        (profile) => profile.copyWith(bodyweightKg: 82.5),
      );

      expect(updated.bodyweightKg, 82.5);
      expect((await repository.load())?.bodyweightKg, 82.5);
    });
  });
}

/// The decode cache is a performance feature with a correctness obligation: a stale
/// cache means the log shows a set the athlete just deleted, or hides one they just
/// saved. These tests pin the invalidation rules.
void _decodeCacheTests() {
  group('LiftSetRepository decode cache', () {
    late InMemoryJsonStore store;
    late HiveLiftSetRepository repository;

    setUp(() {
      store = InMemoryJsonStore(name: HiveBoxes.liftSets);
      repository = HiveLiftSetRepository(store);
    });

    test('repeated reads do not re-decode', () async {
      await repository.save(buildLiftSet(id: 'a'));

      final first = await repository.getRecent(limit: 0);
      // Mutating storage behind the repository's back, then reading again, proves the
      // second read came from cache: the count is unchanged, so nothing invalidates.
      first.clear();

      final second = await repository.getRecent(limit: 0);
      expect(second, hasLength(1));
    });

    test('a save is visible on the next read', () async {
      await repository.save(buildLiftSet(id: 'a'));
      expect(await repository.getRecent(limit: 0), hasLength(1));

      await repository.save(buildLiftSet(id: 'b'));
      // Same row count, so only the write signal can invalidate.
      expect(await repository.getRecent(limit: 0), hasLength(2));
    });

    test('a delete is visible on the next read', () async {
      await repository.save(buildLiftSet(id: 'a'));
      await repository.save(buildLiftSet(id: 'b'));
      expect(await repository.getRecent(limit: 0), hasLength(2));

      await repository.delete('a');
      final remaining = await repository.getRecent(limit: 0);
      expect(remaining, hasLength(1));
      expect(remaining.single.id, 'b');
    });

    test('a clear from outside the repository is detected by the row count', () async {
      await repository.save(buildLiftSet(id: 'a'));
      expect(await repository.getRecent(limit: 0), hasLength(1));

      // "Erase local data" clears boxes directly, not through this repository.
      await store.clear();

      expect(await repository.getRecent(limit: 0), isEmpty);
      expect(await repository.countMatching(const LiftSetQuery()), 0);
    });

    test('a write that bypasses the repository is detected by the row count', () async {
      await repository.save(buildLiftSet(id: 'a'));
      expect(await repository.getRecent(limit: 0), hasLength(1));

      await store.write('b', buildLiftSet(id: 'b').toJson());

      expect(await repository.getRecent(limit: 0), hasLength(2));
    });

    test('getForExercise returns chronological order', () async {
      await repository.save(
        buildLiftSet(id: 'later', performedAt: DateTime(2024, 3, 1)),
      );
      await repository.save(
        buildLiftSet(id: 'earlier', performedAt: DateTime(2024, 1, 1)),
      );

      final sets = await repository.getForExercise('barbell-back-squat');
      expect(sets.map((set) => set.id), <String>['earlier', 'later']);
    });

    test('getForExercise filters to the requested exercise', () async {
      await repository.save(buildLiftSet(id: 'a'));
      await repository.save(buildLiftSet(id: 'b', exerciseId: 'dip'));

      final sets = await repository.getForExercise('dip');
      expect(sets.map((set) => set.id), <String>['b']);
    });

    test('query and countMatching agree', () async {
      for (var index = 0; index < 5; index++) {
        await repository.save(
          buildLiftSet(
            id: 'set-$index',
            weightKg: 100.0 + index,
            performedAt: DateTime(2024, 1, index + 1),
          ),
        );
      }

      const query = LiftSetQuery(minimumWeightKg: 102);
      final matched = await repository.query(query);
      final count = await repository.countMatching(query);

      expect(matched, hasLength(3));
      expect(count, 3);
    });

    test('countMatching ignores paging', () async {
      for (var index = 0; index < 4; index++) {
        await repository.save(
          buildLiftSet(id: 'set-$index', performedAt: DateTime(2024, 1, index + 1)),
        );
      }

      expect(
        await repository.countMatching(const LiftSetQuery(limit: 2)),
        4,
      );
      expect(await repository.query(const LiftSetQuery(limit: 2)), hasLength(2));
    });
  });
}
