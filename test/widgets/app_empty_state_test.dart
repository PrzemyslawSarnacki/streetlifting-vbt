import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lift_judge/core/theme/app_theme.dart';
import 'package:lift_judge/core/widgets/app_empty_state.dart';

void main() {
  testWidgets('AppEmptyState renders its copy and fires the action',
      (tester) async {
    var tapped = false;

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: Scaffold(
          body: AppEmptyState(
            icon: Icons.insights_rounded,
            title: 'No reps to analyse yet',
            message: 'Track a set first.',
            action: FilledButton(
              onPressed: () => tapped = true,
              child: const Text('Open tracker'),
            ),
          ),
        ),
      ),
    );

    expect(find.text('No reps to analyse yet'), findsOneWidget);
    expect(find.text('Track a set first.'), findsOneWidget);
    expect(find.byIcon(Icons.insights_rounded), findsOneWidget);

    await tester.tap(find.text('Open tracker'));
    await tester.pump();

    expect(tapped, isTrue);
  });
}
