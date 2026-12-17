import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:lift_judge/core/constants/tracking_constants.dart';
import 'package:lift_judge/core/logging/app_logger.dart';
import 'package:lift_judge/features/tracking/data/colour_plate_detector.dart';
import 'package:lift_judge/features/tracking/domain/analysis/plate_region.dart';

/// Draws a synthetic frame: a grey gym floor with an optionally saturated blob.
img.Image buildFrame({
  int width = 320,
  int height = 480,
  required int centerX,
  required int centerY,
  required int radius,
  (int, int, int) colour = (230, 40, 40),
  (int, int, int) background = (70, 72, 74),
}) {
  final image = img.Image(width: width, height: height);
  img.fill(
    image,
    color: img.ColorRgb8(background.$1, background.$2, background.$3),
  );
  img.fillCircle(
    image,
    x: centerX,
    y: centerY,
    radius: radius,
    color: img.ColorRgb8(colour.$1, colour.$2, colour.$3),
  );
  return image;
}

/// Draws a frame containing two saturated circles.
img.Image buildTwoPlateFrame({
  int width = 320,
  int height = 480,
}) {
  final image = buildFrame(
    width: width,
    height: height,
    centerX: 220,
    centerY: 240,
    radius: 52,
  );
  img.fillCircle(
    image,
    x: 90,
    y: 200,
    radius: 28,
    color: img.ColorRgb8(230, 40, 40),
  );
  return image;
}

void main() {
  final detector = ColourPlateDetector(logger: AppLogger(level: LogLevel.error));

  group('ColourPlateDetector marked region', () {
    test('only considers blobs inside the marked circle', () {
      // Two plates: the one on the right is twice as big and would win on area alone.
      final detection = detector.detectInImage(
        buildTwoPlateFrame(),
        region: const PlateRegion(
          centerX: 90 / 320,
          centerY: 200 / 480,
          radiusFraction: 0.16,
        ),
      );

      expect(detection, isNotNull);
      expect(detection!.centerX, closeTo(90 / 320, 0.03));
      expect(detection.centerY, closeTo(200 / 480, 0.03));
    });

    test('returns nothing when the marked circle holds no plate', () {
      final detection = detector.detectInImage(
        buildTwoPlateFrame(),
        region: const PlateRegion(
          centerX: 0.5,
          centerY: 0.9,
          radiusFraction: 0.08,
        ),
      );

      expect(detection, isNull);
    });

    test('without a region the larger blob wins', () {
      final detection = detector.detectInImage(buildTwoPlateFrame());

      expect(detection, isNotNull);
      expect(detection!.centerX, closeTo(220 / 320, 0.03));
    });
  });

  group('ColourPlateDetector geometry', () {
    test('finds a saturated circle and reports its centre', () {
      final detection = detector.detectInImage(
        buildFrame(centerX: 160, centerY: 240, radius: 40),
      );

      expect(detection, isNotNull);
      expect(detection!.centerX, closeTo(0.5, 0.02));
      expect(detection.centerY, closeTo(0.5, 0.02));
    });

    test('reports the radius as a fraction of the short edge', () {
      // 40 px radius in a 320 px short edge ⇒ 0.125 of the short edge.
      final detection = detector.detectInImage(
        buildFrame(centerX: 160, centerY: 240, radius: 40),
      );

      expect(detection!.radiusFraction, closeTo(0.125, 0.01));
    });

    test('accepts a head-on circular plate (aspect ratio 1.0)', () {
      // Regression guard: an earlier upper aspect bound of 0.92 rejected every
      // perfectly circular plate, which is the common case.
      final detection = detector.detectInImage(
        buildFrame(centerX: 160, centerY: 240, radius: 40),
      );

      expect(detection, isNotNull);
      expect(PlateGeometry.maximumAspectRatio, greaterThan(1.0));
    });

    test('tracks the centre when the plate moves', () {
      final left = detector.detectInImage(
        buildFrame(centerX: 120, centerY: 200, radius: 40),
      );
      final right = detector.detectInImage(
        buildFrame(centerX: 200, centerY: 300, radius: 40),
      );

      expect(left!.centerX, lessThan(right!.centerX));
      expect(left.centerY, lessThan(right.centerY));
    });

    test('finds the plate in a landscape frame', () {
      final detection = detector.detectInImage(
        buildFrame(width: 480, height: 320, centerX: 240, centerY: 160, radius: 40),
      );

      expect(detection, isNotNull);
      expect(detection!.centerX, closeTo(0.5, 0.02));
      expect(detection.centerY, closeTo(0.5, 0.02));
    });
  });

  group('ColourPlateDetector rejection', () {
    test('returns nothing for a purely grey frame', () {
      final image = img.Image(width: 320, height: 480);
      img.fill(image, color: img.ColorRgb8(120, 120, 120));

      expect(detector.detectInImage(image), isNull);
    });

    test('ignores a saturated rectangle', () {
      // Circularity of a filled square is 1.0, so this must be rejected by the
      // aspect check rather than by colour.
      final image = img.Image(width: 320, height: 480);
      img.fill(image, color: img.ColorRgb8(70, 72, 74));
      img.fillRect(
        image,
        x1: 120,
        y1: 180,
        x2: 200,
        y2: 300,
        color: img.ColorRgb8(230, 40, 40),
      );

      expect(detector.detectInImage(image), isNull);
    });

    test('ignores a saturated blob that is too small to localise', () {
      final tiny = (PlateGeometry.minimumRadiusFraction * 320 * 0.5).round();

      expect(
        detector.detectInImage(
          buildFrame(centerX: 160, centerY: 240, radius: tiny),
        ),
        isNull,
      );
    });

    test('ignores a saturated blob so large it cannot be a plate', () {
      // A blob spanning the full short edge is a wall or a screen, not a plate.
      expect(PlateGeometry.maximumRadiusFraction, lessThan(0.5));

      expect(
        detector.detectInImage(
          buildFrame(centerX: 160, centerY: 240, radius: 160),
        ),
        isNull,
      );
    });

    test('ignores a desaturated (grey) circle', () {
      expect(
        detector.detectInImage(
          buildFrame(
            centerX: 160,
            centerY: 240,
            radius: 40,
            colour: (130, 130, 130),
            background: (60, 60, 60),
          ),
        ),
        isNull,
      );
    });

    test('picks the largest blob when there are several', () {
      final image = img.Image(width: 320, height: 480);
      img.fill(image, color: img.ColorRgb8(70, 72, 74));
      // Small decoy.
      img.fillCircle(
        image,
        x: 40,
        y: 60,
        radius: 18,
        color: img.ColorRgb8(240, 200, 40),
      );
      // The plate.
      img.fillCircle(
        image,
        x: 160,
        y: 300,
        radius: 45,
        color: img.ColorRgb8(230, 40, 40),
      );

      final detection = detector.detectInImage(image);

      expect(detection, isNotNull);
      expect(detection!.centerX, closeTo(0.5, 0.03));
      expect(detection.centerY, closeTo(300 / 480, 0.03));
    });
  });

  group('ColourPlateDetector confidence', () {
    test('is confident for a clean circle', () {
      final detection = detector.detectInImage(
        buildFrame(centerX: 160, centerY: 240, radius: 40),
      );

      // Comfortably above the "usable calibration" floor, so a plate hit can be
      // trusted without extra corroboration.
      expect(detection!.confidence, greaterThanOrEqualTo(0.6));
    });

    test('is at or below the plate ceiling', () {
      final detection = detector.detectInImage(
        buildFrame(centerX: 160, centerY: 240, radius: 40),
      );

      expect(
        detection!.confidence,
        lessThanOrEqualTo(PlateGeometry.confidentDetectionScore),
      );
    });
  });

  group('ColourPlateDetector robustness', () {
    test('handles a degenerate image without throwing', () {
      expect(detector.detectInImage(img.Image(width: 1, height: 1)), isNull);
    });

    test('handles a non-square frame', () {
      expect(
        () => detector.detectInImage(
          buildFrame(width: 240, height: 640, centerX: 120, centerY: 320, radius: 40),
        ),
        returnsNormally,
      );
    });
  });

  group('ColourPlateDetector rejects body parts and scenery', () {
    test('rejects a skin-toned blob (an arm, not a plate)', () {
      // Saturated enough to clear the colour mask (S≈0.65) with a skin hue (~19°),
      // which is exactly how a lit forearm looked like a plate before.
      final detection = detector.detectInImage(
        buildFrame(
          centerX: 160,
          centerY: 240,
          radius: 40,
          colour: (200, 110, 70),
        ),
      );

      expect(detection, isNull);
    });

    test('rejects a dark saturated blob (a mat or bag)', () {
      // Navy: saturated enough for the mask, but far darker than a painted plate.
      final detection = detector.detectInImage(
        buildFrame(
          centerX: 160,
          centerY: 240,
          radius: 40,
          colour: (28, 38, 76),
          background: (10, 10, 12),
        ),
      );

      expect(detection, isNull);
    });

    test('a hand-marked circle can still find a dark plate', () {
      // The athlete has verified the object, so the automatic sanity checks are skipped
      // and the scan is confined to the drawn circle.
      final detection = detector.detectInImage(
        buildFrame(
          centerX: 160,
          centerY: 240,
          radius: 40,
          colour: (28, 38, 76),
          background: (10, 10, 12),
        ),
        region: const PlateRegion(
          centerX: 0.5,
          centerY: 0.5,
          radiusFraction: 0.16,
        ),
      );

      expect(detection, isNotNull);
      expect(detection!.centerX, closeTo(0.5, 0.03));
      expect(detection.centerY, closeTo(0.5, 0.03));
    });
  });
}
