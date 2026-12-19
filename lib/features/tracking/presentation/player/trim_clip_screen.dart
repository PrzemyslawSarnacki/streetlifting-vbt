import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:video_player/video_player.dart';

import '../../../../core/constants/media_constants.dart';
import '../../../../core/di/providers.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/utils/build_context_extensions.dart';
import '../../../../core/utils/formatters.dart';
import '../../../../core/widgets/app_button.dart';
import '../../../../core/widgets/app_empty_state.dart';
import '../../../../domain/entities/video_clip.dart';
import '../../application/auto_trim_controller.dart';
import '../../application/set_finder_controller.dart';
import '../../application/tracking_providers.dart';
import '../../domain/analysis/set_window_detector.dart';
import '../../domain/usecases/clip_use_cases.dart';
import 'clip_video_view.dart';
import 'set_finder_card.dart';
import 'trim_timeline.dart';

/// Manual (non-destructive) trim.
///
/// Saving writes a window into the clip's metadata — nothing is re-encoded, so
/// the operation is instant even on a 60 fps 1080p file, is lossless, and can be
/// undone by dragging the handles back out. The analysis pipeline honours the
/// same window, so "trim now, analyse later" stays consistent.
class TrimClipScreen extends ConsumerWidget {
  const TrimClipScreen({super.key, required this.clipId});

  final String clipId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final clip = ref.watch(videoClipProvider(clipId));

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(title: const Text('Trim clip')),
      body: switch (clip) {
        AsyncData(value: final value?) => _TrimBody(clip: value),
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
}

class _TrimBody extends ConsumerStatefulWidget {
  const _TrimBody({required this.clip});

  final VideoClip clip;

  @override
  ConsumerState<_TrimBody> createState() => _TrimBodyState();
}

class _TrimBodyState extends ConsumerState<_TrimBody> {
  VideoPlayerController? _controller;
  File? _file;
  Object? _fileError;

  late double _startFraction;
  late double _endFraction;
  double _positionFraction = 0;

  bool _saving = false;

  /// A seek is currently in flight through the platform decoder.
  ///
  /// Only one is allowed at a time: `seekTo` is asynchronous, and firing one per
  /// pointer event queues dozens deep so the picture trails the handle by seconds —
  /// which is exactly the "frame only updates when I let go" behaviour the athlete
  /// reported. Pending requests collapse into [_pendingSeekFraction].
  bool _seekInFlight = false;
  double? _pendingSeekFraction;

  /// When the last seek was issued, used to bound the update rate.
  DateTime _lastSeekIssued = DateTime.fromMillisecondsSinceEpoch(0);

  VideoClip get _clip => widget.clip;

  @override
  void initState() {
    super.initState();
    final total = _clip.duration.inMicroseconds;
    _startFraction = total <= 0
        ? 0
        : _clip.trimStart.inMicroseconds / total;
    _endFraction = total <= 0
        ? 1
        : _clip.effectiveTrimEnd.inMicroseconds / total;
    _positionFraction = _startFraction;
    _resolveFile();
  }

  Future<void> _resolveFile() async {
    try {
      final file = await ref
          .read(videoStorageProvider)
          .resolve(_clip.relativePath);
      if (mounted) {
        setState(() => _file = file);
      }
    } catch (error) {
      if (mounted) {
        setState(() => _fileError = error);
      }
    }
  }

  @override
  void dispose() {
    final controller = _controller;
    _controller = null;
    controller?.removeListener(_onTick);
    super.dispose();
  }

  void _attachController(VideoPlayerController controller) {
    if (_controller == controller) {
      return;
    }
    final previous = _controller;
    previous?.removeListener(_onTick);
    _controller = controller;
    controller.addListener(_onTick);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      unawaited(controller.pause());
      unawaited(controller.seekTo(_durationAt(_startFraction)));
    });
  }

  /// Keeps the playhead marker honest while the video plays (paused by default).
  void _onTick() {
    final controller = _controller;
    final total = _clip.duration.inMicroseconds;
    if (controller == null || total <= 0) {
      return;
    }
    final fraction = controller.value.position.inMicroseconds / total;
    if ((fraction - _positionFraction).abs() < 0.001) {
      return;
    }
    setState(() => _positionFraction = fraction.clamp(0.0, 1.0));
  }

  Duration _durationAt(double fraction) => Duration(
    microseconds: (_clip.duration.inMicroseconds * fraction).round(),
  );

  /// Rounds a time to the nearest frame boundary.
  ///
  /// Trimming mid-frame produces a first frame that is a blend of two source
  /// frames, which shows up as motion blur exactly where the athlete is trying to
  /// judge depth. Snapping to the frame grid avoids it.
  Duration _snapToFrame(Duration value) {
    final frameUs = _clip.frameDuration.inMicroseconds;
    if (frameUs <= 0) {
      return value;
    }
    return Duration(
      microseconds: (value.inMicroseconds / frameUs).round() * frameUs,
    );
  }

  void _onStartChanged(double fraction) {
    setState(() {
      _startFraction = fraction;
      _positionFraction = fraction;
    });
    _seekPreview(fraction);
  }

  void _onEndChanged(double fraction) {
    setState(() {
      _endFraction = fraction;
      _positionFraction = fraction;
    });
    _seekPreview(fraction);
  }

  void _onSeek(double fraction) {
    setState(() => _positionFraction = fraction);
    _seekPreview(fraction);
  }

  /// Requests a preview seek to [fraction].
  ///
  /// This is a **throttled single-flight** seek rather than a debounce. A debounce
  /// restarts its timer on every update, so it only fires once the finger stops — the
  /// video appears frozen for the whole drag and jumps at the end. Single-flight instead
  /// keeps exactly one seek in the decoder at a time and remembers only the latest
  /// destination, so the preview advances throughout the drag and always converges on the
  /// handle's true position.
  void _seekPreview(double fraction) {
    _pendingSeekFraction = fraction;
    _pumpSeek();
  }

  /// Issues the next seek if the decoder is free and the rate limit allows it.
  void _pumpSeek() {
    final controller = _controller;
    final target = _pendingSeekFraction;
    if (controller == null || !mounted || target == null || _seekInFlight) {
      return;
    }

    final sinceLast = DateTime.now().difference(_lastSeekIssued);
    if (sinceLast < PlaybackLimits.scrubSeekThrottle) {
      // Schedule rather than drop: the last requested position must eventually be
      // shown, even if the finger stops moving.
      Future<void>.delayed(
        PlaybackLimits.scrubSeekThrottle - sinceLast,
        () => _pumpSeek(),
      );
      return;
    }

    _pendingSeekFraction = null;
    _seekInFlight = true;
    _lastSeekIssued = DateTime.now();
    unawaited(
      controller.seekTo(_durationAt(target)).whenComplete(() {
        _seekInFlight = false;
        // A newer destination arrived while this seek was running.
        if (mounted && _pendingSeekFraction != null) {
          _pumpSeek();
        }
      }),
    );
  }

  /// Forces the pending position to be shown immediately.
  ///
  /// Called when a drag ends: intermediate previews are rate-limited, so without this
  /// the handle could rest up to a throttle interval away from the frame on screen.
  void _flushSeek() {
    final controller = _controller;
    if (controller == null || !mounted) {
      return;
    }
    final target = _pendingSeekFraction ?? _positionFraction;
    _pendingSeekFraction = null;
    _lastSeekIssued = DateTime.fromMillisecondsSinceEpoch(0);
    unawaited(controller.seekTo(_durationAt(target)));
  }

  /// Resets the rate limit so a new drag previews on its first movement.
  void _beginInteraction() {
    _lastSeekIssued = DateTime.fromMillisecondsSinceEpoch(0);
  }

  /// Nudges the active edge by one frame.
  ///
  /// Dragging is fast but not accurate — a handle at 60 fps covers ~16 ms per pixel at
  /// typical widths. Frame stepping is how an athlete lands exactly on the first frame
  /// of the pull, and it is cheaper than adding a zoom mode.
  void _stepFrame(int direction, {required bool fromStart}) {
    final frameUs = _clip.frameDuration.inMicroseconds;
    if (frameUs <= 0) {
      return;
    }
    final totalUs = _clip.duration.inMicroseconds;
    if (totalUs <= 0) {
      return;
    }
    final delta = frameUs * direction / totalUs;
    final fraction = fromStart ? _startFraction : _endFraction;
    final next = (fraction + delta).clamp(0.0, 1.0);
    if (fromStart) {
      _onStartChanged(next);
    } else {
      _onEndChanged(next);
    }
    _flushSeek();
  }

  void _reset() {
    setState(() {
      _startFraction = 0;
      _endFraction = 1;
      _positionFraction = 0;
    });
    _seekPreview(0);
  }

  Future<void> _save() async {
    if (_saving) {
      return;
    }

    final start = _snapToFrame(_durationAt(_startFraction));
    final end = _snapToFrame(_durationAt(_endFraction));

    setState(() => _saving = true);
    final result = await ref.read(updateClipTrimUseCaseProvider)(
      UpdateClipTrimInput(clipId: _clip.id, start: start, end: end),
    );

    if (!mounted) {
      return;
    }
    setState(() => _saving = false);

    final failure = result.failureOrNull;
    if (failure != null) {
      context.showSnack(failure.userMessage);
      return;
    }

    ref.invalidate(videoClipProvider(_clip.id));
    ref.invalidate(recentVideoClipsProvider);
    context.showSnack('Trim saved.');
    context.pop();
  }

  /// Fraction of the clip at which [moment] sits.
  double _fractionOf(Duration moment) {
    final total = _clip.duration.inMicroseconds;
    if (total <= 0) {
      return 0;
    }
    return (moment.inMicroseconds / total).clamp(0.0, 1.0);
  }

  /// Whether the running search was started on this screen.
  bool _searchedHere = false;

  /// Searches the whole recording for the set and moves the handles to it.
  void _findSet() {
    _searchedHere = true;
    unawaited(
      ref
          .read(setFinderProvider.notifier)
          .find(
            clip: _clip,
            exercise: exerciseOfClip(ref, _clip),
            apply: false,
            quiet: true,
          ),
    );
  }

  /// Applies a detected set window to both handles and previews its first frame.
  void _useDetectedWindow(SetWindow window) {
    setState(() {
      _startFraction = _fractionOf(window.start);
      _endFraction = _fractionOf(window.end);
      _positionFraction = _startFraction;
    });
    _flushSeek();
  }

  @override
  Widget build(BuildContext context) {
    final file = _file;
    final selectionDuration = _durationAt(_endFraction) -
        _durationAt(_startFraction);
    final isTooShort = selectionDuration < TrimmingLimits.minimumTrimDuration;

    // A window detected during analysis lets the athlete skip the drag entirely. It is
    // hidden once the handles already sit on it (the usual case, because auto-trim
    // applies it), so it never becomes noise.
    final detected = ref.watch(detectedSetWindowsProvider)[_clip.id];
    final frameFraction = _clip.duration.inMicroseconds <= 0
        ? 0.0
        : _clip.frameDuration.inMicroseconds / _clip.duration.inMicroseconds;
    final detectedDiffers =
        detected != null &&
        ((_fractionOf(detected.start) - _startFraction).abs() > frameFraction ||
            (_fractionOf(detected.end) - _endFraction).abs() > frameFraction);

    // A search started here moves the handles; saving stays the athlete's call.
    final finder = ref.watch(setFinderProvider);
    final isSearching =
        finder is SetFinderSearching && finder.clipId == _clip.id;
    ref.listen<SetFinderState>(setFinderProvider, (previous, next) {
      if (previous is! SetFinderSearching ||
          next is! SetFinderUnchanged ||
          next.clipId != _clip.id ||
          !_searchedHere) {
        return;
      }
      _searchedHere = false;
      final window = next.window;
      if (window == null) {
        context.showSnack('No reps found. Drag the handles instead.');
        return;
      }
      _useDetectedWindow(window);
      context.showSnack(
        'Set found · ${window.repCount} rep${window.repCount == 1 ? '' : 's'}. '
        'Check it, then save.',
      );
    });

    return Column(
      children: <Widget>[
        Expanded(
          child: _fileError != null
              ? const AppEmptyState(
                  icon: Icons.videocam_off_rounded,
                  title: 'Clip file missing',
                  message: 'The video file is no longer on this device, so it '
                      'cannot be trimmed.',
                )
              : file == null
              ? const Center(child: CircularProgressIndicator())
              : ClipVideoView(
                  file: file,
                  aspectRatio: _clip.aspectRatio,
                  builder: (context, controller) {
                    _attachController(controller);
                    return VideoPlayer(controller);
                  },
                ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.screenPadding,
              AppSpacing.lg,
              AppSpacing.screenPadding,
              AppSpacing.lg,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    _TimeField(
                      label: 'In',
                      value: Formatters.clock(_durationAt(_startFraction)),
                    ),
                    const SizedBox(width: AppSpacing.md),
                    Expanded(
                      child: Center(
                        child: Text(
                          Formatters.clipDuration(selectionDuration),
                          style: Theme.of(context).textTheme.titleMedium
                              ?.copyWith(
                                color: isTooShort
                                    ? AppColors.warning
                                    : AppColors.accent,
                              ),
                        ),
                      ),
                    ),
                    const SizedBox(width: AppSpacing.md),
                    _TimeField(
                      label: 'Out',
                      value: Formatters.clock(_durationAt(_endFraction)),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.xs),
                Text(
                  'Drag the handles to keep only the rep. This does not re-encode '
                  'the video, so it is instant and reversible.',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.labelSmall,
                ),
                const SizedBox(height: AppSpacing.lg),
                if (isSearching) ...<Widget>[
                  _SearchingBanner(
                    fraction: finder.fraction,
                    onCancel: () =>
                        ref.read(setFinderProvider.notifier).cancel(),
                  ),
                  const SizedBox(height: AppSpacing.sm),
                ] else if (detectedDiffers) ...<Widget>[
                  _DetectedWindowBanner(
                    window: detected,
                    onApply: () => _useDetectedWindow(detected),
                  ),
                  const SizedBox(height: AppSpacing.sm),
                ] else ...<Widget>[
                  Center(
                    child: TextButton.icon(
                      onPressed: _saving || finder is SetFinderSearching
                          ? null
                          : _findSet,
                      icon: const Icon(Icons.auto_awesome_rounded, size: 18),
                      label: const Text('Find the set for me'),
                    ),
                  ),
                  const SizedBox(height: AppSpacing.xs),
                ],
                TrimTimeline(
                  start: _startFraction,
                  end: _endFraction,
                  position: _positionFraction,
                  onStartChanged: _onStartChanged,
                  onEndChanged: _onEndChanged,
                  onSeek: _onSeek,
                  onInteractionStart: _beginInteraction,
                  onInteractionEnd: _flushSeek,
                  enabled: !_saving,
                ),
                const SizedBox(height: AppSpacing.sm),
                _FrameStepRow(
                  enabled: !_saving,
                  onStepIn: (direction) =>
                      _stepFrame(direction, fromStart: true),
                  onStepOut: (direction) =>
                      _stepFrame(direction, fromStart: false),
                ),
                const SizedBox(height: AppSpacing.lg),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: AppButton(
                        label: 'Reset',
                        icon: Icons.restart_alt_rounded,
                        tone: AppButtonTone.outline,
                        onPressed: _saving ? null : _reset,
                      ),
                    ),
                    const SizedBox(width: AppSpacing.md),
                    Expanded(
                      flex: 2,
                      child: AppButton(
                        label: 'Save trim',
                        icon: Icons.check_rounded,
                        isLoading: _saving,
                        onPressed: (_saving || isTooShort) ? null : _save,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}


/// Offers the set window that analysis already found.
///
/// This is the escape hatch from manual trimming: rather than asking the athlete to find
/// the rep by eye in a 60-second clip, the app offers the window it measured and applies
/// it in one tap.
class _DetectedWindowBanner extends StatelessWidget {
  const _DetectedWindowBanner({required this.window, required this.onApply});

  final SetWindow window;
  final VoidCallback onApply;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;

    return Container(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.md,
        AppSpacing.sm,
        AppSpacing.sm,
        AppSpacing.sm,
      ),
      decoration: BoxDecoration(
        color: AppColors.accent.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: AppColors.accent.withValues(alpha: 0.35)),
      ),
      child: Row(
        children: <Widget>[
          const Icon(Icons.auto_awesome_rounded, size: 16, color: AppColors.accent),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Text(
              'Set detected · ${window.repCount} '
              '${window.repCount == 1 ? 'rep' : 'reps'} · '
              '${Formatters.clipDuration(window.duration)}',
              style: textTheme.labelSmall,
            ),
          ),
          TextButton(
            onPressed: onApply,
            child: const Text('Use'),
          ),
        ],
      ),
    );
  }
}

/// Progress of the set search started from this screen.
class _SearchingBanner extends StatelessWidget {
  const _SearchingBanner({required this.fraction, required this.onCancel});

  final double? fraction;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: <Widget>[
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Text(
                'Finding your set…',
                style: Theme.of(context).textTheme.labelSmall,
              ),
              const SizedBox(height: AppSpacing.xs),
              ClipRRect(
                borderRadius: BorderRadius.circular(AppRadius.pill),
                child: LinearProgressIndicator(
                  value: fraction,
                  minHeight: 4,
                  backgroundColor: AppColors.surfaceHigh,
                  valueColor: const AlwaysStoppedAnimation<Color>(
                    AppColors.accent,
                  ),
                ),
              ),
            ],
          ),
        ),
        TextButton(onPressed: onCancel, child: const Text('Cancel')),
      ],
    );
  }
}

/// One-frame nudges for each edge, plus the trimmed length.
///
/// Precision controls are separate from the drag surface on purpose: dragging is for
/// finding the rep, stepping is for landing on the frame. Mixing the two into one
/// gesture makes both worse.
class _FrameStepRow extends StatelessWidget {
  const _FrameStepRow({
    required this.enabled,
    required this.onStepIn,
    required this.onStepOut,
  });

  final bool enabled;
  final ValueChanged<int> onStepIn;
  final ValueChanged<int> onStepOut;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;

    return Row(
      children: <Widget>[
        Expanded(
          child: _StepGroup(
            label: 'In point',
            enabled: enabled,
            onStep: onStepIn,
          ),
        ),
        const SizedBox(width: AppSpacing.md),
        Expanded(
          child: _StepGroup(
            label: 'Out point',
            enabled: enabled,
            onStep: onStepOut,
          ),
        ),
        const SizedBox(width: AppSpacing.xs),
        Tooltip(
          message: 'One frame at a time',
          child: Text('1f', style: textTheme.labelSmall),
        ),
      ],
    );
  }
}

class _StepGroup extends StatelessWidget {
  const _StepGroup({
    required this.label,
    required this.enabled,
    required this.onStep,
  });

  final String label;
  final bool enabled;
  final ValueChanged<int> onStep;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: <Widget>[
        _StepButton(
          icon: Icons.chevron_left_rounded,
          tooltip: 'Move $label back one frame',
          onPressed: enabled ? () => onStep(-1) : null,
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xs),
          child: Text(label, style: Theme.of(context).textTheme.labelSmall),
        ),
        _StepButton(
          icon: Icons.chevron_right_rounded,
          tooltip: 'Move $label forward one frame',
          onPressed: enabled ? () => onStep(1) : null,
        ),
      ],
    );
  }
}

class _StepButton extends StatelessWidget {
  const _StepButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      onPressed: onPressed,
      tooltip: tooltip,
      icon: Icon(icon, size: 20),
      visualDensity: VisualDensity.compact,
      color: AppColors.textSecondary,
      disabledColor: AppColors.textMuted.withValues(alpha: 0.4),
    );
  }
}

class _TimeField extends StatelessWidget {

  const _TimeField({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(label, style: textTheme.labelSmall),
        const SizedBox(height: AppSpacing.xxs),
        Text(
          value,
          style: textTheme.titleSmall?.copyWith(
            fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }
}
