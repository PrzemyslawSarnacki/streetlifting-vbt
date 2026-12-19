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
import 'rep_verdict_strip.dart';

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
    final joints = comparedJoints(rep, frame);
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
                    aspectRatio: aspectRatio,
                    joints: joints,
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
                  AsyncData(value: final Uint8List data) => _StillWithJoints(
                    bytes: data,
                    joints: joints,
                    showLabels: false,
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
    required this.aspectRatio,
    required this.joints,
    required this.onShowInVideo,
  });

  final String title;
  final Uint8List bytes;
  final double aspectRatio;
  final CompareJoints? joints;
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
                child: Center(
                  child: AspectRatio(
                    aspectRatio: aspectRatio,
                    child: _StillWithJoints(
                      bytes: bytes,
                      joints: joints,
                      showLabels: true,
                    ),
                  ),
                ),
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

/// The joints a depth rule compared, as [comparedJoints] gives them.
typedef CompareJoints = ({
  JointMark joint,
  JointMark reference,
  String jointLabel,
  String referenceLabel,
  DepthStatus status,
  String measurement,
});

/// A still with a line through each compared joint, filling its box.
///
/// The box has the clip's aspect ratio, so joint positions (fractions of the upright
/// frame) land on the picture.
class _StillWithJoints extends StatelessWidget {
  const _StillWithJoints({
    required this.bytes,
    required this.joints,
    required this.showLabels,
  });

  final Uint8List bytes;
  final CompareJoints? joints;
  final bool showLabels;

  @override
  Widget build(BuildContext context) {
    final marks = joints;
    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        Image.memory(bytes, fit: BoxFit.fill, gaplessPlayback: true),
        if (marks != null) ...<Widget>[
          CustomPaint(
            painter: _JointLinesPainter(
              marks,
              labelStyle: showLabels
                  ? Theme.of(context).textTheme.labelSmall
                  : null,
            ),
          ),
          Positioned(
            left: showLabels ? AppSpacing.md : AppSpacing.xs,
            right: showLabels ? AppSpacing.md : null,
            bottom: showLabels ? AppSpacing.md : AppSpacing.xs,
            child: _CallBadge(joints: marks, detailed: showLabels),
          ),
        ],
      ],
    );
  }
}

/// Paints a level line through each compared joint, so the heights can be compared by
/// eye: the shoulder against the elbow in a dip, the hip against the knee in a squat.
class _JointLinesPainter extends CustomPainter {
  _JointLinesPainter(this.joints, {required this.labelStyle});

  final CompareJoints joints;

  /// Labels are drawn only when there is room for them.
  final TextStyle? labelStyle;

  static const Color jointColor = AppColors.success;
  static const Color referenceColor = AppColors.danger;

  @override
  void paint(Canvas canvas, Size size) {
    void line(JointMark mark, Color color, String label, {required bool left}) {
      final y = mark.y * size.height;
      final paint = Paint()
        ..color = color
        ..strokeWidth = 1.5;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
      canvas.drawCircle(Offset(mark.x * size.width, y), 3.5, paint);

      final style = labelStyle;
      if (style == null) {
        return;
      }
      final text = TextPainter(
        text: TextSpan(
          text: label,
          style: style.copyWith(
            color: AppColors.ink,
            fontWeight: FontWeight.w600,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      const pad = EdgeInsets.symmetric(horizontal: 6, vertical: 2);
      final box = Rect.fromLTWH(
        left ? 4 : size.width - text.width - pad.horizontal - 4,
        y - text.height - pad.vertical - 3,
        text.width + pad.horizontal,
        text.height + pad.vertical,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(box, const Radius.circular(4)),
        Paint()..color = color,
      );
      text.paint(canvas, box.topLeft + Offset(pad.left, pad.top));
    }

    // Green for the joint that has to come down, red for the one it has to pass: green
    // under red is a rep.
    line(joints.joint, jointColor, joints.jointLabel, left: true);
    line(joints.reference, referenceColor, joints.referenceLabel, left: false);
  }

  @override
  bool shouldRepaint(_JointLinesPainter oldDelegate) =>
      oldDelegate.joints != joints || oldDelegate.labelStyle != labelStyle;
}

/// The call on the still: "Rep" or "No rep", and full screen also how far the joint was
/// from the one it is compared with.
class _CallBadge extends StatelessWidget {
  const _CallBadge({required this.joints, required this.detailed});

  final CompareJoints joints;
  final bool detailed;

  @override
  Widget build(BuildContext context) {
    final color = depthStatusColor(joints.status);
    final call = switch (joints.status) {
      DepthStatus.passed => 'Rep',
      DepthStatus.failed => 'No rep',
      DepthStatus.inconclusive => 'Unclear',
    };
    final textTheme = Theme.of(context).textTheme;

    return Align(
      alignment: Alignment.bottomLeft,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: AppColors.background.withValues(alpha: 0.85),
          borderRadius: BorderRadius.circular(AppRadius.sm),
          border: Border.all(color: color),
        ),
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: detailed ? AppSpacing.md : AppSpacing.xs + 2,
            vertical: detailed ? AppSpacing.sm : 2,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(
                depthStatusIcon(joints.status),
                size: detailed ? 18 : 12,
                color: color,
              ),
              SizedBox(width: detailed ? AppSpacing.sm : 2),
              Flexible(
                child: Text.rich(
                  TextSpan(
                    text: call,
                    style: TextStyle(color: color, fontWeight: FontWeight.w700),
                    children: <InlineSpan>[
                      if (detailed)
                        TextSpan(
                          text: '  ${joints.measurement}',
                          style: const TextStyle(
                            color: AppColors.textPrimary,
                            fontWeight: FontWeight.w400,
                          ),
                        ),
                    ],
                  ),
                  style: detailed ? textTheme.bodyMedium : textTheme.labelSmall,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
