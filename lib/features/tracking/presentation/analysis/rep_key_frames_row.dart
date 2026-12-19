import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/utils/formatters.dart';
import '../../../../domain/entities/exercise.dart';
import '../../../../domain/entities/rep.dart';
import '../../../../domain/entities/video_clip.dart';
import '../../application/tracking_providers.dart';
import '../../domain/analysis/rep_key_frames.dart';

/// Stills of the moments a referee looks at in one rep: the bottom, and for lifts
/// judged at the top, the top.
///
/// A still answers "was that deep enough?" faster than scrubbing to the right frame,
/// and the athlete can judge it by eye whatever the app decided. Tapping one opens it
/// full screen, where it can be zoomed and the video sent to that moment.
class RepKeyFramesRow extends StatelessWidget {
  const RepKeyFramesRow({
    super.key,
    required this.clip,
    required this.rep,
    required this.movement,
    this.onSeekRequested,
  });

  final VideoClip clip;
  final Rep rep;
  final MovementPattern movement;

  /// Moves the video to a trim-relative time, like the rep offsets.
  final ValueChanged<Duration>? onSeekRequested;

  /// Height of one still in the row.
  static const double stillHeight = 168;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: AppSpacing.sm,
      runSpacing: AppSpacing.sm,
      children: <Widget>[
        for (final frame in keyFramesFor(movement))
          _KeyFrameTile(
            clip: clip,
            rep: rep,
            frame: frame,
            onSeekRequested: onSeekRequested,
          ),
      ],
    );
  }
}

class _KeyFrameTile extends ConsumerWidget {
  const _KeyFrameTile({
    required this.clip,
    required this.rep,
    required this.frame,
    required this.onSeekRequested,
  });

  final VideoClip clip;
  final Rep rep;
  final RepKeyFrame frame;
  final ValueChanged<Duration>? onSeekRequested;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final offset = keyFrameOffset(rep, frame);
    final still = ref.watch(
      clipStillProvider((
        relativePath: clip.relativePath,
        at: clip.trimStart + offset,
      )),
    );
    final aspectRatio = clip.aspectRatio > 0 ? clip.aspectRatio : 9 / 16;
    final bytes = still.value;
    final label =
        '${frame.label} · ${Formatters.durationSeconds(offset)} '
        '${Formatters.secondsUnit}';

    return Semantics(
      button: bytes != null,
      label: 'Rep ${rep.index + 1}, ${frame.label.toLowerCase()} still',
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadius.sm),
        onTap: bytes == null
            ? null
            : () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  fullscreenDialog: true,
                  builder: (_) => _KeyFrameViewer(
                    title: 'Rep ${rep.index + 1} · $label',
                    bytes: bytes,
                    onShowInVideo: onSeekRequested == null
                        ? null
                        : () => onSeekRequested!(offset),
                  ),
                ),
              ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            ClipRRect(
              borderRadius: BorderRadius.circular(AppRadius.sm),
              child: Container(
                width: RepKeyFramesRow.stillHeight * aspectRatio,
                height: RepKeyFramesRow.stillHeight,
                color: AppColors.background,
                alignment: Alignment.center,
                child: switch (still) {
                  AsyncData(value: final Uint8List data) => Image.memory(
                    data,
                    fit: BoxFit.contain,
                    gaplessPlayback: true,
                    width: double.infinity,
                    height: double.infinity,
                  ),
                  AsyncLoading() => const SizedBox.square(
                    dimension: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                  _ => const Padding(
                    padding: EdgeInsets.all(AppSpacing.sm),
                    child: Text(
                      'No picture',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: AppColors.textMuted,
                        fontSize: 12,
                      ),
                    ),
                  ),
                },
              ),
            ),
            const SizedBox(height: AppSpacing.xs),
            Text(label, style: Theme.of(context).textTheme.labelSmall),
          ],
        ),
      ),
    );
  }
}

/// One still, full screen and zoomable.
class _KeyFrameViewer extends StatelessWidget {
  const _KeyFrameViewer({
    required this.title,
    required this.bytes,
    required this.onShowInVideo,
  });

  final String title;
  final Uint8List bytes;
  final VoidCallback? onShowInVideo;

  @override
  Widget build(BuildContext context) {
    final showInVideo = onShowInVideo;
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(title: Text(title)),
      body: SafeArea(
        child: Column(
          children: <Widget>[
            Expanded(
              child: InteractiveViewer(
                maxScale: 6,
                child: Center(child: Image.memory(bytes, fit: BoxFit.contain)),
              ),
            ),
            if (showInVideo != null)
              Padding(
                padding: const EdgeInsets.all(AppSpacing.lg),
                child: SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: () {
                      showInVideo();
                      Navigator.of(context).pop();
                    },
                    icon: const Icon(Icons.play_circle_outline_rounded),
                    label: const Text('Show in video'),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
