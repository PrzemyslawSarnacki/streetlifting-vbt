import '../../../../core/constants/media_constants.dart';
import '../../../../core/error/app_exception.dart';
import '../../../../core/usecases/use_case.dart';
import '../../../../domain/entities/video_clip.dart';
import '../../../../domain/repositories/video_clip_repository.dart';
import '../../../../domain/media/media_paths.dart';
import '../../../../domain/repositories/video_storage.dart';

/// Removes a clip from the library, its file included.
///
/// ## Ordering
///
/// The file is deleted **before** the metadata row. The opposite order leaks a
/// file with no owner whenever the delete fails, which is the expensive failure
/// (storage grows silently). This order can instead leave a row pointing at a
/// missing file — cheap, visible, and self-healing: the player shows "file
/// missing" and the same action retries.
class DeleteVideoClip extends GuardedUseCase<void, String> {
  const DeleteVideoClip({
    required this._repository,
    required this._storage,
  });

  final VideoClipRepository _repository;
  final VideoStorage _storage;

  @override
  Future<void> execute(String clipId) async {
    final clip = await _repository.getById(clipId);
    if (clip == null) {
      // Idempotent: deleting an already-deleted clip is a success, not an
      // error. A double-tap on the UI must not surface a failure.
      return;
    }

    await _deleteIfPresent(clip.relativePath);

    // A physical export may sit next to the source; it has no metadata row of
    // its own, so it must be collected here or it becomes an orphan.
    await _deleteIfPresent(MediaPaths.buildExportPath(clip.relativePath));

    // Same for the poster still: derived, unowned, and otherwise left behind forever.
    await _deleteIfPresent(MediaPaths.buildPosterPath(clip.relativePath));

    await _repository.delete(clipId);
  }

  Future<void> _deleteIfPresent(String relativePath) async {
    if (!await _storage.exists(relativePath)) {
      return;
    }
    // No local catch: keeping the metadata row when the file cannot be removed
    // is the safer state, and the athlete can retry the delete.
    await _storage.delete(relativePath);
  }
}

/// Non-destructive trim of a clip's window of interest.
class UpdateClipTrim extends GuardedUseCase<VideoClip, UpdateClipTrimInput> {
  const UpdateClipTrim(this._repository);

  final VideoClipRepository _repository;

  @override
  Future<VideoClip> execute(UpdateClipTrimInput input) async {
    final clip = await _repository.getById(input.clipId);
    if (clip == null) {
      throw ValidationException('This clip is no longer in the library.');
    }

    final clamped = clip.clampTrim(input.start, input.end);
    if (clamped == null) {
      throw ValidationException(
        'Keep at least ${clip.duration.inSeconds < 1 ? 'a moment' : 'half a second'} '
        'of video.',
      );
    }

    // A window spanning the whole clip is stored as "untrimmed" so re-opening
    // the timeline shows the source range rather than a full-width selection.
    final coversWholeClip =
        clamped.start <= TrimmingLimits.edgeSnapTolerance &&
        clip.duration - clamped.end <= TrimmingLimits.edgeSnapTolerance;

    final updated = clip.copyWith(
      trimStart: coversWholeClip ? Duration.zero : clamped.start,
      trimEnd: coversWholeClip ? Duration.zero : clamped.end,
    );

    await _repository.save(updated);
    return updated;
  }
}

/// Parameters for [UpdateClipTrim].
class UpdateClipTrimInput {
  const UpdateClipTrimInput({
    required this.clipId,
    required this.start,
    required this.end,
  });

  final String clipId;
  final Duration start;
  final Duration end;
}
