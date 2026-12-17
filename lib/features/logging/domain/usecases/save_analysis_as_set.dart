import '../../../../core/error/app_exception.dart';
import '../../../../core/usecases/use_case.dart';
import '../../../../core/utils/id_generator.dart';
import '../../../../domain/entities/exercise.dart';
import '../../../../domain/entities/lift_set.dart';
import '../../../../domain/entities/rep.dart';
import '../../../../domain/repositories/lift_set_repository.dart';
import '../../../tracking/domain/analysis/analysis_result.dart';

/// Parameters for turning an analysis into history.
class SaveAnalysisAsSetInput {
  const SaveAnalysisAsSetInput({
    required this.result,
    required this.exercise,
    required this.weightKg,
    this.bodyweightKg,
    this.note,
    this.isWarmup = false,
  });

  final AnalysisResult result;
  final Exercise exercise;

  /// External load in kilograms. Bodyweight movements store `0`.
  final double weightKg;

  final double? bodyweightKg;
  final String? note;
  final bool isWarmup;
}

/// Persists a completed analysis as a logged set.
///
/// ## Why this is a use case and not a repository call in the widget
///
/// It is the join point between two features that must not know about each other:
/// tracking produces measurements, logging owns history. Doing the conversion here
/// means
///
/// * the analysis result never becomes a partially-populated `LiftSet` at a call
///   site that forgot a field;
/// * the depth verdict is copied onto **every rep**, which is what makes the verdict
///   permanent — the Phase 3 result is otherwise discarded the moment the player
///   screen closes, and a depth judgement the athlete cannot look at later is not a
///   judgement at all;
/// * the same validation (`repCount > 0`) as manual logging applies, so a failed
///   analysis cannot enter history as an empty set.
class SaveAnalysisAsSet extends GuardedUseCase<LiftSet, SaveAnalysisAsSetInput> {
  const SaveAnalysisAsSet({
    required LiftSetRepository repository,
    required IdGenerator idGenerator,
  }) : _repository = repository,
       _idGenerator = idGenerator;

  final LiftSetRepository _repository;
  final IdGenerator _idGenerator;

  @override
  Future<LiftSet> execute(SaveAnalysisAsSetInput input) async {
    final result = input.result;

    if (result.reps.isEmpty) {
      throw const ValidationException(
        'There are no repetitions to log. Analyse the clip first.',
      );
    }

    final set = LiftSet(
      id: _idGenerator.generate(),
      exerciseId: input.exercise.id,
      exerciseName: input.exercise.name,
      // The clip's recordedAt is when the lift happened; `now` would misplace an
      // imported or reviewed clip in history.
      performedAt: result.clip.recordedAt,
      weightKg: input.weightKg,
      reps: _buildReps(result),
      bodyweightKg: input.bodyweightKg,
      videoPath: result.clip.relativePath,
      // Only meaningful when the clip was actually narrowed; storing it
      // unconditionally would claim a trimmed copy that does not exist.
      trimmedVideoPath: result.clip.isTrimmed
          ? result.clip.relativePath
          : null,
      note: input.note,
      // Deliberately null. `LiftSet.rpe` is the *athlete's* rating, and the UI marks any
      // value in it as manually entered. Velocity-derived RPE is instead computed live
      // from the current load-velocity profile, which also means a profile rebuild
      // immediately improves every past set instead of leaving stale estimates frozen in
      // history.
      rpe: null,
      isWarmup: input.isWarmup,
    );

    await _repository.save(set);
    return set;
  }

  /// Copies the measured reps, preserving the depth verdict on each.
  ///
  /// The `Rep` objects from the analysis already carry metrics, depth, offsets and
  /// bar path, so they are reused rather than rebuilt — any field the analyser
  /// computed survives into history without this method having to know about it.
  static List<Rep> _buildReps(AnalysisResult result) {
    return <Rep>[
      for (var index = 0; index < result.reps.length; index++)
        result.reps[index].copyWith(index: index),
    ];
  }
}
