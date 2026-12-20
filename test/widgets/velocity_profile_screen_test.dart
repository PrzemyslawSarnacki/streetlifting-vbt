import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lift_judge/app.dart';
import 'package:lift_judge/core/di/providers.dart';
import 'package:lift_judge/core/routing/app_router.dart';
import 'package:lift_judge/data/local/in_memory_database.dart';
import 'package:lift_judge/domain/entities/app_settings.dart';
import 'package:lift_judge/domain/entities/exercise_catalog.dart';
import 'package:lift_judge/domain/entities/rep.dart';
import 'package:lift_judge/features/analysis/application/analysis_providers.dart';

import '../support/fixtures.dart';

/// The profile of a lifter two blocks in, on a small phone: the estimate, its range
/// and how it moved, without an overflow.
void main() {
  testWidgets('shows the 1RM, its range and its history', (tester) async {
    tester.view.physicalSize = const Size(360 * 3, 1400 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final db = InMemoryDatabase();
    await tester.runAsync(db.open);
    final container = ProviderContainer(
      overrides: [localDatabaseProvider.overrideWithValue(db)],
    );
    addTearDown(container.dispose);
    final squat = ExerciseCatalog.byId('barbell-back-squat')!;
    await tester.runAsync(() async {
      await container
          .read(settingsRepositoryProvider)
          .save(const AppSettings(onboardingCompleted: true));
      var n = 0;
      // Two blocks a month apart, each a little stronger: 0.32 m/s at 160, then 172 kg.
      for (final (start, max) in <(DateTime, double)>[
        (DateTime(2026, 10, 1, 18), 160),
        (DateTime(2026, 11, 1, 18), 172),
      ]) {
        for (final (week, kg) in <double>[100, 120, 140].indexed) {
          final v = 1.42 - 1.1 / max * kg;
          await container
              .read(liftSetRepositoryProvider)
              .save(
                buildLiftSet(
                  id: 'set-${n++}',
                  performedAt: start.add(Duration(days: 7 * week)),
                  weightKg: kg,
                  reps: <Rep>[
                    buildRep(metrics: buildMetrics(meanConcentricVelocity: v)),
                    buildRep(
                      index: 1,
                      metrics: buildMetrics(meanConcentricVelocity: v - 0.05),
                    ),
                  ],
                ),
              );
        }
      }
      await container.read(refreshVelocityProfileProvider)(squat);
    });
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const LiftJudgeApp(),
      ),
    );
    await tester.pump(const Duration(seconds: 2));
    container.read(routerProvider).go('/analysis/profiles/barbell-back-squat');
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(tester.takeException(), isNull);
    expect(find.text('Estimated 1RM'), findsOneWidget);
    expect(find.text('Likely range'), findsOneWidget);
    expect(find.text('Estimated 1RM over time'), findsOneWidget);

    final picture = Platform.environment['PROFILE_SCREENSHOT'];
    if (picture != null) {
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byType(RepaintBoundary).first,
      );
      await tester.runAsync(() async {
        final image = await boundary.toImage(pixelRatio: 2);
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        File(picture).writeAsBytesSync(png!.buffer.asUint8List());
      });
    }
  });
}
