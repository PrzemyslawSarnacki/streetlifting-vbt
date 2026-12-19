import 'dart:async';
import 'dart:collection';
import 'dart:math' as math;
import 'dart:typed_data';

import '../../../../core/constants/analysis_constants.dart';
import '../../../../core/constants/tracking_constants.dart';
import '../../../../core/error/app_exception.dart';
import '../../../../domain/entities/depth_standard.dart';
import '../../../../domain/entities/exercise.dart';
import '../../../../domain/entities/metrics.dart';
import '../../../../domain/entities/rep.dart';
import '../../../../domain/entities/rep_quality.dart';
import '../../../../domain/entities/video_clip.dart';
import '../../domain/analysis/analysis_pipeline.dart';
import '../../domain/analysis/analysis_profile.dart';
import '../../domain/analysis/analysis_setup.dart';
import '../../domain/analysis/plate_reference.dart';
import '../../domain/analysis/plate_track.dart';
import '../../domain/analysis/analysis_result.dart';
import '../../domain/analysis/arm_outline.dart';
import '../../domain/analysis/body_side.dart';
import '../../domain/analysis/camera_angle.dart';
import '../../domain/analysis/camera_motion.dart';
import '../../domain/analysis/depth_judge.dart';
import '../../domain/analysis/frame_evidence_cache.dart';
import '../../domain/analysis/rep_judge.dart';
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
import '../../domain/person_segmenter.dart';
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
/// The frame of [clip] at [at] (file time) as a JPEG, or `null` when it cannot be read.
typedef StillReader = Future<Uint8List?> Function(VideoClip clip, Duration at);

class LocalAnalysisPipeline implements AnalysisPipeline {
  LocalAnalysisPipeline({
    required VideoFrameSource frameSource,
    required PoseEstimator poseEstimator,
    required PlateDetector plateDetector,
    RepSegmenter segmenter = AmplitudeRepSegmenter.instance,
    RepMetricsCalculator metricsCalculator = const RepMetricsCalculator(),
    PersonSegmenter? personSegmenter,
    StillReader? stillAt,
    this.timeout = AnalysisRun.timeout,
  }) : _frameSource = frameSource,
       _personSegmenter = personSegmenter,
       _stillAt = stillAt,
       _poseEstimator = poseEstimator,
       _plateDetector = plateDetector,
       _segmenter = segmenter,
       _metricsCalculator = metricsCalculator;

  final VideoFrameSource _frameSource;
  final PoseEstimator _poseEstimator;
  final PlateDetector _plateDetector;
  final RepSegmenter _segmenter;
  final RepMetricsCalculator _metricsCalculator;

  /// With [_stillAt], judges a dip on the athlete's outline; see [_onOutline].
  final PersonSegmenter? _personSegmenter;
  final StillReader? _stillAt;

  /// How long one analysis may run before it is stopped.
  final Duration timeout;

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

    final plan =
        request.plan ??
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

    final raw = <_RawFrame>[];
    final camera = CameraMotionEstimator();
    final pending = Queue<(Duration, PoseFrame?, Future<PlateScan>, bool)>();
    // Frames in [pending] whose rim search is still running; frames reused from an
    // earlier pass do not count, or they would leave cores idle.
    var searching = 0;
    final seen = request.evidence?.clipId == clip.id ? request.evidence : null;
    seen?.reused = 0;
    Future<void> collectOldest() async {
      final (timestamp, pose, scanning, searched) = pending.removeFirst();
      final scan = await scanning;
      if (searched) {
        searching--;
      }
      final fingerprint = scan.fingerprint;
      if (seen != null && fingerprint != null) {
        seen.store(
          fingerprint,
          CachedFrame(
            pose: pose,
            candidates: scan.candidates,
            searchedForPlates: usePlates,
          ),
        );
      }
      raw.add(
        _RawFrame(
          timestamp: timestamp,
          pose: pose,
          candidates: scan.candidates,
          camera: camera.add(scan.thumbnail),
        ),
      );
    }

    var frameIndex = 0;

    try {
      await for (final frame in _frameSource.frames(clip, plan)) {
        if (stopwatch.elapsed > timeout) {
          yield AnalysisFailed(
            VideoProcessingException(
              'Analysis took longer than ${timeout.inMinutes} '
              'minutes and was stopped.',
            ),
          );
          return;
        }

        if (!adoptedFrameGeometry && frame.hasDimensions) {
          geometry = FrameGeometry(width: frame.width, height: frame.height);
          adoptedFrameGeometry = true;
        }

        // A frame an earlier pass already looked at needs neither the pose model nor the
        // rim search, only its thumbnail for the camera-motion estimate.
        final known = seen == null || seen.isEmpty
            ? null
            : await _known(frame, seen, usePlates);

        // Pose runs natively and in order; the rim search runs a few frames behind it on
        // other cores.
        final PoseFrame? pose;
        if (known != null) {
          pose = known.pose;
          pending.add((
            frame.timestamp,
            pose,
            Future<PlateScan>.value(known.scan),
            false,
          ));
        } else {
          final scanning = _safeScan(
            frame,
            usePlates,
            fingerprint: seen != null,
          );
          searching++;
          pose = await _safePose(frame);
          pending.add((frame.timestamp, pose, scanning, true));
        }
        while (searching >= AnalysisRun.parallelPlateScans) {
          await collectOldest();
        }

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

    while (pending.isNotEmpty) {
      await collectOldest();
    }

    if (raw.isEmpty) {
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

    // Which circle is the plate? Asked once, with the whole clip in view.
    final tracks = usePlates
        ? PlateTrackBuilder.candidates(
            <PlateTrackFrame>[
              for (final frame in raw)
                PlateTrackFrame(
                  timestamp: frame.timestamp,
                  candidates: frame.candidates,
                  camera: frame.camera,
                ),
            ],
            geometry: geometry,
            region: manualRegion,
          )
        : const <PlateTrack>[];
    final track = _chooseTrack(tracks, setup);

    // A marked plate that was not tracked is a failed run, not a body measurement.
    //
    // The athlete drew a circle around a specific object and said "this is the load".
    // Measuring a shoulder instead answers a different question, and it answers it with a
    // number that looks just as plausible — the worst kind of wrong.
    if (manualRegion != null &&
        (track == null ||
            track.coverage < PlateGeometry.minimumManualPlateCoverage)) {
      yield const AnalysisFailed(
        'LiftJudge could not keep track of the plate you marked. Draw the circle '
        'tightly around a plate that stays visible for the whole rep, then analyse '
        'again.',
      );
      return;
    }

    // From here on only the side of the body the camera can see exists; see
    // [BodySideSelector] for why the other one is worse than missing.
    final side = BodySideSelector.select(<PoseFrame>[
      for (final frame in raw) ?frame.pose,
    ]);
    final evidence = <_FrameEvidence>[
      for (var i = 0; i < raw.length; i++)
        _evidence(
          index: i,
          frame: raw[i],
          side: side,
          plate: track?.detections[i],
          geometry: geometry,
          bodyStrategy: bodyStrategy,
        ),
    ];

    // Scale is allowed to be a guess, but the thing being measured is not.
    //
    // With neither a plate nor a body there is no measurement in the clip at all. Failing
    // here with filming advice is more useful than completing with zero reps, which reads
    // as "you did nothing" rather than "the camera was wrong".
    final poseCoverage =
        evidence.where((item) => item.bodyPoint != null).length /
        evidence.length;
    if (track == null && poseCoverage < _minimumPoseCoverageForAnalysis) {
      yield const AnalysisFailed(
        'LiftJudge could not find your body in this clip. Film from the side with '
        'your whole body in frame, then analyse again.',
      );
      return;
    }

    final timestamps = <Duration>[for (final frame in raw) frame.timestamp];
    final plateCandidates = <PlateReference>[
      if (track != null)
        PlateReferenceBuilder.fromTrack(track, timestamps: timestamps),
      for (final other in tracks)
        if (!identical(other, track))
          PlateReferenceBuilder.fromTrack(other, timestamps: timestamps),
    ].take(PlateGeometry.maximumReferenceCandidates).toList();
    final plateReference = plateCandidates.isEmpty
        ? null
        : plateCandidates.first;

    final calibration =
        (track == null ? null : _plateCalibration(track, setup)) ??
        _calibrate(
          evidence: evidence,
          geometry: geometry,
          athleteHeightMeters:
              request.athleteHeightMeters ??
              BodyProportions.defaultHeightMeters,
          movement: profile.movement,
        );

    AnalysisResult measure({required bool usePlate}) => _measure(
      clip: clip,
      profile: profile,
      plan: plan,
      geometry: geometry,
      calibration: calibration,
      evidence: evidence,
      rawPoses: <PoseFrame>[for (final frame in raw) ?frame.pose],
      elapsed: stopwatch.elapsed,
      dipStandard: request.dipDepthStandard,
      targetRomMeters: request.exercise?.expectedRomMeters,
      plateReference: plateReference,
      plateCandidates: plateCandidates,
      usePlate: usePlate,
      // On a bench press the plate and rack hide most of the body, and a marked plate
      // means "measure this and nothing else".
      fillGapsFromBody:
          manualRegion == null &&
          profile.movement != MovementPattern.benchPress,
    );

    final result = measure(usePlate: track != null);
    // The plate moved but held no rep. The body is the second opinion: a measurement over
    // data already in memory, with no frame decoded again.
    final measured = result.isEmpty && track != null && manualRegion == null
        ? measure(usePlate: false)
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

    final onOutline = await _onOutline(
      measured,
      judge: RepJudge(
        depthJudge: depthJudgeFor(
          profile.depthRule,
          dipStandard: request.dipDepthStandard,
        ),
        movement: profile.movement,
        geometry: geometry,
        metersPerShortEdge: measured.calibration.metersPerShortEdge,
        poses: <PoseFrame?>[for (final item in evidence) item.pose],
        plates: <PlateDetection?>[for (final item in evidence) item.plate],
        judgeDepthAtLockout: profile.judgeDepthAtLockout,
      ),
    );
    // A close depth call is not made from a camera at an angle; see [CameraAngle].
    final spread = CameraAngle.sideSpread(<PoseFrame>[
      for (final frame in raw) ?frame.pose,
    ], geometry);
    yield AnalysisSucceeded(
      onOutline.copyWith(
        reps: <Rep>[
          for (final rep in onOutline.reps)
            rep.copyWith(depth: CameraAngle.judged(rep.depth, spread)),
        ],
      ),
    );
  }

  /// [result] with each dip's depth judged again on the athlete's outline.
  ///
  /// At the bottom of a dip seen from the side the arm folds over the body and pose
  /// models guess the shoulder, often well inside the torso; the picture's outline stays
  /// sharp, and it is what a judge looks at. A few frames around each rep's bottom are
  /// segmented, the tops of the elbow and the shoulder found on each (`armTops`), and
  /// the deepest decides, with its two tops as the lines on the rep's still. A rep keeps
  /// its verdict from the joints when fewer than two of its frames show the arm whole,
  /// since a single mask can lose a limb.
  Future<AnalysisResult> _onOutline(
    AnalysisResult result, {
    required RepJudge judge,
  }) async {
    final segmenter = _personSegmenter;
    final stillAt = _stillAt;
    final arm = judge.upperArmShortEdges;
    if (segmenter == null || stillAt == null || arm == null) {
      return result;
    }
    final clip = result.clip;
    final reps = <Rep>[];
    var changed = false;
    for (final rep in result.reps) {
      final evidence = rep.depth.evidence;
      if (rep.depth.rule != DepthRule.upperArmBelowElbow || evidence == null) {
        reps.add(rep);
        continue;
      }
      final bottom = clip.trimStart + evidence.at;
      DepthJudgement? best;
      var seen = 0;
      for (final pose in _posesAround(judge.poses, bottom)) {
        final joints = _armJoints(pose);
        if (joints == null) {
          continue;
        }
        final jpeg = await stillAt(clip, pose.timestamp);
        final mask = jpeg == null ? null : await segmenter.segment(jpeg);
        final tops = mask == null
            ? null
            : armTops(
                mask: mask,
                elbow: joints.elbow,
                shoulder: joints.shoulder,
                wristY: joints.wristY,
                upperArmShortEdges: arm,
              );
        if (tops == null) {
          continue;
        }
        seen++;
        final judged = judge.fromOutline(rep.depth, pose, tops);
        if (best == null || judged.marginMeters > best.marginMeters) {
          best = judged;
        }
      }
      if (best == null || seen < _minimumOutlineFrames) {
        reps.add(rep);
        continue;
      }
      changed = true;
      reps.add(rep.copyWith(depth: best.withEvidenceShiftedBy(clip.trimStart)));
    }
    return changed ? result.copyWith(reps: reps) : result;
  }

  /// Frames looked at around a dip's bottom, either side of it.
  static const List<int> _outlineFrameSteps = <int>[-4, -2, 0, 2, 4];

  /// Frames that must show the arm whole before the outline decides a rep.
  static const int _minimumOutlineFrames = 2;

  /// Poses of the frames at [_outlineFrameSteps] from the one nearest [bottom].
  static List<PoseFrame> _posesAround(List<PoseFrame?> poses, Duration bottom) {
    int? nearest;
    var gap = const Duration(days: 1);
    for (var i = 0; i < poses.length; i++) {
      final pose = poses[i];
      if (pose == null) continue;
      final d = (pose.timestamp - bottom).abs();
      if (d < gap) {
        gap = d;
        nearest = i;
      }
    }
    if (nearest == null) {
      return const <PoseFrame>[];
    }
    return <PoseFrame>[
      for (final step in _outlineFrameSteps)
        if (nearest + step >= 0 && nearest + step < poses.length)
          ?poses[nearest + step],
    ];
  }

  /// Elbow, shoulder and wrist height on the side seen, for finding the arm on the
  /// outline; `null` without a confident elbow and shoulder.
  static ({JointMark elbow, JointMark shoulder, double wristY})? _armJoints(
    PoseFrame pose,
  ) {
    for (final side in const <String>['right', 'left']) {
      final elbow = pose.jointNamed('${side}_elbow');
      final shoulder = pose.jointNamed('${side}_shoulder');
      if (elbow == null ||
          shoulder == null ||
          math.min(elbow.confidence, shoulder.confidence) <
              DepthTolerances.minimumJudgeConfidence) {
        continue;
      }
      final wrist = pose.jointNamed('${side}_wrist');
      return (
        elbow: JointMark(elbow.x, elbow.y),
        shoulder: JointMark(shoulder.x, shoulder.y),
        wristY:
            wrist != null &&
                wrist.confidence >= DepthTolerances.minimumJudgeConfidence
            ? wrist.y
            : elbow.y,
      );
    }
    return null;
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

  /// Scans for plates, or with plates off only fingerprints the frame when [fingerprint]
  /// is asked for, so the frame can still be reused.
  Future<PlateScan> _safeScan(
    VideoFrame frame,
    bool enabled, {
    bool fingerprint = false,
  }) async {
    try {
      if (!enabled || !_plateDetector.isAvailable) {
        if (!fingerprint) {
          return PlateScan.empty;
        }
        final glance = await _plateDetector.glance(frame);
        return glance == null
            ? PlateScan.empty
            : PlateScan(
                candidates: const <PlateDetection>[],
                thumbnail: glance.thumbnail,
                fingerprint: glance.fingerprint,
              );
      }
      return await _plateDetector.scan(frame);
    } catch (_) {
      return PlateScan.empty;
    }
  }

  /// What an earlier pass found in this very picture, or `null`.
  Future<({PoseFrame? pose, PlateScan scan})?> _known(
    VideoFrame frame,
    FrameEvidenceCache evidence,
    bool usePlates,
  ) async {
    final FrameGlance? glance;
    try {
      glance = await _plateDetector.glance(frame);
    } catch (_) {
      return null;
    }
    final cached = glance == null ? null : evidence.lookup(glance.fingerprint);
    if (glance == null ||
        cached == null ||
        (usePlates && !cached.searchedForPlates)) {
      return null;
    }
    evidence.reused++;
    final pose = cached.pose;
    return (
      pose: pose == null
          ? null
          : PoseFrame(
              timestamp: frame.timestamp,
              joints: pose.joints,
              bodyScaleMeters: pose.bodyScaleMeters,
            ),
      scan: PlateScan(
        candidates: usePlates ? cached.candidates : const <PlateDetection>[],
        thumbnail: glance.thumbnail,
        fingerprint: glance.fingerprint,
      ),
    );
  }

  /// The best track, or the one whose size the athlete confirmed.
  static PlateTrack? _chooseTrack(
    List<PlateTrack> tracks,
    AnalysisSetup setup,
  ) {
    if (tracks.isEmpty) {
      return null;
    }
    final confirmed = setup.hasConfirmedPlate
        ? setup.plateRadiusFraction
        : null;
    if (confirmed == null) {
      return tracks.first;
    }
    double error(PlateTrack track) =>
        (track.perspective.referenceRadius / confirmed - 1).abs();
    return tracks.reduce((a, b) => error(b) < error(a) - 0.05 ? b : a);
  }

  static _FrameEvidence _evidence({
    required int index,
    required _RawFrame frame,
    required BodySide side,
    required PlateDetection? plate,
    required FrameGeometry geometry,
    required TrackedPointStrategy bodyStrategy,
  }) {
    final fullPose = frame.pose;
    final pose = fullPose == null
        ? null
        : BodySideSelector.visible(fullPose, side);
    return _FrameEvidence(
      frameIndex: index,
      timestamp: frame.timestamp,
      pose: pose,
      plate: plate,
      camera: frame.camera,
      bodyPoint: bodyStrategy.resolve(
        TrackingContext(geometry: geometry, pose: pose),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Phase 2: calibration
  // ---------------------------------------------------------------------------

  /// Scale from the tracked plate and the plate size the athlete is using.
  ///
  /// This is deliberately not a confidence contest against body height. A plate is a known
  /// physical object, so its scale is exact apart from detection noise; a body-height
  /// estimate also depends on a declared height and on the pose model seeing a whole body,
  /// which a tight crop routinely defeats.
  static ScaleCalibration? _plateCalibration(
    PlateTrack track,
    AnalysisSetup setup,
  ) {
    final radius = track.perspective.referenceRadius;
    final scale = setup.plateDiameterMeters / 2 / radius;
    if (!scale.isFinite ||
        scale < ScaleLimits.minimumMetersPerShortEdge ||
        scale > ScaleLimits.maximumMetersPerShortEdge) {
      return null;
    }
    return ScaleCalibration(
      metersPerShortEdge: scale,
      source: ScaleSource.plate,
      confidence:
          PlateGeometry.confidentDetectionScore *
          (0.6 + 0.4 * track.coverage.clamp(0.0, 1.0)),
      perspective: track.perspective,
    );
  }

  /// Scale from the athlete's body, for clips without a plate.
  ScaleCalibration _calibrate({
    required List<_FrameEvidence> evidence,
    required FrameGeometry geometry,
    required double athleteHeightMeters,
    required MovementPattern movement,
  }) {
    final height = athleteHeightMeters.clamp(
      BodyProportions.minimumHeightMeters,
      BodyProportions.maximumHeightMeters,
    );

    final body = ScaleCalibration.best(<ScaleCalibration>[
      // Lying on a bench, nose to ankle is a horizontal distance, not a height.
      if (movement != MovementPattern.benchPress)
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
    return ScaleCalibration.assumed(metersPerShortEdge: _assumedScale(height));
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

      // True length rather than the vertical part of it, so a leaning or lying torso
      // measures the same as an upright one.
      final span = geometry.distance(shoulders.x, shoulders.y, hips.x, hips.y);
      if (span <= 0) {
        continue;
      }
      fractions.add(span);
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
    required List<PoseFrame> rawPoses,
    required bool usePlate,
    required bool fillGapsFromBody,
    double? targetRomMeters,
    PlateReference? plateReference,
    List<PlateReference> plateCandidates = const <PlateReference>[],
  }) {
    // One source per signal: mixing a plate point with a shoulder point injects a fake
    // displacement, and alternating between them slices the series too finely to hold a
    // rep.
    final signal = _signal(
      evidence,
      geometry: geometry,
      calibration: calibration,
      fromPlate: usePlate,
    );
    final bodySignal = usePlate && fillGapsFromBody
        ? _signal(
            evidence,
            geometry: geometry,
            calibration: calibration,
            fromPlate: false,
          )
        : null;

    if (signal == null && bodySignal == null) {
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

    final judge = RepJudge(
      depthJudge: depthJudgeFor(profile.depthRule, dipStandard: dipStandard),
      movement: profile.movement,
      geometry: geometry,
      metersPerShortEdge: calibration.metersPerShortEdge,
      poses: <PoseFrame?>[for (final item in evidence) item.pose],
      plates: <PlateDetection?>[for (final item in evidence) item.plate],
      judgeDepthAtLockout: profile.judgeDepthAtLockout,
    );

    // Per-frame pose evidence is collapsed once, independent of which point was
    // tracked: the skeleton overlay and the joint-angle charts need the body even
    // when the velocity came from a plate.
    final poseTrack = PoseTrackBuilder.build(
      poses: rawPoses,
      geometry: geometry,
      trimStart: clip.trimStart,
    );

    // One motion series for the charts: the longest usable run is the one that
    // produced the set, and a chart split across runs would have false gaps.
    SignalRun? primaryRun;
    for (final run in (signal ?? bodySignal!).analysableRuns) {
      if (primaryRun == null || run.length > primaryRun.length) {
        primaryRun = run;
      }
    }
    final motionSeries = primaryRun == null
        ? const <MotionSample>[]
        : MotionSeriesBuilder.build(run: primaryRun, trimStart: clip.trimStart);

    final (fromPlate, discardedByPlate) = signal == null
        ? (const <_RepDraft>[], 0)
        : _draftReps(
            signal,
            clip: clip,
            profile: profile,
            judge: judge,
            geometry: geometry,
          );
    // Half a rep is only worth showing when nothing saw the whole one.
    final measured = <_RepDraft>[
      for (final rep in fromPlate)
        if (!rep.isPartial) rep,
    ];
    var discarded = discardedByPlate;

    // A plate that swings out of the picture at the bottom leaves a hole exactly where the
    // rep is. Those reps, and only those, are measured from the body instead. Each rep
    // still comes from a single source.
    final filled = <_RepDraft>[];
    if (bodySignal != null) {
      final (fromBody, discardedByBody) = _draftReps(
        bodySignal,
        clip: clip,
        profile: profile,
        judge: judge,
        geometry: geometry,
      );
      final roms = <double>[
        for (final rep in measured.isEmpty ? fromBody : measured)
          rep.metrics.romMeters,
      ]..sort();
      final typicalRom = roms.isEmpty ? 0.0 : roms[roms.length ~/ 2];
      for (final rep in fromBody) {
        final overlaps = measured.any(
          (other) => _overlap(rep, other) > _maximumRepOverlap,
        );
        // Someone walking past makes the body points twitch. A real rep of the same set
        // covers a comparable distance.
        final isTwitch =
            typicalRom > 0 &&
            rep.metrics.romMeters < typicalRom * _minimumFilledRomShare;
        if (!overlaps &&
            !isTwitch &&
            _plateCoverage(evidence, clip, rep) < _minimumPlateCoverageForRep) {
          filled.add(rep);
        }
      }
      if (measured.isEmpty) {
        discarded += discardedByBody;
      }
    }
    for (final rep in fromPlate) {
      if (rep.isPartial && !filled.any((other) => _overlap(rep, other) > 0)) {
        measured.add(rep);
      }
    }
    final drafts = _withSetVelocityLoss(
      <_RepDraft>[...measured, ...filled]
        ..sort((a, b) => a.startOffset.compareTo(b.startOffset)),
    );

    // Score only after every rep is known: tempo consistency is relative to the
    // set's median, so it cannot be computed one rep at a time.
    final qualities = RepScorer.score(<RepScoreInput>[
      for (final draft in drafts)
        RepScoreInput(
          romMeters: draft.metrics.romMeters,
          concentricDuration: draft.metrics.concentricDuration,
          eccentricDuration: draft.metrics.eccentricDuration,
          trackingConfidence: draft.trackingConfidence,
          angles: draft.angles,
        ),
    ], targetRomMeters: targetRomMeters);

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
          checks: drafts[index].checks,
        ),
    ];

    return AnalysisResult(
      clip: clip,
      profile: profile,
      reps: reps,
      metrics: Metrics.aggregate(reps.map((rep) => rep.metrics)),
      calibration: calibration,
      trackedSource: (signal ?? bodySignal!).dominantSource,
      // Frames that were measured one way or the other; a rep filled in from the body is
      // not a gap.
      coverage: math.max(signal?.coverage ?? 0, bodySignal?.coverage ?? 0),
      frameRate: plan.effectiveFrameRate,
      discardedReps: discarded,
      processedFrames: evidence.length,
      elapsed: elapsed,
      backendName: backendName,
      plateReference: plateReference,
      plateCandidates: plateCandidates,
      poseTrack: poseTrack,
      motionSeries: motionSeries,
      bodyMeasuredReps: <int>[
        if (usePlate)
          for (var index = 0; index < drafts.length; index++)
            if (filled.any(
              (rep) => rep.startOffset == drafts[index].startOffset,
            ))
              index,
      ],
      cameraMovedReps: <int>[
        for (var index = 0; index < drafts.length; index++)
          if (_cameraTravel(evidence, clip, drafts[index]) >
              _maximumCameraTravel)
            index,
      ],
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

  static TrackingSignal? _signal(
    List<_FrameEvidence> evidence, {
    required FrameGeometry geometry,
    required ScaleCalibration calibration,
    required bool fromPlate,
  }) {
    final builder = SignalSampleBuilder(
      geometry: geometry,
      calibration: calibration,
    );
    final samples = <SignalSample>[];
    for (final item in evidence) {
      final point = fromPlate ? item.platePoint : item.bodyPoint;
      if (point == null) {
        continue;
      }
      final sample = builder.build(
        point: point,
        frameIndex: item.frameIndex,
        timestamp: item.timestamp,
        cameraOffsetY: item.camera.dy,
      );
      if (sample != null) {
        samples.add(sample);
      }
    }
    return TrackingSignal.build(
      samples: samples,
      geometry: geometry,
      calibration: calibration,
      frameCount: evidence.length,
    );
  }

  /// Segments, measures and judges every rep of one signal.
  (List<_RepDraft>, int) _draftReps(
    TrackingSignal signal, {
    required VideoClip clip,
    required AnalysisProfile profile,
    required RepJudge judge,
    required FrameGeometry geometry,
  }) {
    final posesByFrame = <int, PoseFrame>{
      for (var i = 0; i < judge.poses.length; i++)
        if (judge.poses[i] != null) i: judge.poses[i]!,
    };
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
        drafts.add(
          _RepDraft(
            metrics: repAnalysis.metrics,
            // Like the rep's offsets, the deciding frame is relative to the trim.
            depth: judge
                .depth(run, segment)
                .withEvidenceShiftedBy(clip.trimStart),
            isPartial: segment.isPartial,
            checks: judge.checks(run, segment),
            startOffset: _offset(clip, segment.startTimestamp),
            endOffset: _offset(clip, segment.endTimestamp),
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
    return (drafts, discarded);
  }

  /// Velocity loss against the fastest rep of the whole set.
  ///
  /// The calculator sees one run at a time, and a set is often several runs.
  static List<_RepDraft> _withSetVelocityLoss(List<_RepDraft> drafts) {
    var fastest = 0.0;
    for (final draft in drafts) {
      fastest = math.max(fastest, draft.metrics.meanConcentricVelocity);
    }
    if (fastest <= 0) {
      return drafts;
    }
    return <_RepDraft>[
      for (final draft in drafts)
        draft.withMetrics(
          draft.metrics.copyWith(
            velocityLossPercent:
                (1 - draft.metrics.meanConcentricVelocity / fastest).clamp(
                  0.0,
                  1.0,
                ),
          ),
        ),
    ];
  }

  /// Share of the shorter rep that both cover.
  static double _overlap(_RepDraft a, _RepDraft b) {
    final start = math.max(
      a.startOffset.inMicroseconds,
      b.startOffset.inMicroseconds,
    );
    final end = math.min(
      a.endOffset.inMicroseconds,
      b.endOffset.inMicroseconds,
    );
    final shorter = math.min(
      (a.endOffset - a.startOffset).inMicroseconds,
      (b.endOffset - b.startOffset).inMicroseconds,
    );
    return shorter <= 0 ? 0 : math.max(0, end - start) / shorter;
  }

  /// How far the camera moved during a rep, in short-edge units.
  static double _cameraTravel(
    List<_FrameEvidence> evidence,
    VideoClip clip,
    _RepDraft rep,
  ) {
    var travel = 0.0;
    for (final item in evidence) {
      final offset = _offset(clip, item.timestamp);
      if (offset > rep.startOffset && offset <= rep.endOffset) {
        travel += item.camera.step;
      }
    }
    return travel;
  }

  static double _plateCoverage(
    List<_FrameEvidence> evidence,
    VideoClip clip,
    _RepDraft rep,
  ) {
    var seen = 0;
    var total = 0;
    for (final item in evidence) {
      final offset = _offset(clip, item.timestamp);
      if (offset < rep.startOffset || offset > rep.endOffset) {
        continue;
      }
      total++;
      if (item.plate != null) {
        seen++;
      }
    }
    return total == 0 ? 0 : seen / total;
  }

  /// Mean tracked-point confidence across one rep.
  ///
  /// This is the per-rep coverage term of the quality score: a rep measured while
  /// the pose model was barely holding on should not earn the same score as one
  /// measured cleanly, even if its velocity happens to look plausible.
  static double _meanConfidence(SignalRun run, int fromIndex, int toIndex) {
    var total = 0.0;
    var count = 0;
    for (
      var index = fromIndex;
      index <= toIndex && index < run.samples.length;
      index++
    ) {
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

    for (
      var index = segment.startIndex;
      index <= segment.endIndex && index < run.samples.length;
      index++
    ) {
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

  /// Time two reps may share before they are considered the same rep.
  static const double _maximumRepOverlap = 0.3;

  /// Camera movement during a rep above which its numbers are flagged. It is compensated,
  /// but the perspective changed too.
  static const double _maximumCameraTravel = 0.02;

  /// Smallest body-measured rep, relative to the typical rep of the set.
  static const double _minimumFilledRomShare = 0.5;

  /// Plate visibility above which a rep the plate did not show is a body artefact.
  static const double _minimumPlateCoverageForRep = 0.75;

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
        rawLeft != null &&
            rawLeft.confidence >= LandmarkTracking.minimumLikelihood
        ? rawLeft
        : null;
    final right =
        rawRight != null &&
            rawRight.confidence >= LandmarkTracking.minimumLikelihood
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

/// What one decoded frame produced, before anything is decided about it.
class _RawFrame {
  const _RawFrame({
    required this.timestamp,
    required this.pose,
    required this.candidates,
    required this.camera,
  });

  final Duration timestamp;
  final PoseFrame? pose;
  final List<PlateDetection> candidates;
  final CameraOffset camera;
}

/// One frame with the clip-level decisions applied.
class _FrameEvidence {
  const _FrameEvidence({
    required this.frameIndex,
    required this.timestamp,
    required this.pose,
    required this.plate,
    required this.camera,
    required this.bodyPoint,
  });

  final int frameIndex;
  final Duration timestamp;

  /// Visible side of the body only.
  final PoseFrame? pose;

  /// The lifted plate, when it was seen in this frame.
  final PlateDetection? plate;

  final CameraOffset camera;

  final TrackedPoint? bodyPoint;

  TrackedPoint? get platePoint {
    final found = plate;
    return found == null
        ? null
        : TrackedPoint(
            x: found.centerX,
            y: found.centerY,
            confidence: found.confidence,
            source: TrackedPointSource.plate,
          );
  }
}

/// A measured rep before it is scored and made immutable.
///
/// Scoring needs every rep at once (tempo consistency is relative to the set's
/// median), so the loop first collects these drafts and only then produces [Rep]s.
class _RepDraft {
  const _RepDraft({
    required this.metrics,
    required this.depth,
    required this.checks,
    required this.isPartial,
    required this.startOffset,
    required this.endOffset,
    required this.barPath,
    required this.trackingConfidence,
    required this.angles,
  });

  _RepDraft withMetrics(Metrics metrics) => _RepDraft(
    metrics: metrics,
    depth: depth,
    checks: checks,
    isPartial: isPartial,
    startOffset: startOffset,
    endOffset: endOffset,
    barPath: barPath,
    trackingConfidence: trackingConfidence,
    angles: angles,
  );

  final Metrics metrics;
  final DepthJudgement depth;
  final List<LiftCheck> checks;

  /// Whether the tracked point was missing for part of the ascent.
  final bool isPartial;

  final Duration startOffset;
  final Duration endOffset;
  final List<BarPathPoint> barPath;
  final double trackingConfidence;
  final JointAngleSummary angles;
}
