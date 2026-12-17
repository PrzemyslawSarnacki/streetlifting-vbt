import 'dart:async';

import '../../../../core/constants/analysis_constants.dart';
import '../../../../core/constants/tracking_constants.dart';
import '../../../../core/error/app_exception.dart';
import '../../../../domain/entities/depth_standard.dart';
import '../../../../domain/entities/metrics.dart';
import '../../../../domain/entities/rep.dart';
import '../../../../domain/entities/rep_quality.dart';
import '../../../../domain/entities/video_clip.dart';
import '../../domain/analysis/analysis_pipeline.dart';
import '../../domain/analysis/analysis_profile.dart';
import '../../domain/analysis/analysis_setup.dart';
import '../../domain/analysis/plate_reference.dart';
import '../../domain/analysis/plate_region.dart';
import '../../domain/analysis/analysis_result.dart';
import '../../domain/analysis/depth_judge.dart';
import '../../domain/analysis/frame_geometry.dart';
import '../../domain/analysis/joint_angles.dart';
import '../../domain/analysis/motion_series.dart';
import '../../domain/analysis/pose_track.dart';
import '../../domain/analysis/rep_metrics_calculator.dart';
import '../../domain/analysis/rep_scoring.dart';
import '../../domain/analysis/rep_segmentation.dart';
import '../../domain/analysis/scale_calibration.dart';
import '../../domain/analysis/tracked_point.dart';
import '../../domain/analysis/tracking_signal.dart';
import '../../domain/analysis/tracking_strategy.dart';
import '../../domain/analysis/video_frame.dart';
import '../../domain/analysis/video_frame_source.dart';
import '../../domain/pose_estimator.dart';

/// The on-device analysis pipeline.
///
/// ## Shape
///
/// ```text
/// frames ──► pose ──► plate ──► hybrid tracker ──► evidence
///                                                     │
///                        calibration ◄────────────────┘
///                             │
///                        signal ──► segments ──► metrics ──► depth ──► result
/// ```
///
/// ## Why two phases
///
/// Calibration (pixels → metres) cannot be known until enough frames have been
/// seen — the plate must persist for a few frames, and a body height needs a frame
/// where head and feet are both visible. But every stored sample needs the
/// calibration to be in metres.
///
/// So the run is split: **phase 1** streams frames and keeps per-frame evidence
/// (pose, plate, tracked point) in normalised coordinates; **phase 2** derives the
/// calibration once, then converts, segments and measures. The alternative — an
/// online estimate that changes mid-run — would put a discontinuity in the position
/// series and corrupt exactly the derivative the app exists to compute.
///
/// ## Failure philosophy
///
/// Every stage can legitimately produce nothing, and none of them throws for that.
/// The pipeline distinguishes three outcomes that the UI must not conflate:
///
/// * [_AnalysisFailed] — the clip could not be read, or no scale could be
///   established. Actionable, and no numbers are reported.
/// * [AnalysisSucceeded] with zero reps — the run worked; this clip simply has no
///   repetition in it.
/// * [AnalysisSucceeded] with reps — real measurements, plus warnings when the
///   measurement was hard (low coverage, discarded glitches).
class LocalAnalysisPipeline implements AnalysisPipeline {
  LocalAnalysisPipeline({
    required VideoFrameSource frameSource,
    required PoseEstimator poseEstimator,
    required PlateDetector plateDetector,
    RepSegmenter segmenter = AmplitudeRepSegmenter.instance,
    RepMetricsCalculator metricsCalculator = const RepMetricsCalculator(),
  }) : _frameSource = frameSource,
       _poseEstimator = poseEstimator,
       _plateDetector = plateDetector,
       _segmenter = segmenter,
       _metricsCalculator = metricsCalculator;

  final VideoFrameSource _frameSource;
  final PoseEstimator _poseEstimator;
  final PlateDetector _plateDetector;
  final RepSegmenter _segmenter;
  final RepMetricsCalculator _metricsCalculator;

  @override
  String get backendName =>
      '${_poseEstimator.name} + ${_plateDetector.backendName}';

  @override
  bool get isAvailable => _frameSource.isAvailable && _poseEstimator.isReady;

  @override
  Stream<AnalysisProgress> analyse(AnalysisRequest request) async* {
    final stopwatch = Stopwatch()..start();
    final clip = request.clip;

    final profile = request.exercise == null
        ? AnalysisProfile.generic
        : AnalysisProfile.forExercise(request.exercise!);

    final plan = request.plan ??
        VideoSamplingPlan.forWindow(
          windowStart: clip.trimStart,
          windowEnd: clip.effectiveTrimEnd,
          sourceFrameRate: clip.effectiveFrameRate,
          sourceShortEdgePx: clip.shortEdgePx > 0 ? clip.shortEdgePx : null,
          maxShortEdgePx: MediaProcessing.maxAnalysisShortEdgePx,
        );

    if (plan.estimatedFrameCount <= 0) {
      yield const AnalysisFailed(
        'This clip is too short to analyse. Trim it to include at least one rep.',
      );
      return;
    }

    if (!_poseEstimator.isReady) {
      try {
        await _poseEstimator.initialize();
      } catch (error) {
        yield AnalysisFailed(
          PoseDetectionException(
            'The on-device pose model could not be loaded.',
            cause: error,
          ),
        );
        return;
      }
    }

    // The athlete's choice overrides the movement's default. A squat is plate-capable, but
    // if they know the detector will lock onto a green wall they can say "body only" and
    // get a measurement instead of a wrong one.
    final setup = request.setup;
    // A plate the athlete marked by hand overrides the movement default: they have stated
    // that this object is the load, which is true of a weighted dip and a belt-loaded
    // pull-up alike.
    final manualRegion = setup.tracksPlateManually ? setup.plateRegion : null;
    final usePlates =
        manualRegion != null ||
        (profile.usePlateDetection && setup.usePlateReference);

    final tracker = HybridTrackedPointStrategy(
      landmarks: profile.landmarkChain,
      preferPlate: usePlates,
      // The athlete verified the plate, so the false-positive gates would only get in
      // the way — see [HybridTrackedPointStrategy.trustedPlate].
      trustedPlate: manualRegion != null,
    );

    // The landmark-only reading of every frame.
    //
    // Kept alongside the tracked point because the hybrid tracker deliberately returns
    // one point per frame. If the plate wins and then turns out to be a stationary
    // object, the body reading is the only thing left to measure — and reconstructing it
    // would mean either re-decoding the video or re-running the pose model. Resolving the
    // landmarks twice is pure arithmetic on data already in hand.
    final bodyStrategy = profile.landmarkChain;

    // Seed the geometry from the *rotation-aware* display size. The coded size can be
    // landscape for a portrait recording (a 90° container flag is how phones do it), and
    // measuring against a landscape aspect silently mis-scales every vertical distance.
    final (displayWidth, displayHeight) = clip.displayDimensions;
    var geometry = displayWidth > 0 && displayHeight > 0
        ? FrameGeometry(width: displayWidth, height: displayHeight)
        : FrameGeometry.unknown;

    // The first real frame overrides both the seed and the stored metadata: FFmpeg
    // applies the rotation and any scale cap, so the decoded frame is the only ground
    // truth about the pixel grid the landmarks live in.
    var adoptedFrameGeometry = false;

    final evidence = <_FrameEvidence>[];

    // The search window for a hand-marked plate. It starts as the exact circle the athlete
    // drew and then follows the last detection, which is what turns "a plate is somewhere
    // in this clip" into "this plate is here, one frame later".
    var searchRegion = manualRegion;

    var frameIndex = 0;

    try {
      await for (final frame in _frameSource.frames(clip, plan)) {
        if (stopwatch.elapsed > AnalysisRun.timeout) {
          yield AnalysisFailed(
            VideoProcessingException(
              'Analysis took longer than ${AnalysisRun.timeout.inMinutes} '
              'minutes and was stopped.',
            ),
          );
          return;
        }

        if (!adoptedFrameGeometry && frame.hasDimensions) {
          geometry = FrameGeometry(width: frame.width, height: frame.height);
          adoptedFrameGeometry = true;
        }

        final pose = await _safePose(frame);
        final plate = await _safePlate(frame, usePlates, region: searchRegion);
        if (searchRegion != null) {
          searchRegion = _nextSearchRegion(searchRegion, plate);
        }

        final point = tracker.resolve(
          TrackingContext(
            frame: frame,
            geometry: geometry,
            pose: pose,
            plate: plate,
          ),
        );

        evidence.add(
          _FrameEvidence(
            frameIndex: frameIndex,
            timestamp: frame.timestamp,
            pose: pose,
            plate: plate,
            point: point,
            bodyPoint: usePlates
                ? bodyStrategy.resolve(
                    TrackingContext(
                      frame: frame,
                      geometry: geometry,
                      pose: pose,
                      plate: plate,
                    ),
                  )
                : point,
          ),
        );

        if (frameIndex % AnalysisRun.progressInterval == 0) {
          yield AnalysisFrameProcessed(
            frameIndex: frameIndex,
            timestamp: frame.timestamp,
            totalFrames: plan.estimatedFrameCount,
            pose: pose,
          );
        }

        frameIndex++;
      }
    } on AppException catch (error) {
      yield AnalysisFailed(error);
      return;
    } catch (error) {
      yield AnalysisFailed(
        VideoProcessingException('Frame decoding failed.', cause: error),
      );
      return;
    }

    if (evidence.isEmpty) {
      yield const AnalysisFailed(
        'No frames could be read from this clip. It may be damaged.',
      );
      return;
    }

    if (!geometry.isKnown) {
      yield const AnalysisFailed(
        'The video dimensions could not be determined, so positions cannot be '
        'measured.',
      );
      return;
    }

    // Scale is allowed to be a guess, but the body is not.
    //
    // Everything the app reports is a distance between tracked landmarks, so a clip where
    // the pose model found almost nothing has no measurement in it at all. Failing here
    // with filming advice is more useful than completing with zero reps, which reads as
    // "you did nothing" rather than "the camera was wrong".
    final poseCoverage = evidence
            .where((item) => item.point != null)
            .length /
        evidence.length;
    if (poseCoverage < _minimumPoseCoverageForAnalysis) {
      yield const AnalysisFailed(
        'LiftJudge could not find your body in this clip. Film from the side with '
        'your whole body in frame, then analyse again.',
      );
      return;
    }

    // Plate observations are collapsed once and reused by both calibration and the
    // confirmation UI, so the reference the athlete sees is the one that was measured.
    final plateCandidates = PlateReferenceBuilder.buildCandidates(
      <PlateObservation>[
        for (final item in evidence)
          if (item.plate != null)
            PlateObservation(plate: item.plate!, timestamp: item.timestamp),
      ],
      frameCount: evidence.length,
    );

    // How much of the clip the tracker actually measured from a plate. Needed before
    // calibration because a hand-marked plate has to be found in the footage for the run
    // to mean anything.
    final platePointCount = evidence
        .where((item) => item.point?.source == TrackedPointSource.plate)
        .length;
    final plateCoverage = evidence.isEmpty
        ? 0.0
        : platePointCount / evidence.length;

    // A marked plate that was not tracked is a failed run, not a body measurement.
    //
    // The athlete drew a circle around a specific object and said "this is the load".
    // Measuring a shoulder instead answers a different question, and it answers it with a
    // number that looks just as plausible — the worst kind of wrong.
    if (manualRegion != null &&
        plateCoverage < PlateGeometry.minimumManualPlateCoverage) {
      yield const AnalysisFailed(
        'LiftJudge could not keep track of the plate you marked. Draw the circle '
        'tightly around a plate that stays visible for the whole rep, then analyse '
        'again.',
      );
      return;
    }

    // A plate the athlete confirmed before the run wins over anything detected: they were
    // shown the frame and chose it, which is better evidence than a colour heuristic.
    final confirmedRadius = setup.hasConfirmedPlate
        ? setup.plateRadiusFraction
        : null;

    // The radius the scale is derived from, most trustworthy first: a plate the athlete
    // confirmed, a plate the detector found repeatedly, then the circle they drew.
    final plateRadius = !usePlates
        ? null
        : confirmedRadius ??
              (plateCandidates.isEmpty
                  ? null
                  : plateCandidates.first.radiusFraction) ??
              manualRegion?.radiusFraction;

    final plateScaleConfidence = confirmedRadius != null
        ? PlateGeometry.confidentDetectionScore
        : plateCandidates.isNotEmpty
        ? PlateGeometry.confidentDetectionScore *
              (0.6 + 0.4 * plateCandidates.first.presence.clamp(0.0, 1.0))
        : PlateGeometry.manualRegionScaleConfidence;

    final calibration = _plateCalibration(
          radiusFraction: plateRadius,
          diameterMeters: setup.plateDiameterMeters,
          confidence: plateScaleConfidence,
        ) ??
        _calibrate(
          evidence: evidence,
          geometry: geometry,
          athleteHeightMeters:
              request.athleteHeightMeters ?? BodyProportions.defaultHeightMeters,
          plateCandidates: plateCandidates,
          setup: setup,
        );

    final plateReference = confirmedRadius != null
        ? PlateReference(
            centerX: 0.5,
            centerY: 0.5,
            radiusFraction: confirmedRadius,
            presence: 1,
            confidence: PlateGeometry.confidentDetectionScore,
            timestamp: clip.trimStart,
            detectedFrames: evidence.length,
          )
        : plateCandidates.isNotEmpty
        ? plateCandidates.first
        : manualRegion == null
        ? null
        // The circle the athlete drew is itself a valid reference: it is a plate, and
        // they measured it by hand.
        : PlateReference(
            centerX: manualRegion.centerX,
            centerY: manualRegion.centerY,
            radiusFraction: manualRegion.radiusFraction,
            presence: plateCoverage,
            confidence: PlateGeometry.manualRegionScaleConfidence,
            timestamp: clip.trimStart,
            detectedFrames: platePointCount,
          );

    // Commit to one source for the whole clip.
    //
    // The hybrid tracker tags each point, and the signal builder used to split the series
    // wherever the tag changed. That is correct for avoiding a fake jump, but in practice a
    // plate that is detected in two frames out of three makes the series alternate
    // plate -> shoulder -> plate, cutting it into slivers too short to hold a rep. The
    // result was "a clean rep detected as zero reps".
    //
    // Deciding once, from the evidence, removes that failure entirely: a clip is measured
    // from the plate or from the body, never from an interleaving of both.
    //
    // A marked plate skips the decision: it is the only source, because that is what
    // marking it meant.
    //
    // A detected plate additionally has to *move*. A plate rides the load, so it travels
    // during a set; a stationary saturated object (a blue mat, a kettlebell on the floor)
    // survives the colour and shape checks yet cannot be the bar. Without this gate such
    // an object becomes the velocity source and reports a flat line — or, worse, a noisy
    // one — instead of the athlete.
    final plateMoves = manualRegion != null ||
        _plateTravelFraction(evidence, geometry) >=
            PlateGeometry.minimumPlateTravelFraction;

    final usePlateSignal =
        manualRegion != null ||
        (usePlates &&
            plateCandidates.isNotEmpty &&
            plateMoves &&
            platePointCount >=
                evidence.length * _minimumPlateCoverageForSignal);

    // Plates are enabled but the detected object is not a usable plate (missing, static,
    // or tracked in too few frames). Measuring it would report a flat line or splice
    // different sources together; measure the body instead, in one pass.
    final measureBodyOnly =
        usePlates && manualRegion == null && !usePlateSignal;

    final result = _measure(
      clip: clip,
      profile: profile,
      plan: plan,
      geometry: geometry,
      calibration: calibration,
      evidence: evidence,
      elapsed: stopwatch.elapsed,
      dipStandard: request.dipDepthStandard,
      targetRomMeters: request.exercise?.expectedRomMeters,
      plateReference: plateReference,
      plateCandidates: plateCandidates,
      preferredSource: usePlateSignal ? TrackedPointSource.plate : null,
      bodyOnly: measureBodyOnly,
    );

    // A plate that does not move is not this rep.
    //
    // Committing to the plate is what stops the series fragmenting, but it also means a
    // wrong detection — a knee, a bottle, a logo — produces a flat line and therefore
    // zero reps, which reads to the athlete as "a good rep judged as nothing". Plate
    // evidence is only useful if it moves, so when it does not, the body series is
    // measured instead. That is a second pass over data already in memory: no frames are
    // re-decoded and no model runs again.
    //
    // Not done for a marked plate: the athlete already rejected the body as the source,
    // and silently measuring it would undo their choice.
    final measured = result.isEmpty && usePlateSignal && manualRegion == null
        ? _measure(
            clip: clip,
            profile: profile,
            plan: plan,
            geometry: geometry,
            calibration: calibration,
            evidence: evidence,
            elapsed: stopwatch.elapsed,
            dipStandard: request.dipDepthStandard,
            targetRomMeters: request.exercise?.expectedRomMeters,
            plateReference: plateReference,
            plateCandidates: plateCandidates,
            bodyOnly: true,
          )
        : result;

    // A tracked plate with no rep in it is a framing problem, and saying so is more
    // useful than an empty result that looks like the app ignored the set.
    if (measured.isEmpty && manualRegion != null) {
      yield const AnalysisFailed(
        'LiftJudge followed the plate you marked but could not find a rep in it. '
        'Check that the circle covers the plate through the whole movement, then '
        'analyse again.',
      );
      return;
    }

    if (measured.isEmpty) {
      yield AnalysisCompleted(
        frameCount: evidence.length,
        elapsed: stopwatch.elapsed,
      );
      return;
    }

    yield AnalysisSucceeded(measured);
  }

  // ---------------------------------------------------------------------------
  // Phase 1 helpers
  // ---------------------------------------------------------------------------

  Future<PoseFrame?> _safePose(VideoFrame frame) async {
    try {
      return await _poseEstimator.detect(frame);
    } catch (_) {
      // One bad frame must not abort the clip: occlusion and model warm-up both
      // produce transient failures, and the segmenter is designed to skip gaps.
      return null;
    }
  }

  Future<PlateDetection?> _safePlate(
    VideoFrame frame,
    bool enabled, {
    PlateRegion? region,
  }) async {
    if (!enabled || !_plateDetector.isAvailable) {
      return null;
    }
    try {
      return await _plateDetector.detect(frame, region: region);
    } catch (_) {
      return null;
    }
  }

  /// Advances the search window one frame.
  ///
  /// On a hit the window re-centres on the plate at
  /// [PlateGeometry.plateSearchGateFactor] times its radius. On a miss it grows, because a
  /// frozen window would never recover a plate that left it during a fast concentric — and
  /// a window that grows without a limit would eventually contain the arm the athlete was
  /// trying to exclude.
  static PlateRegion _nextSearchRegion(
    PlateRegion current,
    PlateDetection? plate,
  ) {
    if (plate == null) {
      return current.withRadius(
        current.radiusFraction * PlateGeometry.lostPlateGateGrowthFactor,
      );
    }
    return PlateRegion(
      centerX: plate.centerX,
      centerY: plate.centerY,
      radiusFraction: (plate.radiusFraction *
              PlateGeometry.plateSearchGateFactor)
          .clamp(
            PlateGeometry.minimumRadiusFraction,
            PlateGeometry.maximumSearchRadiusFraction,
          ),
    );
  }

  // ---------------------------------------------------------------------------
  // Phase 2: calibration
  // ---------------------------------------------------------------------------

  /// Derives the best available scale from the collected evidence.
  ///
  /// ## A plate wins outright whenever it is usable
  ///
  /// This is deliberately not a confidence contest. A plate is a known physical object,
  /// so its scale is exact apart from detection noise; a body-height estimate also
  /// depends on the athlete's declared height and on the pose model seeing their whole
  /// body — which is routinely false when the clip is framed tightly. Letting a confident
  /// body estimate outvote a real plate is how every velocity ends up a few percent wrong
  /// for no visible reason.
  ///
  /// The body candidates only compete with each other, and only when no plate was found.
  /// Builds a plate-based calibration for the plate size the athlete is using.
  ///
  /// Kept separate from [_calibrate] because the diameter belongs to the athlete's
  /// session, not to the detection: a 250 mm change plate treated as a 450 mm competition
  /// plate reports every velocity 1.8x too high while looking entirely plausible.
  ScaleCalibration? _plateCalibration({
    required double? radiusFraction,
    required double diameterMeters,
    required double confidence,
  }) {
    final radius = radiusFraction;
    if (radius == null || radius <= 0 || diameterMeters <= 0) {
      return null;
    }

    final scale = PlateReferenceBuilder.confirmedMetersPerShortEdge(
      reference: PlateReference(
        centerX: 0.5,
        centerY: 0.5,
        radiusFraction: radius,
        presence: 1,
        confidence: confidence,
        timestamp: Duration.zero,
        detectedFrames: 0,
      ),
      diameterMeters: diameterMeters,
    );
    if (scale == null) {
      return null;
    }

    return ScaleCalibration(
      metersPerShortEdge: scale,
      source: ScaleSource.plate,
      confidence: confidence.clamp(0.0, 1.0),
    );
  }

  ScaleCalibration _calibrate({
    required List<_FrameEvidence> evidence,
    required FrameGeometry geometry,
    required double athleteHeightMeters,
    required List<PlateReference> plateCandidates,
    required AnalysisSetup setup,
  }) {
    final height = athleteHeightMeters.clamp(
      BodyProportions.minimumHeightMeters,
      BodyProportions.maximumHeightMeters,
    );

    // A plate wins outright when one was found and plates are allowed.
    //
    // Deliberately not a confidence contest against body height: a plate is a known
    // physical object, so its scale is exact apart from detection noise, while a
    // body-height estimate also depends on a declared height and on the pose model seeing a
    // whole body — which a tight crop routinely defeats.
    if (setup.usePlateReference && plateCandidates.isNotEmpty) {
      final best = plateCandidates.first;
      final plate = _plateCalibration(
        radiusFraction: best.radiusFraction,
        diameterMeters: setup.plateDiameterMeters,
        confidence: PlateGeometry.confidentDetectionScore *
            (0.6 + 0.4 * best.presence.clamp(0.0, 1.0)),
      );
      if (plate != null && plate.isUsable) {
        return plate;
      }
    }

    final body = ScaleCalibration.best(<ScaleCalibration>[
      _bodyHeightCalibration(evidence, geometry, height),
      _torsoCalibration(evidence, geometry, height),
    ]);
    if (body.isUsable) {
      return body;
    }

    // Nothing measurable. Produce an approximate scale instead of refusing to analyse.
    //
    // Failing here was the reason a squat clip sometimes produced *nothing at all*: one
    // missed plate plus an athlete whose height was not set meant no scale, and no scale
    // meant no result. An approximate result the athlete can correct is strictly more
    // useful than an error screen, provided the approximation is labelled.
    return ScaleCalibration.assumed(
      metersPerShortEdge: _assumedScale(height),
    );
  }

  /// A plausible frame span for an uncalibrated clip.
  ///
  /// Uses the athlete's height when known — a full-body shot has to fit them plus a
  /// margin — and the documented default otherwise.
  static double _assumedScale(double athleteHeightMeters) {
    final framed = athleteHeightMeters * _framingHeadroomFactor;
    return framed.clamp(
      PlateGeometry.assumedMetersPerShortEdge * 0.6,
      PlateGeometry.assumedMetersPerShortEdge * 1.6,
    );
  }

  /// Scale from the athlete's full standing height in frame.
  ///
  /// Requires a frame where both the head and the feet are visible. Uses the 90th
  /// percentile of the measured heights rather than the maximum, so one
  /// misdetected ankle cannot inflate the scale.
  ScaleCalibration _bodyHeightCalibration(
    List<_FrameEvidence> evidence,
    FrameGeometry geometry,
    double athleteHeightMeters,
  ) {
    final fractions = <double>[];

    for (final item in evidence) {
      final pose = item.pose;
      if (pose == null) {
        continue;
      }

      final head = _lowest(pose, _headLandmarks);
      final feet = _highest(pose, _footLandmarks);
      if (head == null || feet == null) {
        continue;
      }

      final span = (feet.y - head.y).abs();
      if (span <= 0) {
        continue;
      }
      fractions.add(geometry.vertical(span));
    }

    if (fractions.length < LandmarkTracking.minimumFramesForSignal) {
      return ScaleCalibration.none;
    }

    fractions.sort();
    final robust = _percentile(fractions, 0.9);

    // Nose-to-ankle is shorter than standing height. Dividing by the ratio converts
    // the measured span into an equivalent full-height span; skipping this inflates
    // every velocity by ~7%.
    return ScaleCalibration.fromBodyHeight(
      heightFraction: robust / BodyProportions.noseToAnkleRatio,
      athleteHeightMeters: athleteHeightMeters,
    );
  }

  /// Scale from a measured torso, using the anthropometric ratio.
  ///
  /// The fallback that saves a close-up dip or a squat whose feet leave the frame:
  /// the torso is the largest segment that reliably stays visible.
  ScaleCalibration _torsoCalibration(
    List<_FrameEvidence> evidence,
    FrameGeometry geometry,
    double athleteHeightMeters,
  ) {
    final fractions = <double>[];

    for (final item in evidence) {
      final pose = item.pose;
      if (pose == null) {
        continue;
      }

      final shoulders = _midpoint(
        pose,
        JointNames.leftShoulder,
        JointNames.rightShoulder,
      );
      final hips = _midpoint(pose, JointNames.leftHip, JointNames.rightHip);
      if (shoulders == null || hips == null) {
        continue;
      }

      final span = (hips.y - shoulders.y).abs();
      if (span <= 0) {
        continue;
      }
      fractions.add(geometry.vertical(span));
    }

    if (fractions.length < LandmarkTracking.minimumFramesForSignal) {
      return ScaleCalibration.none;
    }

    fractions.sort();
    // Standing is the longest the torso gets, so the upper percentile approximates
    // the un-crouched length even in a clip that is mostly squatting.
    final robust = _percentile(fractions, 0.9);

    return ScaleCalibration.fromTorso(
      torsoFraction: robust,
      athleteHeightMeters: athleteHeightMeters,
    );
  }

  // ---------------------------------------------------------------------------
  // Phase 2: measurement
  // ---------------------------------------------------------------------------

  AnalysisResult _measure({
    required VideoClip clip,
    required AnalysisProfile profile,
    required VideoSamplingPlan plan,
    required FrameGeometry geometry,
    required ScaleCalibration calibration,
    required List<_FrameEvidence> evidence,
    required Duration elapsed,
    required DipDepthStandard dipStandard,
    double? targetRomMeters,
    PlateReference? plateReference,
    List<PlateReference> plateCandidates = const <PlateReference>[],
    TrackedPointSource? preferredSource,
    bool bodyOnly = false,
  }) {
    final builder = SignalSampleBuilder(
      geometry: geometry,
      calibration: calibration,
    );

    final samples = <SignalSample>[];
    for (final item in evidence) {
      // `bodyOnly` is the "the plate did not move" retry: the same frames, read from the
      // landmarks instead of the plate.
      final point = bodyOnly ? item.bodyPoint : item.point;
      if (point == null) {
        continue;
      }
      // One source per clip: mixing a plate point with a shoulder point injects a fake
      // displacement, and alternating between them slices the series too finely to hold a
      // rep. When the plate is the chosen source, body points are dropped (and the reverse
      // is not needed, because a plate-less run has no plate points at all).
      if (preferredSource != null && point.source != preferredSource) {
        continue;
      }
      final sample = builder.build(
        point: point,
        frameIndex: item.frameIndex,
        timestamp: item.timestamp,
      );
      if (sample != null) {
        samples.add(sample);
      }
    }

    final signal = TrackingSignal.build(
      samples: samples,
      geometry: geometry,
      calibration: calibration,
    );

    if (signal == null) {
      return _emptyResult(
        clip: clip,
        profile: profile,
        calibration: calibration,
        plan: plan,
        geometry: geometry,
        elapsed: elapsed,
        processedFrames: evidence.length,
      );
    }

    final posesByFrame = <int, PoseFrame>{
      for (final item in evidence)
        if (item.pose != null) item.frameIndex: item.pose!,
    };

    final judge = depthJudgeFor(
      profile.depthRule,
      dipStandard: dipStandard,
    );

    // Per-frame pose evidence is collapsed once, independent of which point was
    // tracked: the skeleton overlay and the joint-angle charts need the body even
    // when the velocity came from a plate.
    final poseTrack = PoseTrackBuilder.build(
      poses: <PoseFrame>[
        for (final item in evidence)
          if (item.pose != null) item.pose!,
      ],
      geometry: geometry,
      trimStart: clip.trimStart,
    );

    // One motion series for the charts: the longest usable run is the one that
    // produced the set, and a chart split across runs would have false gaps.
    SignalRun? primaryRun;
    for (final run in signal.analysableRuns) {
      if (primaryRun == null || run.length > primaryRun.length) {
        primaryRun = run;
      }
    }
    final motionSeries = primaryRun == null
        ? const <MotionSample>[]
        : MotionSeriesBuilder.build(
            run: primaryRun,
            trimStart: clip.trimStart,
          );

    final drafts = <_RepDraft>[];
    var discarded = 0;

    for (final run in signal.analysableRuns) {
      final segments = _segmenter.segment(
        run,
        minimumAmplitudeMeters: profile.minimumAmplitudeMeters,
      );
      if (segments.isEmpty) {
        continue;
      }

      final analysis = _metricsCalculator.compute(run: run, segments: segments);
      discarded += analysis.discardedReps;

      for (final repAnalysis in analysis.repAnalyses) {
        final segment = repAnalysis.segment;
        final depthFrame = profile.judgeDepthAtLockout
            ? segment.endIndex
            : segment.bottomIndex;
        final frameIndex = _frameIndexAt(run, depthFrame);
        final pose = frameIndex == null ? null : posesByFrame[frameIndex];

        final judgement = pose == null
            ? DepthJudgement.unknown(profile.depthRule)
            : judge.judge(
                bottomPose: pose,
                geometry: geometry,
                scaleMetersPerShortEdge: calibration.metersPerShortEdge,
              );

        drafts.add(
          _RepDraft(
            metrics: repAnalysis.metrics,
            depth: judgement,
            startOffset: _offset(
              clip,
              run.samples[segment.startIndex].timestamp,
            ),
            endOffset: _offset(clip, run.samples[segment.endIndex].timestamp),
            barPath: repAnalysis.path,
            trackingConfidence: _meanConfidence(
              run,
              segment.startIndex,
              segment.endIndex,
            ),
            angles: _angleSummary(
              run: run,
              segment: segment,
              posesByFrame: posesByFrame,
              geometry: geometry,
            ),
          ),
        );
      }
    }

    // Score only after every rep is known: tempo consistency is relative to the
    // set's median, so it cannot be computed one rep at a time.
    final qualities = RepScorer.score(
      <RepScoreInput>[
        for (final draft in drafts)
          RepScoreInput(
            romMeters: draft.metrics.romMeters,
            concentricDuration: draft.metrics.concentricDuration,
            eccentricDuration: draft.metrics.eccentricDuration,
            trackingConfidence: draft.trackingConfidence,
            angles: draft.angles,
          ),
      ],
      targetRomMeters: targetRomMeters,
    );

    final reps = <Rep>[
      for (var index = 0; index < drafts.length; index++)
        Rep(
          index: index,
          metrics: drafts[index].metrics,
          depth: drafts[index].depth,
          startOffset: drafts[index].startOffset,
          endOffset: drafts[index].endOffset,
          barPath: drafts[index].barPath,
          quality: index < qualities.length ? qualities[index] : null,
        ),
    ];

    return AnalysisResult(
      clip: clip,
      profile: profile,
      reps: reps,
      metrics: Metrics.aggregate(reps.map((rep) => rep.metrics)),
      calibration: calibration,
      trackedSource: signal.dominantSource,
      coverage: signal.coverage,
      frameRate: plan.effectiveFrameRate,
      discardedReps: discarded,
      processedFrames: evidence.length,
      elapsed: elapsed,
      backendName: backendName,
      plateReference: plateReference,
      plateCandidates: plateCandidates,
      poseTrack: poseTrack,
      motionSeries: motionSeries,
    );
  }

  AnalysisResult _emptyResult({
    required VideoClip clip,
    required AnalysisProfile profile,
    required ScaleCalibration calibration,
    required VideoSamplingPlan plan,
    required FrameGeometry geometry,
    required Duration elapsed,
    required int processedFrames,
  }) {
    return AnalysisResult(
      clip: clip,
      profile: profile,
      reps: const <Rep>[],
      metrics: Metrics.empty,
      calibration: calibration,
      trackedSource: null,
      coverage: 0,
      frameRate: plan.effectiveFrameRate,
      discardedReps: 0,
      processedFrames: processedFrames,
      elapsed: elapsed,
      backendName: backendName,
    );
  }

  /// Maps a run-local index to the source frame index.
  static int? _frameIndexAt(SignalRun run, int runIndex) {
    if (runIndex < 0 || runIndex >= run.samples.length) {
      return null;
    }
    return run.samples[runIndex].frameIndex;
  }

  /// How far the detected plate travels across the clip, in short-edge units.
  ///
  /// Used to tell a real plate (which rides the load and therefore moves) from a
  /// stationary saturated object that survives the colour and shape checks. Returns 0
  /// when fewer than two detections exist, so a one-frame coincidence never qualifies.
  static double _plateTravelFraction(
    List<_FrameEvidence> evidence,
    FrameGeometry geometry,
  ) {
    var minX = double.infinity;
    var maxX = double.negativeInfinity;
    var minY = double.infinity;
    var maxY = double.negativeInfinity;
    var count = 0;

    for (final item in evidence) {
      final plate = item.plate;
      if (plate == null) {
        continue;
      }
      count++;
      if (plate.centerX < minX) minX = plate.centerX;
      if (plate.centerX > maxX) maxX = plate.centerX;
      if (plate.centerY < minY) minY = plate.centerY;
      if (plate.centerY > maxY) maxY = plate.centerY;
    }

    if (count < 2) {
      return 0;
    }

    final dx = geometry.horizontal(maxX) - geometry.horizontal(minX);
    final dy = geometry.vertical(maxY) - geometry.vertical(minY);
    return dx > dy ? dx : dy;
  }

  /// Mean tracked-point confidence across one rep.
  ///
  /// This is the per-rep coverage term of the quality score: a rep measured while
  /// the pose model was barely holding on should not earn the same score as one
  /// measured cleanly, even if its velocity happens to look plausible.
  static double _meanConfidence(SignalRun run, int fromIndex, int toIndex) {
    var total = 0.0;
    var count = 0;
    for (var index = fromIndex;
        index <= toIndex && index < run.samples.length;
        index++) {
      total += run.samples[index].confidence;
      count++;
    }
    return count == 0 ? 0 : total / count;
  }

  /// Min/max joint angles across one rep.
  ///
  /// Computed from the pose of every frame inside the segment, so the numbers
  /// describe the same movement the velocity was measured from. Missing angles
  /// stay `null` rather than being filled with zero.
  static JointAngleSummary _angleSummary({
    required SignalRun run,
    required RepSegment segment,
    required Map<int, PoseFrame> posesByFrame,
    required FrameGeometry geometry,
  }) {
    double? minKnee;
    double? maxKnee;
    double? minElbow;
    double? maxElbow;
    double? minHip;
    double? maxHip;
    var torsoTotal = 0.0;
    var torsoCount = 0;

    for (var index = segment.startIndex;
        index <= segment.endIndex && index < run.samples.length;
        index++) {
      final pose = posesByFrame[run.samples[index].frameIndex];
      if (pose == null) {
        continue;
      }
      final angles = JointAngleCalculator.compute(
        pose: pose,
        geometry: geometry,
      );

      final knee = angles.knee;
      if (knee != null) {
        minKnee = minKnee == null || knee < minKnee ? knee : minKnee;
        maxKnee = maxKnee == null || knee > maxKnee ? knee : maxKnee;
      }
      final elbow = angles.elbow;
      if (elbow != null) {
        minElbow = minElbow == null || elbow < minElbow ? elbow : minElbow;
        maxElbow = maxElbow == null || elbow > maxElbow ? elbow : maxElbow;
      }
      final hip = angles.hip;
      if (hip != null) {
        minHip = minHip == null || hip < minHip ? hip : minHip;
        maxHip = maxHip == null || hip > maxHip ? hip : maxHip;
      }
      final torso = angles.torso;
      if (torso != null) {
        torsoTotal += torso;
        torsoCount++;
      }
    }

    return JointAngleSummary(
      minKnee: minKnee,
      maxKnee: maxKnee,
      minElbow: minElbow,
      maxElbow: maxElbow,
      minHip: minHip,
      maxHip: maxHip,
      meanTorso: torsoCount == 0 ? null : torsoTotal / torsoCount,
    );
  }

  /// Share of frames that must contain a plate point before the clip is measured from the
  /// plate rather than the body.
  ///
  /// Half is deliberately generous: below that the plate signal has holes large enough to
  /// lose a rep, and the body landmarks are the better bet.
  static const double _minimumPlateCoverageForSignal = 0.5;

  /// Fraction of frames that must contain a tracked point for a measurement to exist.
  ///
  /// Well below the plate-coverage bar: intermittent occlusion is normal and the
  /// segmenter bridges gaps, but under a quarter of the clip is not a measurement.
  static const double _minimumPoseCoverageForAnalysis = 0.25;

  /// How much room a full-body shot leaves above and below the athlete.
  ///
  /// 1.25 means the frame's short edge spans 125% of their height, which is what a framing
  /// that keeps head and feet visible at a comfortable distance actually looks like.
  static const double _framingHeadroomFactor = 1.25;

  /// Offsets are stored relative to the start of the trimmed region, matching the
  /// player's timeline.
  static Duration _offset(VideoClip clip, Duration timestamp) {
    final offset = timestamp - clip.trimStart;
    return offset.isNegative ? Duration.zero : offset;
  }

  static const List<String> _headLandmarks = <String>[
    JointNames.nose,
    JointNames.leftEar,
    JointNames.rightEar,
    JointNames.leftEye,
    JointNames.rightEye,
  ];

  static const List<String> _footLandmarks = <String>[
    JointNames.leftAnkle,
    JointNames.rightAnkle,
    JointNames.leftHeel,
    JointNames.rightHeel,
    JointNames.leftFootIndex,
    JointNames.rightFootIndex,
  ];

  /// The lowest (largest y) reliable landmark in a group.
  static Joint? _lowest(PoseFrame pose, List<String> names) {
    Joint? best;
    for (final name in names) {
      final joint = pose.jointNamed(name);
      if (joint == null || !joint.isReliable) {
        continue;
      }
      if (best == null || joint.y > best.y) {
        best = joint;
      }
    }
    return best;
  }

  /// The highest (smallest y) reliable landmark in a group.
  static Joint? _highest(PoseFrame pose, List<String> names) {
    Joint? best;
    for (final name in names) {
      final joint = pose.jointNamed(name);
      if (joint == null || !joint.isReliable) {
        continue;
      }
      if (best == null || joint.y < best.y) {
        best = joint;
      }
    }
    return best;
  }

  /// Midpoint of two landmarks, tolerating one missing side.
  static ({double x, double y})? _midpoint(
    PoseFrame pose,
    String leftName,
    String rightName,
  ) {
    final rawLeft = pose.jointNamed(leftName);
    final rawRight = pose.jointNamed(rightName);

    final left =
        rawLeft != null && rawLeft.confidence >= LandmarkTracking.minimumLikelihood
            ? rawLeft
            : null;
    final right =
        rawRight != null && rawRight.confidence >= LandmarkTracking.minimumLikelihood
            ? rawRight
            : null;

    if (left == null && right == null) {
      return null;
    }
    if (left != null && right != null) {
      return (x: (left.x + right.x) / 2, y: (left.y + right.y) / 2);
    }
    final single = (left ?? right)!;
    return (x: single.x, y: single.y);
  }

  /// Value at a percentile of a sorted list.
  static double _percentile(List<double> sorted, double fraction) {
    if (sorted.isEmpty) {
      return 0;
    }
    final index = ((sorted.length - 1) * fraction).round();
    return sorted[index.clamp(0, sorted.length - 1)];
  }
}

/// One frame's accumulated evidence, kept until calibration is known.
class _FrameEvidence {
  const _FrameEvidence({
    required this.frameIndex,
    required this.timestamp,
    required this.pose,
    required this.plate,
    required this.point,
    required this.bodyPoint,
  });

  final int frameIndex;
  final Duration timestamp;
  final PoseFrame? pose;
  final PlateDetection? plate;

  /// The point the hybrid tracker chose, which may come from a plate.
  final TrackedPoint? point;

  /// The landmark-only reading of the same frame, used when the plate turns out to be
  /// stationary and cannot measure a rep.
  final TrackedPoint? bodyPoint;
}

/// A measured rep before it is scored and made immutable.
///
/// Scoring needs every rep at once (tempo consistency is relative to the set's
/// median), so the loop first collects these drafts and only then produces [Rep]s.
class _RepDraft {
  const _RepDraft({
    required this.metrics,
    required this.depth,
    required this.startOffset,
    required this.endOffset,
    required this.barPath,
    required this.trackingConfidence,
    required this.angles,
  });

  final Metrics metrics;
  final DepthJudgement depth;
  final Duration startOffset;
  final Duration endOffset;
  final List<BarPathPoint> barPath;
  final double trackingConfidence;
  final JointAngleSummary angles;
}
