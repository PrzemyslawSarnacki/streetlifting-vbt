import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/routing/app_routes.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/utils/build_context_extensions.dart';
import '../../../../core/utils/formatters.dart';
import '../../../../core/widgets/app_button.dart';
import '../../../../core/widgets/velocity_zone_pill.dart';
import '../../../../domain/entities/exercise.dart';
import '../../../../domain/entities/video_clip.dart';
import '../../application/analysis_controller.dart';
import '../../application/auto_trim_controller.dart';
import '../../application/log_analysis_controller.dart';
import '../../application/save_trimmed_video_controller.dart';
import '../../application/set_finder_controller.dart';
import '../../application/tracking_providers.dart';
import '../../domain/analysis/analysis_result.dart';
import '../../domain/analysis/set_window_detector.dart';
import 'analysis_setup_card.dart';
import 'plate_scale_card.dart';
import 'quality_card.dart';
import 'rep_bar_chart.dart';
import 'rep_key_frames_row.dart';
import 'rep_verdict_strip.dart';
import 'save_trimmed_video_button.dart';
import 'signal_chart.dart';

import '../../../../domain/entities/rep.dart';

/// Runs and reports the pose analysis for the clip being reviewed.
///
/// Sits under the video so the numbers and the movement stay on screen together:
/// the point of analysing a clip is to look at the rep, and a full-screen results
/// page would force the athlete to remember what they just watched.
class AnalysisPanel extends ConsumerWidget {
  const AnalysisPanel({
    super.key,
    required this.clip,
    this.position = Duration.zero,
    this.onResultChanged,
    this.onSeekRequested,
  });

  final VideoClip clip;

  /// Playback position relative to the trimmed clip, used to highlight the rep
  /// under the playhead.
  final Duration position;

  /// Notifies the parent so it can draw the path overlay over the video.
  final ValueChanged<AnalysisResult?>? onResultChanged;

  /// Called when the athlete taps a rep chip, so the player can jump to it.
  final ValueChanged<Duration>? onSeekRequested;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(analysisControllerProvider);

    // Publish the result upwards on every transition, so the overlay on the video always
    // belongs to what this panel shows.
    ref.listen<AnalysisState>(analysisControllerProvider, (previous, next) {
      onResultChanged?.call(next is AnalysisReady ? next.result : null);
    });

    return switch (state) {
      AnalysisIdle() => _IdlePanel(clip: clip, onRun: () => _run(ref)),
      AnalysisRunning(
        :final processedFrames,
        :final totalFrames,
        :final stage,
      ) =>
        _RunningPanel(
          stage: stage,
          processedFrames: processedFrames,
          totalFrames: totalFrames,
          onCancel: () =>
              ref.read(analysisControllerProvider.notifier).cancel(),
        ),
      AnalysisTrimReady(:final trim) => _TrimReadyPanel(
        clip: clip,
        trim: trim,
        onAnalyse: () => _analyse(ref),
        onUndo: () => ref.read(analysisControllerProvider.notifier).undoTrim(),
      ),
      AnalysisReady(:final result) => _ResultPanel(
        clip: clip,
        result: result,
        position: position,
        onSeekRequested: onSeekRequested,
        // Republishing after a trim keeps the overlay and the rep highlighting aligned
        // with whatever window the clip now has.
        onResultRepublished: onResultChanged,
      ),
      AnalysisNoReps() => _NoRepsPanel(onRetry: () => _run(ref)),
      AnalysisError(:final failure) => _ErrorPanel(
        message: failure.userMessage,
        onRetry: () => _run(ref),
      ),
    };
  }

  Future<void> _run(WidgetRef ref) => ref
      .read(analysisControllerProvider.notifier)
      .run(clip: clip, exercise: _exercise(ref));

  /// Analyses the clip as it is trimmed now, adjustments by hand included.
  Future<void> _analyse(WidgetRef ref) => ref
      .read(analysisControllerProvider.notifier)
      .analyse(clip: clip, exercise: _exercise(ref));

  Exercise? _exercise(WidgetRef ref) {
    final exercises = ref.read(exercisesProvider).value ?? const <Exercise>[];
    for (final candidate in exercises) {
      if (candidate.id == clip.exerciseId) {
        return candidate;
      }
    }
    return null;
  }
}

/// Shown between the automatic trim and the analysis.
///
/// The video above already plays the trimmed part, so the athlete can check it, keep a
/// copy, and then start the analysis.
class _TrimReadyPanel extends ConsumerWidget {
  const _TrimReadyPanel({
    required this.clip,
    required this.trim,
    required this.onAnalyse,
    required this.onUndo,
  });

  final VideoClip clip;
  final AutoTrimApplied trim;
  final VoidCallback onAnalyse;
  final VoidCallback onUndo;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final textTheme = Theme.of(context).textTheme;
    final isSaving =
        ref.watch(saveTrimmedVideoControllerProvider)?.status ==
        SaveTrimmedVideoStatus.saving;
    // Once the athlete moves the handles, the count found earlier no longer applies.
    final isAsDetected =
        clip.trimStart == trim.clip.trimStart &&
        clip.effectiveTrimEnd == trim.clip.effectiveTrimEnd;
    final reps = trim.window.repCount;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text(
          isAsDetected
              ? 'Trimmed to $reps rep${reps == 1 ? '' : 's'}'
              : 'Trimmed by hand',
          style: textTheme.titleMedium,
        ),
        const SizedBox(height: AppSpacing.xs),
        Text(
          '${Formatters.clipDuration(clip.trimmedDuration)} kept, '
          '${Formatters.clipDuration(clip.duration - clip.trimmedDuration)} cut. '
          'Check that every rep is in the video above. The full recording stays in '
          'LiftJudge.',
          style: textTheme.labelSmall,
        ),
        const SizedBox(height: AppSpacing.md),
        SaveTrimmedVideoButton(clip: clip),
        const SizedBox(height: AppSpacing.sm),
        AppButton(
          label: 'Analyse reps',
          icon: Icons.analytics_rounded,
          onPressed: isSaving ? null : onAnalyse,
        ),
        const SizedBox(height: AppSpacing.xs),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            TextButton(
              onPressed: isSaving
                  ? null
                  : () => context.push(AppRoutes.trimClipPath(clip.id)),
              child: const Text('Adjust trim'),
            ),
            TextButton(
              onPressed: isSaving ? null : onUndo,
              child: const Text('Undo trim'),
            ),
          ],
        ),
      ],
    );
  }
}

class _IdlePanel extends ConsumerWidget {
  const _IdlePanel({required this.clip, required this.onRun});

  final VideoClip clip;
  final VoidCallback onRun;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final textTheme = Theme.of(context).textTheme;
    final finder = ref.watch(setFinderProvider);
    final blocking =
        _blockingReason(clip) ??
        (finder is SetFinderSearching ? 'Finding the set…' : null);
    final isSaving =
        ref.watch(saveTrimmedVideoControllerProvider)?.status ==
        SaveTrimmedVideoStatus.saving;
    // The set finder above offers its own copy.
    final finderOffersSave =
        finder is SetFinderTrimmed &&
        !finder.isQuiet &&
        finder.clipId == clip.id;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        // Scale and clip window are chosen *before* the run, so the first numbers the
        // athlete sees are already the ones they asked for.
        AnalysisSetupCard(clip: clip),
        const SizedBox(height: AppSpacing.md),
        if (clip.isTrimmed && !finderOffersSave) ...<Widget>[
          SaveTrimmedVideoButton(clip: clip),
          const SizedBox(height: AppSpacing.sm),
        ],
        AppButton(
          label: blocking ?? 'Analyse reps',
          icon: Icons.analytics_rounded,
          onPressed: blocking == null && !isSaving ? onRun : null,
        ),
        const SizedBox(height: AppSpacing.sm),
        Text(
          'Detects each rep on device and measures bar velocity, range of motion '
          'and depth. Nothing leaves the phone.',
          textAlign: TextAlign.center,
          style: textTheme.labelSmall,
        ),
      ],
    );
  }

  /// Reasons analysis cannot run, stated up front instead of after a long wait.
  static String? _blockingReason(VideoClip clip) {
    if (clip.duration <= Duration.zero) {
      return 'Clip has no duration';
    }
    if (!clip.hasSufficientFrameRate) {
      return 'Frame rate too low to analyse';
    }
    if (!clip.isAnalysable) {
      return 'Resolution too low to analyse';
    }
    return null;
  }
}

class _RunningPanel extends StatelessWidget {
  const _RunningPanel({
    required this.stage,
    required this.processedFrames,
    required this.totalFrames,
    required this.onCancel,
  });

  final String stage;
  final int processedFrames;
  final int totalFrames;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final fraction = totalFrames <= 0
        ? null
        : (processedFrames / totalFrames).clamp(0.0, 1.0);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(child: Text(stage, style: textTheme.titleSmall)),
            Text(
              totalFrames <= 0
                  ? '$processedFrames frames'
                  : '$processedFrames / $totalFrames',
              style: textTheme.labelSmall,
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.sm),
        ClipRRect(
          borderRadius: BorderRadius.circular(AppRadius.pill),
          child: LinearProgressIndicator(
            value: fraction,
            minHeight: 6,
            backgroundColor: AppColors.surfaceHigh,
            valueColor: const AlwaysStoppedAnimation<Color>(AppColors.accent),
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        TextButton.icon(
          onPressed: onCancel,
          icon: const Icon(Icons.close_rounded, size: 18),
          label: const Text('Cancel'),
        ),
      ],
    );
  }
}

/// Full result view: headline metrics, per-rep verdicts, auto-trim and logging.
///
/// [StatefulWidget] because it owns one piece of view state — which rep the athlete
/// has selected — and re-running the analysis must not lose it.
class _ResultPanel extends ConsumerStatefulWidget {
  const _ResultPanel({
    required this.clip,
    required this.result,
    required this.position,
    this.onSeekRequested,
    this.onResultRepublished,
  });

  final VideoClip clip;
  final AnalysisResult result;
  final Duration position;
  final ValueChanged<Duration>? onSeekRequested;

  /// Called when a trim changes the clip window, so the parent can redraw the overlay
  /// against the shifted offsets.
  final ValueChanged<AnalysisResult?>? onResultRepublished;

  @override
  ConsumerState<_ResultPanel> createState() => _ResultPanelState();
}

class _ResultPanelState extends ConsumerState<_ResultPanel> {
  /// Rep explicitly tapped by the athlete; falls back to the rep under the playhead.
  Rep? _selected;

  AnalysisResult get result => widget.result;

  /// Rep under the playhead, or the tapped one.
  Rep? get _activeRep {
    final selected = _selected;
    if (selected != null) {
      return selected;
    }
    for (final rep in result.reps) {
      if (widget.position >= rep.startOffset &&
          widget.position <= rep.endOffset) {
        return rep;
      }
    }
    return null;
  }

  /// Mean tracked-sample confidence across the scored reps, `0..1`.
  static double? _meanTracking(AnalysisResult result) {
    var total = 0.0;
    var count = 0;
    for (final rep in result.reps) {
      final quality = rep.quality;
      if (quality == null) {
        continue;
      }
      total += quality.trackingConfidence;
      count++;
    }
    return count == 0 ? null : total / count;
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final metrics = result.metrics;
    final activeRep = _activeRep;
    final trackingConfidence = _meanTracking(result);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(
              child: Text(
                '${result.repCount} rep${result.repCount == 1 ? '' : 's'} detected',
                style: textTheme.titleMedium,
              ),
            ),
            VelocityZonePill(zone: metrics.zone),
          ],
        ),
        const SizedBox(height: AppSpacing.xs),
        Row(
          children: <Widget>[
            Expanded(
              child: Text(
                '${result.measurementSummary} · '
                '${result.calibration.source.label}',
                style: textTheme.labelSmall,
              ),
            ),
            // A run is not a commitment. Changing the plate, the scale or the window
            // needs a fresh measurement, and hiding that behind "close and reopen the
            // clip" made the pre-run setup look like a one-shot choice.
            TextButton(
              onPressed: () =>
                  ref.read(analysisControllerProvider.notifier).reset(),
              child: const Text('Re-analyse'),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.lg),

        // Per-rep verdicts first: this is the Phase 4 headline, and it answers the
        // question the athlete opened the clip to ask.
        if (result.depthRule != DepthRule.none) ...<Widget>[
          DepthSummaryBadge(reps: result.reps),
          const SizedBox(height: AppSpacing.md),
          RepVerdictStrip(
            reps: result.reps,
            activeRepIndex: activeRep?.index,
            onRepTap: (rep) {
              setState(() => _selected = rep);
              widget.onSeekRequested?.call(rep.startOffset);
            },
          ),
          if (activeRep != null) ...<Widget>[
            const SizedBox(height: AppSpacing.md),
            RepDetailCard(
              rep: activeRep,
              frames: RepKeyFramesRow(
                clip: widget.clip,
                rep: activeRep,
                movement: result.profile.movement,
                onSeekRequested: widget.onSeekRequested,
              ),
            ),
          ],
          const SizedBox(height: AppSpacing.lg),
        ],

        Row(
          children: <Widget>[
            Expanded(
              child: _Stat(
                label: 'Mean velocity',
                value: Formatters.velocity(metrics.meanConcentricVelocity),
                unit: Formatters.velocityUnit,
                emphasis: true,
              ),
            ),
            Expanded(
              child: _Stat(
                label: 'Peak velocity',
                value: Formatters.velocity(metrics.peakConcentricVelocity),
                unit: Formatters.velocityUnit,
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.md),
        Row(
          children: <Widget>[
            Expanded(
              child: _Stat(
                label: 'Range of motion',
                value: Formatters.meters(metrics.romMeters),
                unit: Formatters.metersUnit,
              ),
            ),
            Expanded(
              child: _Stat(
                label: 'Velocity loss',
                value: metrics.velocityLossPercent > 0
                    ? Formatters.percent(metrics.velocityLossPercent)
                    : '—',
                unit: '',
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.md),
        Row(
          children: <Widget>[
            Expanded(
              child: _Stat(
                label: 'Concentric',
                value: Formatters.durationSeconds(metrics.concentricDuration),
                unit: Formatters.secondsUnit,
              ),
            ),
            Expanded(
              child: _Stat(
                label: 'Eccentric',
                value: metrics.eccentricDuration > Duration.zero
                    ? Formatters.durationSeconds(metrics.eccentricDuration)
                    : '—',
                unit: metrics.eccentricDuration > Duration.zero
                    ? Formatters.secondsUnit
                    : '',
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.md),
        Row(
          children: <Widget>[
            Expanded(
              child: _Stat(
                label: 'Bottom pause',
                value: metrics.pauseDuration > Duration.zero
                    ? Formatters.durationSeconds(metrics.pauseDuration)
                    : '—',
                unit: metrics.pauseDuration > Duration.zero
                    ? Formatters.secondsUnit
                    : '',
              ),
            ),
            Expanded(
              child: _Stat(
                label: 'Tracking',
                value: trackingConfidence == null
                    ? '—'
                    : Formatters.percent(trackingConfidence),
                unit: '',
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.lg),
        QualityScoreCard(result: result, activeRep: activeRep),
        const SizedBox(height: AppSpacing.lg),
        SignalChart(
          result: result,
          position: widget.position,
          onSeekRequested: widget.onSeekRequested,
        ),
        const SizedBox(height: AppSpacing.lg),
        RepBarChart(
          result: result,
          activeIndex: activeRep?.index,
          onSeekRequested: widget.onSeekRequested,
        ),
        // Scale provenance sits below the numbers it produced: the athlete reads the
        // velocity first and asks how it was measured second.
        const SizedBox(height: AppSpacing.lg),
        PlateScaleCard(
          result: result,
          clip: widget.clip,
          onResultChanged: (rescaled) {
            // Substituting into the controller is what actually updates the metrics on
            // screen; publishing to the parent keeps the video overlay's path markers
            // consistent with the new scale.
            ref
                .read(analysisControllerProvider.notifier)
                .replaceResult(rescaled);
            widget.onResultRepublished?.call(rescaled);
          },
        ),
        if (result.insights.isNotEmpty) ...<Widget>[
          const SizedBox(height: AppSpacing.lg),
          InsightList(insights: result.insights),
        ],
        if (result.warnings.isNotEmpty) ...<Widget>[
          const SizedBox(height: AppSpacing.lg),
          _Warnings(warnings: result.warnings),
        ],
        const SizedBox(height: AppSpacing.lg),
        _ResultActions(
          clip: widget.clip,
          result: result,
          // Going through the controller keeps the rep list, the charts and the video
          // overlay on the same timeline.
          onWindowShifted: (delta) => ref
              .read(analysisControllerProvider.notifier)
              .replaceResult(widget.result.withWindowShiftedBy(delta)),
        ),
      ],
    );
  }
}

/// Auto-trim and log actions, plus their feedback.
class _ResultActions extends ConsumerWidget {
  const _ResultActions({
    required this.clip,
    required this.result,
    this.onWindowShifted,
  });

  final VideoClip clip;
  final AnalysisResult result;

  /// Called with how far the window start moved: forward after a trim, back (negative)
  /// after an undo.
  final ValueChanged<Duration>? onWindowShifted;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final textTheme = Theme.of(context).textTheme;
    final outcome = ref.watch(autoTrimControllerProvider);
    final isLogging = ref.watch(logAnalysisControllerProvider);

    final window = detectSetWindow(clip: clip, result: result);
    final canTrim =
        window != null &&
        AutoTrimPolicy.isWorthApplying(window, clip.trimmedDuration);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        if (canTrim && outcome == null)
          AppButton(
            label:
                'Trim to set · removes '
                '${Formatters.clipDuration(clip.trimmedDuration - window.duration)}',
            icon: Icons.content_cut_rounded,
            tone: AppButtonTone.tonal,
            onPressed: () async {
              final result = await ref
                  .read(autoTrimControllerProvider.notifier)
                  .applyTo(clip: clip, result: this.result);
              if (!context.mounted) {
                return;
              }
              if (result is AutoTrimApplied) {
                onWindowShifted?.call(
                  result.window.start - result.previousStart,
                );
              }
              _describeTrimOutcome(context, result);
            },
          ),
        if (outcome is AutoTrimApplied &&
            outcome.clip.id == clip.id) ...<Widget>[
          const SizedBox(height: AppSpacing.sm),
          _InlineNotice(
            icon: Icons.check_circle_rounded,
            tone: AppColors.success,
            message:
                'Trimmed to ${Formatters.clipDuration(outcome.window.duration)} '
                '(${outcome.window.repCount} reps kept).',
            action: TextButton(
              onPressed: () async {
                await ref
                    .read(autoTrimControllerProvider.notifier)
                    .undo(outcome);
                onWindowShifted?.call(outcome.previousStart - clip.trimStart);
              },
              child: const Text('Undo'),
            ),
          ),
        ],
        if (outcome is AutoTrimNotWorthIt) ...<Widget>[
          const SizedBox(height: AppSpacing.sm),
          _InlineNotice(
            icon: Icons.info_outline_rounded,
            tone: AppColors.textMuted,
            message:
                'The set already fills this clip, so there is nothing to trim.',
          ),
        ],
        const SizedBox(height: AppSpacing.md),
        AppButton(
          label: 'Log this set',
          icon: Icons.playlist_add_check_rounded,
          isLoading: isLogging,
          onPressed: isLogging ? null : () => _logSet(context, ref),
        ),
        const SizedBox(height: AppSpacing.xs),
        Text(
          'Saves the reps and their depth verdicts to your log.',
          textAlign: TextAlign.center,
          style: textTheme.labelSmall,
        ),
      ],
    );
  }

  /// Asks for the load before logging, because a set without weight is not history.
  Future<void> _logSet(BuildContext context, WidgetRef ref) async {
    final exercise = _resolveExercise(ref);
    if (exercise == null) {
      context.showSnack('Pick an exercise for this clip first.');
      return;
    }

    final weight = await showDialog<double>(
      context: context,
      builder: (context) => _LoadDialog(exercise: exercise),
    );
    if (weight == null || !context.mounted) {
      return;
    }

    final outcome = await ref
        .read(logAnalysisControllerProvider.notifier)
        .log(clip: clip, result: result, exercise: exercise, weightKg: weight);

    if (!context.mounted) {
      return;
    }

    switch (outcome) {
      case LogAnalysisSucceeded(:final set):
        context.showSnack(
          'Logged ${set.repCount} reps of ${set.exerciseName}.',
        );
      case LogAnalysisFailed(:final failure):
        context.showSnack(failure.userMessage);
    }
  }

  Exercise? _resolveExercise(WidgetRef ref) {
    final exercises = ref.read(exercisesProvider).value ?? const <Exercise>[];
    if (exercises.isEmpty) {
      return null;
    }
    for (final exercise in exercises) {
      if (exercise.id == clip.exerciseId) {
        return exercise;
      }
    }
    // A clip with no linked exercise is still loggable; the movement is required for
    // the depth rule and for history, so the first one is offered rather than
    // blocking the athlete.
    return exercises.first;
  }

  void _describeTrimOutcome(BuildContext context, AutoTrimOutcome outcome) {
    switch (outcome) {
      case AutoTrimApplied(:final window):
        context.showSnack(
          'Trimmed to ${window.repCount} reps '
          '(${Formatters.clipDuration(window.duration)}).',
        );
      case AutoTrimNoSet():
        context.showSnack('No set was detected in this clip.');
      case AutoTrimNotWorthIt():
        context.showSnack('Nothing to trim.');
      case AutoTrimFailed(:final failure):
        context.showSnack(failure.userMessage);
    }
  }
}

/// Asks for the external load, defaulting to bodyweight for bodyweight movements.
class _LoadDialog extends StatefulWidget {
  const _LoadDialog({required this.exercise});

  final Exercise exercise;

  @override
  State<_LoadDialog> createState() => _LoadDialogState();
}

class _LoadDialogState extends State<_LoadDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.exercise.loadingMode == LoadingMode.bodyweightOnly ? '0' : '',
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isBodyweight =
        widget.exercise.loadingMode == LoadingMode.bodyweightOnly;

    return AlertDialog(
      title: Text('Log ${widget.exercise.name}'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            isBodyweight
                ? 'Bodyweight movement — leave the load at 0.'
                : 'External load, including added weight.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: AppSpacing.md),
          TextField(
            controller: _controller,
            autofocus: !isBodyweight,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(
              labelText: 'Load',
              suffixText: 'kg',
              border: OutlineInputBorder(),
            ),
          ),
        ],
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () {
            final parsed = double.tryParse(_controller.text.trim()) ?? 0;
            Navigator.of(context).pop(parsed < 0 ? 0.0 : parsed);
          },
          child: const Text('Log'),
        ),
      ],
    );
  }
}

/// Small inline status row with an optional action.
class _InlineNotice extends StatelessWidget {
  const _InlineNotice({
    required this.icon,
    required this.tone,
    required this.message,
    this.action,
  });

  final IconData icon;
  final Color tone;
  final String message;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: <Widget>[
        Icon(icon, size: 16, color: tone),
        const SizedBox(width: AppSpacing.sm),
        Expanded(
          child: Text(message, style: Theme.of(context).textTheme.labelSmall),
        ),
        if (action != null) action!,
      ],
    );
  }
}

class _Warnings extends StatelessWidget {
  const _Warnings({required this.warnings});

  final List<String> warnings;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        for (final warning in warnings)
          Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.xs),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                const Icon(
                  Icons.info_outline_rounded,
                  size: 14,
                  color: AppColors.textMuted,
                ),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: Text(
                    warning,
                    style: textTheme.labelSmall?.copyWith(
                      color: AppColors.textMuted,
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _NoRepsPanel extends StatelessWidget {
  const _NoRepsPanel({required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text('No reps found', style: textTheme.titleSmall),
        const SizedBox(height: AppSpacing.xs),
        Text(
          'The movement was too small, too fast, or the athlete was hard to see. '
          'Try trimming closer to the rep or filming side-on with the whole body '
          'in frame.',
          style: textTheme.labelSmall,
        ),
        const SizedBox(height: AppSpacing.md),
        AppButton(
          label: 'Try again',
          icon: Icons.refresh_rounded,
          tone: AppButtonTone.outline,
          onPressed: onRetry,
        ),
      ],
    );
  }
}

class _ErrorPanel extends StatelessWidget {
  const _ErrorPanel({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            const Icon(
              Icons.warning_amber_rounded,
              size: 18,
              color: AppColors.warning,
            ),
            const SizedBox(width: AppSpacing.sm),
            Expanded(child: Text(message, style: textTheme.bodySmall)),
          ],
        ),
        const SizedBox(height: AppSpacing.md),
        AppButton(
          label: 'Try again',
          icon: Icons.refresh_rounded,
          tone: AppButtonTone.outline,
          onPressed: onRetry,
        ),
      ],
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat({
    required this.label,
    required this.value,
    required this.unit,
    this.emphasis = false,
  });

  final String label;
  final String value;
  final String unit;
  final bool emphasis;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(label, style: textTheme.labelSmall),
        const SizedBox(height: AppSpacing.xxs),
        Row(
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: <Widget>[
            Text(
              value,
              style: emphasis
                  ? textTheme.headlineSmall?.copyWith(color: AppColors.accent)
                  : textTheme.titleLarge,
            ),
            if (unit.isNotEmpty) ...<Widget>[
              const SizedBox(width: 3),
              Text(unit, style: textTheme.labelSmall),
            ],
          ],
        ),
      ],
    );
  }
}
