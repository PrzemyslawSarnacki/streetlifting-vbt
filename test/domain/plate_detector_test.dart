import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:lift_judge/features/tracking/data/circle_plate_detector.dart';
import 'package:lift_judge/features/tracking/domain/analysis/tracked_point.dart';

/// A grey, textured gym with straight-edged machines and an optional round plate.
img.Image gym({
  (int, int, int)? plate,
  int x = 200,
  int y = 400,
  int radius = 58,
  int width = 360,
  int height = 640,
}) {
  final random = math.Random(7);
  final image = img.Image(width: width, height: height);
  for (final pixel in image) {
    final value = 95 + random.nextInt(9);
    pixel.setRgb(value, value, value + 2);
  }
  img.fillRect(
    image,
    x1: 20,
    y1: 60,
    x2: 60,
    y2: 600,
    color: img.ColorRgb8(225, 225, 222),
  );
  img.fillRect(
    image,
    x1: 60,
    y1: 150,
    x2: 330,
    y2: 180,
    color: img.ColorRgb8(40, 70, 150),
  );
  if (plate != null) {
    img.fillCircle(
      image,
      x: x,
      y: y,
      radius: radius,
      antialias: true,
      color: img.ColorRgb8(plate.$1, plate.$2, plate.$3),
    );
    img.fillCircle(
      image,
      x: x,
      y: y,
      radius: 6,
      color: img.ColorRgb8(190, 190, 190),
    );
  }
  return image;
}

Matcher fits({int x = 200, int y = 400, int radius = 58}) =>
    predicate<PlateDetection>(
      (plate) =>
          (plate.centerX * 360 - x).abs() < 4 &&
          (plate.centerY * 640 - y).abs() < 4 &&
          (plate.radiusFraction * 360 - radius).abs() < 4,
      'fits the drawn plate',
    );

void main() {
  group('CirclePlateDetector', () {
    for (final (name, colour) in <(String, (int, int, int))>[
      ('black rubber', (28, 28, 30)),
      ('bare iron', (60, 60, 62)),
      ('red bumper', (200, 35, 40)),
      ('white', (225, 225, 225)),
    ]) {
      test('finds a $name plate first', () {
        final scan = CirclePlateDetector.scanImage(gym(plate: colour));

        expect(scan.candidates, isNotEmpty);
        expect(scan.candidates.first, fits());
      });
    }

    test('finds a plate that is partly outside the picture', () {
      final scan = CirclePlateDetector.scanImage(
        gym(plate: (28, 28, 30), x: 330),
      );

      expect(scan.candidates, contains(fits(x: 330)));
    });

    test('rates a real plate far above straight-edged clutter', () {
      final empty = CirclePlateDetector.scanImage(gym());
      final loaded = CirclePlateDetector.scanImage(gym(plate: (28, 28, 30)));
      final clutter = empty.candidates.isEmpty
          ? 0.0
          : empty.candidates.first.confidence;

      expect(loaded.candidates.first.confidence, greaterThan(clutter + 0.15));
    });

    test('returns a thumbnail for camera-motion tracking', () {
      expect(CirclePlateDetector.scanImage(gym()).thumbnail, isNotNull);
    });
  });
}
