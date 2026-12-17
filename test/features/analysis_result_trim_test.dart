import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lift_judge/features/tracking/application/auto_trim_controller.dart';
import 'package:lift_judge/domain/entities/rep.dart';
import 'package:lift_judge/features/tracking/domain/analysis/analysis_profile.dart';
import 'package:lift_judge/features/tracking/domain/analysis/analysis_result.dart';
import 'package:lift_judge/features/tracking/domain/analysis/scale_calibration.dart';
import 'package:lift_judge/features/tracking/domain/analysis/set_window_detector.dart';
import 'package:lift_judge/features/tracking/domain/analysis/tracked_point.dart';

import '../support/fixtures.dart';
import '../support/signal_fixtures.dart';

/// Builds a result whose reps sit at known offsets, so the shift can be asserted.
AnalysisResult resultWithOffsets({
  List<Duration> starts = const <Duration>[
    Duration(seconds: 2),
    Duration(seconds: 6),
  ],
}) {
  final reps = <Rep>[
    for (var index = 0; index < starts.length; index++)
      buildRep(
        index: index,
        startOffset: starts[index],
        endOffset: starts[index] + const Duration(seconds: 3),
      ),
  ];
  final metrics = buildMetrics();

  return AnalysisResult(
    clip: buildVideoClip(),
    profile: AnalysisProfile.generic,
    reps: reps,
    metrics: metrics,
    calibration: ScaleCalibration.none,
    trackedSource: TrackedPointSource.shoulders,
    coverage: 0.9,
    frameRate: 60,
    discardedReps: 0,
    processedFrames: 300,
    elapsed: const Duration(seconds: 2),
    backendName: 'test',
  );
}

void main() {
  group('DetectedSetWindows', () {
    late ProviderContainer container;

    setUp(() => container = ProviderContainer());
    tearDown(() => container.dispose());

    SetWindow window({int startSeconds = 5}) => SetWindow(
      start: Duration(seconds: startSeconds),
      end: Duration(seconds: startSeconds + 6),
      repCount: 3,
    );

    test('records a window per clip', () {
      final notifier = container.read(detectedSetWindowsProvider.notifier)
        ..record('clip-a', window());

      final state = container.read(detectedSetWindowsProvider);
      expect(state['clip-a'], window());
      expect(notifier.forClip('clip-b'), isNull);
    });

    test('ignores a null detection', () {
      container.read(detectedSetWindowsProvider.notifier).record('clip-a', null);
      expect(container.read(detectedSetWindowsProvider), isEmpty);
    });

    test('forgets a clip when asked', () {
      final notifier = container.read(detectedSetWindowsProvider.notifier)
        ..record('clip-a', window())
        ..record('clip-b', window(startSeconds: 9));

      notifier.forget('clip-a');

      final state = container.read(detectedSetWindowsProvider);
      expect(state.containsKey('clip-a'), isFalse);
      expect(state.containsKey('clip-b'), isTrue);
    });
  });

  group('AnalysisResult.withWindowShiftedBy', () {
    test('moves every rep offset earlier by the shift', () {
      final result = resultWithOffsets();
      final shifted = result.withWindowShiftedBy(const Duration(seconds: 1));

      expect(shifted.reps[0].startOffset, const Duration(seconds: 1));
      expect(shifted.reps[0].endOffset, const Duration(seconds: 4));
      expect(shifted.reps[1].startOffset, const Duration(seconds: 5));
    });

    test('preserves rep duration', () {
      final result = resultWithOffsets();
      final shifted = result.withWindowShiftedBy(const Duration(seconds: 1));

      expect(
        shifted.reps.first.duration,
        result.reps.first.duration,
        reason: 'a shift moves the rep, it does not resize it',
      );
    });

    test('clamps at zero instead of producing a negative offset', () {
      // The detector always leaves a lead-in, but a pathological window must not create
      // a rep with a negative start.
      final result = resultWithOffsets(
        starts: <Duration>[const Duration(milliseconds: 500)],
      );
      final shifted = result.withWindowShiftedBy(const Duration(seconds: 2));

      expect(shifted.reps.first.startOffset, Duration.zero);
      expect(shifted.reps.first.endOffset.isNegative, isFalse);
    });

    test('is a no-op for a zero shift', () {
      final result = resultWithOffsets();
      expect(
        identical(result.withWindowShiftedBy(Duration.zero), result),
        isTrue,
      );
    });

    test('keeps everything except the offsets', () {
      final result = resultWithOffsets();
      final shifted = result.withWindowShiftedBy(const Duration(seconds: 1));

      expect(shifted.repCount, result.repCount);
      expect(shifted.metrics, result.metrics);
      expect(shifted.calibration.source, result.calibration.source);
      expect(shifted.trackedSource, result.trackedSource);
      expect(shifted.frameRate, result.frameRate);
      expect(shifted.coverage, result.coverage);
    });
  });

  group('SetWindowDetector and the trim policy', () {
    test('a window that keeps the whole clip is not worth applying', () {
      final detector = const SetWindowDetector();
      final window = detector.fromRange(
        firstStart: Duration.zero,
        lastEnd: const Duration(seconds: 10),
        clipDuration: const Duration(seconds: 10),
        repCount: 5,
      );

      expect(window, isNotNull);
      expect(
        AutoTrimPolicy.isWorthApplying(window!, const Duration(seconds: 10)),
        isFalse,
      );
    });

    test('a window that removes meaningful footage is worth applying', () {
      final detector = const SetWindowDetector();
      final window = detector.fromRange(
        firstStart: const Duration(seconds: 5),
        lastEnd: const Duration(seconds: 10),
        clipDuration: const Duration(seconds: 30),
        repCount: 3,
      );

      expect(window, isNotNull);
      expect(
        AutoTrimPolicy.isWorthApplying(window!, const Duration(seconds: 30)),
        isTrue,
      );
      expect(AutoTrimPolicy.isReviewable(window), isTrue);
    });
  });
}
