import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import 'arm_outline.dart';

// The tensors of the person segmentation model (`TflitePersonSegmenter`), kept free of
// Flutter so they can be checked against the model's reference pipeline on a desktop.

/// [picture] as the model takes it: stretched to [size] square, RGB in -1..1.
Float32List segmentationInput(img.Image picture, int size) {
  final square = img.copyResize(
    picture,
    width: size,
    height: size,
    interpolation: img.Interpolation.linear,
  );
  final values = Float32List(size * size * 3);
  var i = 0;
  for (var y = 0; y < size; y++) {
    for (var x = 0; x < size; x++) {
      final pixel = square.getPixel(x, y);
      values[i++] = pixel.r / 127.5 - 1;
      values[i++] = pixel.g / 127.5 - 1;
      values[i++] = pixel.b / 127.5 - 1;
    }
  }
  return values;
}

/// The person in the model's class scores ([size] square, [classes] per pixel, the
/// first being background), stretched back to the picture's [width] × [height].
///
/// A pixel's confidence is everything but background, from a softmax over the scores;
/// it is interpolated between the model's pixels, so the outline is as fine as the
/// picture it is drawn on.
PersonMask personMaskFrom(
  Float32List scores, {
  required int size,
  required int classes,
  required int width,
  required int height,
}) {
  final person = Float32List(size * size);
  for (var p = 0; p < size * size; p++) {
    final base = p * classes;
    var top = scores[base];
    for (var c = 1; c < classes; c++) {
      top = math.max(top, scores[base + c]);
    }
    var sum = 0.0;
    for (var c = 0; c < classes; c++) {
      sum += math.exp(scores[base + c] - top);
    }
    person[p] = 1 - math.exp(scores[base] - top) / sum;
  }

  final confidences = List<double>.filled(width * height, 0);
  for (var y = 0; y < height; y++) {
    final sy = ((y + 0.5) * size / height - 0.5).clamp(0, size - 1).toDouble();
    final y0 = sy.floor(), y1 = math.min(y0 + 1, size - 1);
    final fy = sy - y0;
    for (var x = 0; x < width; x++) {
      final sx = ((x + 0.5) * size / width - 0.5).clamp(0, size - 1).toDouble();
      final x0 = sx.floor(), x1 = math.min(x0 + 1, size - 1);
      final fx = sx - x0;
      final top =
          person[y0 * size + x0] * (1 - fx) + person[y0 * size + x1] * fx;
      final bottom =
          person[y1 * size + x0] * (1 - fx) + person[y1 * size + x1] * fx;
      confidences[y * width + x] = top * (1 - fy) + bottom * fy;
    }
  }
  return PersonMask(width: width, height: height, confidences: confidences);
}
