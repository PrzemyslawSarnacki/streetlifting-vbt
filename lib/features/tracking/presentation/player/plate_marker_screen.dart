import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:video_player/video_player.dart';

import '../../../../core/constants/tracking_constants.dart';
import '../../../../core/di/providers.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/widgets/app_button.dart';
import '../../../../core/widgets/app_empty_state.dart';
import '../../../../domain/entities/video_clip.dart';
import '../../application/analysis_setup_controller.dart';
import '../../application/tracking_providers.dart';
import '../../domain/analysis/plate_region.dart';
import '../player/clip_video_view.dart';

/// Lets the athlete point at the plate.
///
/// ## Why a screen and not another setting
///
/// Every automatic plate detector is guessing from colour and shape, and in a real gym
/// that guess is wrong often enough to matter: a knee sleeve, a bottle, a high-vis stripe
/// and a plate are all "saturated, round, plate-sized". The athlete can answer the question
/// in one gesture, and the answer is worth more than any threshold: they know which object
/// is loaded.
///
/// Once marked, the app stops guessing. The detector is confined to that circle and its
/// follow-up window, and velocity is measured from the plate and nothing else — see
/// `AnalysisSetup.requiresPlateVelocity`.
class PlateMarkerScreen extends ConsumerWidget {
  const PlateMarkerScreen({super.key, required this.clipId});

  final String clipId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final clip = ref.watch(videoClipProvider(clipId));

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(title: const Text('Mark the plate')),
      body: switch (clip) {
        AsyncData(value: final value?) => _MarkerBody(clip: value),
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

class _MarkerBody extends ConsumerWidget {
  const _MarkerBody({required this.clip});

  final VideoClip clip;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final storage = ref.watch(videoStorageProvider);
    return FutureBuilder<File>(
      future: storage.resolve(clip.relativePath),
      builder: (context, snapshot) {
        final file = snapshot.data;
        if (file == null) {
          return const Center(child: CircularProgressIndicator());
        }
        return ClipVideoView(
          file: file,
          aspectRatio: clip.aspectRatio,
          builder: (context, controller) =>
              _MarkerOverlay(clip: clip, controller: controller),
        );
      },
    );
  }
}

/// Video frame with a draggable, resizable circle drawn over it.
class _MarkerOverlay extends ConsumerStatefulWidget {
  const _MarkerOverlay({required this.clip, required this.controller});

  final VideoClip clip;
  final VideoPlayerController controller;

  @override
  ConsumerState<_MarkerOverlay> createState() => _MarkerOverlayState();
}

class _MarkerOverlayState extends ConsumerState<_MarkerOverlay> {
  /// Where the circle is, or `null` until the screen has read the current setup.
  PlateRegion? _region;

  bool _seekedToStart = false;

  /// Whether a seek is already in flight, so a drag does not queue dozens of them.
  bool _seekInFlight = false;
  double? _pendingSeekFraction;

  @override
  void initState() {
    super.initState();
    final existing = ref.read(analysisSetupProvider).plateRegion;
    _region =
        existing ??
        const PlateRegion(
          centerX: 0.5,
          centerY: 0.5,
          radiusFraction: PlateGeometry.defaultManualRegionRadiusFraction,
        );
    widget.controller.addListener(_onPlayerTick);
    // Open on the middle of the retained window rather than the first frame: a clip
    // usually starts with the walk-in, where the plate may not even be in position yet.
    WidgetsBinding.instance.addPostFrameCallback((_) => _seekToOpenPosition());
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onPlayerTick);
    super.dispose();
  }

  void _onPlayerTick() {
    if (!mounted) {
      return;
    }
    // Only the position matters here; the overlay redraws as the slider moves.
    setState(() {});
  }

  Duration get _windowStart => widget.clip.trimStart;
  Duration get _windowEnd => widget.clip.effectiveTrimEnd;

  Duration get _openPosition {
    final span = _windowEnd - _windowStart;
    if (span <= Duration.zero) {
      return _windowStart;
    }
    return _windowStart + span ~/ 2;
  }

  Future<void> _seekToOpenPosition() async {
    if (_seekedToStart) {
      return;
    }
    _seekedToStart = true;
    await widget.controller.pause();
    await widget.controller.seekTo(_openPosition);
  }

  Future<void> _seekTo(double fraction) async {
    final span = (_windowEnd - _windowStart).inMilliseconds;
    if (span <= 0) {
      return;
    }
    final target = _windowStart +
        Duration(milliseconds: (span * fraction.clamp(0.0, 1.0)).round());

    // Single-flight seeking: each `seekTo` crosses into the platform decoder, and piling
    // them up during a drag makes the preview lag behind the thumb and eventually freeze.
    if (_seekInFlight) {
      _pendingSeekFraction = fraction;
      return;
    }
    _seekInFlight = true;
    try {
      await widget.controller.pause();
      await widget.controller.seekTo(target);
    } finally {
      // Released in `finally`: a seek on a clip the decoder has just rejected throws, and
      // leaving the flag set would make every later scrub a no-op.
      _seekInFlight = false;
    }

    final pending = _pendingSeekFraction;
    _pendingSeekFraction = null;
    if (pending != null) {
      await _seekTo(pending);
    }
  }

  void _moveBy(Offset delta, Size size) {
    final region = _region;
    if (region == null || size.isEmpty) {
      return;
    }
    setState(() {
      _region = region.withCenter(
        region.centerX + delta.dx / size.width,
        region.centerY + delta.dy / size.height,
      );
    });
  }

  void _moveTo(Offset position, Size size) {
    final region = _region;
    if (region == null || size.isEmpty) {
      return;
    }
    setState(() {
      _region = region.withCenter(
        position.dx / size.width,
        position.dy / size.height,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final region = _region;
    final controller = widget.controller;

    if (!controller.value.isInitialized) {
      return const Center(child: CircularProgressIndicator());
    }

    return Column(
      children: <Widget>[
        Expanded(
          child: Center(
            child: AspectRatio(
              aspectRatio: displayAspectRatioOf(controller.value),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final size = Size(
                    constraints.maxWidth,
                    constraints.maxHeight,
                  );
                  return GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTapDown: (details) =>
                        _moveTo(details.localPosition, size),
                    onPanUpdate: (details) => _moveBy(details.delta, size),
                    child: Stack(
                      fit: StackFit.expand,
                      children: <Widget>[
                        VideoPlayer(controller),
                        if (region != null)
                          CustomPaint(painter: _MarkerPainter(region: region)),
                      ],
                    ),
                  );
                },
              ),
            ),
          ),
        ),
        _Controls(
          region: region,
          positionFraction: _positionFraction,
          onSeek: _seekTo,
          onRadiusChanged: (radius) {
            final current = _region;
            if (current == null) {
              return;
            }
            setState(() => _region = current.withRadius(radius));
          },
          onSave: _save,
          onClear: _clear,
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.md,
            0,
            AppSpacing.md,
            AppSpacing.lg,
          ),
          child: Text(
            'Drag the circle onto the plate and size it to the rim. LiftJudge then '
            'measures the speed of that object only — an arm or a sleeve can no longer '
            'be mistaken for the load.',
            textAlign: TextAlign.center,
            style: textTheme.labelSmall,
          ),
        ),
      ],
    );
  }

  /// Current playhead as a fraction of the retained window.
  double get _positionFraction {
    final span = (_windowEnd - _windowStart).inMilliseconds;
    if (span <= 0) {
      return 0;
    }
    final elapsed =
        (widget.controller.value.position - _windowStart).inMilliseconds;
    return (elapsed / span).clamp(0.0, 1.0);
  }

  void _save() {
    final region = _region;
    if (region == null) {
      return;
    }
    ref.read(analysisSetupProvider.notifier).setPlateRegion(region);
    Navigator.of(context).pop();
  }

  void _clear() {
    ref.read(analysisSetupProvider.notifier).clearPlateRegion();
    Navigator.of(context).pop();
  }
}

/// Playhead scrubber, size slider and the save/clear actions.
class _Controls extends StatelessWidget {
  const _Controls({
    required this.region,
    required this.positionFraction,
    required this.onSeek,
    required this.onRadiusChanged,
    required this.onSave,
    required this.onClear,
  });

  final PlateRegion? region;
  final double positionFraction;
  final ValueChanged<double> onSeek;
  final ValueChanged<double> onRadiusChanged;
  final VoidCallback onSave;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final current = region;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              const Icon(
                Icons.fast_forward_rounded,
                size: 15,
                color: AppColors.textSecondary,
              ),
              const SizedBox(width: AppSpacing.xs),
              Text('Frame', style: textTheme.labelSmall),
              Expanded(
                child: Slider(
                  value: positionFraction,
                  onChanged: onSeek,
                ),
              ),
            ],
          ),
          Row(
            children: <Widget>[
              const Icon(
                Icons.radio_button_checked_rounded,
                size: 15,
                color: AppColors.textSecondary,
              ),
              const SizedBox(width: AppSpacing.xs),
              Text(
                current == null
                    ? 'Size'
                    // A share of the short edge, not millimetres: the app knows how big
                    // the circle is on screen, not how far away the camera is. Quoting a
                    // physical size here would be a confident guess.
                    : 'Size · ${(current.radiusFraction * 100).round()}% of frame',
                style: textTheme.labelSmall,
              ),
              Expanded(
                child: Slider(
                  value: current?.radiusFraction ??
                      PlateGeometry.defaultManualRegionRadiusFraction,
                  min: PlateGeometry.minimumRadiusFraction,
                  max: PlateGeometry.maximumRadiusFraction,
                  onChanged: onRadiusChanged,
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          Row(
            children: <Widget>[
              Expanded(
                child: AppButton(
                  label: 'Clear',
                  tone: AppButtonTone.ghost,
                  onPressed: onClear,
                ),
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                flex: 2,
                child: AppButton(
                  label: 'Use this plate',
                  icon: Icons.check_rounded,
                  onPressed: current == null ? null : onSave,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Draws the marked circle.
class _MarkerPainter extends CustomPainter {
  const _MarkerPainter({required this.region});

  final PlateRegion region;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) {
      return;
    }
    final shortEdge = size.width < size.height ? size.width : size.height;
    final centre = Offset(
      region.centerX * size.width,
      region.centerY * size.height,
    );
    final radius = region.radiusFraction * shortEdge;

    canvas
      ..drawCircle(
        centre,
        radius,
        Paint()..color = AppColors.trace.withValues(alpha: 0.16),
      )
      ..drawCircle(
        centre,
        radius,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.6
          ..color = AppColors.trace,
      )
      ..drawCircle(centre, 3, Paint()..color = AppColors.trace);
  }

  @override
  bool shouldRepaint(covariant _MarkerPainter oldDelegate) =>
      oldDelegate.region != region;
}
