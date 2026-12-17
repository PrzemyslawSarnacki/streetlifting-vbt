import 'package:flutter_test/flutter_test.dart';
import 'package:lift_judge/core/constants/storage_keys.dart';
import 'package:lift_judge/core/error/app_failure.dart';
import 'package:lift_judge/data/local/in_memory_database.dart';
import 'package:lift_judge/data/repositories/hive_lift_set_repository.dart';
import 'package:lift_judge/data/repositories/hive_settings_repository.dart';
import 'package:lift_judge/data/repositories/hive_user_profile_repository.dart';
import 'package:lift_judge/domain/entities/measurement_unit.dart';
import 'package:lift_judge/domain/entities/user_profile.dart';
import 'package:lift_judge/domain/entities/rep.dart';
import 'package:lift_judge/features/logging/domain/usecases/get_recent_sets.dart';
import 'package:lift_judge/features/logging/domain/usecases/save_lift_set.dart';
import 'package:lift_judge/features/onboarding/domain/usecases/complete_onboarding.dart';

import '../support/fixtures.dart';

void main() {
  late InMemoryDatabase database;
  late HiveLiftSetRepository liftSets;

  setUp(() async {
    database = InMemoryDatabase();
    await database.open();
    liftSets = HiveLiftSetRepository(database.store(HiveBoxes.liftSets));
  });

  group('GetRecentSets', () {
    test('returns success and respects the query limit', () async {
      for (var i = 0; i < 5; i++) {
        await liftSets.save(
          buildLiftSet(
            id: 'set-$i',
            performedAt: DateTime.utc(2026, 2, 1 + i),
          ),
        );
      }

      final result = await GetRecentSets(liftSets)(
        const RecentSetsQuery(limit: 3),
      );

      expect(result.isSuccess, isTrue);
      expect(result.valueOrNull, hasLength(3));
      expect(result.valueOrNull?.first.id, 'set-4');
    });
  });

  group('SaveLiftSet', () {
    test('persists a valid set', () async {
      final result = await SaveLiftSet(liftSets)(buildLiftSet(id: 'valid'));

      expect(result.isSuccess, isTrue);
      expect(await liftSets.getById('valid'), isNotNull);
    });

    test('rejects a set without reps as a validation failure', () async {
      final result = await SaveLiftSet(liftSets)(
        buildLiftSet(id: 'empty', reps: const <Rep>[]),
      );

      expect(result.isFailure, isTrue);
      expect(result.failureOrNull?.kind, FailureKind.validation);
      expect(await liftSets.getById('empty'), isNull);
    });

    test('rejects a negative load', () async {
      final result = await SaveLiftSet(liftSets)(
        buildLiftSet(id: 'negative', weightKg: -5),
      );

      expect(result.failureOrNull?.kind, FailureKind.validation);
    });
  });

  group('CompleteOnboarding', () {
    test('persists experience, units and the first-run flag', () async {
      final profileRepository = HiveUserProfileRepository(
        database.store(HiveBoxes.userProfiles),
      );
      final settingsRepository = HiveSettingsRepository(
        database.store(HiveBoxes.settings),
      );

      final result = await CompleteOnboarding(
        profileRepository: profileRepository,
        settingsRepository: settingsRepository,
      )(
        const CompleteOnboardingInput(
          weightUnit: MeasurementUnit.pounds,
          experience: ExperienceLevel.advanced,
        ),
      );

      expect(result.isSuccess, isTrue);

      final settings = await settingsRepository.load();
      expect(settings.weightUnit, MeasurementUnit.pounds);
      expect(settings.onboardingCompleted, isTrue);

      final profile = await profileRepository.ensureProfile();
      expect(profile.experience, ExperienceLevel.advanced);
    });
  });
}
