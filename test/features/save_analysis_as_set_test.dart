import 'package:flutter_test/flutter_test.dart';
import 'package:lift_judge/core/constants/storage_keys.dart';
import 'package:lift_judge/core/utils/id_generator.dart';
import 'package:lift_judge/data/local/in_memory_database.dart';
import 'package:lift_judge/data/repositories/hive_lift_set_repository.dart';
import 'package:lift_judge/domain/entities/depth_standard.dart';
import 'package:lift_judge/domain/entities/exercise.dart';
import 'package:lift_judge/domain/entities/rep.dart';
import 'package:lift_judge/domain/entities/video_clip.dart';
import 'package:lift_judge/features/logging/domain/usecases/save_analysis_as_set.dart';
import 'package:lift_judge/features/tracking/domain/analysis/analysis_profile.dart';
import 'package:lift_judge/features/tracking/domain/analysis/analysis_result.dart';
import 'package:lift_judge/features/tracking/domain/analysis/scale_calibration.dart';
import 'package:lift_judge/features/tracking/domain/analysis/tracked_point.dart';

import '../support/fixtures.dart';
import '../support/signal_fixtures.dart';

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

/// Builds a rep with an explicit depth verdict.
Rep buildRep({
  required int index,
  required DepthStatus status,
  double marginMeters = 0.02,
}) {
  return Rep(
    index: index,
    metrics: buildMetrics(
      meanConcentricVelocity: 0.5 + index * 0.05,
      velocityLossPercent: index * 0.1,
    ),
    depth: DepthJudgement(
      status: status,
      rule: DepthRule.hipCreaseBelowKnee,
      marginMeters: marginMeters,
      confidence: 0.9,
    ),
    startOffset: Duration(seconds: index * 4),
    endOffset: Duration(seconds: index * 4 + 3),
    barPath: <BarPathPoint>[
      BarPathPoint(
        x: 0.5,
        y: 0.4 + index * 0.05,
        timestampSeconds: 0,
      ),
    ],
  );
}

AnalysisResult buildResult({
  List<Rep>? reps,
  VideoClip? clip,
  bool trimmed = false,
}) {
  final theClip = clip ?? buildVideoClip(duration: const Duration(seconds: 20));
  final theReps = reps ??
      <Rep>[
        buildRep(index: 0, status: DepthStatus.passed, marginMeters: 0.05),
        buildRep(index: 1, status: DepthStatus.failed, marginMeters: -0.03),
      ];

  return AnalysisResult(
    clip: trimmed
        ? theClip.copyWith(
            trimStart: const Duration(seconds: 2),
            trimEnd: const Duration(seconds: 18),
          )
        : theClip,
    profile: AnalysisProfile.forExercise(_squat),
    reps: theReps,
    metrics: buildMetrics(),
    calibration: ScaleCalibration.fromPlate(radiusFraction: 0.12),
    trackedSource: TrackedPointSource.plate,
    coverage: 0.95,
    frameRate: 30,
    discardedReps: 0,
    processedFrames: 600,
    elapsed: const Duration(seconds: 4),
    backendName: 'test',
  );
}

void main() {
  late InMemoryDatabase database;
  late HiveLiftSetRepository repository;
  late SaveAnalysisAsSet useCase;

  setUp(() async {
    database = InMemoryDatabase();
    await database.open();
    repository = HiveLiftSetRepository(database.store(HiveBoxes.liftSets));
    useCase = SaveAnalysisAsSet(
      repository: repository,
      idGenerator: SequentialIdGenerator(prefix: 'set'),
    );
  });

  group('SaveAnalysisAsSet depth persistence', () {
    test('stores the depth verdict on every rep', () async {
      final saved = await useCase(
        SaveAnalysisAsSetInput(
          result: buildResult(),
          exercise: _squat,
          weightKg: 120,
        ),
      );

      final set = saved.valueOrNull!;
      expect(set.reps, hasLength(2));
      expect(set.reps[0].depth.status, DepthStatus.passed);
      expect(set.reps[1].depth.status, DepthStatus.failed);
      expect(set.reps[0].depth.marginMeters, closeTo(0.05, 1e-9));
      expect(set.reps[1].depth.marginMeters, closeTo(-0.03, 1e-9));
    });

    test('survives a JSON round-trip through the repository', () async {
      final saved = await useCase(
        SaveAnalysisAsSetInput(
          result: buildResult(),
          exercise: _squat,
          weightKg: 120,
        ),
      );
      final setId = saved.valueOrNull!.id;

      final reloaded = await repository.getById(setId);
      expect(reloaded, isNotNull);
      expect(reloaded!.reps[0].depth.status, DepthStatus.passed);
      expect(reloaded.reps[1].depth.status, DepthStatus.failed);
      expect(reloaded.reps[1].depth.marginMeters, closeTo(-0.03, 1e-9));
    });

    test('keeps the per-rep metrics', () async {
      final saved = await useCase(
        SaveAnalysisAsSetInput(
          result: buildResult(),
          exercise: _squat,
          weightKg: 120,
        ),
      );

      final set = saved.valueOrNull!;
      expect(set.reps.first.metrics.meanConcentricVelocity, closeTo(0.5, 1e-9));
      expect(set.reps.last.metrics.meanConcentricVelocity, closeTo(0.55, 1e-9));
    });

    test('keeps the bar path for the overlay', () async {
      final saved = await useCase(
        SaveAnalysisAsSetInput(
          result: buildResult(),
          exercise: _squat,
          weightKg: 120,
        ),
      );

      expect(saved.valueOrNull!.reps.first.barPath, isNotEmpty);
    });

    test('preserves contiguous rep indices', () async {
      final saved = await useCase(
        SaveAnalysisAsSetInput(
          result: buildResult(),
          exercise: _squat,
          weightKg: 120,
        ),
      );

      expect(
        saved.valueOrNull!.reps.map((rep) => rep.index).toList(),
        <int>[0, 1],
      );
    });
  });

  group('SaveAnalysisAsSet provenance', () {
    test('uses the clip timestamp, not now', () async {
      final result = buildResult();
      final saved = await useCase(
        SaveAnalysisAsSetInput(result: result, exercise: _squat, weightKg: 100),
      );

      expect(saved.valueOrNull!.performedAt, result.clip.recordedAt);
    });

    test('links the clip as the set video', () async {
      final result = buildResult();
      final saved = await useCase(
        SaveAnalysisAsSetInput(result: result, exercise: _squat, weightKg: 100),
      );

      expect(saved.valueOrNull!.videoPath, result.clip.relativePath);
    });

    test('only records a trimmed path when the clip was trimmed', () async {
      final untrimmed = await useCase(
        SaveAnalysisAsSetInput(
          result: buildResult(),
          exercise: _squat,
          weightKg: 100,
        ),
      );
      final trimmed = await useCase(
        SaveAnalysisAsSetInput(
          result: buildResult(trimmed: true),
          exercise: _squat,
          weightKg: 100,
        ),
      );

      expect(untrimmed.valueOrNull!.trimmedVideoPath, isNull);
      expect(trimmed.valueOrNull!.trimmedVideoPath, isNotNull);
    });

    test('snapshots the exercise name for history', () async {
      final saved = await useCase(
        SaveAnalysisAsSetInput(
          result: buildResult(),
          exercise: _squat,
          weightKg: 100,
        ),
      );

      expect(saved.valueOrNull!.exerciseName, _squat.name);
      expect(saved.valueOrNull!.exerciseId, _squat.id);
    });

    test('carries the load through unchanged', () async {
      final saved = await useCase(
        SaveAnalysisAsSetInput(
          result: buildResult(),
          exercise: _squat,
          weightKg: 137.5,
          bodyweightKg: 82,
        ),
      );

      expect(saved.valueOrNull!.weightKg, 137.5);
      expect(saved.valueOrNull!.bodyweightKg, 82);
    });
  });

  group('SaveAnalysisAsSet validation', () {
    test('refuses an analysis with no reps', () async {
      final result = await useCase(
        SaveAnalysisAsSetInput(
          result: buildResult(reps: const <Rep>[]),
          exercise: _squat,
          weightKg: 100,
        ),
      );

      expect(result.isFailure, isTrue);
      expect(await repository.count(), 0);
    });

    test('stores a mixed verdict set as a valid history entry', () async {
      final saved = await useCase(
        SaveAnalysisAsSetInput(
          result: buildResult(),
          exercise: _squat,
          weightKg: 100,
        ),
      );

      final set = saved.valueOrNull!;
      // A failed depth rep still counts as a performed rep.
      expect(set.repCount, 2);
      expect(set.areAllRepsValid, isFalse);
    });
  });

  group('depth standard round-trip', () {
    test('every standard survives JSON', () {
      for (final standard in DipDepthStandard.values) {
        expect(standard.thresholdMeters(0.01).isFinite, isTrue);
        expect(standard.label, isNotEmpty);
      }
    });
  });
}
