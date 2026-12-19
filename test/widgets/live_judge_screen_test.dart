import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lift_judge/core/theme/app_theme.dart';
import 'package:lift_judge/features/live_judge/application/live_judge_controller.dart';
import 'package:lift_judge/features/live_judge/domain/competition_lift.dart';
import 'package:lift_judge/features/live_judge/presentation/live_judge_screen.dart';
import 'package:lift_judge/features/tracking/application/capture_controller.dart';
import 'package:lift_judge/features/tracking/application/capture_state.dart';
import 'package:lift_judge/features/tracking/application/tracking_providers.dart';
import 'package:lift_judge/features/tracking/domain/capture_profile.dart';

/// A camera that is ready, without the plugin.
class _ReadyCamera extends CameraCaptureController {
  @override
  CaptureStatus build() => const CaptureReady(
    requestedProfile: CaptureProfile(frameRate: 30, shortEdgePx: 720, label: '720p'),
    actualFrameRate: 30,
    actualShortEdgePx: 720,
    lens: CaptureLens.back,
    hasFlash: false,
  );

  @override
  Future<void> initialiseForLiveJudging() async {}
}

void main() {
  Future<ProviderContainer> show(WidgetTester tester) async {
    // A small phone, so anything that does not fit shows up as an overflow.
    tester.view.physicalSize = const Size(360 * 3, 720 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final container = ProviderContainer(
      overrides: [cameraCaptureControllerProvider.overrideWith(_ReadyCamera.new)],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(theme: AppTheme.dark(), home: const LiveJudgeScreen()),
      ),
    );
    await tester.pump();
    return container;
  }

  testWidgets('the set plan fits and changes the plan', (tester) async {
    final container = await show(tester);
    container.read(liveJudgeControllerProvider.notifier)
      ..selectLift(CompetitionLift.bench)
      ..selectMode(JudgingMode.reps);
    await tester.pump();

    expect(find.textContaining('Pause  held at', findRichText: true), findsOneWidget);
    expect(find.textContaining('counted until you stop', findRichText: true), findsOneWidget);
    await tester.tap(find.text('2 s').first);
    await tester.tap(find.byTooltip('More reps'));
    await tester.pump();

    final plan = container.read(liveJudgeControllerProvider).plan;
    expect(plan.pause, const Duration(seconds: 2));
    expect(plan.reps, 3);
    expect(find.text('Start judging'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the muscle-up offers no pause', (tester) async {
    final container = await show(tester);
    container
        .read(liveJudgeControllerProvider.notifier)
        .selectLift(CompetitionLift.muscleUp);
    await tester.pump();
    expect(find.textContaining('Pause  held at', findRichText: true), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
