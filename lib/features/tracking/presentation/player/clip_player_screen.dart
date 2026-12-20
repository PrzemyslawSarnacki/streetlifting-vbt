import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:video_player/video_player.dart';

import '../../../../core/constants/media_constants.dart';
import '../../../../core/di/providers.dart';
import '../../../../core/routing/app_routes.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/utils/build_context_extensions.dart';
import '../../../../core/utils/formatters.dart';
import '../../../../core/widgets/app_button.dart';
import '../../../../core/widgets/app_empty_state.dart';
import '../../../../domain/entities/exercise.dart';
import '../../../../domain/entities/video_clip.dart';
import '../../application/tracking_providers.dart';
import '../../domain/analysis/analysis_result.dart';
import '../analysis/analysis_panel.dart';
import '../analysis/path_overlay.dart';
import '../../../live_judge/application/live_judge_providers.dart';
import '../../../live_judge/presentation/var_panel.dart';
import '../analysis/pose_overlay.dart';
import '../exercise_sheet.dart';
import 'clip_video_view.dart';
import 'playback_controls.dart';
import 'set_finder_card.dart';

/// Slow-motion review of one clip, with the trim action.
///
/// Defaults to 0.5× and loops inside the trim window, because the job to be done
/// is "show me the rep again, slowly" — not "play a video".
class ClipPlayerScreen extends ConsumerWidget {
  const ClipPlayerScreen({super.key, required this.clipId});

  final String clipId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final clip = ref.watch(videoClipProvider(clipId));

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: Text(clip.value == null ? 'Clip' : _title(clip.value!)),
        actions: <Widget>[
          if (clip.value != null)
            IconButton(
              tooltip: 'Trim',
              icon: const Icon(Icons.content_cut_rounded),
              onPressed: () =>
                  context.push(AppRoutes.trimClipPath(clip.value!.id)),
            ),
        ],
      ),
      body: switch (clip) {
        AsyncData(value: final value?) => _PlayerBody(clip: value),
        AsyncData() => const AppEmptyState(
          icon: Icons.videocam_off_rounded,
          title: 'Clip not found',
          message: 'This clip is no longer in the library.',
        ),
        AsyncError(:final error) => AppEmptyState(
          icon: Icons.warning_amber_rounded,
          title: 'Could not load the clip',
          message: '$error',
        ),
        _ => const Center(child: CircularProgressIndicator()),
      },
    );
  }

  static String _title(VideoClip clip) =>
      '${Formatters.date(clip.recordedAt)} · ${Formatters.time(clip.recordedAt)}';
}

class _PlayerBody extends ConsumerStatefulWidget {
  const _PlayerBody({required this.clip});

  final VideoClip clip;

  @override
  ConsumerState<_PlayerBody> createState() => _PlayerBodyState();
}

class _PlayerBodyState extends ConsumerState<_PlayerBody> {
  VideoPlayerController? _controller;
  double _speed = PlaybackLimits.defaultSpeed;
  bool _loop = true;
  File? _file;
  Object? _fileError;

  /// Guards the seek-back at the end of the loop: without it the listener can
  /// fire several times before the seek completes and the player stutters.
  bool _seekingToLoopStart = false;

  /// Latest analysis, or `null` when the clip has not been analysed (yet).
  ///
  /// Held here rather than read from the provider inside the video stack so the
  /// overlay rebuilds only when a run completes, not on every progress tick.
  AnalysisResult? _analysisResult;

  /// Whether the 2D body skeleton is drawn over the video.
  bool _showPose = true;

  @override
  void initState() {
    super.initState();
    _resolveFile();
  }

  @override
  void didUpdateWidget(covariant _PlayerBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    // A trim can be applied while this screen is open — auto-trim does exactly that
    // before the analysis. Without this the playhead stays parked on footage the
    // clip no longer contains, and the loop never triggers because it starts before the
    // new window.
    if (oldWidget.clip.trimStart != widget.clip.trimStart ||
        oldWidget.clip.effectiveTrimEnd != widget.clip.effectiveTrimEnd) {
      final controller = _controller;
      if (controller != null) {
        unawaited(controller.seekTo(widget.clip.trimStart));
      }
    }
  }

  Future<void> _resolveFile() async {
    try {
      final file = await ref
          .read(videoStorageProvider)
          .resolve(widget.clip.relativePath);
      if (!mounted) {
        return;
      }
      setState(() => _file = file);
    } catch (error) {
      if (mounted) {
        setState(() => _fileError = error);
      }
    }
  }

  @override
  void dispose() {
    _detachController();
    super.dispose();
  }

  void _attachController(VideoPlayerController controller) {
    if (_controller == controller) {
      return;
    }
    _detachController();
    _controller = controller;
    controller.addListener(_onTick);

    // `AnalysisPanel` needs the playhead to highlight the active rep, and it is the
    // only consumer that is not already inside a `ValueListenableBuilder`.
    controller.addListener(_repaintForPlayhead);

    // Seeking and setting the rate are async state changes on the controller;
    // running them inside `build` would schedule a rebuild during a rebuild.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _controller != controller) {
        return;
      }
      unawaited(applyPlaybackSpeed(controller, _speed));
      // Park on the first frame of the window: the athlete wants to see the
      // bottom position, not the walk-in.
      unawaited(controller.seekTo(widget.clip.trimStart));
    });
  }

  void _detachController() {
    final controller = _controller;
    _controller = null;
    controller?.removeListener(_onTick);
    controller?.removeListener(_repaintForPlayhead);
  }

  /// Repaints at most ~4x per second so the per-rep highlight follows the playhead
  /// without rebuilding the panel on every video frame.
  DateTime _lastPlayheadTick = DateTime.fromMillisecondsSinceEpoch(0);

  void _repaintForPlayhead() {
    final now = DateTime.now();
    if (now.difference(_lastPlayheadTick).inMilliseconds < 250) {
      return;
    }
    _lastPlayheadTick = now;
    if (mounted) {
      setState(() {});
    }
  }

  /// Keeps playback inside the trim window and implements looping.
  void _onTick() {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) {
      return;
    }

    final position = controller.value.position;
    final end = widget.clip.effectiveTrimEnd;
    if (position < end || _seekingToLoopStart) {
      return;
    }

    if (_loop) {
      _seekingToLoopStart = true;
      unawaited(() async {
        try {
          await controller.seekTo(widget.clip.trimStart);
        } finally {
          _seekingToLoopStart = false;
        }
      }());
    } else if (controller.value.isPlaying) {
      unawaited(controller.pause());
      unawaited(controller.seekTo(end));
    }
  }

  Duration get _frameDuration => widget.clip.hasMeasuredFrameRate
      ? widget.clip.frameDuration
      : PlaybackLimits.assumedFrameDuration;

  Future<void> _stepFrames(int direction) async {
    final controller = _controller;
    if (controller == null) {
      return;
    }

    if (controller.value.isPlaying) {
      await controller.pause();
    }
    final step = _frameDuration * (PlaybackLimits.frameStepCount * direction);
    final target = controller.value.position + step;
    await controller.seekTo(_clampToWindow(target));
  }

  /// Converts an absolute clip position into the trimmed timeline the analysis uses.
  Duration _trimRelative(Duration position) {
    final relative = position - widget.clip.trimStart;
    return relative.isNegative ? Duration.zero : relative;
  }

  Duration _clampToWindow(Duration value) {
    final start = widget.clip.trimStart;
    final end = widget.clip.effectiveTrimEnd;
    if (value < start) {
      return start;
    }
    if (value > end) {
      return end;
    }
    return value;
  }

  Future<void> _togglePlayback(VideoPlayerController controller) async {
    if (controller.value.isPlaying) {
      await controller.pause();
      return;
    }
    // Restart from the beginning of the window when the playhead is parked at
    // the end, otherwise pressing play appears to do nothing.
    if (controller.value.position >= widget.clip.effectiveTrimEnd) {
      await controller.seekTo(widget.clip.trimStart);
    }
    await controller.play();
  }

  Future<void> _changeSpeed(double speed) async {
    setState(() => _speed = speed);
    final controller = _controller;
    if (controller != null) {
      await applyPlaybackSpeed(controller, speed);
    }
  }

  Future<void> _deleteClip() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete this clip?'),
        content: const Text(
          'The video file is removed from this device. Logged sets and their '
          'metrics are kept.',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true) {
      return;
    }

    final result = await ref
        .read(deleteVideoClipUseCaseProvider)
        .call(widget.clip.id);
    if (!mounted) {
      return;
    }
    final failure = result.failureOrNull;
    if (failure != null) {
      context.showSnack(failure.userMessage);
      return;
    }

    // The referee's calls go with the recording they were made on.
    await ref.read(judgeLogRepositoryProvider).delete(widget.clip.id);
    if (!mounted) {
      return;
    }
    ref.invalidate(recentVideoClipsProvider);
    ref.invalidate(videoClipProvider(widget.clip.id));
    context.pop();
  }

  @override
  Widget build(BuildContext context) {
    final clip = widget.clip;
    final file = _file;

    if (_fileError != null || (file != null && !file.existsSync())) {
      return const Padding(
        padding: EdgeInsets.all(AppSpacing.screenPadding),
        child: AppEmptyState(
          icon: Icons.videocam_off_rounded,
          title: 'Clip file missing',
          message:
              'The video file is no longer on this device. The clip entry '
              'is kept so the set is not lost.',
        ),
      );
    }

    if (file == null) {
      return const Center(child: CircularProgressIndicator());
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        // The video keeps the majority of the screen, but the panel below can grow
        // (results, warnings), so it scrolls instead of overflowing on a small
        // phone.
        final videoHeight = (constraints.maxHeight * 0.5).clamp(160.0, 520.0);

        return Column(
          children: <Widget>[
            SizedBox(
              height: videoHeight,
              child: ClipVideoView(
                file: file,
                aspectRatio: clip.aspectRatio,
                builder: (context, controller) {
                  _attachController(controller);
                  return ValueListenableBuilder<VideoPlayerValue>(
                    valueListenable: controller,
                    builder: (context, value, _) {
                      final analysis = _analysisResult;
                      return Stack(
                        fit: StackFit.expand,
                        children: <Widget>[
                          VideoPlayer(controller),
                          if (analysis != null)
                            // The overlay expects a position measured from the start
                            // of the trimmed region; the player reports
                            // clip-absolute time.
                            PathOverlay(
                              result: analysis,
                              position: _trimRelative(value.position),
                            ),
                          if (analysis != null &&
                              _showPose &&
                              analysis.poseTrack.isNotEmpty)
                            PoseOverlay(
                              track: analysis.poseTrack,
                              position: _trimRelative(value.position),
                              reps: analysis.reps,
                              movement: analysis.profile.movement,
                              depthRule: analysis.depthRule,
                              aspectRatio: clip.aspectRatio > 0
                                  ? clip.aspectRatio
                                  : 9 / 16,
                            ),
                          _BufferingIndicator(isBuffering: value.isBuffering),
                          if (clip.isTrimmed)
                            Positioned(
                              top: AppSpacing.md,
                              left: AppSpacing.md,
                              child: _TrimmedBadge(clip: clip),
                            ),
                          if (analysis != null && analysis.poseTrack.isNotEmpty)
                            Positioned(
                              top: AppSpacing.md,
                              right: AppSpacing.md,
                              child: _PoseToggleButton(
                                active: _showPose,
                                onTap: () =>
                                    setState(() => _showPose = !_showPose),
                              ),
                            ),
                        ],
                      );
                    },
                  );
                },
              ),
            ),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.only(bottom: AppSpacing.xxl),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    _ControlsPanel(
                      clip: clip,
                      speed: _speed,
                      loop: _loop,
                      controller: _controller,
                      frameDuration: _frameDuration,
                      onSpeedChanged: _changeSpeed,
                      onLoopToggled: () => setState(() => _loop = !_loop),
                      onStepFrame: _stepFrames,
                      onTogglePlayback: _togglePlayback,
                      onSeek: (position) {
                        final controller = _controller;
                        if (controller == null) {
                          return;
                        }
                        unawaited(controller.seekTo(_clampToWindow(position)));
                      },
                      onPauseForScrub: () {
                        final controller = _controller;
                        if (controller != null && controller.value.isPlaying) {
                          unawaited(controller.pause());
                        }
                      },
                      onTrim: () =>
                          context.push(AppRoutes.trimClipPath(clip.id)),
                      onDelete: _deleteClip,
                    ),
                    const Divider(height: AppSpacing.xxl),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(
                        AppSpacing.screenPadding,
                        0,
                        AppSpacing.screenPadding,
                        AppSpacing.lg,
                      ),
                      child: ClipExerciseField(clip: clip),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.screenPadding,
                      ),
                      child: VarPanel(
                        clipId: clip.id,
                        onSeek: (position) {
                          final controller = _controller;
                          if (controller == null) {
                            return;
                          }
                          unawaited(
                            controller.seekTo(_clampToWindow(position)),
                          );
                          unawaited(controller.pause());
                        },
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.screenPadding,
                      ),
                      child: AnalysisPanel(
                        clip: clip,
                        position: _trimRelative(
                          _controller?.value.position ?? Duration.zero,
                        ),
                        onResultChanged: (result) {
                          if (!mounted) {
                            return;
                          }
                          setState(() => _analysisResult = result);
                        },
                        onSeekRequested: (offset) {
                          final controller = _controller;
                          if (controller == null) {
                            return;
                          }
                          // Rep offsets are trim-relative; the player wants
                          // clip-absolute time.
                          unawaited(
                            controller.seekTo(
                              _clampToWindow(clip.trimStart + offset),
                            ),
                          );
                          unawaited(controller.pause());
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _ControlsPanel extends StatelessWidget {
  const _ControlsPanel({
    required this.clip,
    required this.speed,
    required this.loop,
    required this.controller,
    required this.frameDuration,
    required this.onSpeedChanged,
    required this.onLoopToggled,
    required this.onStepFrame,
    required this.onTogglePlayback,
    required this.onSeek,
    required this.onPauseForScrub,
    required this.onTrim,
    required this.onDelete,
  });

  final VideoClip clip;
  final double speed;
  final bool loop;
  final VideoPlayerController? controller;
  final Duration frameDuration;
  final ValueChanged<double> onSpeedChanged;
  final VoidCallback onLoopToggled;
  final ValueChanged<int> onStepFrame;
  final Future<void> Function(VideoPlayerController controller)
  onTogglePlayback;
  final ValueChanged<Duration> onSeek;
  final VoidCallback onPauseForScrub;
  final VoidCallback onTrim;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final player = controller;

    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.screenPadding,
          AppSpacing.md,
          AppSpacing.screenPadding,
          AppSpacing.lg,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            if (player != null)
              ValueListenableBuilder<VideoPlayerValue>(
                valueListenable: player,
                builder: (context, value, _) {
                  return ClipScrubber(
                    position: value.position,
                    duration: clip.duration,
                    trimStart: clip.trimStart,
                    trimEnd: clip.effectiveTrimEnd,
                    onChangeStart: onPauseForScrub,
                    onChanged: onSeek,
                  );
                },
              ),
            const SizedBox(height: AppSpacing.sm),
            if (player != null)
              ValueListenableBuilder<VideoPlayerValue>(
                valueListenable: player,
                builder: (context, value, _) {
                  return PlaybackTransport(
                    isPlaying: value.isPlaying,
                    onPlayPause: () => onTogglePlayback(player),
                    onStepBack: () => onStepFrame(-1),
                    onStepForward: () => onStepFrame(1),
                  );
                },
              ),
            const SizedBox(height: AppSpacing.lg),
            PlaybackSpeedBar(speed: speed, onChanged: onSpeedChanged),
            const SizedBox(height: AppSpacing.lg),
            Row(
              children: <Widget>[
                Expanded(
                  child: ClipMetadataRow(
                    duration: Formatters.clipDuration(clip.trimmedDuration),
                    resolution: clip.resolutionLabel,
                    frameRate: clip.frameRateLabel,
                    isAnalysisGrade: clip.isAnalysable,
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
            SetFinderCard(clip: clip),
            const SizedBox(height: AppSpacing.sm),
            Row(
              children: <Widget>[
                Expanded(
                  child: AppButton(
                    label: 'Trim',
                    icon: Icons.content_cut_rounded,
                    tone: AppButtonTone.outline,
                    onPressed: onTrim,
                  ),
                ),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: AppButton(
                    label: loop ? 'Looping' : 'Play once',
                    icon: loop
                        ? Icons.repeat_rounded
                        : Icons.repeat_one_rounded,
                    tone: AppButtonTone.tonal,
                    onPressed: onLoopToggled,
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.xs),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: <Widget>[
                TextButton.icon(
                  onPressed: onDelete,
                  icon: const Icon(Icons.delete_outline_rounded, size: 18),
                  label: const Text('Delete clip'),
                  style: TextButton.styleFrom(
                    foregroundColor: AppColors.textMuted,
                  ),
                ),
              ],
            ),
            if (!clip.hasMeasuredFrameRate)
              Padding(
                padding: const EdgeInsets.only(top: AppSpacing.xs),
                child: Text(
                  'Frame rate was not reported by this file; frame stepping '
                  'uses ${frameDuration.inMilliseconds} ms.',
                  textAlign: TextAlign.center,
                  style: textTheme.labelSmall,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _BufferingIndicator extends StatelessWidget {
  const _BufferingIndicator({required this.isBuffering});

  final bool isBuffering;

  @override
  Widget build(BuildContext context) {
    if (!isBuffering) {
      return const SizedBox.shrink();
    }
    return const Center(
      child: SizedBox(
        height: 30,
        width: 30,
        child: CircularProgressIndicator(strokeWidth: 2.5),
      ),
    );
  }
}

class _TrimmedBadge extends StatelessWidget {
  const _TrimmedBadge({required this.clip});

  final VideoClip clip;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: 5,
      ),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(AppRadius.pill),
        border: Border.all(color: AppColors.accent.withValues(alpha: 0.5)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          const Icon(
            Icons.content_cut_rounded,
            size: 12,
            color: AppColors.accent,
          ),
          const SizedBox(width: 6),
          Text(
            'Trimmed · ${Formatters.clipDuration(clip.trimmedDuration)}',
            style: Theme.of(
              context,
            ).textTheme.labelSmall?.copyWith(color: AppColors.accent),
          ),
        ],
      ),
    );
  }
}

/// Small circular button that toggles the body-skeleton overlay.
class _PoseToggleButton extends StatelessWidget {
  const _PoseToggleButton({required this.active, required this.onTap});

  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.black.withValues(alpha: 0.6),
      shape: const CircleBorder(),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Icon(
            active
                ? Icons.accessibility_new_rounded
                : Icons.accessibility_rounded,
            size: 20,
            color: active ? AppColors.accent : AppColors.textMuted,
          ),
        ),
      ),
    );
  }
}

/// The clip's exercise, which decides how the set is found and judged.
///
/// A clip saved without one (older recordings, or imports made before an exercise
/// was chosen) says so plainly, because the trim and the analysis can only guess the
/// movement until it is set.
class ClipExerciseField extends ConsumerWidget {
  const ClipExerciseField({super.key, required this.clip});

  final VideoClip clip;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final textTheme = Theme.of(context).textTheme;
    final exercises = ref.watch(exercisesProvider).value ?? const <Exercise>[];
    final current = exercises
        .where((exercise) => exercise.id == clip.exerciseId)
        .firstOrNull;

    return Material(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(AppRadius.md),
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadius.md),
        onTap: exercises.isEmpty ? null : () => _pick(context, ref, exercises),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.lg,
            vertical: AppSpacing.md,
          ),
          child: Row(
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text('Exercise', style: textTheme.labelMedium),
                    const SizedBox(height: AppSpacing.xxs),
                    Text(
                      current?.name ?? 'Not set: tap to choose',
                      style: textTheme.titleMedium?.copyWith(
                        color: current == null ? AppColors.warning : null,
                      ),
                    ),
                  ],
                ),
              ),
              const Icon(Icons.unfold_more_rounded, color: AppColors.textMuted),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _pick(
    BuildContext context,
    WidgetRef ref,
    List<Exercise> exercises,
  ) async {
    final picked = await showExerciseSheet(
      context,
      exercises: exercises,
      selectedId: clip.exerciseId,
    );
    if (picked == null || picked == clip.exerciseId) {
      return;
    }
    await ref
        .read(videoClipRepositoryProvider)
        .save(clip.copyWith(exerciseId: picked));
    ref
      ..invalidate(videoClipProvider(clip.id))
      ..invalidate(recentVideoClipsProvider);
  }
}
