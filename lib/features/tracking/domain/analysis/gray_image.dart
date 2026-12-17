import 'dart:math' as math;
import 'dart:typed_data';

/// A small single-channel image, the only pixel format the analysis maths needs.
class GrayImage {
  const GrayImage({
    required this.width,
    required this.height,
    required this.data,
  });

  final int width;
  final int height;

  /// Row-major luminance, `0..255`.
  final Float32List data;

  /// 3×3 binomial blur; borders are copied.
  GrayImage blurred() {
    final out = Float32List.fromList(data);
    for (var y = 1; y < height - 1; y++) {
      for (var x = 1; x < width - 1; x++) {
        final i = y * width + x;
        out[i] =
            (data[i - width - 1] + data[i - width + 1] +
                data[i + width - 1] + data[i + width + 1] +
                2 * (data[i - width] + data[i + width] + data[i - 1] + data[i + 1]) +
                4 * data[i]) /
            16;
      }
    }
    return GrayImage(width: width, height: height, data: out);
  }

  /// Half-size copy (2×2 average).
  GrayImage halved() {
    final w = math.max(1, width ~/ 2);
    final h = math.max(1, height ~/ 2);
    final out = Float32List(w * h);
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        final i = 2 * y * width + 2 * x;
        final right = 2 * x + 1 < width ? 1 : 0;
        final down = 2 * y + 1 < height ? width : 0;
        out[y * w + x] =
            (data[i] + data[i + right] + data[i + down] + data[i + down + right]) / 4;
      }
    }
    return GrayImage(width: w, height: h, data: out);
  }
}
