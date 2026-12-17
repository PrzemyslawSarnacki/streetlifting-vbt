import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lift_judge/core/constants/media_constants.dart';
import 'package:lift_judge/core/constants/storage_keys.dart';
import 'package:lift_judge/core/error/app_exception.dart';
import 'package:lift_judge/core/utils/id_generator.dart';
import 'package:lift_judge/data/local/in_memory_database.dart';
import 'package:lift_judge/data/repositories/hive_video_clip_repository.dart';
import 'package:lift_judge/domain/entities/video_clip.dart';
import 'package:lift_judge/domain/repositories/video_clip_repository.dart';
import 'package:lift_judge/features/tracking/domain/usecases/clip_use_cases.dart';
import 'package:lift_judge/features/tracking/domain/usecases/import_video_clip.dart';

import '../support/media_fakes.dart';

/// Repository whose writes always fail, for the compensating-action test.
class _FailingWriteRepository implements VideoClipRepository {
  _FailingWriteRepository(this._inner);

  final VideoClipRepository _inner;

  @override
  Future<List<VideoClip>> getRecent({int limit = 20}) => _inner.getRecent(limit: limit);

  @override
  Future<List<VideoClip>> getForLiftSet(String liftSetId) =>
      _inner.getForLiftSet(liftSetId);

  @override
  Future<VideoClip?> getById(String id) => _inner.getById(id);

  @override
  Future<void> save(VideoClip clip) async {
    throw const StorageException('disk full');
  }

  @override
  Future<void> delete(String id) => _inner.delete(id);

  @override
  Future<int> count() => _inner.count();
}

void main() {
  late InMemoryDatabase database;
  late HiveVideoClipRepository repository;
  late FakeVideoStorage storage;
  late SequentialIdGenerator ids;

  setUp(() async {
    database = InMemoryDatabase();
    await database.open();
    repository = HiveVideoClipRepository(
      database.store(HiveBoxes.videoClips),
    );
    storage = FakeVideoStorage();
    ids = SequentialIdGenerator(prefix: 'clip');
  });

  ImportVideoClip buildImport({
    VideoClipRepository? repo,
    FakeVideoProbeService? probe,
  }) {
    return ImportVideoClip(
      repository: repo ?? repository,
      storage: storage,
      probeService: probe ?? FakeVideoProbeService(),
      idGenerator: ids,
    );
  }

  group('ImportVideoClip', () {
    test('adopts the file and persists the probed metadata', () async {
      final result = await buildImport()(
        ImportVideoInput(
          sourceFile: File('/tmp/capture.mp4'),
          source: ClipSource.camera,
          exerciseId: 'barbell-back-squat',
          recordedAt: DateTime.utc(2026, 12, 3, 18, 15),
        ),
      );

      expect(result.isSuccess, isTrue);
      final clip = result.valueOrNull!;

      expect(clip.id, 'clip-1');
      expect(storage.adoptCalls, 1);
      expect(storage.files, contains(clip.relativePath));
      expect(clip.duration, const Duration(seconds: 12));
      expect(clip.width, 1920);
      expect(clip.height, 1080);
      expect(clip.frameRate, 60);
      expect(clip.fileSizeBytes, storage.bytesPerFile);
      expect(clip.exerciseId, 'barbell-back-squat');
      expect(clip.source, ClipSource.camera);

      final stored = await repository.getById('clip-1');
      expect(stored, isNotNull);
      expect(stored!.relativePath, clip.relativePath);
    });

    test('rejects a recording too short to be a rep', () async {
      final result = await buildImport(
        probe: FakeVideoProbeService(
          duration: CaptureLimits.minimumClipDuration -
              const Duration(milliseconds: 100),
        ),
      )(
        ImportVideoInput(
          sourceFile: File('/tmp/capture.mp4'),
          source: ClipSource.camera,
        ),
      );

      expect(result.isFailure, isTrue);
      expect(storage.adoptCalls, 0, reason: 'nothing should be copied');
      expect(await repository.count(), 0);
    });

    test('rejects a video longer than the import limit', () async {
      final result = await buildImport(
        probe: FakeVideoProbeService(
          duration: CaptureLimits.maxClipDuration + const Duration(minutes: 1),
        ),
      )(
        ImportVideoInput(
          sourceFile: File('/tmp/holiday.mp4'),
          source: ClipSource.gallery,
        ),
      );

      expect(result.isFailure, isTrue);
      expect(storage.adoptCalls, 0);
    });

    test('deletes the adopted file when the metadata write fails', () async {
      final failing = _FailingWriteRepository(repository);

      final result = await buildImport(repo: failing)(
        ImportVideoInput(
          sourceFile: File('/tmp/capture.mp4'),
          source: ClipSource.camera,
        ),
      );

      expect(result.isFailure, isTrue);
      expect(storage.adoptCalls, 1);
      // The compensating delete must have removed the orphan.
      expect(storage.files, isEmpty);
      expect(await repository.count(), 0);
    });

    test('propagates a probe failure without touching storage', () async {
      final result = await buildImport(
        probe: FakeVideoProbeService(
          error: const VideoProcessingException('unreadable'),
        ),
      )(
        ImportVideoInput(
          sourceFile: File('/tmp/broken.mp4'),
          source: ClipSource.gallery,
        ),
      );

      expect(result.isFailure, isTrue);
      expect(storage.adoptCalls, 0);
    });

    test('relaxes the minimum duration for gallery imports', () async {
      // 500 ms: too short for a camera recording, but acceptable for an import
      // that is only being reviewed/trimmed.
      final duration = CaptureLimits.minimumClipDuration -
          const Duration(milliseconds: 100);

      final imported = await buildImport(
        probe: FakeVideoProbeService(duration: duration),
      )(
        ImportVideoInput(
          sourceFile: File('/tmp/short.mp4'),
          source: ClipSource.gallery,
        ),
      );
      final recorded = await buildImport(
        probe: FakeVideoProbeService(duration: duration),
      )(
        ImportVideoInput(
          sourceFile: File('/tmp/short.mp4'),
          source: ClipSource.camera,
        ),
      );

      expect(
        imported.isSuccess,
        isTrue,
        reason: 'gallery floor is ${CaptureLimits.minimumImportDuration}',
      );
      expect(
        recorded.isFailure,
        isTrue,
        reason: 'camera floor is ${CaptureLimits.minimumClipDuration}',
      );
    });

    test('still rejects a gallery import below the import floor', () async {
      final result = await buildImport(
        probe: FakeVideoProbeService(
          duration: CaptureLimits.minimumImportDuration -
              const Duration(milliseconds: 50),
        ),
      )(
        ImportVideoInput(
          sourceFile: File('/tmp/tap.mp4'),
          source: ClipSource.gallery,
        ),
      );

      expect(result.isFailure, isTrue);
      expect(storage.adoptCalls, 0);
    });
  });

  group('DeleteVideoClip', () {
    late VideoClip clip;

    setUp(() async {
      final import = await buildImport()(
        ImportVideoInput(
          sourceFile: File('/tmp/capture.mp4'),
          source: ClipSource.camera,
        ),
      );
      clip = import.valueOrNull!;
    });

    test('removes the file and then the metadata', () async {
      final result = await DeleteVideoClip(
        repository: repository,
        storage: storage,
      ).call(clip.id);

      expect(result.isSuccess, isTrue);
      expect(storage.files, isEmpty);
      expect(await repository.getById(clip.id), isNull);
    });

    test('is idempotent for an unknown clip', () async {
      final result = await DeleteVideoClip(
        repository: repository,
        storage: storage,
      ).call('does-not-exist');

      expect(result.isSuccess, isTrue);
      expect(storage.deleteCalls, 0);
    });

    test('keeps the metadata when the file cannot be deleted', () async {
      storage.failOnDelete = true;

      final result = await DeleteVideoClip(
        repository: repository,
        storage: storage,
      ).call(clip.id);

      expect(result.isFailure, isTrue);
      expect(
        await repository.getById(clip.id),
        isNotNull,
        reason: 'a retryable row beats a permanently orphaned file',
      );
    });

    test('also removes a physical export that shares the clip id', () async {
      final exportPath =
          '${clip.relativePath.replaceAll('.mp4', '')}--trimmed.mp4';
      storage.files[exportPath] = 512;

      await DeleteVideoClip(
        repository: repository,
        storage: storage,
      ).call(clip.id);

      expect(storage.files, isEmpty);
    });
  });

  group('UpdateClipTrim', () {
    late VideoClip clip;

    setUp(() async {
      final import = await buildImport()(
        ImportVideoInput(
          sourceFile: File('/tmp/capture.mp4'),
          source: ClipSource.camera,
        ),
      );
      clip = import.valueOrNull!;
    });

    Future<VideoClip?> trim(Duration start, Duration end) async {
      final result = await UpdateClipTrim(repository)(
        UpdateClipTrimInput(clipId: clip.id, start: start, end: end),
      );
      return result.valueOrNull;
    }

    test('persists a narrowed window', () async {
      final updated = await trim(
        const Duration(seconds: 3),
        const Duration(seconds: 9),
      );

      expect(updated, isNotNull);
      expect(updated!.trimStart, const Duration(seconds: 3));
      expect(updated.trimEnd, const Duration(seconds: 9));
      expect(updated.trimmedDuration, const Duration(seconds: 6));

      final reloaded = await repository.getById(clip.id);
      expect(reloaded!.trimStart, const Duration(seconds: 3));
    });

    test('normalises a full-length window back to "untrimmed"', () async {
      await trim(const Duration(seconds: 3), const Duration(seconds: 9));

      final reset = await trim(Duration.zero, clip.duration);

      expect(reset, isNotNull);
      expect(reset!.isTrimmed, isFalse);
      expect(reset.trimStart, Duration.zero);
      expect(reset.trimEnd, Duration.zero);
    });

    test('rejects a window below the minimum duration', () async {
      final result = await UpdateClipTrim(repository)(
        UpdateClipTrimInput(
          clipId: clip.id,
          start: const Duration(seconds: 5),
          end: const Duration(seconds: 5, milliseconds: 100),
        ),
      );

      expect(result.isFailure, isTrue);
      final stored = await repository.getById(clip.id);
      expect(stored!.isTrimmed, isFalse, reason: 'must not partially apply');
    });

    test('rejects an unknown clip', () async {
      final result = await UpdateClipTrim(repository)(
        const UpdateClipTrimInput(
          clipId: 'nope',
          start: Duration.zero,
          end: Duration(seconds: 1),
        ),
      );

      expect(result.isFailure, isTrue);
      expect(result.failureOrNull!.kind.name, 'validation');
    });
  });

  group('VideoClipRepository', () {
    test('returns clips newest first and honours the limit', () async {
      for (var day = 1; day <= 4; day++) {
        await repository.save(
          VideoClip(
            id: 'clip-$day',
            relativePath: 'videos/2026/12/0$day/a.mp4',
            recordedAt: DateTime.utc(2026, 12, day),
            duration: const Duration(seconds: 10),
          ),
        );
      }

      final recent = await repository.getRecent(limit: 3);

      expect(recent, hasLength(3));
      expect(recent.first.id, 'clip-4');
      expect(recent.last.id, 'clip-2');
    });

    test('returns every clip when the limit is non-positive', () async {
      for (var index = 0; index < 3; index++) {
        await repository.save(
          VideoClip(
            id: 'clip-$index',
            relativePath: 'videos/a$index.mp4',
            recordedAt: DateTime.utc(2026, 12, 1),
            duration: const Duration(seconds: 5),
          ),
        );
      }

      expect(await repository.getRecent(limit: 0), hasLength(3));
    });

    test('filters by logged set and orders oldest first', () async {
      for (var index = 0; index < 3; index++) {
        await repository.save(
          VideoClip(
            id: 'clip-$index',
            relativePath: 'videos/a$index.mp4',
            recordedAt: DateTime.utc(2026, 12, 3, 18, index),
            duration: const Duration(seconds: 5),
            liftSetId: index == 1 ? 'set-1' : null,
          ),
        );
      }

      final forSet = await repository.getForLiftSet('set-1');

      expect(forSet, hasLength(1));
      expect(forSet.single.id, 'clip-1');
    });

    test('deletes by id', () async {
      await repository.save(
        VideoClip(
          id: 'clip-1',
          relativePath: 'videos/a.mp4',
          recordedAt: DateTime.utc(2026, 12, 3),
          duration: const Duration(seconds: 5),
        ),
      );

      await repository.delete('clip-1');

      expect(await repository.getById('clip-1'), isNull);
      expect(await repository.count(), 0);
    });
  });
}
