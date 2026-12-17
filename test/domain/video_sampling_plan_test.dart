import 'package:flutter_test/flutter_test.dart';
import 'package:lift_judge/core/constants/media_constants.dart';
import 'package:lift_judge/features/tracking/domain/analysis/video_frame.dart';

void main() {
  group('VideoSamplingPlan', () {
    test('processes every frame when the source is not denser than the target', () {
      final plan = VideoSamplingPlan.forWindow(
        windowStart: Duration.zero,
        windowEnd: const Duration(seconds: 10),
        sourceFrameRate: 30,
        targetFrameRate: 30,
      );

      expect(plan.stride, 1);
      expect(plan.isDownsampled, isFalse);
      expect(plan.estimatedFrameCount, 300);
    });

    test('never up-samples a slow source', () {
      final plan = VideoSamplingPlan.forWindow(
        windowStart: Duration.zero,
        windowEnd: const Duration(seconds: 10),
        sourceFrameRate: 24,
        targetFrameRate: 30,
      );

      expect(plan.stride, 1);
      expect(plan.estimatedFrameCount, 240);
      expect(
        AnalysisLimits.allowFrameDuplication,
        isFalse,
        reason: 'duplicating frames would fabricate motion',
      );
    });

    test('strides a 60 fps source down to a 30 fps target', () {
      final plan = VideoSamplingPlan.forWindow(
        windowStart: Duration.zero,
        windowEnd: const Duration(seconds: 10),
        sourceFrameRate: 60,
        targetFrameRate: 30,
      );

      expect(plan.stride, 2);
      expect(plan.isDownsampled, isTrue);
      expect(plan.estimatedFrameCount, 300);
      expect(plan.effectiveFrameRate, 30);
    });

    test('only counts frames inside the trim window', () {
      final plan = VideoSamplingPlan.forWindow(
        windowStart: const Duration(seconds: 4),
        windowEnd: const Duration(seconds: 6),
        sourceFrameRate: 30,
      );

      expect(plan.windowDuration, const Duration(seconds: 2));
      expect(plan.estimatedFrameCount, 60);
    });

    test('falls back to the capture rate when the source rate is unknown', () {
      final plan = VideoSamplingPlan.forWindow(
        windowStart: Duration.zero,
        windowEnd: const Duration(seconds: 1),
        sourceFrameRate: 0,
      );

      expect(
        plan.sourceFrameRate,
        CaptureLimits.fallbackFrameRate.toDouble(),
      );
    });

    test('caps the frame count for an absurdly long window', () {
      final plan = VideoSamplingPlan.forWindow(
        windowStart: Duration.zero,
        windowEnd: const Duration(minutes: 30),
        sourceFrameRate: 60,
      );

      expect(
        plan.estimatedFrameCount,
        AnalysisLimits.maximumFramesPerClip,
      );
    });

    test('requests a downscale only when the source is larger than the cap', () {
      final small = VideoSamplingPlan.forWindow(
        windowStart: Duration.zero,
        windowEnd: const Duration(seconds: 5),
        sourceFrameRate: 60,
        sourceShortEdgePx: 720,
        maxShortEdgePx: 720,
      );
      final large = VideoSamplingPlan.forWindow(
        windowStart: Duration.zero,
        windowEnd: const Duration(seconds: 5),
        sourceFrameRate: 60,
        sourceShortEdgePx: 1080,
        maxShortEdgePx: 720,
      );

      expect(small.maxShortEdgePx, isNull);
      expect(large.maxShortEdgePx, 720);
    });

    test('includes frames on the stride grid relative to the window start', () {
      final plan = VideoSamplingPlan.forWindow(
        windowStart: const Duration(seconds: 10),
        windowEnd: const Duration(seconds: 20),
        sourceFrameRate: 60,
        targetFrameRate: 30,
      );

      // The first frame inside the window must always be kept, even if the
      // absolute frame index is odd.
      expect(plan.includesSourceFrame(601, firstFrameIndex: 601), isTrue);
      expect(plan.includesSourceFrame(602, firstFrameIndex: 601), isFalse);
      expect(plan.includesSourceFrame(603, firstFrameIndex: 601), isTrue);
    });

    test('timestamps are spaced by the stride, starting at the window', () {
      final plan = VideoSamplingPlan.forWindow(
        windowStart: const Duration(seconds: 3),
        windowEnd: const Duration(seconds: 9),
        sourceFrameRate: 60,
        targetFrameRate: 30,
      );

      expect(plan.timestampOfSample(0), const Duration(seconds: 3));
      expect(plan.timestampOfSample(1).inMilliseconds - 3000, 33);
    });

    test('treats an inverted window as empty', () {
      final plan = VideoSamplingPlan.forWindow(
        windowStart: const Duration(seconds: 5),
        windowEnd: const Duration(seconds: 1),
        sourceFrameRate: 30,
      );

      expect(plan.windowDuration, Duration.zero);
      expect(plan.estimatedFrameCount, 0);
    });
  });

  group('VideoFrame', () {
    test('reports whether it carries pixels', () {
      const frame = VideoFrame(index: 0, timestamp: Duration.zero, width: 1, height: 1);

      expect(frame.hasPixels, isFalse);
    });
  });
}
