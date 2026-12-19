import 'dart:async';
import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/config/app_config.dart';
import '../../../core/constants/media_constants.dart';
import '../../../core/di/providers.dart';
import '../../../core/error/app_exception.dart';
import '../../../core/error/result.dart';
import '../../../domain/entities/video_clip.dart';
import '../domain/capture_profile.dart';
import '../domain/usecases/import_video_clip.dart';
import 'capture_state.dart';
import 'tracking_providers.dart';

/// Owns the platform camera and drives a recording from "open" to "in library".
///
/// ## Why a Notifier and not a widget-owned controller
///
/// The camera is a scarce, power-hungry, permission-gated resource. Putting its
/// lifecycle in a Riverpod notifier means:
///
/// * the `autoDispose` provider releases the hardware the moment the record
///   screen is popped — including the hardware lock that otherwise blocks other
///   apps from opening the camera;
/// * `start`/`stop` cannot race with a rebuild, because the state transitions
///   live in one place;
/// * widget tests can overrides the provider with a fake and never touch a
///   platform channel.
///
/// ## Frame-rate / resolution degradation
///
/// The plugin offers no capability query, so [initialise] walks
/// `CaptureProfileResolver.fallbackLadder` and keeps the first profile that
/// initialises. The rung that won is surfaced through [CaptureReady] so the UI
/// can tell the athlete they are on 720p30 rather than pretending everything is
/// fine.
class CameraCaptureController extends Notifier<CaptureStatus> {
  CameraController? _camera;
  AppLifecycleListener? _lifecycle;
  Timer? _ticker;
  DateTime? _recordingStartedAt;
  CaptureProfile? _activeProfile;
  CaptureLens _lens = CaptureLens.back;
  bool _flashEnabled = false;
  bool _busy = false;
  bool _disposed = false;
  int _actualFrameRate = 0;

  /// Set by the live referee before [initialise]: 720p at 30 fps, whatever the
  /// settings say. Every frame of the image stream crosses from the platform to Dart,
  /// and at 1080p60 that is 180 MB a second the referee would mostly drop.
  bool _forLiveJudging = false;

  /// Exposed for the preview widget only; no other layer needs it.
  CameraController? get camera => _camera;

  @override
  CaptureStatus build() {
    ref.onDispose(_release);
    _lifecycle = AppLifecycleListener(
      onInactive: _handleInactive,
      onResume: _handleResume,
    );
    // Nothing is touched here: opening the camera in `build()` would do platform
    // work during a widget tree build. The screen calls [initialise].
    return const CaptureInitialising();
  }

  // ---------------------------------------------------------------------------
  // Initialisation
  // ---------------------------------------------------------------------------

  /// Opens the camera for the live referee: a lighter profile, frames available.
  Future<void> initialiseForLiveJudging() {
    _forLiveJudging = true;
    return initialise();
  }

  /// Opens the camera. Safe to call repeatedly; a no-op while already open.
  Future<void> initialise() async {
    if (_busy || _camera != null) {
      return;
    }
    _busy = true;
    _setState(const CaptureInitialising());

    try {
      final cameras = await availableCameras();
      if (cameras.isEmpty) {
        throw const UnsupportedException(
          'No camera was found on this device. You can still import a video '
          'from your gallery.',
        );
      }

      final description = _pickCamera(cameras, _lens);
      if (description == null) {
        throw UnsupportedException(
          'This device has no ${_lens.label.toLowerCase()}.',
        );
      }

      final settings = ref.read(appSettingsProvider).value;
      final requestedFps = _forLiveJudging
          ? CaptureLimits.fallbackFrameRate
          : _requestedFrameRate(settings?.effectiveFrameRate);
      final ladder = CaptureProfileResolver.fallbackLadder(
        requestedFrameRate: requestedFps,
        preferredShortEdgePx: _forLiveJudging
            ? 720
            : CaptureLimits.preferredShortEdgePx,
      );

      final opened = await _openFirstWorkingCamera(description, ladder);
      _camera = opened.controller;
      _activeProfile = opened.profile;
      _actualFrameRate = opened.frameRate;

      _setState(
        CaptureReady(
          requestedProfile: opened.profile,
          actualFrameRate: opened.frameRate,
          actualShortEdgePx: opened.shortEdgePx,
          lens: description.lensDirection == CameraLensDirection.front
              ? CaptureLens.front
              : CaptureLens.back,
          hasFlash: opened.hasFlash,
          flashEnabled: _flashEnabled,
        ),
      );
    } on AppException catch (error) {
      _setState(CaptureFailed(error));
      _logWarning('Camera initialisation failed: ${error.message}');
    } catch (error) {
      final described = _describePlatformError(error);
      _setState(CaptureFailed(described));
      _logWarning('Camera initialisation failed: $error');
    } finally {
      _busy = false;
    }
  }

  /// Tries each profile until one initialises, then reports the measured result.
  ///
  /// Each failed attempt disposes its controller immediately: a leaked
  /// `CameraController` keeps the camera session alive and makes every following
  /// attempt fail with "camera already in use".
  Future<_OpenedCamera> _openFirstWorkingCamera(
    CameraDescription description,
    List<CaptureProfile> ladder,
  ) async {
    Object? lastError;

    for (final profile in ladder) {
      final controller = CameraController(
        description,
        _presetFor(profile.shortEdgePx),
        enableAudio: AppConfig.captureAudio,
        fps: profile.frameRate,
        // The formats ML Kit reads straight from the camera's buffer: NV21 on
        // Android, BGRA on iOS. Only the image stream uses them; recording does not.
        imageFormatGroup: Platform.isIOS
            ? ImageFormatGroup.bgra8888
            : ImageFormatGroup.nv21,
      );

      try {
        await controller.initialize();
        final previewSize = controller.value.previewSize;
        final shortEdgePx = previewSize == null
            ? profile.shortEdgePx
            : previewSize.shortestSide.round();

        return _OpenedCamera(
          controller: controller,
          profile: profile,
          frameRate: profile.frameRate,
          shortEdgePx: shortEdgePx,
          hasFlash: description.lensDirection != CameraLensDirection.front,
        );
      } catch (error) {
        lastError = error;
        _logWarning('Capture profile ${profile.label} unavailable: $error');
        await controller.dispose();
      }
    }

    // Every rung failed. A permission denial is the most useful diagnosis, so
    // check for it before falling back to a generic message.
    throw _describePlatformError(lastError ?? 'unknown camera error');
  }

  /// Requested capture rate, clamped to what the app is willing to use.
  int _requestedFrameRate(int? configured) {
    final value = configured ?? AppConfig.cameraTargetFps;
    if (value < CaptureLimits.minimumFrameRate) {
      return CaptureLimits.fallbackFrameRate;
    }
    return value;
  }

  static CameraDescription? _pickCamera(
    List<CameraDescription> cameras,
    CaptureLens lens,
  ) {
    final wanted = lens == CaptureLens.front
        ? CameraLensDirection.front
        : CameraLensDirection.back;
    for (final camera in cameras) {
      if (camera.lensDirection == wanted) {
        return camera;
      }
    }
    // A device without the requested lens still has *a* camera; filming with
    // the wrong one beats a dead screen.
    return cameras.first;
  }

  static ResolutionPreset _presetFor(int shortEdgePx) {
    if (shortEdgePx >= 2160) {
      return ResolutionPreset.ultraHigh;
    }
    if (shortEdgePx >= 1080) {
      return ResolutionPreset.veryHigh;
    }
    if (shortEdgePx >= 720) {
      return ResolutionPreset.high;
    }
    if (shortEdgePx >= 480) {
      return ResolutionPreset.medium;
    }
    return ResolutionPreset.low;
  }

  // ---------------------------------------------------------------------------
  // Recording
  // ---------------------------------------------------------------------------

  /// Streams preview frames to [onFrame] without recording.
  Future<void> startFrames(void Function(CameraImage image) onFrame) async {
    final controller = _camera;
    if (controller == null ||
        !controller.value.isInitialized ||
        controller.value.isStreamingImages) {
      return;
    }
    try {
      await controller.startImageStream(onFrame);
    } catch (error) {
      _logWarning('Could not stream camera frames: $error');
    }
  }

  /// Stops the frames started by [startFrames] or [startRecording].
  Future<void> stopFrames() async {
    final controller = _camera;
    if (controller == null || !controller.value.isStreamingImages) {
      return;
    }
    try {
      await controller.stopImageStream();
    } catch (error) {
      _logWarning('Could not stop the camera frames: $error');
    }
  }

  /// Starts a recording. No-op when the camera is not ready.
  ///
  /// With [onFrame], the frames being recorded are also handed to it.
  Future<void> startRecording({
    void Function(CameraImage image)? onFrame,
  }) async {
    final controller = _camera;
    if (controller == null ||
        !controller.value.isInitialized ||
        controller.value.isRecordingVideo ||
        _busy) {
      return;
    }

    try {
      if (onFrame != null) {
        // The recording brings its own stream; a running one would refuse it.
        await stopFrames();
      }
      await controller.startVideoRecording(onAvailable: onFrame);
      _recordingStartedAt = DateTime.now();
      _startTicker();
      _publishRecordingState(Duration.zero);
    } catch (error) {
      _logWarning('Could not start recording: $error');
      _setState(CaptureFailed(_describePlatformError(error)));
    }
  }

  /// Stops the recording and imports it into the library.
  ///
  /// On success the controller publishes [CaptureSaved] and **stops there**: the
  /// screen navigates to the clip and then calls [acknowledgeSaved] to return the
  /// camera to [CaptureReady] for the next set. Publishing "ready" immediately
  /// would clobber the saved clip before the screen could ever see it.
  ///
  /// On failure the error is published as [CaptureFailed] so the screen can
  /// render it.
  Future<void> stopRecording() async {
    final controller = _camera;
    if (controller == null ||
        !controller.value.isInitialized ||
        !controller.value.isRecordingVideo ||
        _busy) {
      return;
    }

    _busy = true;
    _stopTicker();
    final startedAt = _recordingStartedAt ?? DateTime.now();
    final elapsed = DateTime.now().difference(startedAt);
    _recordingStartedAt = null;

    try {
      final file = await controller.stopVideoRecording();
      await stopFrames();
      _setState(CaptureSaving(elapsed: elapsed));

      final importClip = ref.read(importVideoClipUseCaseProvider);
      final result = await importClip(
        ImportVideoInput(
          sourceFile: File(file.path),
          source: ClipSource.camera,
          exerciseId: ref.read(selectedExerciseIdProvider),
          recordedAt: startedAt,
        ),
      );

      // The camera writes into the app cache; the library now owns its own copy.
      unawaited(_deleteQuietly(File(file.path)));

      final failure = result.failureOrNull;
      if (failure != null) {
        _setState(CaptureFailed(FailureException(failure)));
        return;
      }

      final clip = result.valueOrNull;
      if (clip == null) {
        _setState(
          const CaptureFailed(
            VideoProcessingException('The recording could not be saved.'),
          ),
        );
        return;
      }

      _setState(CaptureSaved(clip: clip));
    } catch (error) {
      _logWarning('Could not stop recording: $error');
      _setState(CaptureFailed(_describePlatformError(error)));
    } finally {
      _busy = false;
    }
  }

  /// Toggles the torch. Silently ignores devices without one.
  Future<void> toggleFlash() async {
    final controller = _camera;
    final current = state;
    if (controller == null || current is! CaptureReady || !current.hasFlash) {
      return;
    }

    final next = !current.flashEnabled;
    try {
      await controller.setFlashMode(
        next ? FlashMode.torch : FlashMode.off,
      );
      _flashEnabled = next;
      _setState(
        CaptureReady(
          requestedProfile: current.requestedProfile,
          actualFrameRate: current.actualFrameRate,
          actualShortEdgePx: current.actualShortEdgePx,
          lens: current.lens,
          hasFlash: current.hasFlash,
          flashEnabled: next,
        ),
      );
    } catch (error) {
      _logWarning('Could not toggle the torch: $error');
    }
  }

  /// Switches between the rear and front camera.
  Future<void> switchLens() async {
    final current = state;
    if (_busy ||
        current is CaptureRecording ||
        current is CaptureSaving ||
        _camera == null) {
      return;
    }

    _lens = _lens == CaptureLens.back ? CaptureLens.front : CaptureLens.back;
    await _releaseCamera();
    await initialise();
  }

  /// Clears a [CaptureSaved] state so the screen stops reacting to it.
  void acknowledgeSaved() {
    if (state is CaptureSaved) {
      _publishReadyOrFail();
    }
  }

  /// Retries after a [CaptureFailed] (used by the error view's action).
  Future<void> retry() async {
    await _releaseCamera();
    await initialise();
  }

  // ---------------------------------------------------------------------------
  // Lifecycle
  // ---------------------------------------------------------------------------

  /// The app went to the background: stop the recording (preserving the footage)
  /// and release the camera so the OS does not kill the session.
  void _handleInactive() {
    if (state is CaptureRecording) {
      unawaited(stopRecording());
      return;
    }
    unawaited(_releaseCamera());
  }

  /// The app came back: reopen the camera if we released it.
  void _handleResume() {
    if (_camera == null && state is! CaptureFailed) {
      unawaited(initialise());
    }
  }

  // ---------------------------------------------------------------------------
  // Internals
  // ---------------------------------------------------------------------------

  void _startTicker() {
    _ticker?.cancel();
    _ticker = Timer.periodic(const Duration(milliseconds: 100), (_) {
      final startedAt = _recordingStartedAt;
      if (startedAt == null || _disposed) {
        return;
      }
      final elapsed = DateTime.now().difference(startedAt);

      if (elapsed >= CaptureLimits.maxClipDuration) {
        // Auto-stop before the file grows unbounded. The clip is still saved;
        // truncating the footage would lose the set the athlete actually did.
        unawaited(stopRecording());
        return;
      }

      _publishRecordingState(elapsed);
    });
  }

  void _stopTicker() {
    _ticker?.cancel();
    _ticker = null;
  }

  void _publishRecordingState(Duration elapsed) {
    final current = state;
    final frameRate = current is CaptureReady
        ? current.actualFrameRate
        : _actualFrameRate;
    _setState(
      CaptureRecording(
        elapsed: elapsed,
        actualFrameRate: frameRate,
        lens: _lens,
        isApproachingLimit:
            elapsed >=
                CaptureLimits.maxClipDuration -
                    const Duration(seconds: 10),
      ),
    );
  }

  void _publishReadyOrFail() {
    final controller = _camera;
    final profile = _activeProfile;
    if (controller == null || profile == null) {
      _setState(const CaptureInitialising());
      return;
    }
    _setState(
      CaptureReady(
        requestedProfile: profile,
        actualFrameRate: _actualFrameRate,
        actualShortEdgePx: controller.value.previewSize == null
            ? profile.shortEdgePx
            : controller.value.previewSize!.shortestSide.round(),
        lens: _lens,
        hasFlash: controller.description.lensDirection != CameraLensDirection.front,
        flashEnabled: _flashEnabled,
      ),
    );
  }

  Future<void> _releaseCamera() async {
    _stopTicker();
    _recordingStartedAt = null;
    final controller = _camera;
    _camera = null;
    if (controller == null) {
      return;
    }
    try {
      await controller.dispose();
    } catch (error) {
      _logWarning('Camera dispose failed: $error');
    }
  }

  void _release() {
    _disposed = true;
    _lifecycle?.dispose();
    _lifecycle = null;
    _stopTicker();
    final controller = _camera;
    _camera = null;
    // `ref.onDispose` is synchronous; the platform release cannot be awaited.
    unawaited(controller?.dispose() ?? Future<void>.value());
  }

  Future<void> _deleteQuietly(File file) async {
    try {
      if (await file.exists()) {
        await file.delete();
      }
    } on FileSystemException catch (error) {
      _logWarning('Could not delete the camera temp file: $error');
    }
  }

  void _setState(CaptureStatus next) {
    if (_disposed) {
      return;
    }
    state = next;
  }

  void _logWarning(String message) {
    ref.read(appLoggerProvider).warning(message);
  }

  /// Converts plugin errors into the app's typed hierarchy so the UI can show
  /// actionable copy (permission, hardware busy) instead of a stack trace.
  AppException _describePlatformError(Object error) {
    if (error is AppException) {
      return error;
    }
    if (error is CameraException) {
      final code = error.code.toLowerCase();
      if (code.contains('access') || code.contains('permission')) {
        return PermissionException(
          'LiftJudge needs camera access to record a set. '
          'Enable it in system settings and try again.',
          cause: error,
        );
      }
      if (code.contains('audio')) {
        return PermissionException(
          'Microphone access was denied. Recordings continue without audio.',
          cause: error,
        );
      }
      return UnsupportedException(
        error.description ?? 'This camera could not be opened.',
        cause: error,
      );
    }
    return VideoProcessingException(
      'The camera could not be started on this device.',
      cause: error,
    );
  }
}

/// Internal result of a successful camera open.
class _OpenedCamera {
  const _OpenedCamera({
    required this.controller,
    required this.profile,
    required this.frameRate,
    required this.shortEdgePx,
    required this.hasFlash,
  });

  final CameraController controller;
  final CaptureProfile profile;
  final int frameRate;
  final int shortEdgePx;
  final bool hasFlash;
}
