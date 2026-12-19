import '../../../../domain/entities/depth_standard.dart';
import '../../../../domain/entities/exercise.dart';
import '../../../../domain/entities/video_clip.dart';
import '../pose_estimator.dart';
import 'analysis_result.dart';
import 'analysis_setup.dart';
import 'frame_evidence_cache.dart';
import 'video_frame.dart';

/// How far a long-running analysis has progressed.
///
/// Emitted as a stream so the UI can show a progress bar and a live frame count
/// without polling, and so a future multi-rep analysis can stream partial reps.
sealed class AnalysisProgress {
  const AnalysisProgress();
}

/// A frame has been decoded and posed.
final class AnalysisFrameProcessed extends AnalysisProgress {
  const AnalysisFrameProcessed({
    required this.frameIndex,
    required this.timestamp,
    required this.totalFrames,
    this.pose,
  });

  final int frameIndex;
  final Duration timestamp;
  final int totalFrames;

  /// Pose for this frame, when the estimator produced one. `null` is expected
  /// and not an error: occlusion is normal in a gym.
  final PoseFrame? pose;

  /// `0..1` completion fraction.
  double get fraction =>
      totalFrames <= 0 ? 0 : (frameIndex + 1) / totalFrames;
}

/// Analysis finished successfully.
///
/// Carries the full [AnalysisResult] rather than just a frame count, because the
/// caller needs the reps *and* their provenance (calibration source, tracked point,
/// coverage) to render an honest verdict.
final class AnalysisSucceeded extends AnalysisProgress {
  const AnalysisSucceeded(this.result);

  final AnalysisResult result;
}

/// Analysis ran to completion but produced no measurements.
///
/// Distinct from [AnalysisSucceeded] with an empty rep list so the UI can tell
/// "nothing to measure here" apart from "measured, zero reps", and distinct from
/// [AnalysisFailed] because the clip is not broken.
final class AnalysisCompleted extends AnalysisProgress {
  const AnalysisCompleted({required this.frameCount, required this.elapsed});

  final int frameCount;
  final Duration elapsed;
}

/// The pipeline failed after starting.
final class AnalysisFailed extends AnalysisProgress {
  const AnalysisFailed(this.error);

  final Object error;
}

/// Request for one analysis run.
class AnalysisRequest {
  const AnalysisRequest({
    required this.clip,
    this.exercise,
    this.athleteHeightMeters,
    this.dipDepthStandard = DipDepthStandard.upperArmBelowHorizontal,
    this.setup = const AnalysisSetup(),
    this.plan,
    this.evidence,
  });

  final VideoClip clip;

  /// Movement being analysed. Drives the landmark chain, the plate policy and the
  /// depth rule, so it must not be guessed from the clip alone.
  ///
  /// `null` resolves to [AnalysisProfile.generic] — a measured, clearly-labelled
  /// approximation is better than refusing to analyse an untagged clip.
  final Exercise? exercise;

  /// Athlete height in metres, used for scale calibration when no plate is
  /// visible. Falls back to `BodyProportions.defaultHeightMeters`.
  final double? athleteHeightMeters;

  /// Which dip standard to judge against. Ignored for non-dip movements.
  final DipDepthStandard dipDepthStandard;

  /// Scale choices the athlete made before the run.
  final AnalysisSetup setup;

  /// Explicit sampling plan. When `null` the pipeline derives one from the
  /// clip's trim window and measured frame rate.
  final VideoSamplingPlan? plan;

  /// Frames an earlier pass over this clip already looked at, and where this pass
  /// records its own. Frames found here are not searched again.
  final FrameEvidenceCache? evidence;
}

/// Contract for the on-device analysis pipeline.
///
/// ## Why this exists in Phase 2
///
/// Recording, importing and trimming are only useful if the analyst can consume
/// them. Defining the pipeline now means:
///
/// 1. the video model already carries everything analysis needs (trim window,
///    frame rate, resolution, exercise link) — no schema change in Phase 3;
/// 2. the sampling arithmetic ([VideoSamplingPlan]) is testable today;
/// 3. the UI can be built against progress events that already exist.
///
/// Implementations compose: `VideoFrameSource` -> `PoseEstimator` -> rep
/// segmentation -> `Metrics`. None of those stages know about widgets or files.
abstract interface class AnalysisPipeline {
  String get backendName;

  bool get isAvailable;

  /// Runs one analysis, emitting progress until [AnalysisCompleted] or
  /// [AnalysisFailed]. Cancelling the subscription cancels the run.
  Stream<AnalysisProgress> analyse(AnalysisRequest request);
}

/// Explicit "not wired yet" pipeline.
///
/// A single [AnalysisFailed] event rather than an empty stream: an empty stream
/// is indistinguishable from "the clip had no reps", and the UI would show a
/// confident zero-velocity result for a video it never decoded.
class UnavailableAnalysisPipeline implements AnalysisPipeline {
  const UnavailableAnalysisPipeline();

  @override
  String get backendName => 'On-device pose pipeline (scheduled for Phase 3)';

  @override
  bool get isAvailable => false;

  @override
  Stream<AnalysisProgress> analyse(AnalysisRequest request) async* {
    yield const AnalysisFailed(
      'Pose analysis is not enabled in this build. '
      'Video recording, playback and trimming are unaffected.',
    );
  }
}
