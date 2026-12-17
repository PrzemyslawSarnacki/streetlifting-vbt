import 'dart:io';

import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/widgets/app_empty_state.dart';

/// Owns a `VideoPlayerController` for one file and hands it to [builder].
///
/// Extracted because the player screen and the trim screen need *identical*
/// initialisation, teardown and error handling. Duplicating that would mean two
/// places where a controller can leak — and a leaked controller keeps the
/// platform decoder and an audio session alive for the life of the app.
class ClipVideoView extends StatefulWidget {
  const ClipVideoView({
    super.key,
    required this.file,
    required this.builder,
    this.aspectRatio,
  });

  final File file;

  /// Receives the initialised controller. Called on every rebuild of the
  /// controller value, so it must be cheap (wrap your own `ValueListenableBuilder`
  /// if you need per-frame UI).
  final Widget Function(BuildContext context, VideoPlayerController controller)
  builder;

  /// Letterbox ratio. Falls back to the media's own ratio when omitted.
  final double? aspectRatio;

  @override
  State<ClipVideoView> createState() => _ClipVideoViewState();
}

class _ClipVideoViewState extends State<ClipVideoView> {
  VideoPlayerController? _controller;
  Object? _error;
  bool _disposed = false;

  @override
  void initState() {
    super.initState();
    _open();
  }

  @override
  void didUpdateWidget(covariant ClipVideoView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.file.path != widget.file.path) {
      _disposeController();
      _open();
    }
  }

  Future<void> _open() async {
    try {
      if (!await widget.file.exists()) {
        throw const _ClipFileMissing();
      }

      final controller = VideoPlayerController.file(widget.file);
      await controller.initialize();
      if (_disposed) {
        await controller.dispose();
        return;
      }
      setState(() => _controller = controller);
    } catch (error) {
      if (_disposed) {
        return;
      }
      setState(() => _error = error);
    }
  }

  void _disposeController() {
    final controller = _controller;
    _controller = null;
    controller?.dispose();
  }

  @override
  void dispose() {
    _disposed = true;
    _disposeController();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final error = _error;
    if (error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.screenPadding),
          child: AppEmptyState(
            icon: Icons.videocam_off_rounded,
            title: 'This clip cannot be played',
            message: error is _ClipFileMissing
                ? 'The video file is no longer on this device. The metadata is '
                      'kept so the set itself is not lost.'
                : 'The file may be damaged or in a format this device cannot '
                      'decode.',
            compact: true,
          ),
        ),
      );
    }

    final controller = _controller;
    if (controller == null) {
      return const Center(
        child: SizedBox(
          height: 28,
          width: 28,
          child: CircularProgressIndicator(strokeWidth: 2.5),
        ),
      );
    }

    // Once the player is initialised its own metadata is authoritative, because it is
    // what `VideoPlayer` will actually render — it already applies the container's
    // rotation as a `RotatedBox`. The stored clip ratio is only a placeholder for the
    // moment before initialisation, and it can be stale or wrong.
    //
    // This matters more than it looks: a texture is stretched to fill its layout box, so
    // a box with the wrong ratio does not letterbox — it distorts. A portrait clip
    // reported as 1920x1080 looked squashed until this read the live rotation.
    final ratio = controller.value.isInitialized
        ? displayAspectRatioOf(controller.value)
        : (widget.aspectRatio ?? 9 / 16);

    return Center(
      child: AspectRatio(
        aspectRatio: ratio <= 0 ? 9 / 16 : ratio,
        child: ColoredBox(
          color: AppColors.background,
          child: widget.builder(context, controller),
        ),
      ),
    );
  }
}

/// Display aspect ratio of a player value, with rotation applied.
///
/// `VideoPlayerValue.aspectRatio` is `size.width / size.height` on the *coded* frame and
/// ignores `rotationCorrection`, so a portrait phone video (coded 1920x1080, rotated 90°)
/// reports 16:9 even though it renders 9:16. Swapping here is what stops the picture being
/// stretched.
///
/// Shared with the analysis pipeline so the geometry used for measurement and the box
/// used for display can never disagree.
double displayAspectRatioOf(VideoPlayerValue value) {
  final size = value.size;
  if (!value.isInitialized || size.width <= 0 || size.height <= 0) {
    return 9 / 16;
  }
  final rotation = value.rotationCorrection;
  final isSideways = rotation == 90 || rotation == 270;
  return isSideways ? size.height / size.width : size.width / size.height;
}

/// Internal marker so the empty state can explain a missing file specifically.
class _ClipFileMissing implements Exception {
  const _ClipFileMissing();
}
