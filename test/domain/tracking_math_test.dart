import 'package:flutter_test/flutter_test.dart';
import 'package:lift_judge/core/constants/tracking_constants.dart';
import 'package:lift_judge/features/tracking/domain/analysis/frame_geometry.dart';
import 'package:lift_judge/features/tracking/domain/analysis/scale_calibration.dart';

void main() {
  group('FrameGeometry', () {
    test('portrait frames span one short edge horizontally', () {
      const geometry = FrameGeometry(width: 1080, height: 1920);

      expect(geometry.shortEdgePx, 1080);
      expect(geometry.xSpanInShortEdges, closeTo(1.0, 1e-9));
      expect(geometry.ySpanInShortEdges, closeTo(1920 / 1080, 1e-9));
    });

    test('landscape frames span one short edge vertically', () {
      const geometry = FrameGeometry(width: 1920, height: 1080);

      expect(geometry.shortEdgePx, 1080);
      expect(geometry.xSpanInShortEdges, closeTo(1920 / 1080, 1e-9));
      expect(geometry.ySpanInShortEdges, closeTo(1.0, 1e-9));
    });

    test('corrects the aspect ratio so equal movements measure equally', () {
      const portrait = FrameGeometry(width: 1080, height: 1920);

      // 0.1 in x is 108 px; 0.1 in y is 192 px. In short-edge units the vertical
      // movement must come out larger by exactly the aspect ratio.
      final horizontal = portrait.horizontal(0.1);
      final vertical = portrait.vertical(0.1);

      expect(vertical / horizontal, closeTo(1920 / 1080, 1e-9));
    });

    test('distance corrects both axes', () {
      const geometry = FrameGeometry(width: 1080, height: 1920);

      // Pure vertical movement of the full frame height is exactly ySpan units.
      expect(
        geometry.distance(0.5, 0.0, 0.5, 1.0),
        closeTo(geometry.ySpanInShortEdges, 1e-9),
      );
      // Pure horizontal movement of the full frame width is exactly xSpan units.
      expect(
        geometry.distance(0.0, 0.5, 1.0, 0.5),
        closeTo(geometry.xSpanInShortEdges, 1e-9),
      );
    });

    test('unknown geometry reports nothing', () {
      expect(FrameGeometry.unknown.isKnown, isFalse);
      expect(FrameGeometry.unknown.shortEdgePx, 0);
      expect(FrameGeometry.unknown.aspectRatio, closeTo(9 / 16, 1e-9));
    });

    test('compares by dimensions', () {
      expect(
        const FrameGeometry(width: 1080, height: 1920),
        const FrameGeometry(width: 1080, height: 1920),
      );
      expect(
        const FrameGeometry(width: 1080, height: 1920),
        isNot(const FrameGeometry(width: 720, height: 1280)),
      );
    });
  });

  group('ScaleCalibration.fromPlate', () {
    test('derives metres from a regulation plate', () {
      // A plate filling 20% of the short edge is 0.2 of the frame across.
      final calibration = ScaleCalibration.fromPlate(radiusFraction: 0.1);

      expect(calibration.isUsable, isTrue);
      expect(calibration.source, ScaleSource.plate);
      // Diameter 0.45 m spans 0.2 of the short edge ⇒ 2.25 m per short edge.
      expect(calibration.metersPerShortEdge, closeTo(2.25, 1e-6));
    });

    test('converts a normalised vertical displacement to metres', () {
      final calibration = ScaleCalibration.fromPlate(radiusFraction: 0.1);
      const geometry = FrameGeometry(width: 1080, height: 1920);

      // 0.1 of frame height on a portrait clip = 0.1778 short edges.
      final meters = calibration.verticalNormalisedToMeters(0.1, geometry);

      expect(meters, closeTo(0.1778 * 2.25, 1e-3));
    });

    test('rejects a plate too small to localise', () {
      final calibration = ScaleCalibration.fromPlate(
        radiusFraction: PlateGeometry.minimumRadiusFraction / 2,
      );

      expect(calibration.isUsable, isFalse);
    });

    test('rejects an object too large to be a plate', () {
      final calibration = ScaleCalibration.fromPlate(radiusFraction: 0.7);

      expect(calibration.isUsable, isFalse);
    });

    test('rejects a zero radius', () {
      expect(ScaleCalibration.fromPlate(radiusFraction: 0).isUsable, isFalse);
    });
  });

  group('ScaleCalibration.fromBodyHeight', () {
    test('derives metres from a measured height', () {
      final calibration = ScaleCalibration.fromBodyHeight(
        heightFraction: 0.8,
        athleteHeightMeters: 1.8,
      );

      expect(calibration.source, ScaleSource.bodyHeight);
      expect(calibration.metersPerShortEdge, closeTo(2.25, 1e-6));
    });

    test('clamps nothing but refuses impossible input', () {
      expect(
        ScaleCalibration.fromBodyHeight(
          heightFraction: 0,
          athleteHeightMeters: 1.8,
        ).isUsable,
        isFalse,
      );
      expect(
        ScaleCalibration.fromBodyHeight(
          heightFraction: 0.5,
          athleteHeightMeters: 0,
        ).isUsable,
        isFalse,
      );
    });

    test('is less confident than a plate', () {
      final body = ScaleCalibration.fromBodyHeight(
        heightFraction: 0.8,
        athleteHeightMeters: 1.8,
      );

      expect(body.confidence, lessThan(PlateGeometry.confidentDetectionScore));
    });
  });

  group('ScaleCalibration.fromTorso', () {
    test('uses the anthropometric ratio', () {
      // A torso of 0.25 short edges with a 2.0 m athlete.
      final calibration = ScaleCalibration.fromTorso(
        torsoFraction: 0.25,
        athleteHeightMeters: 2.0,
      );

      final expectedTorso = 2.0 * BodyProportions.torsoToHeightRatio;
      expect(calibration.metersPerShortEdge, closeTo(expectedTorso / 0.25, 1e-6));
      expect(calibration.source, ScaleSource.torsoLength);
    });

    test('is less confident than a body-height measurement', () {
      final torso = ScaleCalibration.fromTorso(
        torsoFraction: 0.25,
        athleteHeightMeters: 1.8,
      );
      final body = ScaleCalibration.fromBodyHeight(
        heightFraction: 0.8,
        athleteHeightMeters: 1.8,
      );

      expect(torso.confidence, lessThan(body.confidence));
    });
  });

  group('ScaleCalibration.best', () {
    test('picks the most confident usable candidate', () {
      final best = ScaleCalibration.best(<ScaleCalibration>[
        ScaleCalibration.fromTorso(torsoFraction: 0.25, athleteHeightMeters: 1.8),
        ScaleCalibration.fromPlate(radiusFraction: 0.1),
        ScaleCalibration.fromBodyHeight(
          heightFraction: 0.8,
          athleteHeightMeters: 1.8,
        ),
      ]);

      expect(best.source, ScaleSource.plate);
    });

    test('ignores unusable candidates', () {
      final best = ScaleCalibration.best(<ScaleCalibration>[
        ScaleCalibration.none,
        ScaleCalibration.fromPlate(radiusFraction: 0),
        ScaleCalibration.fromBodyHeight(
          heightFraction: 0.8,
          athleteHeightMeters: 1.8,
        ),
      ]);

      expect(best.source, ScaleSource.bodyHeight);
    });

    test('returns none when nothing is usable', () {
      final best = ScaleCalibration.best(<ScaleCalibration>[
        ScaleCalibration.none,
        ScaleCalibration.fromPlate(radiusFraction: 0),
      ]);

      expect(best.isUsable, isFalse);
      expect(best.source, ScaleSource.assumed);
      expect(best.isPhysicallyReferenced, isFalse);
    });

    test('breaks a confidence tie in favour of the stronger source', () {
      // Both artificially set to the same confidence.
      const plate = ScaleCalibration(
        metersPerShortEdge: 2,
        source: ScaleSource.plate,
        confidence: 0.8,
      );
      const torso = ScaleCalibration(
        metersPerShortEdge: 2.4,
        source: ScaleSource.torsoLength,
        confidence: 0.8,
      );

      expect(ScaleCalibration.best(<ScaleCalibration>[torso, plate]).source,
          ScaleSource.plate);
    });
  });

  group('ScaleCalibration conversions', () {
    const calibration = ScaleCalibration(
      metersPerShortEdge: 2.5,
      source: ScaleSource.plate,
      confidence: 0.9,
    );

    test('round-trips metres and short-edge units', () {
      expect(calibration.toMeters(0.4), closeTo(1.0, 1e-9));
      expect(calibration.toShortEdgeUnits(1.0), closeTo(0.4, 1e-9));
    });

    test('does not divide by zero for an unusable calibration', () {
      expect(ScaleCalibration.none.toShortEdgeUnits(1.0), 0);
      expect(ScaleCalibration.none.isUsable, isFalse);
    });
  });
}
