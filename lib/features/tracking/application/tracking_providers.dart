import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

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
import '../data/tflite_person_segmenter.dart'
    if (dart.library.js_interop) '../data/tflite_person_segmenter_stub.dart';
import '../data/mlkit_pose_estimator.dart';
import '../data/mock_pose_estimator.dart';
import '../data/pipeline/local_analysis_pipeline.dart';
import '../data/player_video_probe_service.dart';
import '../domain/analysis/analysis_pipeline.dart';
import '../domain/analysis/tracked_point.dart';
import '../domain/analysis/video_frame_source.dart';
import '../domain/media_picker_service.dart';
import '../domain/person_segmenter.dart';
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

/// The exercise being trained: what the Train screen shows and what a recording or
/// an import is tagged with.
///
/// Never "nothing chosen" once the catalog has loaded: it is the remembered choice,
/// or the first exercise. It used to stay `null` until the athlete tapped the picker
/// while the screen showed the first exercise, so clips were saved with no exercise
/// at all, and the trim and the analysis had to guess the movement.
class SelectedExerciseController extends Notifier<String?> {
  @override
  String? build() {
    final saved = ref.watch(
      appSettingsProvider.select((settings) => settings.value?.lastExerciseId),
    );
    final exercises = ref.watch(exercisesProvider).value;
    if (exercises == null || exercises.isEmpty) {
      return saved;
    }
    if (saved != null && exercises.any((exercise) => exercise.id == saved)) {
      return saved;
    }
    return exercises.first.id;
  }

  /// Chooses [exerciseId] and remembers it across restarts.
  void select(String? exerciseId) {
    if (exerciseId == null || state == exerciseId) {
      return;
    }
    state = exerciseId;
    unawaited(
      ref
          .read(settingsRepositoryProvider)
          .update((settings) => settings.copyWith(lastExerciseId: exerciseId))
          .then<void>(
            (_) {},
            onError: (Object error) {
              ref
                  .read(appLoggerProvider)
                  .warning('Could not remember the exercise: $error');
            },
          ),
    );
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

/// A still of a clip's file at a moment, for showing one moment of a rep.
///
/// Keyed by the file and the time in it, so a re-analysis that finds the same moment
/// reuses the picture. Null when the frame cannot be produced (no FFmpeg on this
/// platform, a missing file): the caller shows that instead of a picture.
final clipStillProvider = FutureProvider.autoDispose
    .family<Uint8List?, ({String relativePath, Duration at})>((ref, key) async {
      // Kept a while after the last viewer leaves: the rep under the playhead changes
      // as the video plays, and coming back to a rep should not decode it again.
      final link = ref.keepAlive();
      Timer? release;
      ref.onCancel(() => release = Timer(_stillRetention, link.close));
      ref.onResume(() => release?.cancel());
      ref.onDispose(() => release?.cancel());

      final service = ref.watch(posterFrameServiceProvider);
      if (!service.isAvailable) {
        return null;
      }
      final file = await ref.watch(clipFileProvider(key.relativePath).future);
      return service.extract(absolutePath: file.path, at: key.at);
    });

/// How long a still is kept after nothing shows it.
const Duration _stillRetention = Duration(minutes: 5);

/// Full analysis pipeline (frames -> pose -> reps -> metrics).
///
/// A single instance is shared per scope; the pipeline is stateless between runs
/// (all temporal state lives in the per-run tracker), which is what makes
/// cancelling and restarting an analysis safe.
final analysisPipelineProvider = Provider<AnalysisPipeline>((ref) {
  final stills = ref.watch(posterFrameServiceProvider);
  final storage = ref.watch(videoStorageProvider);
  return LocalAnalysisPipeline(
    frameSource: ref.watch(videoFrameSourceProvider),
    poseEstimator: ref.watch(poseEstimatorProvider),
    plateDetector: ref.watch(plateDetectorProvider),
    personSegmenter: ref.watch(personSegmenterProvider),
    stillAt: stills.isAvailable
        ? (clip, at) async => stills.extract(
            absolutePath: (await storage.resolve(clip.relativePath)).path,
            at: at,
          )
        : null,
  );
});

/// Finds the athlete's outline on a still, for judging a dip on it.
final personSegmenterProvider = Provider<PersonSegmenter?>((ref) {
  final settings = ref.watch(appSettingsProvider).value;
  if ((settings?.poseEngine ?? PoseEngineKind.mlKit) != PoseEngineKind.mlKit) {
    return null;
  }
  final segmenter = TflitePersonSegmenter(logger: ref.watch(appLoggerProvider));
  ref.onDispose(segmenter.dispose);
  return segmenter;
});
