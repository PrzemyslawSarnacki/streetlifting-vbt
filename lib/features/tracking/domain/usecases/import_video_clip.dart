import 'dart:io';

import '../../../../core/constants/media_constants.dart';
import '../../../../core/error/app_exception.dart';
import '../../../../core/usecases/use_case.dart';
import '../../../../core/utils/id_generator.dart';
import '../../../../domain/entities/video_clip.dart';
import '../../../../domain/repositories/video_clip_repository.dart';
import '../video_probe_service.dart';
import '../../../../domain/repositories/video_storage.dart';

/// What to import and how to classify it.
class ImportVideoInput {
  const ImportVideoInput({
    required this.sourceFile,
    required this.source,
    this.exerciseId,
    this.liftSetId,
    this.recordedAt,
    this.note,
  });

  /// The file to adopt. Deleted by the caller afterwards if it is a temp file.
  final File sourceFile;

  final ClipSource source;

  /// Movement the clip belongs to (from the exercise picker).
  final String? exerciseId;

  /// Logged set this clip is evidence for, when attaching to existing history.
  final String? liftSetId;

  /// When the lift happened. Defaults to now.
  final DateTime? recordedAt;

  final String? note;
}

/// Copies a video into the local library and registers it.
///
/// This is the single entry point for **both** camera recordings and gallery
/// imports. They differ only in [ImportVideoInput.source], because everything
/// downstream — storage layout, probing, validation, analysis — is identical.
/// Duplicating that flow per source is exactly how the two paths drift apart.
class ImportVideoClip extends GuardedUseCase<VideoClip, ImportVideoInput> {
  const ImportVideoClip({
    required this._repository,
    required this._storage,
    required this._probeService,
    required this._idGenerator,
  });

  final VideoClipRepository _repository;
  final VideoStorage _storage;
  final VideoProbeService _probeService;
  final IdGenerator _idGenerator;

  @override
  Future<VideoClip> execute(ImportVideoInput input) async {
    final metadata = await _probeService.probe(input.sourceFile);
    final minimumDuration = switch (input.source) {
      ClipSource.camera => CaptureLimits.minimumClipDuration,
      ClipSource.gallery => CaptureLimits.minimumImportDuration,
    };

    if (metadata.duration < minimumDuration) {
      throw ValidationException(
        'That recording is too short to analyse '
        '(${metadata.duration.inMilliseconds} ms).',
      );
    }

    if (metadata.duration > CaptureLimits.maxClipDuration) {
      throw ValidationException(
        'That video is longer than the '
        '${CaptureLimits.maxClipDuration.inMinutes} minute limit.',
      );
    }

    final clipId = _idGenerator.generate();
    final recordedAt = input.recordedAt ?? DateTime.now();

    final stored = await _storage.adopt(
      input.sourceFile,
      clipId: clipId,
      timestamp: recordedAt,
    );

    final clip = VideoClip(
      id: clipId,
      relativePath: stored.relativePath,
      source: input.source,
      recordedAt: recordedAt,
      duration: metadata.duration,
      width: metadata.width,
      height: metadata.height,
      frameRate: metadata.frameRate,
      rotationDegrees: metadata.rotationDegrees,
      fileSizeBytes: stored.sizeBytes,
      exerciseId: input.exerciseId,
      liftSetId: input.liftSetId,
      note: input.note,
    );

    try {
      await _repository.save(clip);
    } catch (error) {
      // Compensating action. If the metadata write fails, the adopted file has
      // no owner and would never be reachable through the UI — it would just
      // consume storage forever. Deleting it keeps file and metadata in sync;
      // if *this* delete also fails the orphan sweep recovers it.
      try {
        await _storage.delete(stored.relativePath);
      } on AppException {
        // Best effort: the original failure is the one worth reporting.
      }
      rethrow;
    }

    return clip;
  }
}
