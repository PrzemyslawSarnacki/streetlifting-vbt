import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/error/app_failure.dart';
import '../../../core/utils/formatters.dart';
import '../../../domain/entities/video_clip.dart';
import '../domain/usecases/import_video_clip.dart';
import 'tracking_providers.dart';

/// Result of a gallery import attempt.
///
/// A plain nullable return would conflate "the athlete cancelled the picker"
/// with "the import failed" — two outcomes that need very different UI (silence
/// vs. an error), so they are distinct cases here.
sealed class ClipImportOutcome {
  const ClipImportOutcome();
}

/// The athlete dismissed the system picker.
final class ClipImportCancelled extends ClipImportOutcome {
  const ClipImportCancelled();
}

final class ClipImportSucceeded extends ClipImportOutcome {
  const ClipImportSucceeded(this.clip);
  final VideoClip clip;
}

final class ClipImportFailed extends ClipImportOutcome {
  const ClipImportFailed(this.failure);
  final AppFailure failure;
}

/// Drives "import a video from the gallery".
///
/// Owns the whole sequence — pick, probe, copy, register — so the two screens
/// that offer it (the tracking hub and the camera-failure fallback) cannot
/// diverge, and so the busy flag is one piece of state instead of two.
class ClipImportController extends Notifier<bool> {
  /// `true` while an import is in flight.
  @override
  bool build() => false;

  /// Picks a video and imports it.
  ///
  /// [exerciseId] links the clip to the movement the athlete already selected,
  /// so the analysis step does not have to ask again.
  Future<ClipImportOutcome> importFromGallery({String? exerciseId}) async {
    if (state) {
      // Ignore a second tap rather than opening two pickers.
      return const ClipImportCancelled();
    }

    state = true;
    try {
      final picked = await ref
          .read(mediaPickerServiceProvider)
          .pickVideoFromGallery();
      if (picked == null) {
        return const ClipImportCancelled();
      }

      final result = await ref.read(importVideoClipUseCaseProvider)(
        ImportVideoInput(
          sourceFile: picked.file,
          source: ClipSource.gallery,
          exerciseId: exerciseId,
          recordedAt: picked.createdAt,
          // The original file name is genuinely useful provenance when a coach
          // is sent a clip: keep it as the default note.
          note: picked.displayName == null
              ? null
              : Formatters.ellipsis(
                  picked.displayName!,
                  maxLength: AppConstants.maxClipNoteLength,
                ),
        ),
      );

      final failure = result.failureOrNull;
      if (failure != null) {
        return ClipImportFailed(failure);
      }

      final clip = result.valueOrNull;
      if (clip == null) {
        return const ClipImportFailed(
          AppFailure(
            kind: FailureKind.videoProcessing,
            message: 'The video could not be imported.',
          ),
        );
      }

      // Refresh the library so the new clip appears immediately.
      ref.invalidate(recentVideoClipsProvider);
      return ClipImportSucceeded(clip);
    } finally {
      state = false;
    }
  }
}

/// Busy flag for the gallery import.
final clipImportControllerProvider =
    NotifierProvider<ClipImportController, bool>(ClipImportController.new);
