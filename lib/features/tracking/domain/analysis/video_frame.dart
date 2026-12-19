import '../../../../core/constants/media_constants.dart';

/// One decoded frame handed to the computer-vision pipeline.
///
/// [timestamp] is *always* populated and is the only value analysis may use for
/// timing. Frame indices are not a clock: variable-frame-rate phone captures
/// and dropped frames make `index / fps` wrong by enough to corrupt velocity,
/// which is why [VideoFrame.timestamp] exists at all.
class VideoFrame {
  const VideoFrame({
    required this.index,
    required this.timestamp,
    required this.width,
    required this.height,
    this.bytes,
    this.filePath,
    this.lumaFilePath,
    this.rotationDegrees = 0,
  });

  /// Zero-based index in the *sampled* stream, not the source.
  final int index;

  /// Presentation time relative to the start of the clip's file.
  final Duration timestamp;

  final int width;
  final int height;

  /// Raw pixel payload (NV21/BGRA/JPEG depending on the decoder).
  ///
  /// Typed as `Object?` because the concrete format is a platform detail; the
  /// domain only guarantees it can be handed to a pose estimator together with
  /// [width]/[height].
  final Object? bytes;

  /// Absolute path of an encoded frame on disk, when the decoder writes files.
  ///
  /// This is the realistic extraction strategy: FFmpeg decodes and writes JPEGs
  /// far faster than Dart can, and ML Kit's `InputImage.fromFilePath` is its most
  /// reliable input on both platforms (it avoids colour-format conversion
  /// entirely). Preferred over [bytes] when both are present.
  final String? filePath;

  /// The same frame as a small binary PGM (8-bit grayscale), when the decoder writes
  /// one: the plate search reads it instead of decoding [filePath].
  final String? lumaFilePath;

  final int rotationDegrees;

  /// Whether this frame carries pixels in some form. A frame without pixels is
  /// still useful as a timing marker so rep segmentation can be tested without a
  /// decoder.
  bool get hasPixels => bytes != null || filePath != null;

  /// Whether this frame has a real aspect ratio.
  bool get hasDimensions => width > 0 && height > 0;

  /// Short edge in pixels, or `0` when unknown.
  int get shortEdgePx {
    if (!hasDimensions) {
      return 0;
    }
    return width < height ? width : height;
  }

  /// Aspect ratio, or `9 / 16` before the frame has been probed.
  double get aspectRatio => hasDimensions ? width / height : 9 / 16;
}

/// A plan describing which source frames the pipeline should process.
///
/// Building this is pure arithmetic, which is exactly why it is a value object:
/// the frame-rate/resolution handling can be unit-tested without a camera, a
/// decoder or a device.
class VideoSamplingPlan {
  const VideoSamplingPlan({
    required this.sourceFrameRate,
    required this.targetFrameRate,
    required this.windowStart,
    required this.windowEnd,
    required this.stride,
    required this.estimatedFrameCount,
    this.maxShortEdgePx,
  });

  /// Measured or assumed source frame rate (fps).
  final double sourceFrameRate;

  /// Requested processing frame rate (fps).
  final int targetFrameRate;

  /// In-point of the window of interest.
  final Duration windowStart;

  /// Out-point of the window of interest.
  final Duration windowEnd;

  /// Keep every Nth source frame. `1` means "process every frame".
  final int stride;

  /// Expected number of frames to be processed.
  final int estimatedFrameCount;

  /// Downscale long-edge target, when the source is larger than inference can
  /// afford.
  final int? maxShortEdgePx;

  /// Length of the window of interest.
  Duration get windowDuration {
    final value = windowEnd - windowStart;
    return value.isNegative ? Duration.zero : value;
  }

  /// Whether the plan drops frames (source is denser than the target rate).
  bool get isDownsampled => stride > 1;

  /// Effective processing frame rate after striding.
  double get effectiveFrameRate => sourceFrameRate / stride;

  /// Builds a plan for a clip's window.
  ///
  /// Handles the three real-world cases explicitly instead of assuming 30/60:
  ///
  /// * **Source slower than target** — never up-sample. Duplicating frames
  ///   fabricates motion that never happened and biases peak velocity low;
  ///   [AnalysisLimits.allowFrameDuplication] documents the decision.
  /// * **Source faster than target** — stride by an integer factor, keeping the
  ///   first frame of each group so rep *onsets* stay sharp.
  /// * **Unknown frame rate** — fall back to the capture fallback rate and let
  ///   the timestamp-driven pipeline correct for it at runtime.
  factory VideoSamplingPlan.forWindow({
    required Duration windowStart,
    required Duration windowEnd,
    required double sourceFrameRate,
    int targetFrameRate = AnalysisLimits.targetAnalysisFrameRate,
    int? sourceShortEdgePx,
    int maxShortEdgePx = 0,
  }) {
    final safeRate = sourceFrameRate > 0
        ? sourceFrameRate
        : CaptureLimits.fallbackFrameRate.toDouble();
    final safeTarget = targetFrameRate <= 0
        ? AnalysisLimits.targetAnalysisFrameRate
        : targetFrameRate;

    // Integer stride only: fractional striding needs a frame-accurate decoder
    // and gains nothing over the coarser rate for pose inference.
    final stride = safeRate <= safeTarget
        ? 1
        : (safeRate / safeTarget).round().clamp(1, 1 << 20);

    final window = windowEnd > windowStart
        ? windowEnd - windowStart
        : Duration.zero;
    final seconds = window.inMicroseconds / Duration.microsecondsPerSecond;
    final rawCount = (seconds * safeRate / stride).round();
    final capped = rawCount.clamp(0, AnalysisLimits.maximumFramesPerClip);

    final needsDownscale =
        maxShortEdgePx > 0 &&
        sourceShortEdgePx != null &&
        sourceShortEdgePx > maxShortEdgePx;

    return VideoSamplingPlan(
      sourceFrameRate: safeRate,
      targetFrameRate: safeTarget,
      windowStart: windowStart,
      windowEnd: windowEnd,
      stride: stride,
      estimatedFrameCount: capped,
      maxShortEdgePx: needsDownscale ? maxShortEdgePx : null,
    );
  }

  /// Whether a given source frame index should be processed.
  ///
  /// Offsets by the window start so the first processed frame is the first
  /// frame *inside* the trim window, not a frame that happens to be a multiple
  /// of [stride] globally.
  bool includesSourceFrame(int sourceFrameIndex, {required int firstFrameIndex}) =>
      (sourceFrameIndex - firstFrameIndex) % stride == 0;

  /// Timestamp of the `n`-th sampled frame, for testing and for a decoder that
  /// can only seek rather than stream.
  Duration timestampOfSample(int sampleIndex) {
    final stepMicros = (Duration.microsecondsPerSecond * stride / sourceFrameRate)
        .round();
    return windowStart + Duration(microseconds: stepMicros * sampleIndex);
  }

  @override
  String toString() =>
      'VideoSamplingPlan(${sourceFrameRate.toStringAsFixed(1)}fps -> '
      '${targetFrameRate}fps, stride $stride, $estimatedFrameCount frames)';
}
