import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:video_player/video_player.dart';

import 'package:lift_judge/domain/entities/exercise.dart';

import 'package:lift_judge/domain/entities/metrics.dart';
import 'package:lift_judge/domain/entities/rep.dart';
import 'package:lift_judge/features/tracking/domain/analysis/analysis_profile.dart';
import 'package:lift_judge/features/tracking/domain/analysis/analysis_result.dart';
import 'package:lift_judge/features/tracking/domain/analysis/plate_reference.dart';
import 'package:lift_judge/features/tracking/domain/analysis/scale_calibration.dart';
import 'package:lift_judge/features/tracking/domain/analysis/tracked_point.dart';
import 'package:lift_judge/features/tracking/presentation/player/clip_video_view.dart';

import '../support/signal_fixtures.dart';

/// A result calibrated from a plate whose radius is a quarter of the frame.
AnalysisResult plateCalibratedResult({
  double metersPerShortEdge = 0.9,
  double radiusFraction = 0.25,
}) {
  const metrics = Metrics(
    meanConcentricVelocity: 0.5,
    peakConcentricVelocity: 0.7,
    romMeters: 0.45,
    concentricDuration: Duration(milliseconds: 900),
    pauseDuration: Duration(milliseconds: 200),
    velocityLossPercent: 0.2,
  );

  return AnalysisResult(
    clip: buildVideoClip(),
    profile: AnalysisProfile.generic,
    reps: <Rep>[
      Rep(
        index: 0,
        metrics: metrics,
        depth: DepthJudgement(
          status: DepthStatus.passed,
          rule: DepthRule.hipCreaseBelowKnee,
          marginMeters: 0.05,
          confidence: 0.9,
        ),
        startOffset: const Duration(seconds: 1),
        endOffset: const Duration(seconds: 2),
      ),
    ],
    metrics: metrics,
    calibration: ScaleCalibration(
      metersPerShortEdge: metersPerShortEdge,
      source: ScaleSource.plate,
      confidence: 0.9,
    ),
    trackedSource: TrackedPointSource.plate,
    coverage: 0.9,
    frameRate: 60,
    discardedReps: 0,
    processedFrames: 100,
    elapsed: const Duration(seconds: 1),
    backendName: 'test',
    plateReference: PlateReference(
      centerX: 0.5,
      centerY: 0.5,
      radiusFraction: radiusFraction,
      presence: 0.8,
      confidence: 0.9,
      timestamp: const Duration(seconds: 1),
      detectedFrames: 20,
    ),
  );
}

void main() {
  group('AnalysisResult.rescaleToPlateDiameter', () {
    test('a smaller plate increases every metre-valued number', () {
      final result = plateCalibratedResult();
      // The existing scale implies a 450 mm plate (0.25 radius × 0.9 m = 0.225 m).
      final rescaled = result.rescaleToPlateDiameter(0.225);

      expect(rescaled.calibration.metersPerShortEdge, closeTo(0.45, 1e-9));
      expect(
        rescaled.metrics.meanConcentricVelocity,
        closeTo(result.metrics.meanConcentricVelocity / 2, 1e-9),
      );
      expect(rescaled.metrics.romMeters, closeTo(result.metrics.romMeters / 2, 1e-9));
    });

    test('scales rep metrics and depth margins too', () {
      final result = plateCalibratedResult();
      final rescaled = result.rescaleToPlateDiameter(0.225);

      expect(
        rescaled.reps.first.metrics.romMeters,
        closeTo(result.reps.first.metrics.romMeters / 2, 1e-9),
      );
      expect(
        rescaled.reps.first.depth.marginMeters,
        closeTo(result.reps.first.depth.marginMeters / 2, 1e-9),
      );
    });

    test('leaves scale-invariant values alone', () {
      final result = plateCalibratedResult();
      final rescaled = result.rescaleToPlateDiameter(0.225);

      expect(
        rescaled.metrics.velocityLossPercent,
        result.metrics.velocityLossPercent,
      );
      expect(
        rescaled.metrics.concentricDuration,
        result.metrics.concentricDuration,
      );
      expect(rescaled.metrics.pauseDuration, result.metrics.pauseDuration);
    });

    test('marks the calibration as plate-derived', () {
      final bodyCalibrated = AnalysisResult(
        clip: buildVideoClip(),
        profile: AnalysisProfile.generic,
        reps: const <Rep>[],
        metrics: Metrics.empty,
        calibration: const ScaleCalibration(
          metersPerShortEdge: 1.8,
          source: ScaleSource.bodyHeight,
          confidence: 0.55,
        ),
        trackedSource: TrackedPointSource.shoulders,
        coverage: 0.9,
        frameRate: 60,
        discardedReps: 0,
        processedFrames: 100,
        elapsed: const Duration(seconds: 1),
        backendName: 'test',
        plateReference: const PlateReference(
          centerX: 0.5,
          centerY: 0.5,
          radiusFraction: 0.25,
          presence: 0.8,
          confidence: 0.9,
          timestamp: Duration(seconds: 1),
          detectedFrames: 20,
        ),
      );

      final rescaled = bodyCalibrated.rescaleToPlateDiameter(0.45);

      expect(rescaled.calibration.source, ScaleSource.plate);
    });

    test('is a no-op without a plate reference', () {
      final noPlate = AnalysisResult(
        clip: buildVideoClip(),
        profile: AnalysisProfile.generic,
        reps: const <Rep>[],
        metrics: Metrics.empty,
        calibration: ScaleCalibration.none,
        trackedSource: null,
        coverage: 0,
        frameRate: 60,
        discardedReps: 0,
        processedFrames: 0,
        elapsed: Duration.zero,
        backendName: 'test',
      );

      expect(
        identical(noPlate.rescaleToPlateDiameter(0.45), noPlate),
        isTrue,
      );
    });

    test('is a no-op for an unusable starting scale', () {
      // Metre values that were already meaningless must not be dressed up by a
      // multiplication.
      final uncalibrated = AnalysisResult(
        clip: buildVideoClip(),
        profile: AnalysisProfile.generic,
        reps: const <Rep>[],
        metrics: Metrics.empty,
        calibration: ScaleCalibration.none,
        trackedSource: TrackedPointSource.shoulders,
        coverage: 0.9,
        frameRate: 60,
        discardedReps: 0,
        processedFrames: 10,
        elapsed: Duration.zero,
        backendName: 'test',
        plateReference: const PlateReference(
          centerX: 0.5,
          centerY: 0.5,
          radiusFraction: 0.25,
          presence: 0.8,
          confidence: 0.9,
          timestamp: Duration.zero,
          detectedFrames: 20,
        ),
      );

      expect(
        identical(uncalibrated.rescaleToPlateDiameter(0.45), uncalibrated),
        isTrue,
      );
    });

    test('an implausible diameter leaves the result untouched', () {
      final result = plateCalibratedResult();
      expect(
        identical(result.rescaleToPlateDiameter(0), result),
        isTrue,
      );
    });

    test('confirming the current diameter is a no-op', () {
      final result = plateCalibratedResult();
      // radius 0.25 × 0.9 m → a 450 mm plate.
      expect(
        identical(result.rescaleToPlateDiameter(0.450), result),
        isTrue,
      );
    });
  });

  group('displayAspectRatioOf', () {
    test('uses the reported ratio for a landscape clip', () {
      final value = VideoPlayerValue(
        duration: const Duration(seconds: 10),
        size: const Size(1920, 1080),
        isInitialized: true,
      );

      expect(displayAspectRatioOf(value), closeTo(16 / 9, 1e-6));
    });

    test('keeps a portrait clip portrait when the player still turns it', () {
      // The Android texture path: Media3 reports the upright 1080x1920 and the
      // plugin asks VideoPlayer to rotate the frames by 90°. Swapping for that
      // flag produced a landscape box and a sideways-stretched picture.
      final value = VideoPlayerValue(
        duration: const Duration(seconds: 10),
        size: const Size(1080, 1920),
        rotationCorrection: 90,
        isInitialized: true,
      );

      expect(displayAspectRatioOf(value), closeTo(9 / 16, 1e-6));
    });

    test('ignores a 270° flag too', () {
      final value = VideoPlayerValue(
        duration: const Duration(seconds: 10),
        size: const Size(720, 1280),
        rotationCorrection: 270,
        isInitialized: true,
      );

      expect(displayAspectRatioOf(value), closeTo(720 / 1280, 1e-6));
    });

    test('falls back to portrait before initialisation', () {
      final value = VideoPlayerValue.uninitialized();

      expect(displayAspectRatioOf(value), closeTo(9 / 16, 1e-6));
    });
  });
}
