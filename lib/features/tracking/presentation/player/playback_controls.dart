import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import '../../../../core/constants/media_constants.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/utils/formatters.dart';

/// Playback rate selector.
///
/// Only slow-motion rates are offered. Watching a lift at 2× has no coaching
/// value and actively hides the thing the athlete opened the clip to see, so the
/// control is a set of three chips rather than a free slider.
class PlaybackSpeedBar extends StatelessWidget {
  const PlaybackSpeedBar({
    super.key,
    required this.speed,
    required this.onChanged,
    this.enabled = true,
  });

  final double speed;
  final ValueChanged<double> onChanged;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: <Widget>[
        for (final option in PlaybackLimits.speedOptions) ...<Widget>[
          _SpeedChip(
            label: _label(option),
            isSelected: (option - speed).abs() < 0.001,
            enabled: enabled,
            onTap: () => onChanged(option),
          ),
          if (option != PlaybackLimits.speedOptions.last)
            const SizedBox(width: AppSpacing.sm),
        ],
      ],
    );
  }

  static String _label(double speed) {
    if (speed == speed.roundToDouble()) {
      return '${speed.toInt()}×';
    }
    return '${speed.toString().replaceAll(RegExp(r'0+$'), '')}×';
  }
}

class _SpeedChip extends StatelessWidget {
  const _SpeedChip({
    required this.label,
    required this.isSelected,
    required this.enabled,
    required this.onTap,
  });

  final String label;
  final bool isSelected;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: isSelected,
      child: GestureDetector(
        onTap: enabled ? onTap : null,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.lg,
            vertical: AppSpacing.sm,
          ),
          decoration: BoxDecoration(
            color: isSelected
                ? AppColors.accent.withValues(alpha: 0.18)
                : AppColors.surface,
            borderRadius: BorderRadius.circular(AppRadius.pill),
            border: Border.all(
              color: isSelected ? AppColors.accent : AppColors.outlineSoft,
            ),
          ),
          child: Text(
            label,
            style: Theme.of(context).textTheme.labelLarge?.copyWith(
              color: isSelected
                  ? AppColors.accent
                  : AppColors.textSecondary.withValues(
                      alpha: enabled ? 1 : 0.4,
                    ),
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }
}

/// Transport controls: frame step, play/pause, frame step.
///
/// Frame stepping exists because slow motion is still *continuous*: judging a
/// hip crease at 0.25× is much easier when you can land on the exact bottom
/// frame and hold it.
class PlaybackTransport extends StatelessWidget {
  const PlaybackTransport({
    super.key,
    required this.isPlaying,
    required this.onPlayPause,
    required this.onStepBack,
    required this.onStepForward,
    this.enabled = true,
  });

  final bool isPlaying;
  final VoidCallback onPlayPause;
  final VoidCallback onStepBack;
  final VoidCallback onStepForward;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: <Widget>[
        _TransportButton(
          icon: Icons.keyboard_double_arrow_left_rounded,
          tooltip: 'Previous frame',
          onPressed: enabled ? onStepBack : null,
        ),
        const SizedBox(width: AppSpacing.lg),
        GestureDetector(
          onTap: enabled ? onPlayPause : null,
          child: Container(
            height: 64,
            width: 64,
            decoration: const BoxDecoration(
              color: AppColors.accent,
              shape: BoxShape.circle,
            ),
            child: Icon(
              isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
              size: 34,
              color: AppColors.ink,
            ),
          ),
        ),
        const SizedBox(width: AppSpacing.lg),
        _TransportButton(
          icon: Icons.keyboard_double_arrow_right_rounded,
          tooltip: 'Next frame',
          onPressed: enabled ? onStepForward : null,
        ),
      ],
    );
  }
}

class _TransportButton extends StatelessWidget {
  const _TransportButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: AppColors.surface,
        shape: const CircleBorder(
          side: BorderSide(color: AppColors.outlineSoft),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onPressed,
          child: SizedBox(
            height: 48,
            width: 48,
            child: Icon(
              icon,
              color: onPressed == null
                  ? AppColors.textMuted
                  : AppColors.textPrimary,
            ),
          ),
        ),
      ),
    );
  }
}

/// Compact "12s · 1080p · 60 fps" metadata line.
class ClipMetadataRow extends StatelessWidget {
  const ClipMetadataRow({
    super.key,
    required this.duration,
    required this.resolution,
    required this.frameRate,
    this.isAnalysisGrade = true,
  });

  final String duration;
  final String resolution;
  final String frameRate;
  final bool isAnalysisGrade;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final items = <(IconData, String)>[
      (Icons.schedule_rounded, duration),
      (Icons.aspect_ratio_rounded, resolution),
      (Icons.speed_rounded, frameRate),
    ];

    return Wrap(
      spacing: AppSpacing.lg,
      runSpacing: AppSpacing.sm,
      children: <Widget>[
        for (final (icon, label) in items)
          Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(icon, size: 14, color: AppColors.textMuted),
              const SizedBox(width: 6),
              Text(label, style: textTheme.labelSmall),
            ],
          ),
        if (!isAnalysisGrade)
          Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              const Icon(
                Icons.warning_amber_rounded,
                size: 14,
                color: AppColors.warning,
              ),
              const SizedBox(width: 6),
              Text(
                'Below analysis quality',
                style: textTheme.labelSmall?.copyWith(
                  color: AppColors.warning,
                ),
              ),
            ],
          ),
      ],
    );
  }
}

/// A position slider restricted to the clip's trim window.
///
/// A stock `Slider` would let the athlete scrub into the discarded lead-in,
/// which is exactly the footage they trimmed away to stop wasting review time.
class ClipScrubber extends StatelessWidget {
  const ClipScrubber({
    super.key,
    required this.position,
    required this.duration,
    required this.trimStart,
    required this.trimEnd,
    required this.onChanged,
    required this.onChangeStart,
    this.enabled = true,
  });

  final Duration position;
  final Duration duration;
  final Duration trimStart;
  final Duration trimEnd;
  final ValueChanged<Duration> onChanged;
  final VoidCallback onChangeStart;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final window = trimEnd - trimStart;
    if (window <= Duration.zero) {
      return const SizedBox.shrink();
    }

    final clamped = _clamp(position, trimStart, trimEnd);
    final milliseconds = clamped.inMilliseconds.toDouble();
    final min = trimStart.inMilliseconds.toDouble();
    final max = trimEnd.inMilliseconds.toDouble();

    return Column(
      children: <Widget>[
        SliderTheme(
          data: SliderTheme.of(context).copyWith(
            trackHeight: 4,
            activeTrackColor: AppColors.accent,
            inactiveTrackColor: AppColors.surfaceHigh,
            thumbColor: AppColors.accent,
            overlayShape: const RoundSliderOverlayShape(overlayRadius: 18),
          ),
          child: Slider(
            min: min,
            max: max <= min ? min + 1 : max,
            value: milliseconds.clamp(min, max <= min ? min + 1 : max),
            onChangeStart: enabled ? (_) => onChangeStart() : null,
            onChanged: enabled
                ? (value) => onChanged(Duration(milliseconds: value.round()))
                : null,
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: <Widget>[
              Text(
                Formatters.clock(clamped),
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  fontFeatures: const <FontFeature>[
                    FontFeature.tabularFigures(),
                  ],
                ),
              ),
              Text(
                Formatters.clipDuration(duration),
                style: Theme.of(context).textTheme.labelSmall,
              ),
            ],
          ),
        ),
      ],
    );
  }

  static Duration _clamp(Duration value, Duration min, Duration max) {
    if (value < min) {
      return min;
    }
    if (value > max) {
      return max;
    }
    return value;
  }
}

/// Applies a playback-rate change defensively.
///
/// `setPlaybackSpeed` throws if the platform has not finished initialising, and
/// on some Android devices rejects rates it cannot honour. Failing silently keeps
/// the transport usable at 1× rather than breaking the whole control bar.
Future<void> applyPlaybackSpeed(
  VideoPlayerController controller,
  double speed,
) async {
  try {
    if (!controller.value.isInitialized) {
      return;
    }
    await controller.setPlaybackSpeed(speed);
  } catch (_) {
    // Ignored on purpose: see doc comment.
  }
}
