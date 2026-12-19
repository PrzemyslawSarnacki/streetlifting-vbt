import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/di/providers.dart';
import '../../../domain/entities/app_settings.dart';
import '../../../domain/entities/exercise.dart';
import '../../../domain/entities/video_clip.dart';
import '../data/image_picker_media_picker_service.dart';
import '../data/circle_plate_detector.dart';
import '../data/ffmpeg_poster_frame_service.dart';
import '../data/ffmpeg_video_frame_source.dart';
import '../data/ffmpeg_video_trimming_service.dart';
import '../data/gal_video_gallery_service.dart';
import '../data/mlkit_pose_estimator.dart';
import '../data/mock_pose_estimator.dart';
import '../data/pipeline/local_analysis_pipeline.dart';
import '../data/player_video_probe_service.dart';
import '../domain/analysis/analysis_pipeline.dart';
import '../domain/analysis/tracked_point.dart';
import '../domain/analysis/video_frame_source.dart';
import '../domain/media_picker_service.dart';
import '../domain/pose_estimator.dart';
import '../domain/poster_frame_service.dart';
import '../domain/usecases/clip_use_cases.dart';
import '../domain/usecases/import_video_clip.dart';
import '../domain/video_gallery_service.dart';
import '../domain/video_probe_service.dart';
import '../domain/video_trimming_service.dart';
import 'capture_controller.dart';
import 'capture_state.dart';

/// Exercise library for the picker. Seeds the catalog if it is empty, which
/// makes the screen self-healing after a data wipe.
final exercisesProvider = FutureProvider<List<Exercise>>((ref) async {
  final repository = ref.watch(exerciseRepositoryProvider);
  await repository.seedIfEmpty();
  return repository.getAll();
});

/// Currently selected exercise id.
///
/// `null` means "not chosen yet"; the UI falls back to the first exercise so the
/// screen is never in a broken state before the athlete taps anything.
class SelectedExerciseController extends Notifier<String?> {
  @override
  String? build() => null;

  void select(String? exerciseId) {
    if (state == exerciseId) {
      return;
    }
    state = exerciseId;
  }
}

final selectedExerciseIdProvider =
    NotifierProvider<SelectedExerciseController, String?>(
      SelectedExerciseController.new,
    );

/// The pose engine used by the tracker and the analysis pipeline.
///
/// Resolves from app settings, which come from `POSE_ENGINE`. Both backends share
/// the same [PoseEstimator] contract, so swapping them is a provider-level change
/// and no screen or algorithm knows which one is running.
final poseEstimatorProvider = Provider<PoseEstimator>((ref) {
  final settings = ref.watch(appSettingsProvider).value;
  final kind = settings?.poseEngine ?? PoseEngineKind.mlKit;

  final estimator = switch (kind) {
    PoseEngineKind.mlKit => MlKitPoseEstimator(
      logger: ref.watch(appLoggerProvider),
    ),
    PoseEngineKind.mock => MockPoseEstimator(),
  };

  ref.onDispose(estimator.dispose);
  return estimator;
});

/// Writes a trimmed copy of a video.
final videoTrimmingServiceProvider = Provider<VideoTrimmingService>(
  (ref) => FfmpegVideoTrimmingService(logger: ref.watch(appLoggerProvider)),
);

/// Adds a video to the phone's gallery.
final videoGalleryServiceProvider = Provider<VideoGalleryService>(
  (ref) => const GalVideoGalleryService(),
);

// -----------------------------------------------------------------------------
// Media library
// -----------------------------------------------------------------------------

final videoProbeServiceProvider = Provider<VideoProbeService>(
  (ref) => PlayerVideoProbeService(logger: ref.watch(appLoggerProvider)),
);

final mediaPickerServiceProvider = Provider<MediaPickerService>(
  (ref) => ImagePickerMediaPickerService(logger: ref.watch(appLoggerProvider)),
);

final importVideoClipUseCaseProvider = Provider<ImportVideoClip>(
  (ref) => ImportVideoClip(
    repository: ref.watch(videoClipRepositoryProvider),
    storage: ref.watch(videoStorageProvider),
    probeService: ref.watch(videoProbeServiceProvider),
    idGenerator: ref.watch(idGeneratorProvider),
  ),
);

final deleteVideoClipUseCaseProvider = Provider<DeleteVideoClip>(
  (ref) => DeleteVideoClip(
    repository: ref.watch(videoClipRepositoryProvider),
    storage: ref.watch(videoStorageProvider),
  ),
);

final updateClipTrimUseCaseProvider = Provider<UpdateClipTrim>(
  (ref) => UpdateClipTrim(ref.watch(videoClipRepositoryProvider)),
);

/// Most recent clips, newest first. Invalidate after any write.
final recentVideoClipsProvider = FutureProvider<List<VideoClip>>((ref) async {
  final repository = ref.watch(videoClipRepositoryProvider);
  return repository.getRecent(limit: AppConstants.recentClipsPageSize);
});

/// A single clip by id, for the player and trim screens.
final videoClipProvider = FutureProvider.family<VideoClip?, String>(
  (ref, clipId) => ref.watch(videoClipRepositoryProvider).getById(clipId),
);

/// Absolute file for a clip, resolved against the current install's media root.
final clipFileProvider = FutureProvider.family<File, String>((
  ref,
  relativePath,
) async {
  return ref.watch(videoStorageProvider).resolve(relativePath);
});

/// Camera lifecycle for the record screen.
///
/// `autoDispose` is the important part: popping the screen releases the camera
/// hardware immediately, which is what lets the athlete switch to another app
/// mid-session without a "camera in use" error coming back.
final cameraCaptureControllerProvider =
    NotifierProvider.autoDispose<CameraCaptureController, CaptureStatus>(
      CameraCaptureController.new,
    );

/// Re-imports the current camera state so the preview rebuilds after a lens
/// switch. Widgets watch [cameraCaptureControllerProvider] directly.
final cameraPreviewControllerProvider = Provider.autoDispose((ref) {
  return ref.watch(cameraCaptureControllerProvider.notifier).camera;
});

// -----------------------------------------------------------------------------
// Computer-vision seam (Phase 3)
// -----------------------------------------------------------------------------

/// Decoder that turns a clip into frames.
final videoFrameSourceProvider = Provider<VideoFrameSource>(
  (ref) => FfmpegVideoFrameSource(
    storage: ref.watch(videoStorageProvider),
    logger: ref.watch(appLoggerProvider),
  ),
);

/// Finds a barbell plate, when the movement and footage allow it.
final plateDetectorProvider = Provider<PlateDetector>(
  (ref) => CirclePlateDetector(logger: ref.watch(appLoggerProvider)),
);

/// Extracts a still from a clip, used for the plate confirmation and library thumbnails.
final posterFrameServiceProvider = Provider<PosterFrameService>(
  (ref) => FfmpegPosterFrameService(logger: ref.watch(appLoggerProvider)),
);

/// Full analysis pipeline (frames -> pose -> reps -> metrics).
///
/// A single instance is shared per scope; the pipeline is stateless between runs
/// (all temporal state lives in the per-run tracker), which is what makes
/// cancelling and restarting an analysis safe.
final analysisPipelineProvider = Provider<AnalysisPipeline>(
  (ref) => LocalAnalysisPipeline(
    frameSource: ref.watch(videoFrameSourceProvider),
    poseEstimator: ref.watch(poseEstimatorProvider),
    plateDetector: ref.watch(plateDetectorProvider),
  ),
);
