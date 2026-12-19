import 'package:camera/camera.dart';
import 'package:flutter/material.dart';

/// Camera preview that fills the screen without distorting the image.
///
/// `CameraPreview` renders at the sensor's aspect ratio. Letting it size itself
/// letterboxes the preview and, worse, misaligns the guidelines overlay with the
/// real frame. `FittedBox` + `BoxFit.cover` crops instead, which is the correct
/// behaviour for a capture surface.
class CameraPreviewSurface extends StatelessWidget {
  const CameraPreviewSurface({super.key, required this.controller});

  final CameraController controller;

  @override
  Widget build(BuildContext context) {
    final previewSize = controller.value.previewSize;
    if (previewSize == null) {
      return const ColoredBox(color: Colors.black);
    }

    // `previewSize` is reported in landscape orientation; swap it when the app is
    // portrait so the crop is computed against the real display.
    final isPortrait =
        MediaQuery.orientationOf(context) == Orientation.portrait;
    final width = isPortrait ? previewSize.height : previewSize.width;
    final height = isPortrait ? previewSize.width : previewSize.height;

    return ClipRect(
      child: SizedBox.expand(
        child: FittedBox(
          fit: BoxFit.cover,
          child: SizedBox(
            width: width,
            height: height,
            child: CameraPreview(controller),
          ),
        ),
      ),
    );
  }
}
