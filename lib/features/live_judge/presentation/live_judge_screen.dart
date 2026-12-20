import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../../../core/routing/app_routes.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/widgets/app_button.dart';
import '../../tracking/application/capture_state.dart';
import '../../tracking/application/tracking_providers.dart';
import '../../tracking/presentation/record/camera_preview_surface.dart';
import '../application/capture_live_camera.dart';
import '../application/live_judge_controller.dart';
import '../domain/competition_card.dart';
import '../domain/competition_lift.dart';
import '../domain/judge_call.dart';
import '../domain/set_plan.dart';

/// The live referee: the camera watches the lift and the phone calls it out loud.
///
/// Separate from recording and analysis. With the VAR on, the set is also recorded and
/// the referee's calls are kept with the clip, to review on its player afterwards.
class LiveJudgeScreen extends ConsumerStatefulWidget {
  const LiveJudgeScreen({super.key});

  @override
  ConsumerState<LiveJudgeScreen> createState() => _LiveJudgeScreenState();
}

class _LiveJudgeScreenState extends ConsumerState<LiveJudgeScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      ref
          .read(cameraCaptureControllerProvider.notifier)
          .initialiseForLiveJudging();
    });
    // Nobody touches the phone during a set: it must not lock itself.
    WakelockPlus.enable().ignore();
  }

  @override
  void dispose() {
    WakelockPlus.disable().ignore();
    super.dispose();
  }

  CaptureLiveCamera get _camera => liveCameraOf(
    ref.read(cameraCaptureControllerProvider.notifier),
    ref.read(selectedExerciseIdProvider.notifier),
  );

  @override
  Widget build(BuildContext context) {
    ref.listen<CaptureStatus>(cameraCaptureControllerProvider, (
      previous,
      next,
    ) {
      if (next is CaptureSaved) {
        ref.read(cameraCaptureControllerProvider.notifier).acknowledgeSaved();
        ref
            .read(liveJudgeControllerProvider.notifier)
            .recordingSaved(next.clip.id);
      }
    });

    final status = ref.watch(cameraCaptureControllerProvider);
    final judge = ref.watch(liveJudgeControllerProvider);
    final controller = ref
        .read(cameraCaptureControllerProvider.notifier)
        .camera;
    final ready = status is CaptureReady || status is CaptureRecording;
    final card =
        ref.watch(competitionCardsProvider)[judge.lift] ??
        const CompetitionCard();
    final competitionOver = judge.isCompetition && card.isOver;

    return PopScope(
      canPop: !judge.isJudging,
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Stack(
          fit: StackFit.expand,
          children: <Widget>[
            if (ready && controller != null)
              CameraPreviewSurface(controller: controller)
            else
              const ColoredBox(color: Colors.black),
            const _Scrims(),
            SafeArea(
              child: Column(
                children: <Widget>[
                  _TopBar(judge: judge, onClose: () => context.pop()),
                  if (judge.isJudging)
                    Expanded(
                      child: Center(child: _CallBanner(call: judge.lastCall)),
                    )
                  else
                    // The setup sits low, over the bottom of the picture, so
                    // the top stays clear for framing the lifter.
                    Expanded(
                      child: Align(
                        alignment: Alignment.bottomCenter,
                        child: SingleChildScrollView(
                          padding: const EdgeInsets.only(bottom: AppSpacing.md),
                          child: _Setup(judge: judge),
                        ),
                      ),
                    ),
                  _Footer(
                    status: status,
                    judge: judge,
                    onStart: ready && !competitionOver ? _start : null,
                    startLabel: !judge.isCompetition
                        ? 'Start judging'
                        : competitionOver
                        ? 'All three attempts done'
                        : <String>[
                            'Start attempt ${card.next}',
                            if (card.nextKg case final kg?) '${_kg(kg)} kg',
                          ].join(' · '),
                    onStop: _stop,
                    onRetry: () => ref
                        .read(cameraCaptureControllerProvider.notifier)
                        .retry(),
                    onOpenVar: judge.savedClipId == null
                        ? null
                        : () => context.push(
                            AppRoutes.clipDetailPath(judge.savedClipId!),
                          ),
                  ),
                  const SizedBox(height: AppSpacing.lg),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _start() async {
    HapticFeedback.mediumImpact();
    await ref.read(liveJudgeControllerProvider.notifier).start(_camera);
  }

  Future<void> _stop() async {
    HapticFeedback.mediumImpact();
    await ref.read(liveJudgeControllerProvider.notifier).stop(_camera);
  }
}

class _Scrims extends StatelessWidget {
  const _Scrims();

  @override
  Widget build(BuildContext context) {
    return const IgnorePointer(
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: <Color>[
              Color(0xCC000000),
              Color(0x00000000),
              Color(0x00000000),
              Color(0xCC000000),
            ],
            stops: <double>[0, 0.3, 0.6, 1],
          ),
        ),
      ),
    );
  }
}

class _TopBar extends ConsumerWidget {
  const _TopBar({required this.judge, required this.onClose});

  final LiveJudgeState judge;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final notifier = ref.read(liveJudgeControllerProvider.notifier);
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: AppSpacing.sm,
      ),
      child: Row(
        children: <Widget>[
          IconButton(
            onPressed: judge.isJudging ? null : onClose,
            icon: const Icon(Icons.close_rounded, color: Colors.white),
            tooltip: 'Close',
          ),
          const SizedBox(width: AppSpacing.xs),
          Expanded(
            child: Text(
              !judge.isJudging
                  ? 'Live referee'
                  : judge.attempt != null
                  ? '${judge.lift.label} · Attempt ${judge.attempt}'
                  : '${judge.lift.label} · ${judge.mode.label}',
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                color: Colors.white,
                fontWeight: FontWeight.w700,
              ),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (judge.isJudging && judge.saveVar)
            const _Badge(label: 'REC', color: AppColors.danger),
          IconButton(
            onPressed: () => notifier.setVoice(!judge.voiceOn),
            icon: Icon(
              judge.voiceOn
                  ? Icons.volume_up_rounded
                  : Icons.volume_off_rounded,
              color: Colors.white,
            ),
            tooltip: judge.voiceOn ? 'Mute the referee' : 'Unmute the referee',
          ),
        ],
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.sm,
        vertical: 2,
      ),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        label,
        style: const TextStyle(
          color: Colors.white,
          fontWeight: FontWeight.w800,
          fontSize: 12,
        ),
      ),
    );
  }
}

/// Lift, judging mode and VAR, chosen before the set.
class _Setup extends ConsumerWidget {
  const _Setup({required this.judge});

  final LiveJudgeState judge;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final notifier = ref.read(liveJudgeControllerProvider.notifier);
    final textTheme = Theme.of(context).textTheme;
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.lg,
        AppSpacing.md,
        AppSpacing.lg,
        AppSpacing.sm,
      ),
      decoration: BoxDecoration(
        color: AppColors.surface.withValues(alpha: 0.94),
        borderRadius: BorderRadius.circular(AppRadius.lg),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          _ChoiceRow(
            label: 'For',
            hint: switch (judge.kind) {
              SessionKind.training =>
                'any set, with pauses, tempo and variations',
              SessionKind.competition =>
                'three attempts by the rulebook, on the clock',
            },
            children: <Widget>[
              SegmentedButton<SessionKind>(
                segments: <ButtonSegment<SessionKind>>[
                  for (final kind in SessionKind.values)
                    ButtonSegment<SessionKind>(
                      value: kind,
                      label: Text(kind.label),
                    ),
                ],
                selected: <SessionKind>{judge.kind},
                onSelectionChanged: (selection) =>
                    notifier.selectKind(selection.first),
                showSelectedIcon: false,
              ),
            ],
          ),
          _ChoiceRow(
            label: 'Lift',
            children: <Widget>[
              for (final lift in CompetitionLift.values)
                ChoiceChip(
                  label: Text(lift.label),
                  selected: judge.lift == lift,
                  onSelected: (_) => notifier.selectLift(lift),
                ),
            ],
          ),
          if (judge.isCompetition)
            _CompetitionPicker(judge: judge)
          else ...<Widget>[
            _ChoiceRow(
              label: 'Judge',
              hint: switch (judge.mode) {
                JudgingMode.attempt => 'one rep with the full commands',
                JudgingMode.reps => 'a set, counting each rep',
              },
              children: <Widget>[
                SegmentedButton<JudgingMode>(
                  segments: <ButtonSegment<JudgingMode>>[
                    for (final mode in JudgingMode.values)
                      ButtonSegment<JudgingMode>(
                        value: mode,
                        label: Text(switch (mode) {
                          JudgingMode.attempt => 'Attempt',
                          JudgingMode.reps => 'Reps',
                        }),
                      ),
                  ],
                  selected: <JudgingMode>{judge.mode},
                  onSelectionChanged: (selection) =>
                      notifier.selectMode(selection.first),
                  showSelectedIcon: false,
                ),
              ],
            ),
            _PlanPicker(judge: judge),
          ],
          Row(
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text('Record VAR', style: textTheme.bodyMedium),
                    Text(
                      'Saves the video with the calls',
                      style: textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              Switch(value: judge.saveVar, onChanged: notifier.setSaveVar),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          Text(
            '${judge.lift.filmingTip} ${judge.lift.rulebook}',
            style: textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}

/// The last call, big enough to read from the bar.
class _CallBanner extends StatelessWidget {
  const _CallBanner({required this.call});

  final JudgeCall? call;

  @override
  Widget build(BuildContext context) {
    final call = this.call;
    if (call == null) {
      return const SizedBox.shrink();
    }
    final color = switch (call.isGood) {
      true => AppColors.success,
      false => AppColors.danger,
      null => Colors.white,
    };
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 150),
      child: Text(
        call.text.toUpperCase(),
        key: ValueKey<Duration>(call.at),
        textAlign: TextAlign.center,
        style: TextStyle(
          color: color,
          fontSize: 52,
          fontWeight: FontWeight.w800,
          height: 1.05,
          shadows: const <Shadow>[Shadow(blurRadius: 12)],
        ),
      ),
    );
  }
}

class _Footer extends StatelessWidget {
  const _Footer({
    required this.status,
    required this.judge,
    required this.onStart,
    required this.startLabel,
    required this.onStop,
    required this.onRetry,
    required this.onOpenVar,
  });

  final CaptureStatus status;
  final LiveJudgeState judge;
  final VoidCallback? onStart;
  final String startLabel;
  final VoidCallback onStop;
  final VoidCallback onRetry;
  final VoidCallback? onOpenVar;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final white = textTheme.bodyMedium?.copyWith(color: Colors.white);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          if (judge.isJudging) ...<Widget>[
            if (judge.timeLeft case final left?)
              Text(
                '${_clock(left)} to start',
                style: textTheme.headlineSmall?.copyWith(
                  color: left <= const Duration(seconds: 15)
                      ? AppColors.danger
                      : Colors.white,
                  fontWeight: FontWeight.w800,
                  fontFeatures: const <FontFeature>[
                    FontFeature.tabularFigures(),
                  ],
                ),
              ),
            Text(
              judge.prompt,
              style: textTheme.titleMedium?.copyWith(color: Colors.white),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: AppSpacing.xs),
            if (judge.lastTempo case final tempo?)
              Text(
                'Last rep  ${tempo.label}',
                style: textTheme.titleSmall?.copyWith(color: Colors.white),
              ),
            Text(
              <String>[
                if (judge.effectiveMode == JudgingMode.reps)
                  switch (judge.effectivePlan.reps) {
                    final target? => 'Rep ${judge.count} of $target',
                    null => 'Count ${judge.count}',
                  },
                if (judge.effectivePlan
                        .copyWith(clearReps: true)
                        .summaryFor(judge.lift)
                    case final plan when plan.isNotEmpty)
                  plan,
                if (!judge.isCompetition)
                  '${judge.goodReps} good · ${judge.noReps} no',
                '${judge.framesPerSecond.round()} fps',
                if (judge.lift.isBarbell)
                  judge.seesPlate ? 'plate tracked' : 'no plate',
              ].join('   '),
              style: textTheme.bodySmall?.copyWith(
                color: AppColors.textSecondary,
              ),
            ),
            const SizedBox(height: AppSpacing.md),
          ],
          if (judge.error case final error?)
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.sm),
              child: Text(
                error,
                style: white?.copyWith(color: AppColors.danger),
              ),
            ),
          ...switch (status) {
            CaptureFailed() => <Widget>[
              Text('The camera could not open.', style: white),
              const SizedBox(height: AppSpacing.sm),
              AppButton(label: 'Try again', onPressed: onRetry),
            ],
            CaptureSaving() => <Widget>[
              const CircularProgressIndicator(),
              const SizedBox(height: AppSpacing.sm),
              Text('Saving the VAR…', style: white),
            ],
            CaptureInitialising() ||
            CaptureSaved() => <Widget>[const CircularProgressIndicator()],
            _ => <Widget>[
              if (judge.isJudging)
                AppButton(
                  label: judge.saveVar ? 'Stop and save' : 'Stop',
                  icon: Icons.stop_rounded,
                  tone: AppButtonTone.tonal,
                  onPressed: onStop,
                )
              else ...<Widget>[
                if (onOpenVar != null) ...<Widget>[
                  AppButton(
                    label: 'Open the VAR',
                    tone: AppButtonTone.outline,
                    onPressed: onOpenVar,
                  ),
                  const SizedBox(height: AppSpacing.sm),
                ],
                AppButton(label: startLabel, onPressed: onStart),
              ],
            ],
          },
        ],
      ),
    );
  }
}

/// Pause, lowering tempo and rep target for the set.
class _PlanPicker extends ConsumerWidget {
  const _PlanPicker({required this.judge});

  final LiveJudgeState judge;

  static const List<int> _pauses = <int>[0, 1, 2, 3];
  static const List<int> _lowerings = <int>[0, 2, 3, 4];
  static const List<int> _setupTimes = <int>[0, 10, 20, 30];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final notifier = ref.read(liveJudgeControllerProvider.notifier);
    final lift = judge.lift;
    final plan = judge.plan.forLift(lift);
    final tempo = SetPlan.supportsTempo(lift);
    final points = PausePoint.forLift(lift);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        _ChoiceRow(
          label: 'Get set',
          hint: plan.setupTime == Duration.zero
              ? switch (lift.setupMove) {
                  SetupMove.sideways => 'the referee waits for the walk-out',
                  SetupMove.up => 'the referee waits until you are on the bars',
                  SetupMove.grip => 'the referee waits until you hang',
                  SetupMove.none => 'the referee waits until you are set',
                }
              : 'no command before then',
          children: <Widget>[
            for (final seconds in _setupTimes)
              ChoiceChip(
                label: Text(seconds == 0 ? 'Watch me' : '$seconds s'),
                selected: plan.setupTime.inSeconds == seconds,
                onSelected: (_) =>
                    notifier.setSetupTime(Duration(seconds: seconds)),
              ),
          ],
        ),
        if (lift == CompetitionLift.deadlift)
          _ChoiceRow(
            label: 'Bar starts',
            children: <Widget>[
              for (final from in DeadliftStart.values)
                ChoiceChip(
                  label: Text(from.label),
                  selected: plan.deadliftFrom == from,
                  onSelected: (_) => notifier.setDeadliftFrom(from),
                ),
            ],
          ),
        if (tempo) ...<Widget>[
          _ChoiceRow(
            label: 'Pause',
            hint:
                'held ${plan.pauseAt.where(lift)}, then '
                '"${plan.pauseAt.command(lift)}"',
            children: <Widget>[
              for (final seconds in _pauses)
                ChoiceChip(
                  label: Text(seconds == 0 ? 'None' : '$seconds s'),
                  selected: plan.pause.inSeconds == seconds,
                  onSelected: (_) =>
                      notifier.setPause(Duration(seconds: seconds)),
                ),
            ],
          ),
          if (plan.hasPause && points.length > 1)
            _ChoiceRow(
              label: 'Pause where',
              children: <Widget>[
                for (final point in points)
                  ChoiceChip(
                    label: Text(_capitalised(point.where(lift))),
                    selected: plan.pauseAt == point,
                    onSelected: (_) => notifier.setPauseAt(point),
                  ),
              ],
            ),
        ],
        if (tempo && lift != CompetitionLift.deadlift)
          _ChoiceRow(
            label: 'Lowering',
            hint: 'at least',
            children: <Widget>[
              for (final seconds in _lowerings)
                ChoiceChip(
                  label: Text(seconds == 0 ? 'Free' : '$seconds s'),
                  selected: plan.lowering.inSeconds == seconds,
                  onSelected: (_) =>
                      notifier.setLowering(Duration(seconds: seconds)),
                ),
            ],
          ),
        if (judge.mode == JudgingMode.reps)
          _ChoiceRow(
            label: 'Reps',
            hint: plan.reps == null
                ? 'counted until you stop'
                : lift.endCommand.isEmpty
                ? 'then the set is done'
                : 'then "${lift.endCommand}"',
            children: <Widget>[
              ChoiceChip(
                label: const Text('Open'),
                selected: plan.reps == null,
                onSelected: (_) => notifier.setRepTarget(null),
              ),
              IconButton.outlined(
                onPressed: () => notifier.setRepTarget(
                  plan.reps == null ? 3 : plan.reps! - 1,
                ),
                icon: const Icon(Icons.remove_rounded),
                visualDensity: VisualDensity.compact,
                tooltip: 'Fewer reps',
              ),
              SizedBox(
                width: 28,
                child: Text(
                  '${plan.reps ?? '–'}',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              IconButton.outlined(
                onPressed: () => notifier.setRepTarget(
                  plan.reps == null ? 3 : plan.reps! + 1,
                ),
                icon: const Icon(Icons.add_rounded),
                visualDensity: VisualDensity.compact,
                tooltip: 'More reps',
              ),
            ],
          ),
      ],
    );
  }
}

/// A competition's three attempts at the lift, the clock, and the total.
class _CompetitionPicker extends ConsumerWidget {
  const _CompetitionPicker({required this.judge});

  final LiveJudgeState judge;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final notifier = ref.read(liveJudgeControllerProvider.notifier);
    final cards = ref.watch(competitionCardsProvider);
    final card = cards[judge.lift] ?? const CompetitionCard();
    final total = competitionTotal(cards);
    final lifted = cards.values.where((card) => card.best != null).length;
    final textTheme = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        _ChoiceRow(
          label: 'Attempts',
          hint: card.isOver
              ? 'all three done'
              : 'attempt ${card.next} next · weights optional',
          children: <Widget>[
            for (
              var attempt = 1;
              attempt <= CompetitionCard.attempts;
              attempt++
            )
              _AttemptBox(lift: judge.lift, card: card, attempt: attempt),
          ],
        ),
        if (card.best != null || total != null)
          Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.sm),
            child: Text(
              <String>[
                if (card.best case final best?) 'Best ${_kg(best)} kg',
                if (total != null && lifted > 1) 'Total ${_kg(total)} kg',
              ].join(' · '),
              style: textTheme.titleSmall,
            ),
          ),
        Row(
          children: <Widget>[
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text('One minute to start', style: textTheme.bodyMedium),
                  Text(
                    'From pressing start; then it is "Time!", a no lift',
                    style: textTheme.bodySmall,
                  ),
                ],
              ),
            ),
            Switch(
              value: judge.attemptClock,
              onChanged: notifier.setAttemptClock,
            ),
          ],
        ),
        if (cards.values.any((card) => card.results.isNotEmpty))
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () =>
                  ref.read(competitionCardsProvider.notifier).reset(),
              icon: const Icon(Icons.restart_alt_rounded),
              label: const Text('New competition'),
            ),
          ),
      ],
    );
  }
}

/// One attempt: the declared weight before it, the result after it.
class _AttemptBox extends ConsumerWidget {
  const _AttemptBox({
    required this.lift,
    required this.card,
    required this.attempt,
  });

  final CompetitionLift lift;
  final CompetitionCard card;
  final int attempt;

  static const double width = 96;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final textTheme = Theme.of(context).textTheme;
    final ordinal = const <String>['1st', '2nd', '3rd'][attempt - 1];
    if (attempt <= card.results.length) {
      final result = card.results[attempt - 1];
      final color = result.good ? AppColors.success : AppColors.danger;
      final clipId = result.clipId;
      return InkWell(
        borderRadius: BorderRadius.circular(AppRadius.md),
        onTap: clipId == null
            ? null
            : () => context.push(AppRoutes.clipDetailPath(clipId)),
        child: Container(
          width: width,
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.sm,
            vertical: AppSpacing.xs + 2,
          ),
          decoration: BoxDecoration(
            border: Border.all(color: color, width: 2),
            borderRadius: BorderRadius.circular(AppRadius.md),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                '$ordinal  ${result.good ? 'Good' : 'No lift'}',
                style: textTheme.labelMedium?.copyWith(color: color),
              ),
              Text(
                result.good
                    ? (result.kg == null ? '✓' : '${_kg(result.kg!)} kg')
                    : (result.fault?.word ?? '✗'),
                style: textTheme.titleSmall,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
      );
    }
    final declared = card.declared[attempt - 1];
    return SizedBox(
      width: width,
      child: TextFormField(
        key: ValueKey<String>('${lift.name}-$attempt'),
        initialValue: declared == null ? '' : _kg(declared),
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        decoration: InputDecoration(
          labelText: ordinal,
          suffixText: 'kg',
          isDense: true,
        ),
        onChanged: (text) => ref
            .read(competitionCardsProvider.notifier)
            .declare(
              lift,
              attempt,
              double.tryParse(text.trim().replaceAll(',', '.')),
            ),
      ),
    );
  }
}

String _kg(double kg) =>
    kg == kg.roundToDouble() ? kg.toStringAsFixed(0) : kg.toStringAsFixed(1);

/// "0:47".
String _clock(Duration left) {
  final seconds = (left.inMilliseconds / 1000).ceil();
  return '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
}

String _capitalised(String text) =>
    text.isEmpty ? text : text[0].toUpperCase() + text.substring(1);

class _ChoiceRow extends StatelessWidget {
  const _ChoiceRow({required this.label, this.hint, required this.children});

  final String label;
  final String? hint;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text.rich(
            TextSpan(
              children: <InlineSpan>[
                TextSpan(
                  text: label,
                  style: textTheme.labelLarge?.copyWith(fontSize: 14),
                ),
                if (hint != null)
                  TextSpan(text: '  $hint', style: textTheme.bodySmall),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.xs + 2),
          Wrap(
            spacing: AppSpacing.xs + 2,
            runSpacing: AppSpacing.xs + 2,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: children,
          ),
        ],
      ),
    );
  }
}
