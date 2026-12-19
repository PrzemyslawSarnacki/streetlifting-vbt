import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;

import '../../../core/di/providers.dart';
import '../../../core/error/app_failure.dart';
import '../../../domain/entities/video_clip.dart';
import '../domain/video_trimming_service.dart';
import 'tracking_providers.dart';

/// The exact piece of video a save is about.
///
/// The status belongs to a window, not to a clip: after the athlete adjusts the trim, the
/// video they saved before is no longer the one on screen.
typedef TrimmedVideoKey = ({String clipId, Duration start, Duration end});

TrimmedVideoKey trimmedVideoKeyOf(VideoClip clip) =>
    (clipId: clip.id, start: clip.trimStart, end: clip.effectiveTrimEnd);

enum SaveTrimmedVideoStatus { saving, saved, failed }

class SaveTrimmedVideoState {
  const SaveTrimmedVideoState({
    required this.key,
    required this.status,
    this.failure,
  });

  final TrimmedVideoKey key;
  final SaveTrimmedVideoStatus status;
  final AppFailure? failure;
}

/// Saves the trimmed part of a clip to the phone's gallery.
///
/// The clip in the app keeps its full recording, so a saved copy and an undone trim can
/// coexist.
class SaveTrimmedVideoController extends Notifier<SaveTrimmedVideoState?> {
  @override
  SaveTrimmedVideoState? build() => null;

  static final DateFormat _fileDate = DateFormat('yyyyMMdd-HHmmss', 'en_US');

  Future<void> save(VideoClip clip) async {
    if (state?.status == SaveTrimmedVideoStatus.saving) {
      return;
    }
    final key = trimmedVideoKeyOf(clip);
    state = SaveTrimmedVideoState(
      key: key,
      status: SaveTrimmedVideoStatus.saving,
    );

    final trimmer = ref.read(videoTrimmingServiceProvider);
    final gallery = ref.read(videoGalleryServiceProvider);
    final storage = ref.read(videoStorageProvider);
    final logger = ref.read(appLoggerProvider);

    Directory? workspace;
    SaveTrimmedVideoState outcome;
    try {
      final source = await storage.resolve(clip.relativePath);
      workspace = await Directory.systemTemp.createTemp('liftjudge_trim_');
      final output = p.join(
        workspace.path,
        'LiftJudge-${_fileDate.format(clip.recordedAt)}.mp4',
      );
      await trimmer.trim(
        TrimRequest(
          sourcePath: source.path,
          outputPath: output,
          start: clip.trimStart,
          end: clip.effectiveTrimEnd,
        ),
      );
      await gallery.saveVideo(output);
      outcome = SaveTrimmedVideoState(
        key: key,
        status: SaveTrimmedVideoStatus.saved,
      );
    } on Object catch (error) {
      logger.warning('Saving the trimmed video failed: $error');
      outcome = SaveTrimmedVideoState(
        key: key,
        status: SaveTrimmedVideoStatus.failed,
        failure: AppFailure.fromException(error),
      );
    } finally {
      try {
        await workspace?.delete(recursive: true);
      } on FileSystemException catch (error) {
        logger.warning('Could not remove the trim workspace: $error');
      }
    }
    if (ref.mounted) {
      state = outcome;
    }
  }
}

/// Not `autoDispose`: a save must finish and be reported even if the panel rebuilds.
final saveTrimmedVideoControllerProvider =
    NotifierProvider<SaveTrimmedVideoController, SaveTrimmedVideoState?>(
      SaveTrimmedVideoController.new,
    );
