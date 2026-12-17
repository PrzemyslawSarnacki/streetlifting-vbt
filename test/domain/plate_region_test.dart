import 'package:flutter_test/flutter_test.dart';
import 'package:lift_judge/core/constants/tracking_constants.dart';
import 'package:lift_judge/features/tracking/domain/analysis/plate_region.dart';

void main() {
  group('PlateRegion.contains', () {
    const region = PlateRegion(
      centerX: 0.5,
      centerY: 0.5,
      radiusFraction: 0.2,
    );

    test('accepts the centre', () {
      expect(region.contains(0.5, 0.5, aspectRatio: 9 / 16), isTrue);
    });

    test('accepts a point inside the radius', () {
      expect(region.contains(0.56, 0.5, aspectRatio: 9 / 16), isTrue);
    });

    test('rejects a point outside the radius', () {
      expect(region.contains(0.9, 0.5, aspectRatio: 9 / 16), isFalse);
    });

    test('is round, not elliptical, on a portrait frame', () {
      // 0.2 of the short edge (the width) is 0.2 * 0.5625 = 0.1125 of the height. A
      // vertical offset of 0.15 of the height is therefore outside the circle even though
      // it is a smaller *normalised* number than 0.2.
      expect(region.contains(0.5, 0.65, aspectRatio: 9 / 16), isFalse);
      // 0.10 of the height is 0.178 of the short edge, so it is inside.
      expect(region.contains(0.5, 0.60, aspectRatio: 9 / 16), isTrue);
    });

    test('is round on a landscape frame too', () {
      expect(region.contains(0.65, 0.5, aspectRatio: 16 / 9), isFalse);
      expect(region.contains(0.60, 0.5, aspectRatio: 16 / 9), isTrue);
      expect(region.contains(0.5, 0.75, aspectRatio: 16 / 9), isFalse);
    });

    test('rejects a zero radius', () {
      expect(
        const PlateRegion(centerX: 0.5, centerY: 0.5, radiusFraction: 0)
            .contains(0.5, 0.5, aspectRatio: 1),
        isFalse,
      );
    });
  });

  group('PlateRegion.pixelBounds', () {
    test('converts the circle to inclusive pixel bounds', () {
      const region = PlateRegion(
        centerX: 0.5,
        centerY: 0.5,
        radiusFraction: 0.25,
      );

      final bounds = region.pixelBounds(width: 200, height: 400);

      // Short edge 200 ⇒ 50 px radius, centred at (100, 200).
      expect(bounds.left, 50);
      expect(bounds.top, 150);
      expect(bounds.right, 150);
      expect(bounds.bottom, 250);
    });

    test('clamps a circle that runs off the frame', () {
      const region = PlateRegion(
        centerX: 0.0,
        centerY: 0.0,
        radiusFraction: 0.4,
      );

      final bounds = region.pixelBounds(width: 200, height: 200);

      expect(bounds.left, 0);
      expect(bounds.top, 0);
      expect(bounds.right, lessThan(200));
    });

    test('returns an empty box for a degenerate image', () {
      final bounds = const PlateRegion(
        centerX: 0.5,
        centerY: 0.5,
        radiusFraction: 0.2,
      ).pixelBounds(width: 0, height: 0);

      expect(bounds.left, 0);
      expect(bounds.right, 0);
    });
  });

  group('PlateRegion copy helpers', () {
    test('withCenter clamps to the frame', () {
      const region = PlateRegion(
        centerX: 0.5,
        centerY: 0.5,
        radiusFraction: 0.2,
      );

      final moved = region.withCenter(1.4, -0.2);

      expect(moved.centerX, 1.0);
      expect(moved.centerY, 0.0);
      expect(moved.radiusFraction, 0.2);
    });

    test('withRadius clamps to the usable range', () {
      const region = PlateRegion(
        centerX: 0.5,
        centerY: 0.5,
        radiusFraction: 0.2,
      );

      expect(
        region.withRadius(0.001).radiusFraction,
        PlateGeometry.minimumRadiusFraction,
      );
      expect(
        region.withRadius(10).radiusFraction,
        PlateGeometry.maximumSearchRadiusFraction,
      );
    });
  });

  group('PlateRegion validation', () {
    test('a reasonable circle is valid', () {
      expect(
        const PlateRegion(centerX: 0.5, centerY: 0.4, radiusFraction: 0.16)
            .isValid,
        isTrue,
      );
    });

    test('a sub-pixel circle is not valid', () {
      expect(
        const PlateRegion(centerX: 0.5, centerY: 0.4, radiusFraction: 0.001)
            .isValid,
        isFalse,
      );
    });

    test('a centre outside the frame is not valid', () {
      expect(
        const PlateRegion(centerX: 1.4, centerY: 0.4, radiusFraction: 0.16)
            .isValid,
        isFalse,
      );
    });
  });

  test('value equality', () {
    const a = PlateRegion(centerX: 0.5, centerY: 0.4, radiusFraction: 0.1);
    const b = PlateRegion(centerX: 0.5, centerY: 0.4, radiusFraction: 0.1);
    const c = PlateRegion(centerX: 0.5, centerY: 0.4, radiusFraction: 0.2);

    expect(a, b);
    expect(a.hashCode, b.hashCode);
    expect(a, isNot(c));
  });
}
