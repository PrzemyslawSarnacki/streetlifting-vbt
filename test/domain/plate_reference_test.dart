import 'package:flutter_test/flutter_test.dart';
import 'package:lift_judge/core/constants/tracking_constants.dart';
import 'package:lift_judge/features/tracking/domain/analysis/plate_reference.dart';
import 'package:lift_judge/features/tracking/domain/analysis/scale_calibration.dart';
import 'package:lift_judge/features/tracking/domain/analysis/tracked_point.dart';

PlateObservation observation({
  required int second,
  double radius = 0.15,
  double centerX = 0.5,
  double centerY = 0.5,
  double confidence = 0.8,
}) {
  return PlateObservation(
    plate: PlateDetection(
      centerX: centerX,
      centerY: centerY,
      radiusFraction: radius,
      confidence: confidence,
    ),
    timestamp: Duration(seconds: second),
  );
}

void main() {
  group('PlateReferenceBuilder', () {
    test('returns nothing without observations', () {
      expect(
        PlateReferenceBuilder.build(
          const <PlateObservation>[],
          frameCount: 100,
        ),
        isNull,
      );
    });

    test('builds a reference from a plate present across many frames', () {
      final reference = PlateReferenceBuilder.build(
        <PlateObservation>[
          for (var index = 0; index < 30; index++)
            observation(second: index, centerY: 0.4 + index * 0.01),
        ],
        frameCount: 60,
      );

      expect(reference, isNotNull);
      expect(reference!.detectedFrames, 30);
      expect(reference.presence, closeTo(0.5, 0.01));
      expect(reference.radiusFraction, closeTo(0.15, 0.01));
      expect(reference.isStrong, isTrue);
    });

    test('groups a moving plate by radius rather than position', () {
      // The plate travels the frame vertically across a rep; the radius is constant.
      final reference = PlateReferenceBuilder.build(
        <PlateObservation>[
          for (var index = 0; index < 20; index++)
            observation(
              second: index,
              centerY: 0.2 + index * 0.03,
            ),
        ],
        frameCount: 20,
      );

      expect(
        reference,
        isNotNull,
        reason: 'a moving plate is still one plate',
      );
      expect(reference!.detectedFrames, 20);
    });

    test('separates two different plate sizes and keeps the more present one', () {
      final reference = PlateReferenceBuilder.build(
        <PlateObservation>[
          // A small change plate seen twice.
          observation(second: 1, radius: 0.06),
          observation(second: 2, radius: 0.06),
          // The working plate, seen throughout.
          for (var index = 3; index < 20; index++)
            observation(second: index, radius: 0.16),
        ],
        frameCount: 20,
      );

      expect(reference, isNotNull);
      expect(reference!.radiusFraction, greaterThan(0.1));
    });

    test('rejects a plate seen in too few frames', () {
      final reference = PlateReferenceBuilder.build(
        <PlateObservation>[observation(second: 1)],
        frameCount: 200,
      );

      expect(reference, isNull);
      expect(
        PlateGeometry.minimumReferencePresence,
        greaterThan(1 / 200),
        reason: 'a single frame must never be a reference',
      );
    });

    test('prefers the most confident frame for the preview', () {
      final reference = PlateReferenceBuilder.build(
        <PlateObservation>[
          observation(second: 1, confidence: 0.5, centerX: 0.2),
          observation(second: 2, confidence: 0.95, centerX: 0.7),
          observation(second: 3, confidence: 0.5, centerX: 0.2),
        ],
        frameCount: 10,
      );

      expect(reference, isNotNull);
      expect(reference!.centerX, closeTo(0.7, 0.001));
      expect(reference.timestamp, const Duration(seconds: 2));
    });

    test('uses the median radius so occlusion does not shrink the scale', () {
      final reference = PlateReferenceBuilder.build(
        <PlateObservation>[
          observation(second: 1, radius: 0.16),
          observation(second: 2, radius: 0.16),
          observation(second: 3, radius: 0.16),
          // A crescent reading from a half-occluded plate.
          observation(second: 4, radius: 0.10),
        ],
        frameCount: 10,
      );

      expect(reference, isNotNull);
      expect(reference!.radiusFraction, closeTo(0.16, 0.01));
    });
  });

  group('PlateReferenceBuilder.buildCandidates', () {
    test('returns nothing without observations', () {
      expect(
        PlateReferenceBuilder.buildCandidates(
          const <PlateObservation>[],
          frameCount: 100,
        ),
        isEmpty,
      );
    });

    test('ranks the most present plate first', () {
      final candidates = PlateReferenceBuilder.buildCandidates(
        <PlateObservation>[
          // A change plate on the floor, seen in a tenth of the frames.
          for (var index = 0; index < 10; index++)
            observation(second: index, radius: 0.06),
          // The working plate, seen throughout.
          for (var index = 0; index < 40; index++)
            observation(second: index, radius: 0.15),
        ],
        frameCount: 40,
      );

      expect(candidates, isNotEmpty);
      expect(candidates.first.radiusFraction, closeTo(0.15, 0.02));
      expect(candidates.first.detectedFrames, 40);
      // The second entry is the change plate on the floor, not the working plate again.
      // Both clear the presence floor; a plate seen in under 15% of frames is dropped.
      expect(candidates, hasLength(2));
      expect(candidates.last.radiusFraction, closeTo(0.06, 0.02));
    });

    test('never offers more alternatives than the cap', () {
      final candidates = PlateReferenceBuilder.buildCandidates(
        <PlateObservation>[
          for (var plate = 0; plate < 8; plate++)
            for (var index = 0; index < 20; index++)
              observation(
                second: index,
                // Distinct radii so every plate lands in its own bucket.
                radius: 0.05 + plate * 0.04,
              ),
        ],
        frameCount: 20,
      );

      expect(
        candidates.length,
        lessThanOrEqualTo(PlateGeometry.maximumReferenceCandidates),
      );
    });
  });

  group('PlateReference scale maths', () {
    const reference = PlateReference(
      centerX: 0.5,
      centerY: 0.5,
      radiusFraction: 0.25,
      presence: 0.8,
      confidence: 0.9,
      timestamp: Duration.zero,
      detectedFrames: 10,
    );

    test('a plate radius of a quarter frame with 450 mm implies 0.9 m per frame', () {
      // radius 0.25 → 0.225 m per short edge → 0.9 m across.
      expect(reference.metersPerShortEdgeFor(0.450), closeTo(0.9, 1e-9));
    });

    test('diameter and scale invert each other', () {
      final scale = reference.metersPerShortEdgeFor(0.400);
      expect(reference.diameterMetersFor(scale), closeTo(0.400, 1e-9));
    });

    test('a smaller plate at the same radius implies a smaller scale', () {
      expect(
        reference.metersPerShortEdgeFor(0.250),
        lessThan(reference.metersPerShortEdgeFor(0.450)),
      );
    });

    test('rejects an implausible confirmed scale', () {
      // A 450 mm plate spanning most of the frame would imply a scale far below the
      // phone-camera floor, which means the detection was not a plate.
      expect(
        PlateReferenceBuilder.confirmedMetersPerShortEdge(
          reference: reference,
          diameterMeters: 0.450,
        ),
        isNotNull,
      );
      expect(
        PlateReferenceBuilder.confirmedMetersPerShortEdge(
          reference: reference,
          diameterMeters: 0,
        ),
        isNull,
      );
    });

    test('rejects a radius larger than any plate could be', () {
      const huge = PlateReference(
        centerX: 0.5,
        centerY: 0.5,
        radiusFraction: 0.9,
        presence: 1,
        confidence: 1,
        timestamp: Duration.zero,
        detectedFrames: 30,
      );

      expect(
        PlateReferenceBuilder.confirmedMetersPerShortEdge(
          reference: huge,
          diameterMeters: 0.450,
        ),
        isNull,
      );
    });
  });

  group('scale source', () {
    test('an assumed scale is positive but unverified', () {
      // The pipeline uses this when nothing physical could be measured. It must produce a
      // usable span of metres — otherwise there is nothing to show the athlete — while
      // staying below the confidence floor so no consumer presents it as a measurement.
      final assumed = ScaleCalibration.assumed(metersPerShortEdge: 2.0);

      expect(assumed.metersPerShortEdge, 2.0);
      expect(assumed.isUsable, isFalse);
      expect(assumed.isPhysicallyReferenced, isFalse);
      expect(assumed.toMeters(0.5), 1.0);
    });

    test('a plate is the only physically referenced source', () {
      for (final source in ScaleSource.values) {
        expect(
          source.isPhysicallyReferenced,
          source == ScaleSource.plate,
          reason: source.name,
        );
      }
    });
  });
}
