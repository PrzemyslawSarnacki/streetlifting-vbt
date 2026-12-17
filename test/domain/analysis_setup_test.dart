import 'package:flutter_test/flutter_test.dart';
import 'package:lift_judge/core/constants/tracking_constants.dart';
import 'package:lift_judge/features/tracking/domain/analysis/analysis_setup.dart';
import 'package:lift_judge/features/tracking/domain/analysis/plate_region.dart';

void main() {
  group('AnalysisSetup defaults', () {
    test('trusts plates at competition size', () {
      const setup = AnalysisSetup();

      expect(setup.usePlateReference, isTrue);
      expect(setup.plateDiameterMeters, PlateGeometry.olympicPlateDiameterMeters);
      expect(setup.plateRadiusFraction, isNull);
      expect(setup.hasConfirmedPlate, isFalse);
    });

    test('follows the settings screen for auto-trim until asked otherwise', () {
      // `null` is not "off": it means the athlete has no per-clip opinion, so the
      // standing preference applies.
      expect(const AnalysisSetup().autoTrim, isNull);
    });

    test('bodyOnly ignores plates entirely', () {
      expect(AnalysisSetup.bodyOnly.usePlateReference, isFalse);
    });
  });

  group('AnalysisSetup confirmed plate', () {
    test('a positive radius counts as confirmed', () {
      const setup = AnalysisSetup(plateRadiusFraction: 0.14);

      expect(setup.hasConfirmedPlate, isTrue);
    });

    test('a zero radius is not a confirmation', () {
      // A zero radius would divide by zero in every scale computation, so it must never
      // be mistaken for "the athlete picked this plate".
      const setup = AnalysisSetup(plateRadiusFraction: 0);

      expect(setup.hasConfirmedPlate, isFalse);
    });
  });

  group('AnalysisSetup copyWith', () {
    test('replaces only the named fields', () {
      const setup = AnalysisSetup(plateRadiusFraction: 0.12);

      final next = setup.copyWith(plateDiameterMeters: 0.25);

      expect(next.plateDiameterMeters, 0.25);
      expect(next.plateRadiusFraction, 0.12);
      expect(next.usePlateReference, isTrue);
    });

    test('clears a confirmed plate explicitly', () {
      const setup = AnalysisSetup(plateRadiusFraction: 0.12);

      expect(setup.copyWith(clearPlateRadius: true).hasConfirmedPlate, isFalse);
    });

    test('sets and clears the auto-trim choice', () {
      final off = const AnalysisSetup().copyWith(autoTrim: false);
      expect(off.autoTrim, isFalse);

      expect(off.copyWith(clearAutoTrim: true).autoTrim, isNull);
    });
  });

  group('AnalysisSetup marked plate', () {
    const region = PlateRegion(
      centerX: 0.5,
      centerY: 0.4,
      radiusFraction: 0.15,
    );

    test('no region means automatic detection', () {
      const setup = AnalysisSetup();

      expect(setup.tracksPlateManually, isFalse);
      expect(setup.requiresPlateVelocity, isFalse);
    });

    test('a marked region makes the plate the only velocity source', () {
      const setup = AnalysisSetup(plateRegion: region);

      expect(setup.tracksPlateManually, isTrue);
      expect(setup.requiresPlateVelocity, isTrue);
    });

    test('an unusable region is ignored', () {
      // A circle smaller than a few pixels cannot be a plate, so it must not silently
      // become the only velocity source for the run.
      const setup = AnalysisSetup(
        plateRegion: PlateRegion(
          centerX: 0.5,
          centerY: 0.4,
          radiusFraction: 0.001,
        ),
      );

      expect(setup.tracksPlateManually, isFalse);
    });

    test('copyWith sets and clears the region explicitly', () {
      final marked = const AnalysisSetup().copyWith(plateRegion: region);
      expect(marked.plateRegion, region);

      expect(
        marked.copyWith(clearPlateRegion: true).plateRegion,
        isNull,
      );
    });

    test('a different region is a different setup', () {
      const a = AnalysisSetup(plateRegion: region);
      const b = AnalysisSetup(
        plateRegion: PlateRegion(
          centerX: 0.2,
          centerY: 0.4,
          radiusFraction: 0.15,
        ),
      );

      expect(a, isNot(b));
    });
  });

  group('AnalysisSetup equality', () {
    test('same choices are equal', () {
      const a = AnalysisSetup(plateDiameterMeters: 0.35);
      const b = AnalysisSetup(plateDiameterMeters: 0.35);

      expect(a, b);
      expect(a.hashCode, b.hashCode);
    });

    test('a different auto-trim choice is a different setup', () {
      const a = AnalysisSetup();
      final b = a.copyWith(autoTrim: false);

      expect(a, isNot(b));
    });
  });
}
