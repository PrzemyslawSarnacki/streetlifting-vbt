import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:lift_judge/domain/entities/exercise.dart';
import 'package:lift_judge/domain/entities/video_clip.dart';
import 'package:lift_judge/features/tracking/data/pipeline/local_analysis_pipeline.dart';
import 'package:lift_judge/features/tracking/domain/analysis/analysis_pipeline.dart';
import 'package:lift_judge/features/tracking/domain/analysis/analysis_result.dart';
import 'package:lift_judge/features/tracking/domain/analysis/analysis_setup.dart';
import 'package:lift_judge/features/tracking/domain/analysis/arm_outline.dart';
import 'package:lift_judge/features/tracking/domain/analysis/frame_evidence_cache.dart';
import 'package:lift_judge/features/tracking/domain/analysis/gray_image.dart';
import 'package:lift_judge/features/tracking/domain/analysis/plate_reference.dart';
import 'package:lift_judge/features/tracking/domain/analysis/plate_region.dart';
import 'package:lift_judge/features/tracking/domain/analysis/scale_calibration.dart';
import 'package:lift_judge/features/tracking/domain/analysis/tracked_point.dart';
import 'package:lift_judge/features/tracking/domain/analysis/video_frame.dart';
import 'package:lift_judge/features/tracking/domain/analysis/video_frame_source.dart';
import 'package:lift_judge/features/tracking/domain/person_segmenter.dart';
import 'package:lift_judge/features/tracking/domain/pose_estimator.dart';

import '../support/signal_fixtures.dart';

/// Emits timing-only frames; the pose estimator below is driven by the timestamp.
class FakeFrameSource implements VideoFrameSource {
  FakeFrameSource({this.width = 1080, this.height = 1920});

  final int width;
  final int height;

  @override
  String get backendName => 'fake frames';

  @override
  bool get isAvailable => true;

  @override
  Stream<VideoFrame> frames(VideoClip clip, VideoSamplingPlan plan) async* {
    final frameRate = plan.effectiveFrameRate;
    final count = plan.estimatedFrameCount;
    for (var index = 0; index < count; index++) {
      yield VideoFrame(
        index: index,
        timestamp: plan.windowStart +
            Duration(
              microseconds:
                  (index * Duration.microsecondsPerSecond / frameRate).round(),
            ),
        width: width,
        height: height,
      );
    }
  }
}

/// Generates a synthetic side-view squat from the frame timestamp.
///
/// Produces every joint the pipeline uses: head and feet for scale calibration,
/// shoulders and hips for tracking, and knees for the depth rule.
class SquatPoseEstimator implements PoseEstimator {
  SquatPoseEstimator({
    this.cycleSeconds = 3.0,
    this.depthNormalised = 0.24,
    this.enabled = true,
  });

  final double cycleSeconds;

  /// How far the upper body descends, in normalised frame height.
  final double depthNormalised;

  /// When false, no pose is returned at all — simulating an empty clip.
  final bool enabled;

  bool _ready = false;

  @override
  String get name => 'fake squat';

  @override
  bool get isReady => _ready;

  @override
  Future<void> initialize() async => _ready = true;

  @override
  Future<PoseFrame?> detect(VideoFrame frame) async {
    if (!enabled) {
      return null;
    }

    final seconds =
        frame.timestamp.inMicroseconds / Duration.microsecondsPerSecond;
    final phase = (seconds % cycleSeconds) / cycleSeconds;
    final depth = depthNormalised * (0.5 - 0.5 * math.cos(2 * math.pi * phase));

    const shoulderY = 0.30;
    const hipY = 0.50;
    const kneeY = 0.70;
    const ankleY = 0.92;
    const noseY = 0.10;
    // The thigh keeps its length: as the hips drop, they travel back behind the knee.
    const thigh = (kneeY - hipY) * 16 / 9;
    final drop = (kneeY - hipY - depth) * 16 / 9;
    final back = math.sqrt(math.max(0, thigh * thigh - drop * drop));

    return PoseFrame(
      timestamp: frame.timestamp,
      joints: <Joint>[
        Joint(name: JointNames.nose, x: 0.5, y: noseY + depth, confidence: 0.95),
        Joint(
          name: JointNames.leftShoulder,
          x: 0.48,
          y: shoulderY + depth,
          confidence: 0.95,
        ),
        Joint(
          name: JointNames.rightShoulder,
          x: 0.52,
          y: shoulderY + depth,
          confidence: 0.95,
        ),
        Joint(name: JointNames.leftHip, x: 0.48 - back, y: hipY + depth, confidence: 0.95),
        Joint(name: JointNames.rightHip, x: 0.52 - back, y: hipY + depth, confidence: 0.95),
        // Knees and ankles stay planted: the athlete squats, the floor does not.
        Joint(name: JointNames.leftKnee, x: 0.48, y: kneeY, confidence: 0.95),
        Joint(name: JointNames.rightKnee, x: 0.52, y: kneeY, confidence: 0.95),
        Joint(name: JointNames.leftAnkle, x: 0.48, y: ankleY, confidence: 0.95),
        Joint(name: JointNames.rightAnkle, x: 0.52, y: ankleY, confidence: 0.95),
      ],
    );
  }

  @override
  Future<void> dispose() async => _ready = false;
}

/// Plate detector returning a fixed, stable detection.
///
/// Only useful for testing *rejection* — a plate that never moves cannot produce a
/// rep, so the happy-path plate tests use [SquatPlateDetector] instead.
class FixedPlateDetector implements PlateDetector {
  const FixedPlateDetector({this.plate});

  final PlateDetection? plate;

  @override
  String get backendName => 'fake fixed plate';

  @override
  bool get isAvailable => true;

  @override
  Future<PlateScan> scan(VideoFrame frame) async =>
      PlateScan(candidates: <PlateDetection>[?plate]);

  @override
  Future<FrameGlance?> glance(VideoFrame frame) async => null;
}

/// Plate detector that rides the bar through the same synthetic squat.
///
/// Mirrors [SquatPoseEstimator]'s motion so the plate path and the landmark path
/// describe the same repetition, which is what makes the two calibration sources
/// comparable.
class SquatPlateDetector implements PlateDetector {
  const SquatPlateDetector({
    this.cycleSeconds = 3.0,
    this.travel = 0.24,
    this.topY = 0.34,
    this.radiusFraction = 0.12,
  });

  final double cycleSeconds;

  /// Vertical travel in normalised frame height.
  final double travel;

  /// Normalised y of the plate at the top of the rep.
  final double topY;

  /// Plate radius as a fraction of the short edge.
  final double radiusFraction;

  @override
  String get backendName => 'fake squat plate';

  @override
  Future<FrameGlance?> glance(VideoFrame frame) async => null;

  @override
  bool get isAvailable => true;

  @override
  Future<PlateScan> scan(VideoFrame frame) async {
    final seconds =
        frame.timestamp.inMicroseconds / Duration.microsecondsPerSecond;
    final phase = (seconds % cycleSeconds) / cycleSeconds;
    final depth = travel * (0.5 - 0.5 * math.cos(2 * math.pi * phase));

    return PlateScan(
      candidates: <PlateDetection>[
        PlateDetection(
          centerX: 0.5,
          centerY: topY + depth,
          radiusFraction: radiusFraction,
          confidence: 0.9,
        ),
      ],
    );
  }
}

const Exercise _squat = Exercise(
  id: 'barbell-back-squat',
  name: 'Barbell Back Squat',
  category: ExerciseCategory.powerlifting,
  movement: MovementPattern.squat,
  equipment: Equipment.barbell,
  loadingMode: LoadingMode.barbell,
  depthRule: DepthRule.hipCreaseBelowKnee,
  expectedRomMeters: 0.60,
);

/// Runs a pipeline to completion and returns the terminal state.
Future<AnalysisProgress> runToCompletion(
  LocalAnalysisPipeline pipeline, {
  bool withExercise = true,
  VideoClip? clip,
  AnalysisSetup setup = const AnalysisSetup(),
}) async {
  final request = AnalysisRequest(
    clip: clip ?? buildVideoClip(frameRate: 30, duration: const Duration(seconds: 10)),
    exercise: withExercise ? _squat : null,
    athleteHeightMeters: 1.75,
    setup: setup,
  );

  late AnalysisProgress last;
  await for (final event in pipeline.analyse(request)) {
    last = event;
  }
  return last;
}

LocalAnalysisPipeline buildPipeline({
  SquatPoseEstimator? estimator,
  PlateDetector? plateDetector,
}) {
  return LocalAnalysisPipeline(
    frameSource: FakeFrameSource(),
    poseEstimator: estimator ?? SquatPoseEstimator(),
    plateDetector: plateDetector ?? FixedPlateDetector(),
  );
}

AnalysisResult resultOf(AnalysisProgress progress) {
  expect(progress, isA<AnalysisSucceeded>());
  return (progress as AnalysisSucceeded).result;
}

/// Counts the frames the pose model is asked about.
class _CountingPose extends SquatPoseEstimator {
  int calls = 0;

  @override
  Future<PoseFrame?> detect(VideoFrame frame) {
    calls++;
    return super.detect(frame);
  }
}

/// A plate detector whose pictures are told apart by their time, the way real frames
/// are told apart by their pixels.
class _GlancingPlates extends SquatPlateDetector {
  int scans = 0;

  static int _fingerprint(VideoFrame frame) => frame.timestamp.inMilliseconds;

  @override
  Future<PlateScan> scan(VideoFrame frame) async {
    scans++;
    final scan = await super.scan(frame);
    return PlateScan(candidates: scan.candidates, fingerprint: _fingerprint(frame));
  }

  @override
  Future<FrameGlance?> glance(VideoFrame frame) async => FrameGlance(
    fingerprint: _fingerprint(frame),
    thumbnail: GrayImage(width: 2, height: 2, data: Float32List(4)),
  );
}

void main() {
  group('LocalAnalysisPipeline reusing an earlier pass', () {
    final clip = buildVideoClip(frameRate: 30, duration: const Duration(seconds: 10));

    Future<(AnalysisResult, int poses, int scans)> analyse({
      FrameEvidenceCache? evidence,
      int frameRate = 30,
    }) async {
      final pose = _CountingPose();
      final plates = _GlancingPlates();
      final pipeline = LocalAnalysisPipeline(
        frameSource: FakeFrameSource(),
        poseEstimator: pose,
        plateDetector: plates,
      );
      late AnalysisProgress last;
      await for (final event in pipeline.analyse(
        AnalysisRequest(
          clip: clip,
          exercise: _squat,
          athleteHeightMeters: 1.75,
          evidence: evidence,
          plan: VideoSamplingPlan.forWindow(
            windowStart: Duration.zero,
            windowEnd: clip.duration,
            sourceFrameRate: 30,
            targetFrameRate: frameRate,
          ),
        ),
      )) {
        last = event;
      }
      return (resultOf(last), pose.calls, plates.scans);
    }

    test('looks only at the frames the scan did not see, with the same result', () async {
      final (alone, _, _) = await analyse();
      final evidence = FrameEvidenceCache(clipId: clip.id);
      await analyse(evidence: evidence, frameRate: 15);

      final (reusing, poses, scans) = await analyse(evidence: evidence);

      expect(evidence.reused, 150);
      expect(poses, 150);
      expect(scans, 150);
      expect(reusing.repCount, alone.repCount);
      for (var i = 0; i < alone.reps.length; i++) {
        expect(
          reusing.reps[i].metrics.meanConcentricVelocity,
          alone.reps[i].metrics.meanConcentricVelocity,
        );
      }
    });

    test('ignores what was seen in another clip', () async {
      final evidence = FrameEvidenceCache(clipId: 'another clip');
      await analyse(evidence: evidence, frameRate: 15);

      final (_, poses, _) = await analyse(evidence: evidence);

      expect(poses, 300);
    });
  });

  group('LocalAnalysisPipeline happy path', () {
    test('detects one rep per squat cycle', () async {
      final result = resultOf(await runToCompletion(buildPipeline()));

      // 10 s clip, 3 s cycle ⇒ 3 full reps plus a partial tail.
      expect(result.repCount, greaterThanOrEqualTo(3));
    });

    test('measures a plausible mean concentric velocity', () async {
      final result = resultOf(await runToCompletion(buildPipeline()));

      final mean = result.metrics.meanConcentricVelocity;
      expect(mean, greaterThan(0.1));
      expect(mean, lessThan(2.0));
      expect(result.metrics.peakConcentricVelocity, greaterThanOrEqualTo(mean));
    });

    test('reports a range of motion close to the synthetic depth', () async {
      final result = resultOf(await runToCompletion(buildPipeline()));

      // 0.24 of frame height ≈ 0.43 short edges ≈ 0.48 m at the derived scale.
      expect(result.metrics.romMeters, closeTo(0.48, 0.12));
    });

    test('judges squat depth as passing', () async {
      final result = resultOf(await runToCompletion(buildPipeline()));

      final judged = result.reps.where((rep) => !rep.depth.isInconclusive);
      expect(judged, isNotEmpty);
      expect(judged.every((rep) => rep.depth.isPassed), isTrue);
    });

    test('reports a usable calibration with a known source', () async {
      final result = resultOf(await runToCompletion(buildPipeline()));

      expect(result.calibration.isUsable, isTrue);
      expect(result.calibration.metersPerShortEdge, greaterThan(0));
    });

    test('tracks body landmarks when no plate is available', () async {
      final result = resultOf(await runToCompletion(buildPipeline()));

      expect(result.trackedSource, TrackedPointSource.shoulders);
      expect(result.measurementSummary, contains('shoulders'));
    });

    test('records full frame coverage for a clean clip', () async {
      final result = resultOf(await runToCompletion(buildPipeline()));

      expect(result.coverage, greaterThan(0.95));
      expect(result.isConfident, isTrue);
      expect(result.discardedReps, 0);
    });

    test('builds a path for every rep', () async {
      final result = resultOf(await runToCompletion(buildPipeline()));

      for (final rep in result.reps) {
        expect(rep.barPath.length, greaterThan(2));
      }
    });

    test('numbers reps contiguously', () async {
      final result = resultOf(await runToCompletion(buildPipeline()));

      expect(
        result.reps.map((rep) => rep.index).toList(),
        List<int>.generate(result.repCount, (index) => index),
      );
    });

    test('reports offsets inside the clip', () async {
      final result = resultOf(await runToCompletion(buildPipeline()));

      for (final rep in result.reps) {
        expect(rep.startOffset, greaterThanOrEqualTo(Duration.zero));
        expect(rep.endOffset, greaterThan(rep.startOffset));
        expect(rep.endOffset, lessThanOrEqualTo(result.clip.duration));
      }
    });
  });

  group('LocalAnalysisPipeline kinetic metrics', () {
    test('retains a pose track with skeleton landmarks', () async {
      final result = resultOf(await runToCompletion(buildPipeline()));

      expect(result.poseTrack.isNotEmpty, isTrue);
      final snapshot = result.poseTrack.snapshots.first;
      expect(snapshot.joint(JointNames.leftShoulder), isNotNull);
      expect(snapshot.joint(JointNames.leftKnee), isNotNull);
    });

    test('exposes a motion series for the timeline chart', () async {
      final result = resultOf(await runToCompletion(buildPipeline()));

      expect(result.motionSeries.length, greaterThan(2));
      expect(
        result.motionSeries.any((sample) => sample.velocityMps.abs() > 0),
        isTrue,
      );
    });

    test('scores every rep and the set', () async {
      final result = resultOf(await runToCompletion(buildPipeline()));

      expect(result.qualityScore, isNotNull);
      for (final rep in result.reps) {
        expect(rep.quality, isNotNull);
        expect(rep.quality!.score, inInclusiveRange(0, 100));
      }
    });

    test('derives technique insights from the measured data', () async {
      final result = resultOf(await runToCompletion(buildPipeline()));

      expect(result.insights, isNotEmpty);
    });
  });

  group('LocalAnalysisPipeline hybrid tracking', () {
    test('prefers a stable, body-adjacent plate', () async {
      final pipeline = buildPipeline(
        plateDetector: const SquatPlateDetector(),
      );

      final result = resultOf(await runToCompletion(pipeline));

      expect(result.trackedSource, TrackedPointSource.plate);
      expect(result.measurementSummary, contains('plate'));
      expect(result.repCount, greaterThanOrEqualTo(3));
    });

    test('ignores a plate far from the athlete', () async {
      final pipeline = buildPipeline(
        plateDetector: const FixedPlateDetector(
          plate: PlateDetection(
            centerX: 0.05,
            centerY: 0.05,
            radiusFraction: 0.12,
            confidence: 0.9,
          ),
        ),
      );

      final result = resultOf(await runToCompletion(pipeline));

      expect(result.trackedSource, TrackedPointSource.shoulders);
    });

    test('a plate-based calibration changes the scale, not the rep count', () async {
      final landmarks = resultOf(await runToCompletion(buildPipeline()));
      final plate = resultOf(
        await runToCompletion(
          buildPipeline(plateDetector: const SquatPlateDetector()),
        ),
      );

      expect(plate.calibration.source, isNot(landmarks.calibration.source));
      expect(plate.repCount, landmarks.repCount);
    });
  });

  group('LocalAnalysisPipeline plate candidates', () {
    test('keeps the candidate list alongside the chosen plate', () async {
      final result = resultOf(
        await runToCompletion(
          buildPipeline(plateDetector: const SquatPlateDetector()),
        ),
      );

      expect(result.plateCandidates, isNotEmpty);
      expect(result.plateReference, isNotNull);
      expect(result.plateReference!.radiusFraction,
          result.plateCandidates.first.radiusFraction);
    });

    test('re-measures when a different candidate is chosen', () async {
      final result = resultOf(
        await runToCompletion(
          buildPipeline(plateDetector: const SquatPlateDetector()),
        ),
      );
      final original = result.plateReference!;
      final diameter = original.diameterMetersFor(
        result.calibration.metersPerShortEdge,
      );

      // The same real plate, wrongly measured twice as large: half the metres per frame,
      // so every distance halves while the rep count is untouched.
      final next = result.withPlateCandidate(
        PlateReference(
          centerX: original.centerX,
          centerY: original.centerY,
          radiusFraction: original.radiusFraction * 2,
          presence: original.presence,
          confidence: original.confidence,
          timestamp: original.timestamp,
          detectedFrames: original.detectedFrames,
        ),
        diameterMeters: diameter,
      );

      expect(
        next.calibration.metersPerShortEdge,
        closeTo(result.calibration.metersPerShortEdge / 2, 1e-6),
      );
      expect(next.metrics.romMeters, closeTo(result.metrics.romMeters / 2, 1e-6));
      expect(next.repCount, result.repCount);
      expect(next.calibration.source, ScaleSource.plate);
    });
  });

  group('LocalAnalysisPipeline plate fallback', () {
    test('measures the body when the detected plate never moves', () async {
      // A plate sitting on the floor near the athlete: accepted as a reference because it
      // is stable and adjacent, but it travels nowhere, so a rep measured from it is
      // zero. That is the "good rep judged as no rep" failure, and the body is the only
      // remaining evidence.
      final pipeline = buildPipeline(
        plateDetector: const FixedPlateDetector(
          plate: PlateDetection(
            centerX: 0.5,
            centerY: 0.62,
            radiusFraction: 0.12,
            confidence: 0.9,
          ),
        ),
      );

      final result = resultOf(await runToCompletion(pipeline));

      expect(result.repCount, greaterThanOrEqualTo(3));
      expect(result.trackedSource, TrackedPointSource.shoulders);
    });

    test('keeps using the plate when it moves', () async {
      final pipeline = buildPipeline(
        plateDetector: const SquatPlateDetector(),
      );

      final result = resultOf(await runToCompletion(pipeline));

      expect(result.trackedSource, TrackedPointSource.plate);
      expect(result.repCount, greaterThanOrEqualTo(3));
    });
  });

  group('LocalAnalysisPipeline manually marked plate', () {
    test('measures the marked plate and reports it as the source', () async {
      final result = resultOf(
        await runToCompletion(
          buildPipeline(
            plateDetector: const SquatPlateDetector(),
          ),
          setup: const AnalysisSetup(
            plateRegion: PlateRegion(
              centerX: 0.5,
              centerY: 0.46,
              radiusFraction: 0.28,
            ),
          ),
        ),
      );

      expect(result.trackedSource, TrackedPointSource.plate);
      expect(result.repCount, greaterThanOrEqualTo(3));
    });

    test('fails instead of measuring the body when the plate is missed', () async {
      // The region is nowhere near the bar, so nothing is detected. Before this, the run
      // silently fell back to the shoulders — which is exactly what the athlete marked
      // the plate to avoid.
      final progress = await runToCompletion(
        buildPipeline(
          plateDetector: const SquatPlateDetector(),
        ),
        setup: const AnalysisSetup(
          plateRegion: PlateRegion(
            centerX: 0.1,
            centerY: 0.1,
            radiusFraction: 0.08,
          ),
        ),
      );

      expect(progress, isA<AnalysisFailed>());
    });

    test('fails instead of using the body when the marked plate never moves', () async {
      final progress = await runToCompletion(
        buildPipeline(
          plateDetector: const FixedPlateDetector(
            plate: PlateDetection(
              centerX: 0.5,
              centerY: 0.5,
              radiusFraction: 0.12,
              confidence: 0.9,
            ),
          ),
        ),
        setup: const AnalysisSetup(
          plateRegion: PlateRegion(
            centerX: 0.5,
            centerY: 0.5,
            radiusFraction: 0.2,
          ),
        ),
      );

      expect(progress, isA<AnalysisFailed>());
    });

    test('scales for the plate size the athlete chose', () async {
      final competition = resultOf(
        await runToCompletion(buildPipeline(plateDetector: const SquatPlateDetector())),
      );
      final change = resultOf(
        await runToCompletion(
          buildPipeline(plateDetector: const SquatPlateDetector()),
          setup: const AnalysisSetup(plateDiameterMeters: 0.250),
        ),
      );

      expect(change.calibration.source, ScaleSource.plate);
      expect(
        change.calibration.metersPerShortEdge,
        closeTo(competition.calibration.metersPerShortEdge * 0.250 / 0.450, 1e-6),
      );
    });
  });

  group('LocalAnalysisPipeline failure modes', () {
    test('fails with an actionable message when no pose is detected', () async {
      final pipeline = buildPipeline(estimator: SquatPoseEstimator(enabled: false));
      final progress = await runToCompletion(pipeline);

      expect(progress, isA<AnalysisFailed>());
    });

    test('reports no reps for a clip with no movement', () async {
      // A pose that never descends: calibration still works, but there is no rep.
      final pipeline = buildPipeline(
        estimator: SquatPoseEstimator(depthNormalised: 0),
      );
      final progress = await runToCompletion(pipeline);

      expect(progress, isA<AnalysisCompleted>());
    });

    test('fails when the clip is too short to sample at all', () async {
      final pipeline = buildPipeline();
      final progress = await runToCompletion(
        pipeline,
        clip: buildVideoClip(
          duration: const Duration(milliseconds: 10),
          frameRate: 30,
        ),
      );

      expect(progress, isA<AnalysisFailed>());
    });

    test('reports no reps for a clip shorter than one repetition', () async {
      // 200 ms is readable but contains a fraction of a rep: that is a valid
      // "nothing here" result, not an error.
      final pipeline = buildPipeline();
      final progress = await runToCompletion(
        pipeline,
        clip: buildVideoClip(
          duration: const Duration(milliseconds: 200),
          frameRate: 30,
        ),
      );

      expect(progress, isA<AnalysisCompleted>());
    });

    test('emits progress before the terminal event', () async {
      final events = <AnalysisProgress>[];
      await for (final event in buildPipeline().analyse(
        AnalysisRequest(
          clip: buildVideoClip(duration: const Duration(seconds: 6)),
          exercise: _squat,
          athleteHeightMeters: 1.75,
        ),
      )) {
        events.add(event);
      }

      expect(events.whereType<AnalysisFrameProcessed>(), isNotEmpty);
      expect(events.last, anyOf(isA<AnalysisSucceeded>(), isA<AnalysisCompleted>()));
    });

    test('uses the generic profile when no exercise is linked', () async {
      final progress = await runToCompletion(buildPipeline(), withExercise: false);
      final result = resultOf(progress);

      // The generic profile has no depth rule, so nothing is judged.
      expect(result.depthRule, DepthRule.none);
      expect(result.reps.every((rep) => rep.depth.isInconclusive), isTrue);
    });
  });

  group('dip judged on the outline', () {
    Future<AnalysisResult> analyse({required bool withOutline}) async {
      final pipeline = LocalAnalysisPipeline(
        frameSource: FakeFrameSource(),
        poseEstimator: _DipPoseEstimator(),
        plateDetector: const FixedPlateDetector(),
        personSegmenter: withOutline ? _DipOutline() : null,
        stillAt: withOutline ? (clip, at) async => Uint8List(1) : null,
      );
      late AnalysisProgress last;
      await for (final event in pipeline.analyse(
        AnalysisRequest(
          clip: buildVideoClip(frameRate: 30, duration: const Duration(seconds: 7)),
          exercise: _dip,
          athleteHeightMeters: 1.75,
        ),
      )) {
        last = event;
      }
      return resultOf(last);
    }

    test('passes a dip the outline shows deep though the joints do not', () async {
      final joints = await analyse(withOutline: false);
      final outline = await analyse(withOutline: true);

      expect(joints.reps, isNotEmpty);
      expect(joints.reps.every((rep) => rep.depth.isPassed), isFalse);
      expect(outline.reps.length, joints.reps.length);
      for (final rep in outline.reps) {
        expect(rep.depth.isPassed, isTrue);
        final evidence = rep.depth.evidence!;
        // The lines are the outline's: the shoulder's top below the elbow's.
        expect(evidence.joint!.y, greaterThan(evidence.reference!.y));
        expect(evidence.reference!.y * 320, closeTo(118, 1));
        expect(evidence.at, greaterThanOrEqualTo(rep.startOffset));
        expect(evidence.at, lessThanOrEqualTo(rep.endOffset));
      }
    });
  });
}

const Exercise _dip = Exercise(
  id: 'streetlifting-weighted-dip',
  name: 'Weighted Dip',
  category: ExerciseCategory.streetlifting,
  movement: MovementPattern.dip,
  equipment: Equipment.bodyweight,
  loadingMode: LoadingMode.addedWeight,
  depthRule: DepthRule.upperArmBelowElbow,
  expectedRomMeters: 0.35,
);

/// A dip from the side: the hands stay on the bars and the elbows level, the body
/// sinks until the pose model's shoulder is just above the elbow, so the joints alone
/// do not pass it.
class _DipPoseEstimator implements PoseEstimator {
  bool _ready = false;

  @override
  String get name => 'fake dip';

  @override
  bool get isReady => _ready;

  @override
  Future<void> initialize() async => _ready = true;

  @override
  Future<PoseFrame?> detect(VideoFrame frame) async {
    final seconds = frame.timestamp.inMicroseconds / Duration.microsecondsPerSecond;
    final phase = (seconds % 3) / 3;
    final depth = 0.14 * (0.5 - 0.5 * math.cos(2 * math.pi * phase));
    Joint joint(String name, double x, double y) =>
        Joint(name: name, x: x, y: y, confidence: 0.95);
    return PoseFrame(
      timestamp: frame.timestamp,
      joints: <Joint>[
        joint(JointNames.rightShoulder, 0.70, 0.24 + depth),
        joint(JointNames.rightElbow, 0.25, 0.40),
        joint(JointNames.rightWrist, 0.25, 0.55),
        joint(JointNames.rightHip, 0.70, 0.50 + depth),
        joint(JointNames.rightKnee, 0.70, 0.70 + depth),
      ],
    );
  }

  @override
  Future<void> dispose() async => _ready = false;
}

/// The athlete's outline at the bottom, 180 × 320 like the frames: a forearm on the
/// hands and an upper arm whose top edge falls from the elbow (y 118) towards the
/// shoulder, so the shoulder's top is below the elbow's.
class _DipOutline implements PersonSegmenter {
  @override
  Future<PersonMask?> segment(Uint8List jpeg) async {
    const width = 180, height = 320;
    final values = List<double>.filled(width * height, 0);
    void fill(int x0, int x1, int y0, int y1) {
      for (var y = y0; y < y1; y++) {
        for (var x = x0; x < x1; x++) {
          values[y * width + x] = 1;
        }
      }
    }

    fill(35, 56, 128, 176);
    for (var x = 35; x < 175; x++) {
      final top = 118 + ((x - 35) * 0.15).round();
      fill(x, x + 1, top, top + 30);
    }
    fill(56, 175, 150, 320);
    return PersonMask(width: width, height: height, confidences: values);
  }

  @override
  Future<void> dispose() async {}
}
