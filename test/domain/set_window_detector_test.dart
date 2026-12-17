import 'package:flutter_test/flutter_test.dart';
import 'package:lift_judge/core/constants/analysis_constants.dart';
import 'package:lift_judge/features/tracking/domain/analysis/rep_segmentation.dart';
import 'package:lift_judge/features/tracking/domain/analysis/set_window_detector.dart';

/// Builds a segment at a given absolute time, so window maths is checkable by hand.
RepSegment segmentAt({
  required int index,
  required int startMs,
  required int bottomMs,
  required int endMs,
}) {
  return RepSegment(
    index: index,
    startIndex: index * 10,
    bottomIndex: index * 10 + 5,
    endIndex: index * 10 + 9,
    amplitudeMeters: 0.6,
    startTimestamp: Duration(milliseconds: startMs),
    bottomTimestamp: Duration(milliseconds: bottomMs),
    endTimestamp: Duration(milliseconds: endMs),
  );
}

/// A set of 3 reps: 10–13 s, 15–18 s, 20–23 s.
List<RepSegment> threeRepSet({int offsetMs = 0}) => <RepSegment>[
  segmentAt(
    index: 0,
    startMs: 10000 + offsetMs,
    bottomMs: 11500 + offsetMs,
    endMs: 13000 + offsetMs,
  ),
  segmentAt(
    index: 1,
    startMs: 15000 + offsetMs,
    bottomMs: 16500 + offsetMs,
    endMs: 18000 + offsetMs,
  ),
  segmentAt(
    index: 2,
    startMs: 20000 + offsetMs,
    bottomMs: 21500 + offsetMs,
    endMs: 23000 + offsetMs,
  ),
];

void main() {
  const detector = SetWindowDetector();

  group('SetWindowDetector window bounds', () {
    test('keeps the lead-in before the first rep', () {
      final window = detector.detect(
        segments: threeRepSet(),
        clipDuration: const Duration(seconds: 40),
      );

      expect(window, isNotNull);
      // First rep starts at 10 s; 1.5 s of lead-in is kept.
      expect(window!.start, const Duration(milliseconds: 8500));
      expect(window.start, const Duration(milliseconds: 8500));
      // Sanity: it matches the configured policy rather than a literal.
      expect(
        window.start,
        const Duration(milliseconds: 10000) - MediaProcessing.trimLeadIn,
      );
    });

    test('keeps the lead-out after the last rep', () {
      final window = detector.detect(
        segments: threeRepSet(),
        clipDuration: const Duration(seconds: 40),
      );

      expect(window!.end, const Duration(milliseconds: 24000));
      expect(
        window.end,
        const Duration(milliseconds: 23000) + MediaProcessing.trimLeadOut,
      );
    });

    test('clamps the start at zero when the set begins immediately', () {
      final window = detector.detect(
        segments: threeRepSet(offsetMs: -9500),
        clipDuration: const Duration(seconds: 40),
      );

      expect(window, isNotNull);
      expect(window!.start, Duration.zero);
    });

    test('clamps the end at the clip duration', () {
      final window = detector.detect(
        segments: threeRepSet(),
        clipDuration: const Duration(milliseconds: 23500),
      );

      expect(window!.end, const Duration(milliseconds: 23500));
    });

    test('reports the rep count it kept', () {
      final window = detector.detect(
        segments: threeRepSet(),
        clipDuration: const Duration(seconds: 40),
      );

      expect(window!.repCount, 3);
      expect(window.isEmpty, isFalse);
    });

    test('reports a duration that matches its bounds', () {
      final window = detector.detect(
        segments: threeRepSet(),
        clipDuration: const Duration(seconds: 40),
      );

      expect(window!.duration, window.end - window.start);
    });

    test('accepts a custom buffer', () {
      final window = detector.detect(
        segments: threeRepSet(),
        clipDuration: const Duration(seconds: 40),
        leadIn: const Duration(seconds: 3),
        leadOut: const Duration(seconds: 2),
      );

      expect(window!.start, const Duration(seconds: 7));
      expect(window.end, const Duration(seconds: 25));
    });
  });

  group('SetWindowDetector set grouping', () {
    test('keeps the larger group and rejects a stray single', () {
      // A lone single near the start, then a genuine rest before the real set.
      // The gap must exceed the 45 s set threshold, otherwise the single is
      // legitimately part of the same set (a longer-than-usual first pause).
      final segments = <RepSegment>[
        segmentAt(index: 0, startMs: 1000, bottomMs: 2000, endMs: 3000),
        ...threeRepSet(offsetMs: 59000),
      ];

      final window = detector.detect(
        segments: segments,
        clipDuration: const Duration(seconds: 100),
      );

      expect(window!.repCount, 3);
      expect(window.filteredRepCount, 1);
      // The stray single is outside the window.
      expect(window.start, greaterThan(const Duration(seconds: 60)));
    });

    test('keeps a single as part of the set when the gap is short', () {
      // 7 s between a single and the set is a plausible intra-set pause, so the
      // algorithm must NOT discard it — the threshold, not the rep count, decides.
      final segments = <RepSegment>[
        segmentAt(index: 0, startMs: 1000, bottomMs: 2000, endMs: 3000),
        ...threeRepSet(),
      ];

      final window = detector.detect(
        segments: segments,
        clipDuration: const Duration(seconds: 40),
      );

      expect(window!.repCount, 4);
      expect(window.filteredRepCount, 0);
      expect(window.start, Duration.zero);
    });

    test('splits groups on a long gap', () {
      // 3 reps, a 60 s pause, then 2 reps: the 3-rep group wins.
      final segments = <RepSegment>[
        ...threeRepSet(),
        segmentAt(
          index: 3,
          startMs: 83000,
          bottomMs: 84000,
          endMs: 85000,
        ),
        segmentAt(
          index: 4,
          startMs: 87000,
          bottomMs: 88000,
          endMs: 89000,
        ),
      ];

      final window = detector.detect(
        segments: segments,
        clipDuration: const Duration(seconds: 95),
      );

      expect(window!.repCount, 3);
      expect(window.end, lessThan(const Duration(seconds: 60)));
    });

    test('keeps a short rest inside one set', () {
      // Gaps under the threshold stay in the same group.
      final segments = <RepSegment>[
        segmentAt(index: 0, startMs: 5000, bottomMs: 6000, endMs: 7000),
        segmentAt(index: 1, startMs: 12000, bottomMs: 13000, endMs: 14000),
        segmentAt(index: 2, startMs: 19000, bottomMs: 20000, endMs: 21000),
        segmentAt(index: 3, startMs: 26000, bottomMs: 27000, endMs: 28000),
      ];

      final window = detector.detect(
        segments: segments,
        clipDuration: const Duration(seconds: 40),
      );

      expect(window!.repCount, 4);
      expect(window.filteredRepCount, 0);
    });

    test('prefers the later group on a tie', () {
      // Two groups of one rep each: the athlete probably started recording, then
      // did the rep they care about.
      final segments = <RepSegment>[
        segmentAt(index: 0, startMs: 2000, bottomMs: 3000, endMs: 4000),
        segmentAt(index: 1, startMs: 70000, bottomMs: 71000, endMs: 72000),
      ];

      final window = detector.detect(
        segments: segments,
        clipDuration: const Duration(seconds: 80),
      );

      expect(window!.start, greaterThan(const Duration(seconds: 60)));
    });
  });

  group('SetWindowDetector edge cases', () {
    test('returns nothing for an empty clip', () {
      expect(
        detector.detect(
          segments: const <RepSegment>[],
          clipDuration: const Duration(seconds: 10),
        ),
        isNull,
      );
    });

    test('returns nothing for a zero-length clip', () {
      expect(
        detector.detect(
          segments: threeRepSet(),
          clipDuration: Duration.zero,
        ),
        isNull,
      );
    });

    test('reports the whole clip as untrimmed when the set fills it', () {
      // A clip that starts and ends inside the buffer window.
      final segments = <RepSegment>[
        segmentAt(index: 0, startMs: 1000, bottomMs: 2000, endMs: 3000),
      ];

      final window = detector.detect(
        segments: segments,
        clipDuration: const Duration(milliseconds: 3500),
      );

      // Keeping 0..3500 removes nothing, so it must not be reported as a trim.
      expect(window, isNotNull);
      expect(window!.start, Duration.zero);
      expect(window.end, const Duration(milliseconds: 3500));
    });

    test('handles unsorted input', () {
      final segments = threeRepSet().reversed.toList();

      final window = detector.detect(
        segments: segments,
        clipDuration: const Duration(seconds: 40),
      );

      expect(window!.start, lessThan(window.end));
      expect(window.repCount, 3);
    });
  });

  group('SetWindowDetector.fromRange', () {
    test('applies the same buffer policy', () {
      final window = detector.fromRange(
        firstStart: const Duration(seconds: 10),
        lastEnd: const Duration(seconds: 23),
        clipDuration: const Duration(seconds: 40),
      );

      expect(window!.start, const Duration(seconds: 10) - MediaProcessing.trimLeadIn);
      expect(window.end, const Duration(seconds: 23) + MediaProcessing.trimLeadOut);
    });

    test('clamps to the clip bounds', () {
      final window = detector.fromRange(
        firstStart: const Duration(milliseconds: 500),
        lastEnd: const Duration(milliseconds: 39500),
        clipDuration: const Duration(seconds: 40),
      );

      expect(window!.start, Duration.zero);
      expect(window.end, const Duration(seconds: 40));
    });

    test('refuses an inverted range', () {
      expect(
        detector.fromRange(
          firstStart: const Duration(seconds: 20),
          lastEnd: const Duration(seconds: 10),
          clipDuration: const Duration(seconds: 40),
        ),
        isNull,
      );
    });
  });

  group('AutoTrimPolicy', () {
    test('refuses a window that keeps the whole clip', () {
      final window = detector.detect(
        segments: <RepSegment>[
          segmentAt(index: 0, startMs: 1000, bottomMs: 2000, endMs: 3000),
        ],
        clipDuration: const Duration(milliseconds: 3500),
      );

      expect(
        AutoTrimPolicy.isWorthApplying(window!, const Duration(milliseconds: 3500)),
        isFalse,
      );
    });

    test('accepts a window that removes meaningful footage', () {
      final window = detector.detect(
        segments: threeRepSet(),
        clipDuration: const Duration(seconds: 60),
      );

      expect(
        AutoTrimPolicy.isWorthApplying(window!, const Duration(seconds: 60)),
        isTrue,
      );
    });

    test('requires a reviewable duration', () {
      final tiny = SetWindow(
        start: Duration.zero,
        end: const Duration(milliseconds: 100),
        repCount: 1,
      );

      expect(AutoTrimPolicy.isReviewable(tiny), isFalse);
    });

    test('rejects an empty window', () {
      const empty = SetWindow(
        start: Duration(seconds: 1),
        end: Duration(seconds: 2),
        repCount: 0,
      );

      expect(AutoTrimPolicy.isWorthApplying(empty, const Duration(seconds: 10)), isFalse);
    });
  });
}
