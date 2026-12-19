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

  /// A 52-bit hash of [bytes], for recognising a frame that was seen before.
  ///
  /// Two polynomial hashes modulo primes under 2^26, side by side: every step stays
  /// below 2^53, so it is exact, and the same, on the phone and in a browser, where
  /// integers are doubles.
  static int fingerprintOf(Uint8List bytes) {
    var high = 0, low = 0;
    for (var i = 0; i < bytes.length; i++) {
      high = (high * 31 + bytes[i]) % 67108859;
      low = (low * 37 + bytes[i]) % 67108837;
    }
    return high * 67108864 + low;
  }

  /// Reads a binary PGM (`P5`, 8-bit), or `null` when [bytes] is not one.
  static GrayImage? fromPgm(Uint8List bytes) {
    var offset = 0;
    String? token() {
      while (offset < bytes.length) {
        final c = bytes[offset];
        if (c == 0x23) {
          // Comment to the end of the line.
          while (offset < bytes.length && bytes[offset] != 0x0A) {
            offset++;
          }
        } else if (c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D) {
          offset++;
        } else {
          break;
        }
      }
      final start = offset;
      while (offset < bytes.length &&
          !const <int>[0x20, 0x09, 0x0A, 0x0D].contains(bytes[offset])) {
        offset++;
      }
      return start == offset ? null : String.fromCharCodes(bytes, start, offset);
    }

    if (token() != 'P5') {
      return null;
    }
    final width = int.tryParse(token() ?? '');
    final height = int.tryParse(token() ?? '');
    final maxValue = int.tryParse(token() ?? '');
    // Exactly one whitespace byte separates the header from the pixels.
    offset++;
    if (width == null ||
        height == null ||
        maxValue == null ||
        width <= 0 ||
        height <= 0 ||
        maxValue <= 0 ||
        maxValue > 255 ||
        bytes.length - offset < width * height) {
      return null;
    }
    final data = Float32List(width * height);
    final scale = 255 / maxValue;
    for (var i = 0; i < data.length; i++) {
      data[i] = bytes[offset + i] * scale;
    }
    return GrayImage(width: width, height: height, data: data);
  }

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
