import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:tflite_flutter/tflite_flutter.dart';

import '../../../core/logging/app_logger.dart';
import '../domain/analysis/arm_outline.dart';
import '../domain/analysis/segmentation_tensors.dart';
import '../domain/person_segmenter.dart';

/// [PersonSegmenter] on MediaPipe's multiclass selfie segmentation model, run with
/// TensorFlow Lite on the device.
///
/// Chosen over ML Kit's own segmenter, which loses dark clothing on a person a few
/// metres away: at the bottom of a dip that is exactly the shoulder. This model labels
/// hair, skin and clothes apart from the background, and "not background" keeps the
/// whole athlete. Checked on recorded dips against MediaPipe's own pipeline: the masks
/// agree on all but 1–2% of pixels, along the edges.
class TflitePersonSegmenter implements PersonSegmenter {
  TflitePersonSegmenter({required AppLogger logger}) : _logger = logger;

  static const String modelAsset =
      'assets/models/selfie_multiclass_256x256.tflite';

  final AppLogger _logger;
  Interpreter? _interpreter;
  bool _failed = false;

  @override
  Future<PersonMask?> segment(Uint8List jpeg) async {
    if (_failed) {
      return null;
    }
    try {
      final interpreter = _interpreter ??= await Interpreter.fromAsset(
        modelAsset,
        options: InterpreterOptions()..threads = 4,
      );
      final picture = img.decodeImage(jpeg);
      if (picture == null) {
        return null;
      }
      final input = interpreter.getInputTensor(0);
      final size = input.shape[1];
      input.data = segmentationInput(picture, size).buffer.asUint8List();
      interpreter.invoke();
      final output = interpreter.getOutputTensor(0);
      final scores = output.data.buffer.asFloat32List();
      return personMaskFrom(
        scores,
        size: size,
        classes: output.shape[3],
        width: picture.width,
        height: picture.height,
      );
    } catch (error) {
      // A model that cannot load will not load on the next still either.
      _failed = _interpreter == null;
      _logger.warning('Person segmentation failed: $error');
      return null;
    }
  }

  @override
  Future<void> dispose() async {
    _interpreter?.close();
    _interpreter = null;
  }
}
