import '../../../../core/error/app_exception.dart';
import '../../../../domain/entities/video_clip.dart';
import 'video_frame.dart';

/// Contract for decoding a clip into frames.
///
/// This is the seam the computer-vision work plugs into. Phase 2 ships the
/// contract plus a disabled implementation; Phase 3 provides a decoder (Media
/// Codec on Android, AVFoundation on iOS) and nothing upstream changes.
///
/// Design notes:
/// * `Stream` rather than a callback or a pull loop, so a consumer can pause
///   inference (backpressure) without the decoder spinning.
/// * The stream is single-subscription and self-closing: the implementation owns
///   the platform decoder and must release it when the stream ends or errors.
/// * Cancelling the subscription must stop decoding promptly; a 60-second clip
///   is ~3600 frames and letting it run after the screen is gone drains battery.
abstract interface class VideoFrameSource {
  /// Human-readable backend, surfaced in the analysis screen's diagnostics.
  String get backendName;

  /// Whether a real decoder is available in this build.
  bool get isAvailable;

  /// Decodes [clip] and emits frames according to [plan].
  ///
  /// The window in [plan] is honoured: frames outside
  /// `[windowStart, windowEnd]` are not emitted.
  Stream<VideoFrame> frames(VideoClip clip, VideoSamplingPlan plan);
}

/// Explicit "not wired yet" decoder.
///
/// Throwing a typed exception keeps the failure legible in the UI instead of
/// producing a stream that silently emits nothing (which looks like a corrupt
/// video to the athlete).
class UnavailableVideoFrameSource implements VideoFrameSource {
  const UnavailableVideoFrameSource();

  @override
  String get backendName => 'Platform decoder (scheduled for Phase 3)';

  @override
  bool get isAvailable => false;

  @override
  Stream<VideoFrame> frames(VideoClip clip, VideoSamplingPlan plan) {
    throw const VideoProcessingException(
      'Frame decoding is not available in this build. '
      'Video recording, playback and trimming are unaffected.',
    );
  }
}
