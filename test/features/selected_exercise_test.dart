import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lift_judge/core/di/providers.dart';
import 'package:lift_judge/data/local/in_memory_database.dart';
import 'package:lift_judge/features/tracking/application/tracking_providers.dart';

void main() {
  Future<ProviderContainer> open(InMemoryDatabase db) async {
    final container = ProviderContainer(
      overrides: [localDatabaseProvider.overrideWithValue(db)],
    );
    addTearDown(container.dispose);
    container.listen(selectedExerciseIdProvider, (_, _) {});
    await container.read(exercisesProvider.future);
    await container.read(appSettingsProvider.future);
    return container;
  }

  test('a clip is tagged with the exercise on screen before any tap', () async {
    final db = InMemoryDatabase();
    await db.open();
    final container = await open(db);

    final first = (await container.read(exercisesProvider.future)).first;
    // Used to be null, so recordings were saved with no exercise.
    expect(container.read(selectedExerciseIdProvider), first.id);
  });

  test('the chosen exercise survives a restart', () async {
    final db = InMemoryDatabase();
    await db.open();
    final before = await open(db);
    before.read(selectedExerciseIdProvider.notifier).select('barbell-deadlift');
    await Future<void>.delayed(Duration.zero);

    final after = await open(db);
    expect(after.read(selectedExerciseIdProvider), 'barbell-deadlift');
  });
}
