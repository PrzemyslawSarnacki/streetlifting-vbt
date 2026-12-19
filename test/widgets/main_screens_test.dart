import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lift_judge/app.dart';
import 'package:lift_judge/core/di/providers.dart';
import 'package:lift_judge/core/routing/app_router.dart';
import 'package:lift_judge/data/local/in_memory_database.dart';
import 'package:lift_judge/domain/entities/app_settings.dart';

import '../support/fixtures.dart';

/// The tabs on a small phone, with a logged set: each lays out without an
/// overflow and shows its content.
void main() {
  Future<ProviderContainer> open(WidgetTester tester, String location) async {
    tester.view.physicalSize = const Size(360 * 3, 720 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final db = InMemoryDatabase();
    await tester.runAsync(db.open);
    final container = ProviderContainer(
      overrides: [localDatabaseProvider.overrideWithValue(db)],
    );
    addTearDown(container.dispose);
    await tester.runAsync(() async {
      await container
          .read(settingsRepositoryProvider)
          .save(const AppSettings(onboardingCompleted: true));
      await container.read(liftSetRepositoryProvider).save(buildLiftSet());
    });
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const LiftJudgeApp(),
      ),
    );
    await tester.pump(const Duration(seconds: 2));
    container.read(routerProvider).go(location);
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
    return container;
  }

  testWidgets('Analysis shows the latest set', (tester) async {
    await open(tester, '/analysis');
    expect(tester.takeException(), isNull);
    // A list nested in a list once left this tab blank.
    expect(find.text('Latest set'), findsOneWidget);
    expect(find.text('Barbell Back Squat'), findsOneWidget);
    expect(find.text('Velocity'), findsOneWidget);
  });

  testWidgets('Train leads with the exercise and the ways in', (tester) async {
    await open(tester, '/tracking');
    expect(tester.takeException(), isNull);
    expect(find.text('Record set'), findsOneWidget);
    expect(find.text('Live referee'), findsOneWidget);
    expect(find.text('Import'), findsOneWidget);
  });

  testWidgets('Log lists the set on one row', (tester) async {
    await open(tester, '/log');
    expect(tester.takeException(), isNull);
    expect(find.text('100.0 kg × 2'), findsOneWidget);
  });

  testWidgets('Settings fits', (tester) async {
    await open(tester, '/settings');
    expect(tester.takeException(), isNull);
    expect(find.text('Preferences'), findsOneWidget);
  });
}
