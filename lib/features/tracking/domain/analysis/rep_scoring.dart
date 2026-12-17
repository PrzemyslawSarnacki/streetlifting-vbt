import 'dart:math' as math;

import '../../../../core/constants/tracking_constants.dart';
import '../../../../domain/entities/rep_quality.dart';

/// One rep's inputs to the quality score.
class RepScoreInput {
  const RepScoreInput({
    required this.romMeters,
    required this.concentricDuration,
    required this.eccentricDuration,
    required this.trackingConfidence,
    this.angles = JointAngleSummary.empty,
  });

  final double romMeters;
  final Duration concentricDuration;
  final Duration eccentricDuration;

  /// Mean confidence of the tracked samples during the rep, `0..1`.
  final double trackingConfidence;

  final JointAngleSummary angles;
}

/// Scores reps against the KineticAI four-component model.
///
/// Scoring is deliberately a *post-pass*: tempo consistency and the range target
/// both depend on the whole set, so a score cannot be final until every rep is
/// known. Callers compute once, then attach the results to the immutable reps.
abstract final class RepScorer {
  /// Scores [inputs] in order.
  ///
  /// [targetRomMeters] should be the movement's expected ROM. When it is absent
  /// or zero, the largest rep in the set becomes the target, so a scored set is
  /// always comparable to itself.
  static List<RepQuality> score(
    List<RepScoreInput> inputs, {
    double? targetRomMeters,
  }) {
    if (inputs.isEmpty) {
      return const <RepQuality>[];
    }

    final target = math.max(
      targetRomMeters ?? _largestRom(inputs),
      RepScoringWeights.minimumTargetRomMeters,
    );
    final median = _medianSeconds(inputs);

    final results = <RepQuality>[];
    for (final input in inputs) {
      final range = (input.romMeters / target).clamp(0.0, 1.0);

      // Timing rewards control in both directions but never punishes a lift that
      // has no eccentric phase (a deadlift starts from the floor).
      final eccentric = input.eccentricDuration.inMilliseconds > 0
          ? input.eccentricDuration
          : input.concentricDuration;
      final shortestPhase = math.min(
            input.concentricDuration.inMilliseconds,
            eccentric.inMilliseconds,
          ) /
          1000;
      final timing = (shortestPhase / RepScoringWeights.timingReferenceSeconds)
          .clamp(0.0, 1.0);

      final durationSeconds =
          (input.concentricDuration + input.eccentricDuration).inMilliseconds /
              1000;
      final consistency = median <= 0
          ? 0.0
          : (1 - ((durationSeconds - median).abs() / median))
              .clamp(0.0, 1.0);

      final coverage = input.trackingConfidence.clamp(0.0, 1.0);

      final total = (range * RepScoringWeights.range +
              timing * RepScoringWeights.timing +
              consistency * RepScoringWeights.consistency +
              coverage * RepScoringWeights.coverage)
          .round()
          .clamp(0, 100);

      results.add(
        RepQuality(
          score: total,
          rangeScore: range * RepScoringWeights.range,
          timingScore: timing * RepScoringWeights.timing,
          consistencyScore:
              consistency * RepScoringWeights.consistency,
          coverageScore: coverage * RepScoringWeights.coverage,
          trackingConfidence: coverage,
          angles: input.angles,
        ),
      );
    }
    return results;
  }

  static double _largestRom(List<RepScoreInput> inputs) {
    var largest = 0.0;
    for (final input in inputs) {
      largest = math.max(largest, input.romMeters);
    }
    return largest;
  }

  /// Median rep duration in seconds.
  static double _medianSeconds(List<RepScoreInput> inputs) {
    final durations = <double>[
      for (final input in inputs)
        (input.concentricDuration + input.eccentricDuration).inMilliseconds /
            1000,
    ]..sort();
    if (durations.isEmpty) {
      return 0;
    }
    final middle = durations.length ~/ 2;
    if (durations.length.isOdd) {
      return durations[middle];
    }
    return (durations[middle - 1] + durations[middle]) / 2;
  }
}
