import 'package:flutter_test/flutter_test.dart';
import 'package:lift_judge/core/constants/analysis_constants.dart';
import 'package:lift_judge/domain/entities/exercise.dart';
import 'package:lift_judge/domain/entities/rep.dart';
import 'package:lift_judge/features/tracking/domain/analysis/analysis_profile.dart';
import 'package:lift_judge/features/tracking/domain/analysis/analysis_result.dart';
import 'package:lift_judge/features/tracking/domain/analysis/tracking_strategy.dart';
import 'package:lift_judge/features/tracking/domain/analysis/motion_series.dart';
import 'package:lift_judge/features/tracking/domain/analysis/scale_calibration.dart';
import 'package:lift_judge/features/tracking/domain/analysis/tracked_point.dart';
import 'package:lift_judge/features/tracking/domain/analysis/rep_segmentation.dart';
import 'package:lift_judge/features/tracking/domain/analysis/set_window_detector.dart';

import '../support/fixtures.dart';
import '../support/signal_fixtures.dart';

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
  _setScanTests();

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
        segmentAt(index: 3, startMs: 83000, bottomMs: 84000, endMs: 85000),
        segmentAt(index: 4, startMs: 87000, bottomMs: 88000, endMs: 89000),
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
        detector.detect(segments: threeRepSet(), clipDuration: Duration.zero),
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

      expect(
        window!.start,
        const Duration(seconds: 10) - MediaProcessing.trimLeadIn,
      );
      expect(
        window.end,
        const Duration(seconds: 23) + MediaProcessing.trimLeadOut,
      );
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
        AutoTrimPolicy.isWorthApplying(
          window!,
          const Duration(milliseconds: 3500),
        ),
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

      expect(
        AutoTrimPolicy.isWorthApplying(empty, const Duration(seconds: 10)),
        isFalse,
      );
    });
  });
}

/// A rep of the quick pass. Times in seconds from the start of the recording.
Rep _scanned(
  int index, {
  required double start,
  required double arrival,
  required double bottom,
  required double end,
  double travel = 0.40,
}) {
  Duration at(double seconds) =>
      Duration(milliseconds: (seconds * 1000).round());
  return buildRep(
    index: index,
    startOffset: at(start),
    endOffset: at(end),
    metrics: buildMetrics(
      romMeters: travel,
      eccentricDuration: at(arrival) - at(start),
      concentricDuration: at(end) - at(bottom),
    ),
  );
}

/// The bar's height sampled at 7.5 fps over [seconds], from [height] (metres, 0 = top).
List<MotionSample> _trace(double seconds, double Function(double t) height) => [
  for (var i = 0; i * 4 / 30 <= seconds; i++)
    MotionSample(
      timestamp: Duration(microseconds: (i * 4 / 30 * 1e6).round()),
      positionMeters: height(i * 4 / 30),
      velocityMps: 0,
    ),
];

/// Down from [from] to [bottom] seconds, back up by [top]: one rep of [depth] metres.
double _dip(
  double t,
  double from,
  double bottom,
  double top, {
  double depth = 0.40,
}) {
  if (t <= from || t >= top) {
    return 0;
  }
  return t < bottom
      ? -depth * (t - from) / (bottom - from)
      : -depth * (top - t) / (top - bottom);
}

AnalysisResult _scan(
  List<Rep> reps, {
  List<MotionSample> series = const <MotionSample>[],
  MovementPattern movement = MovementPattern.dip,
  List<int> phoneMoved = const <int>[],
}) {
  return AnalysisResult(
    clip: buildVideoClip(duration: const Duration(seconds: 60)),
    profile: AnalysisProfile(
      movement: movement,
      label: 'test',
      landmarkChain: LandmarkTrackedPointStrategy.torsoFirst,
      usePlateDetection: true,
      depthRule: DepthRule.none,
      minimumAmplitudeMeters: 0.1,
    ),
    reps: reps,
    metrics: buildMetrics(),
    calibration: ScaleCalibration.none,
    trackedSource: TrackedPointSource.plate,
    coverage: 0.9,
    frameRate: 7.5,
    discardedReps: 0,
    processedFrames: 450,
    elapsed: Duration.zero,
    backendName: 'test',
    motionSeries: series,
    cameraMovedReps: phoneMoved,
  );
}

void _setScanTests() {
  const detector = SetWindowDetector();
  const clipDuration = Duration(seconds: 60);
  const lead = MediaProcessing.setLeadIn;
  const tail = MediaProcessing.setLeadOut;
  Duration at(double seconds) =>
      Duration(milliseconds: (seconds * 1000).round());

  SetWindow? find(AnalysisResult scan) => detector.fromScan(
    scan: scan,
    origin: Duration.zero,
    clipDuration: clipDuration,
  );

  group('SetWindowDetector.fromScan', () {
    test('cuts the wait at the top, however long it fidgets', () {
      // Hanging on the bars from 4 s with small adjustments; the descent starts at 20 s.
      // The segmenter puts the rep's start back at 15 s, where the bar last moved.
      final scan = _scan(
        <Rep>[_scanned(0, start: 15, arrival: 21, bottom: 21.2, end: 26)],
        series: _trace(30, (t) {
          if (t < 4) return -0.30 * (1 - t / 4);
          if (t < 20) return 0.006 * ((t * 7.5).round().isEven ? 1 : -1);
          return _dip(t, 20, 21.2, 22.6);
        }),
      );

      final window = find(scan)!;
      expect(window.repCount, 1);
      expect(
        window.start.inMilliseconds,
        inInclusiveRange(
          (at(19.6) - lead).inMilliseconds,
          (at(20) - lead).inMilliseconds,
        ),
      );
      expect(
        window.end.inMilliseconds,
        inInclusiveRange(
          (at(22.4) + tail).inMilliseconds,
          (at(22.6) + tail).inMilliseconds,
        ),
      );
    });

    test('ends at the last lockout, not after standing around', () {
      final scan = _scan(<Rep>[
        _scanned(0, start: 5, arrival: 6, bottom: 6, end: 7.5),
        _scanned(1, start: 8, arrival: 9, bottom: 9, end: 18),
      ], series: _trace(20, (t) => _dip(t, 5, 6, 7.5) + _dip(t, 8, 9, 10.5)));

      final window = find(scan)!;
      expect(window.repCount, 2);
      expect(
        window.end.inMilliseconds,
        inInclusiveRange(
          (at(10.3) + tail).inMilliseconds,
          (at(10.5) + tail).inMilliseconds,
        ),
      );
    });

    test('drops stepping onto the dip bars before the set', () {
      // A rise of 0.35 m with no descent: the athlete climbing up at 6 s.
      final scan = _scan(<Rep>[
        _scanned(0, start: 6, arrival: 6, bottom: 6, end: 7, travel: 0.35),
        _scanned(1, start: 12, arrival: 13, bottom: 13, end: 14.5),
        _scanned(2, start: 15, arrival: 16, bottom: 16, end: 17.5),
        _scanned(3, start: 18, arrival: 19, bottom: 19, end: 20.5),
      ]);

      final window = find(scan)!;
      expect(window.repCount, 3);
      expect(window.filteredRepCount, 1);
      expect(window.start, at(12) - lead);
    });

    test('keeps a first rep whose descent was not filmed', () {
      final scan = _scan(<Rep>[
        _scanned(0, start: 0.1, arrival: 0.1, bottom: 0.1, end: 1.5),
        _scanned(1, start: 2, arrival: 3, bottom: 3, end: 4.5),
      ]);

      expect(find(scan)!.repCount, 2);
    });

    test('drops an unrack and a re-rack around a squat set', () {
      final scan = _scan(<Rep>[
        // Lifting the bar out of the hooks: a few centimetres.
        _scanned(
          0,
          start: 8,
          arrival: 8.3,
          bottom: 8.3,
          end: 8.8,
          travel: 0.08,
        ),
        _scanned(
          1,
          start: 12,
          arrival: 13,
          bottom: 13,
          end: 14.5,
          travel: 0.55,
        ),
        _scanned(
          2,
          start: 15,
          arrival: 16,
          bottom: 16,
          end: 17.5,
          travel: 0.57,
        ),
        _scanned(
          3,
          start: 18,
          arrival: 19,
          bottom: 19,
          end: 20.5,
          travel: 0.52,
        ),
        // Walking it back in and setting it down.
        _scanned(
          4,
          start: 22,
          arrival: 22.4,
          bottom: 22.4,
          end: 23,
          travel: 0.10,
        ),
      ], movement: MovementPattern.squat);

      final window = find(scan)!;
      expect(window.repCount, 3);
      expect(window.start, at(12) - lead);
      expect(window.end, at(20.5) + tail);
    });

    test('keeps a grinding last rep with less travel', () {
      final scan = _scan(<Rep>[
        _scanned(0, start: 2, arrival: 3, bottom: 3, end: 4.5, travel: 0.40),
        _scanned(1, start: 5, arrival: 6, bottom: 6, end: 7.5, travel: 0.40),
        _scanned(2, start: 8, arrival: 9, bottom: 9.5, end: 13, travel: 0.25),
      ]);

      final window = find(scan)!;
      expect(window.repCount, 3);
      expect(window.end, at(13) + tail);
    });

    test('keeps the larger of two sets far apart', () {
      final scan = _scan(<Rep>[
        _scanned(0, start: 1, arrival: 2, bottom: 2, end: 3.5),
        for (var i = 0; i < 3; i++)
          _scanned(
            i + 1,
            start: 50 + i * 3.0,
            arrival: 51 + i * 3.0,
            bottom: 51 + i * 3.0,
            end: 52.5 + i * 3.0,
          ),
      ]);

      final window = find(scan)!;
      expect(window.repCount, 3);
      expect(window.start, at(50) - lead);
      expect(window.end, at(58.5) + tail);
    });

    test('reads rep times from the origin of the scan', () {
      final scan = _scan(<Rep>[
        _scanned(0, start: 2, arrival: 3, bottom: 3, end: 4.5),
      ]);
      final window = detector.fromScan(
        scan: scan,
        origin: const Duration(seconds: 10),
        clipDuration: clipDuration,
      )!;
      expect(window.start, at(12) - lead);
      expect(window.end, at(14.5) + tail);
    });

    test('finds nothing without reps', () {
      expect(find(_scan(const <Rep>[])), isNull);
    });

    test('ends a deadlift when the bar is back on the floor', () {
      // One pull at 26 s, held to 28.4 s, lowered by 29.5 s. Then the athlete walks to
      // the phone and picks it up: the picture moves and the plate seems to rise.
      double height(double t) {
        if (t < 26) return -0.6;
        if (t < 27.5) return -0.6 * (27.5 - t) / 1.5;
        if (t < 28.4) return 0;
        if (t < 29.5) return -0.6 * (t - 28.4) / 1.1;
        if (t < 58) return -0.6;
        return -0.6 + 0.26 * (t - 58) / 1.8;
      }

      final scan = _scan(
        <Rep>[
          _scanned(
            0,
            start: 26,
            arrival: 26,
            bottom: 26,
            end: 27.5,
            travel: 0.6,
          ),
          _scanned(
            1,
            start: 28.4,
            arrival: 57,
            bottom: 58,
            end: 59.8,
            travel: 0.26,
          ),
        ],
        series: _trace(60, height),
        movement: MovementPattern.deadlift,
        phoneMoved: const <int>[1],
      );

      final window = find(scan)!;
      expect(window.repCount, 1);
      expect(window.filteredRepCount, 1);
      expect(window.start, at(26) - lead);
      expect(
        window.end.inMilliseconds,
        inInclusiveRange(
          (at(29.3) + tail).inMilliseconds,
          (at(29.6) + tail).inMilliseconds,
        ),
      );
    });

    test('drops the phone being set down at the start of the clip', () {
      final scan = _scan(
        <Rep>[
          _scanned(0, start: 0.2, arrival: 1, bottom: 1, end: 2),
          _scanned(1, start: 3, arrival: 4, bottom: 4, end: 5.5),
          _scanned(2, start: 6, arrival: 7, bottom: 7, end: 8.5),
        ],
        phoneMoved: const <int>[0],
      );

      final window = find(scan)!;
      expect(window.repCount, 2);
      expect(window.start, at(3) - lead);
    });

    test('keeps a rep where the phone moved away from the clip edges', () {
      final scan = _scan(
        <Rep>[
          _scanned(0, start: 5, arrival: 6, bottom: 6, end: 7.5),
          _scanned(1, start: 8, arrival: 9, bottom: 9, end: 10.5),
        ],
        phoneMoved: const <int>[0, 1],
      );

      expect(find(scan)!.repCount, 2);
    });
  });
}
