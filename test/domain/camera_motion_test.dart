import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:lift_judge/features/tracking/domain/analysis/camera_motion.dart';
import 'package:lift_judge/features/tracking/domain/analysis/gray_image.dart';

/// A textured wall seen from a camera shifted by ([dx], [dy]) pixels, optionally with a
/// large object in front that moved by [objectDy].
GrayImage _wall({int dx = 0, int dy = 0, int? objectDy}) {
  const width = 160;
  const height = 284;
  double texture(int x, int y) =>
      128 + 50 * math.sin(x * 0.45) * math.cos(y * 0.38) + 40 * math.sin(x * 0.13 + y * 0.21);
  final data = Float32List(width * height);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      final inObject = objectDy != null && x > 40 && x < 130 && y > 60 && y < 220;
      data[y * width + x] = inObject
          ? texture(x * 2 + 31, (y - objectDy) * 2 + 17)
          : texture(x - dx, y - dy);
    }
  }
  return GrayImage(width: width, height: height, data: data);
}

void main() {
  group('CameraMotionEstimator', () {
    test('measures a moved phone', () {
      final camera = CameraMotionEstimator()..add(_wall());
      final offset = camera.add(_wall(dx: 2, dy: 5));

      expect(offset.dy, closeTo(5 / 160, 0.004));
      expect(offset.dx, closeTo(2 / 160, 0.004));
      expect(offset.step, greaterThan(0));
    });

    test('is not fooled by a large plate moving in front of a still wall', () {
      final camera = CameraMotionEstimator()..add(_wall(objectDy: 0));
      final offset = camera.add(_wall(objectDy: 5));

      expect(offset.dy, 0);
      expect(offset.step, 0);
    });

    test('keeps the last offset when a frame is missing', () {
      final camera = CameraMotionEstimator()
        ..add(_wall())
        ..add(_wall(dy: 4));

      expect(camera.add(null).dy, closeTo(4 / 160, 0.004));
    });
  });
}
