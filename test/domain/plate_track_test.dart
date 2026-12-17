import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:lift_judge/core/constants/tracking_constants.dart';
import 'package:lift_judge/features/tracking/domain/analysis/camera_motion.dart';
import 'package:lift_judge/features/tracking/domain/analysis/frame_geometry.dart';
import 'package:lift_judge/features/tracking/domain/analysis/plate_perspective.dart';
import 'package:lift_judge/features/tracking/domain/analysis/plate_region.dart';
import 'package:lift_judge/features/tracking/domain/analysis/plate_track.dart';
import 'package:lift_judge/features/tracking/domain/analysis/tracked_point.dart';

const FrameGeometry _geometry = FrameGeometry(width: 1080, height: 1920);

PlateDetection _circle(double x, double y, double r, double confidence) =>
    PlateDetection(
      centerX: x,
      centerY: y,
      radiusFraction: r,
      confidence: confidence,
    );

double _plateY(int index) =>
    0.65 + 0.06 * (1 - math.cos(2 * math.pi * index / 90));

/// A hanging plate doing one rep per 3 s next to a better-looking machine part that never
/// moves. [hidden] frames do not see the plate.
List<PlateTrackFrame> _frames({bool Function(int index)? hidden}) =>
    <PlateTrackFrame>[
      for (var i = 0; i < 180; i++)
        PlateTrackFrame(
          timestamp: Duration(microseconds: i * 33333),
          camera: CameraOffset.zero,
          candidates: <PlateDetection>[
            _circle(0.75, 0.62, 0.14, 0.75),
            if (!(hidden?.call(i) ?? false))
              _circle(0.25, _plateY(i), 0.16, 0.55),
            // A one-frame ghost somewhere random.
            _circle((i * 0.37) % 1, (i * 0.61) % 1, 0.15, 0.45),
          ],
        ),
    ];

void main() {
  group('PlateTrackBuilder', () {
    test('follows the moving plate, not the clearer stationary circle', () {
      final track = PlateTrackBuilder.build(_frames(), geometry: _geometry)!;

      expect(track.coverage, greaterThan(0.95));
      for (final (index, plate) in track.detections.indexed) {
        if (plate != null) {
          expect(plate.centerX, closeTo(0.25, 0.02));
          expect(plate.centerY, closeTo(_plateY(index), 0.01));
        }
      }
    });

    test('leaves a gap where the plate is hidden instead of inventing it', () {
      final track = PlateTrackBuilder.build(
        _frames(hidden: (index) => index >= 80 && index < 95),
        geometry: _geometry,
      )!;

      for (var i = 80; i < 95; i++) {
        final plate = track.detections[i];
        expect(plate == null || (plate.centerX - 0.25).abs() < 0.06, isTrue);
      }
      expect(track.detections[110]!.centerX, closeTo(0.25, 0.02));
    });

    test('returns nothing when nothing moves', () {
      final still = <PlateTrackFrame>[
        for (var i = 0; i < 90; i++)
          PlateTrackFrame(
            timestamp: Duration(microseconds: i * 33333),
            camera: CameraOffset.zero,
            candidates: <PlateDetection>[_circle(0.75, 0.62, 0.14, 0.8)],
          ),
      ];

      expect(PlateTrackBuilder.build(still, geometry: _geometry), isNull);
    });

    test('only accepts a track that passes through the marked circle', () {
      PlateTrack? marked(double x) => PlateTrackBuilder.build(
        _frames(),
        geometry: _geometry,
        region: PlateRegion(centerX: x, centerY: 0.68, radiusFraction: 0.17),
      );

      expect(marked(0.25)!.detections[45]!.centerX, closeTo(0.25, 0.02));
      expect(marked(0.5)?.detections[45]?.centerX, isNot(closeTo(0.25, 0.02)));
    });
  });

  group('PlatePerspective', () {
    test('a constant size means height is proportional to the picture', () {
      const perspective = PlatePerspective.constant(0.16);

      expect(
        perspective.heightInRadii(0.4 + 0.16) - perspective.heightInRadii(0.4),
        closeTo(1, 1e-9),
      );
      expect(perspective.cameraPitchDegrees, closeTo(0, 1e-9));
    });

    test('undoes the size change of a tilted phone', () {
      // A phone looking up at a bar that travels straight up and down.
      const pitch = 25 * math.pi / 180;
      const focal = PlateGeometry.focalLengthShortEdges;
      const distance = 2.0;
      const radius = 0.225;
      final heights = <double>[for (var i = 0; i <= 20; i++) 0.4 + i * 0.03];
      final seen = <(double, double)>[
        for (final height in heights)
          () {
            final depth = distance * math.cos(pitch) + height * math.sin(pitch);
            final up = height * math.cos(pitch) - distance * math.sin(pitch);
            return (0.9 - focal * up / depth, focal * radius / depth);
          }(),
      ];
      final perspective = PlatePerspective.fit(seen, centreY: 0.9);
      final travel =
          (perspective.heightInRadii(seen.first.$1) -
              perspective.heightInRadii(seen.last.$1)) *
          radius;

      expect(travel, closeTo(0.6, 0.03));
    });
  });
}
