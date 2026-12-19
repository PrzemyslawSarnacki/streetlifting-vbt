import '../../../../domain/entities/exercise.dart';
import '../../../../domain/entities/metrics.dart';
import '../../../../domain/entities/rep.dart';
import '../../../../domain/entities/video_clip.dart';
import 'analysis_profile.dart';
import 'motion_series.dart';
import 'plate_reference.dart';
import 'pose_track.dart';
import 'scale_calibration.dart';
import 'tracked_point.dart';

/// Outcome of a completed analysis run.
///
/// This is the single object the UI renders and (from Phase 4) the log persists.
/// It carries not just the numbers but the **provenance** of the numbers:
///
/// * [calibration] — how pixels became metres, and how confident that was;
/// * [trackedSource] — whether the bar or the athlete was measured;
/// * [coverage] — what fraction of frames produced a usable point.
///
/// Without those three, a velocity reading is unfalsifiable: 0.71 m/s from a
/// plate-calibrated 60 fps clip and 0.71 m/s from a guessed scale at 24 fps look
/// identical, and a coach cannot tell which to trust.
class AnalysisResult {
  const AnalysisResult({
    required this.clip,
    required this.profile,
    required this.reps,
    required this.metrics,
    required this.calibration,
    required this.trackedSource,
    required this.coverage,
    required this.frameRate,
    required this.discardedReps,
    required this.processedFrames,
    required this.elapsed,
    required this.backendName,
    this.plateReference,
    this.plateCandidates = const <PlateReference>[],
    this.poseTrack = PoseTrack.empty,
    this.motionSeries = const <MotionSample>[],
    this.bodyMeasuredReps = const <int>[],
    this.cameraMovedReps = const <int>[],
  });

  final VideoClip clip;

  /// The per-exercise configuration used, for diagnostics and reproducibility.
  final AnalysisProfile profile;

  /// Detected repetitions, in order.
  final List<Rep> reps;

  /// Set-level aggregate of [reps].
  final Metrics metrics;

  final ScaleCalibration calibration;

  /// The point that was measured — plate (bar) or a body landmark.
  final TrackedPointSource? trackedSource;

  /// Fraction of analysed frames that yielded a tracked point, `0..1`.
  final double coverage;

  /// Effective analysis frame rate (fps).
  final double frameRate;

  /// Reps dropped because their peak velocity was physically implausible.
  final int discardedReps;

  final int processedFrames;
  final Duration elapsed;

  /// Pose/detector backend names, e.g. `mlkit-pose + rim-plate`.
  final String backendName;

  /// The plate the app proposes to use as its ruler, when one was found.
  ///
  /// Present even when the plate did **not** win calibration: the confirmation UI needs
  /// to be able to offer it, and the athlete's decision should not depend on a heuristic
  /// that already made the choice for them.
  final PlateReference? plateReference;

  /// Every plate worth offering, strongest first.
  ///
  /// Kept alongside [plateReference] so the athlete can switch to a different plate without
  /// re-running the pipeline. Empty when nothing plausible was found.
  final List<PlateReference> plateCandidates;

  /// Decimated per-frame skeleton and joint angles, for the overlay and charts.
  ///
  /// Empty for results produced by a build that did not retain poses.
  final PoseTrack poseTrack;

  /// Per-frame tracked-point position and velocity, for the signal chart.
  final List<MotionSample> motionSeries;

  /// Reps of a plate-tracked set that had to be measured from the body, because the plate
  /// was out of the picture.
  final List<int> bodyMeasuredReps;

  /// Reps during which the phone was moved.
  final List<int> cameraMovedReps;

  int get repCount => reps.length;

  bool get isEmpty => reps.isEmpty;

  /// Whether the measurement is trustworthy enough to drive coaching decisions.
  ///
  /// Requires actual reps, a usable calibration and reasonable frame coverage. A
  /// clip where the athlete was only tracked for half the frames can still produce
  /// a plausible-looking number, and this is the flag that stops it being presented
  /// as fact.
  bool get isConfident =>
      reps.isNotEmpty && calibration.isUsable && coverage >= 0.6;

  /// Whether any rep failed the depth rule.
  bool get hasDepthFailures =>
      reps.any((rep) => rep.depth.status == DepthStatus.failed);

  /// The movement whose depth rule was applied.
  DepthRule get depthRule => profile.depthRule;

  /// Mean rep-quality score (`0..100`), or `null` when the reps carry no score.
  double? get qualityScore {
    var total = 0;
    var count = 0;
    for (final rep in reps) {
      final score = rep.quality?.score;
      if (score != null) {
        total += score;
        count++;
      }
    }
    return count == 0 ? null : total / count;
  }

  /// Plain-language technique notes derived from the measured data.
  ///
  /// These are descriptive, never prescriptive: they restate what the numbers
  /// show (deepest knee angle, longest pause, tempo spread) so a coach does not
  /// have to read a table to find the outlier rep.
  List<String> get insights {
    final notes = <String>[];
    if (reps.isEmpty) {
      return notes;
    }

    if (metrics.velocityLossPercent >= 0.10) {
      notes.add(
        'Velocity dropped ${(metrics.velocityLossPercent * 100).round()}% from '
        'the fastest rep.',
      );
    }

    final durations = <int>[for (final rep in reps) rep.duration.inMilliseconds]
      ..sort();
    final medianMs = durations.length.isOdd
        ? durations[durations.length ~/ 2]
        : ((durations[durations.length ~/ 2 - 1] +
                      durations[durations.length ~/ 2]) /
                  2)
              .round();
    if (medianMs > 0) {
      Rep? steadiest;
      var bestDifference = 1 << 30;
      for (final rep in reps) {
        final difference = (rep.duration.inMilliseconds - medianMs).abs();
        if (difference < bestDifference) {
          bestDifference = difference;
          steadiest = rep;
        }
      }
      if (steadiest != null) {
        notes.add(
          'Rep ${steadiest.index + 1} had the steadiest tempo '
          '(${(medianMs / 1000).toStringAsFixed(2)} s median).',
        );
      }
    }

    Rep? deepestKnee;
    double? minKnee;
    for (final rep in reps) {
      final knee = rep.quality?.angles.minKnee;
      if (knee != null && (minKnee == null || knee < minKnee)) {
        minKnee = knee;
        deepestKnee = rep;
      }
    }
    if (deepestKnee != null && minKnee != null) {
      notes.add(
        'Deepest knee angle ${minKnee.round()}° on rep '
        '${deepestKnee.index + 1}.',
      );
    }

    Rep? deepestElbow;
    double? minElbow;
    for (final rep in reps) {
      final elbow = rep.quality?.angles.minElbow;
      if (elbow != null && (minElbow == null || elbow < minElbow)) {
        minElbow = elbow;
        deepestElbow = rep;
      }
    }
    if (deepestElbow != null && minElbow != null) {
      notes.add(
        'Deepest elbow angle ${minElbow.round()}° on rep '
        '${deepestElbow.index + 1}.',
      );
    }

    Rep? longestPause;
    var pause = Duration.zero;
    for (final rep in reps) {
      if (rep.metrics.pauseDuration > pause) {
        pause = rep.metrics.pauseDuration;
        longestPause = rep;
      }
    }
    if (longestPause != null && pause.inMilliseconds >= 300) {
      notes.add(
        'Longest bottom pause ${(pause.inMilliseconds / 1000).toStringAsFixed(2)} s '
        'on rep ${longestPause.index + 1}.',
      );
    }

    final failed = reps
        .where((rep) => rep.depth.status == DepthStatus.failed)
        .length;
    if (failed > 0) {
      notes.add('$failed rep(s) did not reach the depth rule.');
    }
    for (final kind in LiftCheckKind.values) {
      final broken = <int>[
        for (final rep in reps)
          if (rep.checks.any(
            (check) => check.kind == kind && check.status == DepthStatus.failed,
          ))
            rep.index,
      ];
      if (broken.isNotEmpty) {
        notes.add('${kind.label}: not met on ${_repList(broken)}.');
      }
    }

    return notes;
  }

  /// Human-readable summary of what the analysis measured.
  String get measurementSummary => switch (trackedSource) {
    TrackedPointSource.plate => 'Barbell path (plate)',
    TrackedPointSource.shoulders => 'Body path (shoulders)',
    TrackedPointSource.hips => 'Body path (hips)',
    TrackedPointSource.wrists => 'Body path (wrists)',
    TrackedPointSource.elbows => 'Body path (elbows)',
    null => 'No tracked point',
  };

  /// Caveats to surface next to the metrics.
  List<String> get warnings => <String>[
    if (calibration.source == ScaleSource.assumed)
      'No plate or body reference was found, so the scale is a guess. Set the '
          'plate size to make these numbers exact.',
    if (coverage < 0.6)
      'The athlete was only tracked in ${(coverage * 100).round()}% of frames.',
    if (bodyMeasuredReps.isNotEmpty)
      'The plate left the picture during ${_repList(bodyMeasuredReps)}, so the body was '
          'measured instead. Velocity there is less accurate.',
    if (cameraMovedReps.isNotEmpty)
      'The phone moved during ${_repList(cameraMovedReps)}. Treat those numbers as '
          'approximate.',
    if (discardedReps > 0)
      '$discardedReps rep(s) were discarded as tracking glitches.',
    if (frameRate > 0 && frameRate < 24)
      'Analysed at ${frameRate.toStringAsFixed(0)} fps — peak velocity may be '
          'underestimated.',
  ];

  static String _repList(List<int> indices) =>
      '${indices.length == 1 ? 'rep' : 'reps'} '
      '${indices.map((index) => index + 1).join(', ')}';

  /// Returns a copy with selected fields replaced.
  AnalysisResult copyWith({
    List<Rep>? reps,
    Metrics? metrics,
    ScaleCalibration? calibration,
    PlateReference? plateReference,
    List<PlateReference>? plateCandidates,
    PoseTrack? poseTrack,
    List<MotionSample>? motionSeries,
  }) {
    return AnalysisResult(
      clip: clip,
      profile: profile,
      reps: reps ?? this.reps,
      metrics: metrics ?? this.metrics,
      calibration: calibration ?? this.calibration,
      trackedSource: trackedSource,
      coverage: coverage,
      frameRate: frameRate,
      discardedReps: discardedReps,
      processedFrames: processedFrames,
      elapsed: elapsed,
      backendName: backendName,
      plateReference: plateReference ?? this.plateReference,
      plateCandidates: plateCandidates ?? this.plateCandidates,
      poseTrack: poseTrack ?? this.poseTrack,
      motionSeries: motionSeries ?? this.motionSeries,
      bodyMeasuredReps: bodyMeasuredReps,
      cameraMovedReps: cameraMovedReps,
    );
  }

  /// Shifts every rep's time offsets to survive a trim of the clip.
  ///
  /// Rep offsets are measured relative to the clip's trim start at analysis time. When
  /// the clip is then trimmed — as auto-trim does — the player's timeline moves with it,
  /// and unshifted offsets would highlight the wrong rep and jump to the wrong frame.
  ///
  /// [delta] is how far the **window start moved forward**. Bar-path points keep their
  /// own timestamps because those are already relative to each rep.
  ///
  /// Offsets clamp at zero rather than going negative: the detector always keeps a
  /// lead-in, but clamping turns a pathological window into a rep pinned to the first
  /// frame instead of a negative duration.
  AnalysisResult withWindowShiftedBy(Duration delta) {
    if (delta == Duration.zero || reps.isEmpty) {
      return this;
    }
    Duration shift(Duration value) {
      final shifted = value - delta;
      return shifted.isNegative ? Duration.zero : shifted;
    }

    return copyWith(
      reps: <Rep>[
        for (final rep in reps)
          rep.copyWith(
            startOffset: shift(rep.startOffset),
            endOffset: shift(rep.endOffset),
            depth: rep.depth.withEvidenceShiftedBy(delta),
          ),
      ],
      // The skeleton and the motion chart are anchored to the same timeline as
      // the rep offsets, so they move with the window too.
      poseTrack: poseTrack.shiftedBy(delta),
      motionSeries: <MotionSample>[
        for (final sample in motionSeries)
          if (!(sample.timestamp - delta).isNegative) sample.shiftedBy(delta),
      ],
    );
  }

  /// Re-derives every metre-valued number for a confirmed plate diameter.
  ///
  /// ## Why this is a pure rescale rather than a re-analysis
  ///
  /// The scale is a single multiplier: `metres = short-edge units × metresPerShortEdge`.
  /// The pipeline already computed every displacement in short-edge units, so confirming a
  /// 400 mm plate instead of the assumed 450 mm is exactly a multiplication of the
  /// metre-valued outputs by `400 / 450`. Velocities, range of motion and depth margins all
  /// scale; durations and the velocity-loss percentage do not.
  ///
  /// That makes confirmation instant and, more importantly, *reversible* — an athlete can
  /// try both and watch the numbers change, which is the only way to build trust in a
  /// scale they cannot verify by hand.
  ///
  /// Returns `this` when the plate is missing or the implied scale is implausible.
  /// Re-measures the run using a different detected plate as the ruler.
  ///
  /// Swapping the reference first and then rescaling keeps a single path for the maths:
  /// `rescaleToPlateDiameter` already knows how to turn "this radius is this many
  /// millimetres" into a corrected scale and how to apply the factor to every metric.
  AnalysisResult withPlateCandidate(
    PlateReference candidate, {
    required double diameterMeters,
  }) {
    // The new reference carries its own radius and confidence; the old calibration is
    // intentionally left alone so the rescale sees the factor between the two plates.
    return copyWith(
      plateReference: candidate,
    ).rescaleToPlateDiameter(diameterMeters);
  }

  AnalysisResult rescaleToPlateDiameter(double diameterMeters) {
    final reference = plateReference;
    if (reference == null) {
      return this;
    }
    final scale = PlateReferenceBuilder.confirmedMetersPerShortEdge(
      reference: reference,
      diameterMeters: diameterMeters,
    );
    if (scale == null) {
      return this;
    }

    final previous = calibration.metersPerShortEdge;
    // Nothing to rescale if the run never produced a usable scale to begin with: the
    // metre values are already meaningless, and multiplying them would lend them a
    // false precision.
    if (previous <= 0) {
      return this;
    }

    final factor = scale / previous;
    if ((factor - 1).abs() < 1e-9) {
      return this;
    }

    return copyWith(
      calibration: ScaleCalibration(
        metersPerShortEdge: scale,
        source: ScaleSource.plate,
        confidence: reference.confidence,
        perspective: calibration.perspective,
      ),
      metrics: _scaledMetrics(metrics, factor),
      reps: <Rep>[
        for (final rep in reps)
          rep.copyWith(
            metrics: _scaledMetrics(rep.metrics, factor),
            depth: rep.depth.copyWith(
              marginMeters: rep.depth.marginMeters * factor,
            ),
          ),
      ],
    );
  }

  /// Multiplies the distance-valued fields of [metrics] by [factor].
  static Metrics _scaledMetrics(Metrics metrics, double factor) {
    final eccentric = metrics.meanEccentricVelocity;
    return Metrics(
      meanConcentricVelocity: metrics.meanConcentricVelocity * factor,
      peakConcentricVelocity: metrics.peakConcentricVelocity * factor,
      meanEccentricVelocity: eccentric == null ? null : eccentric * factor,
      romMeters: metrics.romMeters * factor,
      concentricDuration: metrics.concentricDuration,
      eccentricDuration: metrics.eccentricDuration,
      pauseDuration: metrics.pauseDuration,
      // A ratio of two velocities, so it is scale-invariant by construction.
      velocityLossPercent: metrics.velocityLossPercent,
      estimatedRpe: metrics.estimatedRpe,
    );
  }
}
