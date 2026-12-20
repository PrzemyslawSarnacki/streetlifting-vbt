import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lift_judge/core/theme/app_theme.dart';
import 'package:lift_judge/features/live_judge/application/live_judge_controller.dart';
import 'package:lift_judge/features/live_judge/domain/competition_session.dart';
import 'package:lift_judge/features/live_judge/domain/competition_lift.dart';
import 'package:lift_judge/features/live_judge/domain/judge_call.dart';
import 'package:lift_judge/features/live_judge/domain/set_plan.dart';
import 'package:lift_judge/features/live_judge/presentation/live_judge_screen.dart';
import 'package:lift_judge/features/tracking/application/capture_controller.dart';
import 'package:lift_judge/features/tracking/application/capture_state.dart';
import 'package:lift_judge/features/tracking/application/tracking_providers.dart';
import 'package:lift_judge/features/tracking/domain/capture_profile.dart';

/// A camera that is ready, without the plugin.
class _ReadyCamera extends CameraCaptureController {
  @override
  CaptureStatus build() => const CaptureReady(
    requestedProfile: CaptureProfile(
      frameRate: 30,
      shortEdgePx: 720,
      label: '720p',
    ),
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
      overrides: [
        cameraCaptureControllerProvider.overrideWith(_ReadyCamera.new),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: const LiveJudgeScreen(),
        ),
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

    expect(
      find.textContaining('Pause  held at', findRichText: true),
      findsOneWidget,
    );
    expect(
      find.textContaining('counted until you stop', findRichText: true),
      findsOneWidget,
    );
    await tester.ensureVisible(find.text('2 s').first);
    await tester.tap(find.text('2 s').first);
    await tester.ensureVisible(find.byTooltip('More reps'));
    await tester.tap(find.byTooltip('More reps'));
    await tester.pump();

    final plan = container.read(liveJudgeControllerProvider).plan;
    expect(plan.pause, const Duration(seconds: 2));
    expect(plan.reps, 3);
    expect(find.text('Start judging'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the deadlift offers its start heights and pauses at the knee', (
    tester,
  ) async {
    final container = await show(tester);
    final judge = container.read(liveJudgeControllerProvider.notifier)
      ..selectLift(CompetitionLift.deadlift);
    await tester.pump();
    expect(find.text('Rack pull, above the knee'), findsOneWidget);
    await tester.ensureVisible(find.text('Rack pull, above the knee'));
    await tester.tap(find.text('Rack pull, above the knee'));
    judge.setPause(const Duration(seconds: 2));
    await tester.pump();

    expect(find.text('Above the knee'), findsOneWidget);
    expect(find.text('Below the knee'), findsOneWidget);
    expect(
      find.textContaining('then "Go!"', findRichText: true),
      findsOneWidget,
    );
    // A deadlift has no lowering tempo to keep.
    expect(find.textContaining('Lowering', findRichText: true), findsNothing);
    final plan = container.read(liveJudgeControllerProvider).effectivePlan;
    expect(plan.deadliftFrom, DeadliftStart.aboveKnee);
    expect(plan.pauseAt, PausePoint.aboveKnee);
    expect(tester.takeException(), isNull);
  });

  testWidgets('pull-ups can pause in the dead hang', (tester) async {
    final container = await show(tester);
    container.read(liveJudgeControllerProvider.notifier)
      ..selectLift(CompetitionLift.pullUp)
      ..setPause(const Duration(seconds: 2));
    await tester.pump();
    await tester.ensureVisible(find.text('In the dead hang'));
    await tester.tap(find.text('In the dead hang'));
    await tester.pump();
    expect(
      container.read(liveJudgeControllerProvider).plan.pauseAt,
      PausePoint.start,
    );
    expect(
      find.textContaining('then "Up!"', findRichText: true),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'competition: lifter after lifter, no weights, no training options',
    (tester) async {
      final container = await show(tester);
      container.read(liveJudgeControllerProvider.notifier)
        ..selectLift(CompetitionLift.squat)
        ..selectKind(SessionKind.competition);
      await tester.pump();
      expect(find.text('Start attempt 1'), findsOneWidget);
      expect(find.byType(TextFormField), findsNothing);

      final session = container.read(competitionSessionProvider.notifier);
      for (var i = 0; i < 4; i++) {
        session.record(lift: CompetitionLift.squat, good: true);
      }
      session.record(
        lift: CompetitionLift.squat,
        good: false,
        fault: JudgeFault.depth,
      );
      await tester.pump();

      expect(find.textContaining('Pause', findRichText: true), findsNothing);
      expect(find.text('Attempt'), findsNothing);
      expect(find.text('NO LIFT\nDEPTH!'), findsOneWidget);
      expect(find.text('Depth!'), findsOneWidget);
      expect(find.text('One minute to start'), findsOneWidget);
      expect(find.text('Next lifter · attempt 6'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.ensureVisible(find.text('New competition'));
      await tester.tap(find.text('New competition'));
      await tester.pump();
      expect(find.text('Start attempt 1'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('the muscle-up offers no pause', (tester) async {
    final container = await show(tester);
    container
        .read(liveJudgeControllerProvider.notifier)
        .selectLift(CompetitionLift.muscleUp);
    await tester.pump();
    expect(
      find.textContaining('Pause  held at', findRichText: true),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  });
}
