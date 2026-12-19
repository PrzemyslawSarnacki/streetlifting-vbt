/// Capture, playback, trimming and storage tuning for the video pipeline.
///
/// Everything the media feature can be tuned by lives here. Screens read these
/// values indirectly through services, so a coach-facing setting (later) only
/// has to change the value that reaches [CaptureProfile], not every widget.
///
/// Physical units are documented per field — the pipeline mixes seconds,
/// frames, bytes and pixels and silently mixing them is the usual bug source.
library;

/// Resolution and frame-rate policy for camera capture.
abstract final class CaptureLimits {
  /// Frame rate requested from the camera when the device supports it.
  ///
  /// 60 fps halves the timing error of peak velocity versus 30 fps, which is
  /// the single largest accuracy lever for VBT. See
  /// [TrackingLimits.preferredFrameRate].
  static const int preferredFrameRate = 60;

  /// Frame rate used when the device cannot sustain [preferredFrameRate].
  static const int fallbackFrameRate = 30;

  /// Hard lower bound. Below 30 fps the ROM resolution is too coarse for a
  /// reliable depth judgement, so recording is still allowed but flagged.
  static const int minimumFrameRate = 24;

  /// Capture resolution requested from the platform camera.
  ///
  /// 1080p is the sweet spot: enough detail for a hip-crease judgement at
  /// phone-against-the-wall distance, cheap enough to encode on mid-range
  /// hardware. The platform silently downgrades when unsupported.
  static const int preferredShortEdgePx = 1080;

  /// Upper bound on a single clip. Guards against a forgotten recording
  /// filling the device; long enough for a 10-rep heavy set plus walk-in.
  static const Duration maxClipDuration = Duration(minutes: 5);

  /// Below this a recording is treated as an accidental tap and discarded.
  static const Duration minimumClipDuration = Duration(milliseconds: 600);

  /// Ignore recordings shorter than this when importing from the gallery —
  /// they are usually accidental taps in the system picker.
  static const Duration minimumImportDuration = Duration(milliseconds: 300);

  /// Recording bit rate (bits per second) for 1080p60.
  ///
  /// Higher than the platform default because fast barbell motion produces
  /// large inter-frame deltas that would otherwise smear, hurting keypoint
  /// accuracy far more than the extra bytes cost.
  static const int preferredVideoBitrate = 12000000;
}

/// Playback behaviour, including slow motion.
abstract final class PlaybackLimits {
  /// Playback rates offered in the player, slowest first.
  ///
  /// Video-based form review is done almost entirely at 0.25x–0.5x. 1.0x is
  /// kept for orientation, 2.0x is deliberately absent: watching a lift faster
  /// than real time has no coaching value and only encourages skipping frames.
  static const List<double> speedOptions = <double>[0.25, 0.5, 1.0];

  /// Rate applied when a clip is opened. Slow by default because the primary
  /// use case is judging a rep, not watching a video.
  static const double defaultSpeed = 0.5;

  /// Frame duration assumed when a clip's real frame rate is unknown.
  ///
  /// Used only for single-frame stepping; analysis never assumes a rate and
  /// always derives timing from [VideoFrame.timestamp].
  static const Duration assumedFrameDuration = Duration(milliseconds: 33);

  /// Debounce before seeking while the user scrubs, so a fling does not queue
  /// dozens of platform seek calls on a mid-range device.

  /// Minimum interval between seeks while a trim handle is being dragged.
  ///
  /// A platform seek is a round-trip through the decoder; issuing one per pointer
  /// event floods it and the preview falls further behind than if it were not
  /// seeking at all. 60 ms is ~16 updates per second, which reads as continuous
  /// motion while leaving the decoder room to finish each seek.
  static const Duration scrubSeekThrottle = Duration(milliseconds: 60);

  /// How far a trim handle drag must travel before another preview seek is worth
  /// issuing, as a fraction of the clip.
  ///
  /// Without this a slow drag at a high zoom level would request dozens of seeks
  /// for sub-frame movements the athlete cannot see anyway.
  static const double scrubMinimumProgress = 0.002;

  /// Number of frames moved by one tap of the frame-step buttons.
  static const int frameStepCount = 1;
}

/// Poster and thumbnail limits.
abstract final class PosterLimits {
  /// Short edge a poster is downscaled to (pixels).
  ///
  /// Large enough to show a plate clearly in the confirmation sheet, small enough that a
  /// library of a thousand clips does not cost a gigabyte of stills.
  static const int shortEdgePx = 540;
}

/// Manual trimming limits.
abstract final class TrimmingLimits {
  /// Shortest clip a trim may produce. Below this the result is not reviewable.
  static const Duration minimumTrimDuration = Duration(milliseconds: 500);

  /// A trim closer than this to either edge is normalised to the edge, so a
  /// "trim" that keeps 99% of the clip does not look like an edit.
  static const Duration edgeSnapTolerance = Duration(milliseconds: 150);

  /// Extra footage a lossless copy may start with before it is re-encoded instead.
  ///
  /// A copy can only begin on a keyframe. Phones write one about every second, so the
  /// extra is normally under a second. Some re-compressed videos have one every ten.
  static const Duration maximumCopyOverrun = Duration(seconds: 2);

  /// Width of the draggable trim handles (logical pixels).
  static const double handleWidth = 22;

  /// Extra vertical hit area around a handle so it is thumb-friendly.
  static const double handleHitPadding = 18;

  /// Minimum visual gap between the two handles at maximum zoom-out.
  static const double minimumHandleGap = 24;
}

/// On-disk layout for recorded and imported clips.
///
/// Clips are grouped by year/month/day inside the app documents directory:
///
/// ```text
/// <documents>/lift_judge_media/videos/2026/12/03/181255--a1b2c3d4.mp4
/// ```
///
/// The folder hierarchy is the "good organisation" requirement: it keeps a
/// session's clips adjacent for manual recovery through a file manager, makes
/// a date-range delete a directory operation, and means the Hive metadata is a
/// cache that can be rebuilt by walking the tree.
abstract final class MediaStorageLayout {
  /// Root media folder inside the app documents directory.
  static const String mediaRootDirectory = 'lift_judge_media';

  /// Sub-folder that holds video files.
  static const String videoDirectory = 'videos';

  /// Directory used when a rename must be atomic (write-then-move).
  static const String stagingDirectory = '.staging';

  /// File extension for all clips.
  static const String videoExtension = '.mp4';

  /// File extension for a clip's poster still.
  ///
  /// JPEG rather than PNG: a poster is a photograph, and the size difference on a phone
  /// matters when every analysed clip keeps one.
  static const String posterExtension = '.jpg';

  /// Characters allowed in a generated file name, besides digits.
  static const String timestampFormat = 'HHmmss';

  /// Length of the random suffix that makes file names unique within a second.
  static const int uniqueSuffixLength = 8;

  /// Extensions accepted by the gallery importer.
  static const List<String> supportedImportExtensions = <String>[
    '.mp4',
    '.mov',
    '.m4v',
    '.webm',
    '.3gp',
  ];
}

/// Sampling policy handed to the computer-vision pipeline.
abstract final class AnalysisLimits {
  /// Frame rate requested from the decoder when the source has more frames.
  ///
  /// Pose inference runs far below capture rate on mid-range hardware, so the
  /// frame source downsamples rather than trying to "keep up". 30 fps still
  /// resolves a 0.5 m rep well inside the 1 cm depth tolerance.
  static const int targetAnalysisFrameRate = 30;

  /// Never up-sample: processing more frames than the source contains only
  /// duplicates work and biases velocity estimates.
  static const bool allowFrameDuplication = false;

  /// Upper bound on frames per clip, as a safety net against runaway sessions.
  static const int maximumFramesPerClip = 12000;
}
