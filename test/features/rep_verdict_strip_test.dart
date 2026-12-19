import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lift_judge/core/theme/app_theme.dart';
import 'package:lift_judge/domain/entities/exercise.dart';
import 'package:lift_judge/features/tracking/presentation/analysis/rep_verdict_strip.dart';

import '../support/fixtures.dart';

void main() {
  testWidgets('rep chips fit a large system font', (tester) async {
    final reps = <int>[0, 1, 2]
        .map(
          (i) => buildRep(
            rule: DepthRule.upperArmBelowElbow,
          ).copyWith(index: i),
        )
        .toList();

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(1.6)),
          child: Scaffold(
            body: RepVerdictStrip(reps: reps, activeRepIndex: 0),
          ),
        ),
      ),
    );

    expect(tester.takeException(), isNull);
    expect(find.text('3'), findsOneWidget);
  });
}
