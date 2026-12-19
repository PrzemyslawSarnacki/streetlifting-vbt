import '../../core/constants/media_constants.dart';
import '../../core/utils/json_reader.dart';

/// Where a clip came from.
///
/// Survives into the data model because it changes behaviour: camera clips
/// carry a known frame rate and no audio, gallery clips are arbitrary media the
/// pipeline must probe and cannot assume anything about.
enum ClipSource {
  camera,
  gallery;

  String get label => switch (this) {
    ClipSource.camera => 'Recorded',
    ClipSource.gallery => 'Imported',
  };
}

/// Coarse resolution bands, used for UI badges and for deciding whether a clip
/// is worth analysing at full rate.
///
/// Deliberately bands rather than exact pixel counts: the overlay only needs to
/// say "this is fine" or "this will be coarse", and pinning exact presets would
/// break on the long tail of Android cameras that report odd sizes.
enum VideoQualityTier {
  low,
  hd,
  fullHd,
  ultraHd;

  String get label => switch (this) {
    VideoQualityTier.low => 'Low',
    VideoQualityTier.hd => 'HD',
    VideoQualityTier.fullHd => 'Full HD',
    VideoQualityTier.ultraHd => 'Ultra HD',
  };

  /// Whether this tier is detailed enough for a hip-crease / dip-depth verdict
  /// at normal filming distance.
  bool get isAnalysisGrade => this != VideoQualityTier.low;
}

/// A single video in the local library.
///
/// ## Why the trim window lives here
///
/// Trimming is a *non-destructive edit*: [trimStart]/[trimEnd] describe the
/// window of interest inside the source file. Nothing is re-encoded, which
/// means trimming is instant, lossless and reversible, and the analysis
/// pipeline can process exactly the same window without a temp file. A physical
/// export is a separate, optional operation.
///
/// ## Why [relativePath] and not an absolute path
///
/// iOS changes the app container's absolute path between installs and updates.
/// Storing the path relative to the media root keeps the library valid across
/// updates; [VideoStorage.resolve] re-anchors it.
class VideoClip {
  const VideoClip({
    required this.id,
    required this.relativePath,
    required this.recordedAt,
    required this.duration,
    this.source = ClipSource.camera,
    this.trimStart = Duration.zero,
    this.trimEnd = Duration.zero,
    this.width = 0,
    this.height = 0,
    this.frameRate,
    this.fileSizeBytes = 0,
    this.rotationDegrees = 0,
    this.posterRelativePath,
    this.exerciseId,
    this.liftSetId,
    this.note,
  });

  /// Stable, locally generated identifier (also the Hive key).
  final String id;

  /// Path relative to the media root, e.g. `videos/2026/12/03/1812--a1b2.mp4`.
  final String relativePath;

  final ClipSource source;

  /// When the lift happened (not when the file was imported).
  final DateTime recordedAt;

  /// Duration of the *source file*.
  final Duration duration;

  /// In-point of the window of interest. Always `>= Duration.zero`.
  final Duration trimStart;

  /// Out-point of the window of interest.
  ///
  /// Stored as [Duration.zero] for "never trimmed" so a legacy/default document
  /// is unambiguous, and normalised to [duration] by [effectiveTrimEnd].
  final Duration trimEnd;

  final int width;
  final int height;

  /// Measured frame rate, when known.
  ///
  /// `null` means "not probed" — gallery imports on the current build and any
  /// clip whose metadata could not be read. The pipeline never assumes a value:
  /// it derives timing from per-frame timestamps and only uses
  /// [effectiveFrameRate] for UI stepping and sampling plans.
  final double? frameRate;

  final int fileSizeBytes;

  /// The rotation the platform player applies to the decoded frames (90/180/270
  /// or 0). Informational: [width] and [height] are already the upright size.
  final int rotationDegrees;

  /// Relative path of a still from this clip, when one has been extracted.
  ///
  /// Used wherever a picture is more useful than playback — most importantly the plate
  /// confirmation, which is meaningless without one. Nullable because it is derived: an
  /// absent poster costs a picture, never a measurement.
  final String? posterRelativePath;

  /// Whether a poster has been extracted for this clip.
  bool get hasPoster => posterRelativePath != null && posterRelativePath!.isNotEmpty;

  /// Movement this clip belongs to, when the athlete picked one.
  final String? exerciseId;

  /// Logged set this clip is evidence for, when attached.
  final String? liftSetId;

  /// Free-text athlete/coach note.
  final String? note;

  // ---------------------------------------------------------------------------
  // Derived values
  // ---------------------------------------------------------------------------

  /// Out-point with [Duration.zero] resolved to the end of the clip.
  Duration get effectiveTrimEnd => trimEnd <= Duration.zero ? duration : trimEnd;

  /// Length of the window of interest.
  Duration get trimmedDuration {
    final value = effectiveTrimEnd - trimStart;
    return value.isNegative ? Duration.zero : value;
  }

  /// Whether the athlete narrowed the window from the full clip.
  ///
  /// A few milliseconds of slop are ignored so a trim that keeps essentially
  /// the whole clip does not get flagged as an edit.
  bool get isTrimmed =>
      trimStart > CompressionLimits.ignoredTrimSlop ||
      (effectiveTrimEnd < duration - CompressionLimits.ignoredTrimSlop &&
          duration > Duration.zero);

  /// Frame rate used for UI-level stepping and sampling plans.
  ///
  /// Falls back to the capture fallback rate, which is the most likely source
  /// rate for a phone clip whose container did not report one.
  double get effectiveFrameRate {
    final measured = frameRate;
    if (measured != null && measured > 0) {
      return measured;
    }
    return CaptureLimits.fallbackFrameRate.toDouble();
  }

  /// Whether the real frame rate is known (vs. assumed).
  bool get hasMeasuredFrameRate => frameRate != null && frameRate! > 0;

  /// Duration of a single frame at [effectiveFrameRate].
  Duration get frameDuration =>
      Duration(microseconds: (Duration.microsecondsPerSecond / effectiveFrameRate).round());

  /// Whether this clip is dense enough for reliable depth judgement.
  bool get hasSufficientFrameRate =>
      effectiveFrameRate >= CaptureLimits.minimumFrameRate;

  /// Display dimensions: the upright size, as the player reports it.
  ///
  /// Every clip's size comes from the platform player, which reports the size
  /// after rotation on Android (Media3 swaps it, or the platform view does) and on
  /// iOS. The rotation flag says only how the player turns the decoded frames.
  /// Swapping again for that flag turned a portrait clip into a landscape box and
  /// stretched the picture sideways.
  (int width, int height) get displayDimensions => (width, height);

  /// Display aspect ratio, or `9 / 16` before the file has been probed.
  double get aspectRatio {
    final (w, h) = displayDimensions;
    if (w <= 0 || h <= 0) {
      return 9 / 16;
    }
    return w / h;
  }

  bool get isPortrait => aspectRatio < 1;

  /// Short edge in pixels (0 when unknown).
  int get shortEdgePx {
    final (w, h) = displayDimensions;
    if (w <= 0 || h <= 0) {
      return 0;
    }
    return w < h ? w : h;
  }

  /// Resolution band derived from the short edge.
  VideoQualityTier get qualityTier {
    final edge = shortEdgePx;
    if (edge <= 0) {
      return VideoQualityTier.low;
    }
    if (edge >= CompressionLimits.ultraHdShortEdgePx) {
      return VideoQualityTier.ultraHd;
    }
    if (edge >= CompressionLimits.fullHdShortEdgePx) {
      return VideoQualityTier.fullHd;
    }
    if (edge >= CompressionLimits.hdShortEdgePx) {
      return VideoQualityTier.hd;
    }
    return VideoQualityTier.low;
  }

  /// Human-readable resolution, e.g. `1080p` or `1080×1920`.
  String get resolutionLabel {
    final (w, h) = displayDimensions;
    if (w <= 0 || h <= 0) {
      return 'Unknown';
    }
    final shortEdge = shortEdgePx;
    if (shortEdge == CompressionLimits.fullHdShortEdgePx) {
      return '1080p';
    }
    if (shortEdge == CompressionLimits.hdShortEdgePx) {
      return '720p';
    }
    if (shortEdge == CompressionLimits.ultraHdShortEdgePx) {
      return '4K';
    }
    return '${w < h ? w : h}p';
  }

  /// Human-readable frame rate, e.g. `60 fps` or `framerate unknown`.
  String get frameRateLabel => hasMeasuredFrameRate
      ? '${_trimTrailingZero(frameRate!)} fps'
      : '${effectiveFrameRate.toInt()} fps (assumed)';

  /// Human-readable file size.
  String get fileSizeLabel {
    if (fileSizeBytes <= 0) {
      return '—';
    }
    const kb = 1024;
    if (fileSizeBytes < kb * kb) {
      return '${(fileSizeBytes / kb).toStringAsFixed(0)} KB';
    }
    if (fileSizeBytes < kb * kb * kb) {
      return '${(fileSizeBytes / (kb * kb)).toStringAsFixed(1)} MB';
    }
    return '${(fileSizeBytes / (kb * kb * kb)).toStringAsFixed(2)} GB';
  }

  /// Whether the window of interest is long enough to be reviewable.
  bool get hasUsableTrimWindow =>
      trimmedDuration >= TrimmingLimits.minimumTrimDuration;

  /// Whether the clip is long enough that analysis is worth scheduling.
  ///
  /// Two independent gates: the window must be reviewable, and the resolution
  /// must be detailed enough for a depth verdict. Declaring a low-resolution
  /// clip "analysable" would produce confident, wrong numbers.
  bool get isAnalysable =>
      trimmedDuration >= TrimmingLimits.minimumTrimDuration &&
      qualityTier.isAnalysisGrade;

  /// Clamps a candidate trim window into the clip's bounds and enforces the
  /// minimum duration.
  ///
  /// Returns `null` when the requested window cannot be satisfied, which lets
  /// the caller show a validation message instead of silently producing a
  /// degenerate clip.
  ({Duration start, Duration end})? clampTrim(Duration start, Duration end) {
    if (duration <= Duration.zero) {
      return null;
    }
    final safeStart = start.isNegative ? Duration.zero : start;
    final safeEnd = end > duration ? duration : end;
    if (safeEnd - safeStart < TrimmingLimits.minimumTrimDuration) {
      return null;
    }
    // Normalise "essentially the whole clip" to the full range so it is not
    // reported as an edit.
    final normalisedStart = safeStart <= TrimmingLimits.edgeSnapTolerance
        ? Duration.zero
        : safeStart;
    final normalisedEnd = duration - safeEnd <= TrimmingLimits.edgeSnapTolerance
        ? duration
        : safeEnd;
    return (start: normalisedStart, end: normalisedEnd);
  }

  // ---------------------------------------------------------------------------
  // Copy / serialise
  // ---------------------------------------------------------------------------

  static const Object _unset = Object();

  VideoClip copyWith({
    String? relativePath,
    ClipSource? source,
    DateTime? recordedAt,
    Duration? duration,
    Duration? trimStart,
    Duration? trimEnd,
    int? width,
    int? height,
    Object? frameRate = _unset,
    int? fileSizeBytes,
    int? rotationDegrees,
    String? posterRelativePath,
    bool clearPoster = false,
    Object? exerciseId = _unset,
    Object? liftSetId = _unset,
    Object? note = _unset,
  }) {
    return VideoClip(
      id: id,
      relativePath: relativePath ?? this.relativePath,
      source: source ?? this.source,
      recordedAt: recordedAt ?? this.recordedAt,
      duration: duration ?? this.duration,
      trimStart: trimStart ?? this.trimStart,
      trimEnd: trimEnd ?? this.trimEnd,
      width: width ?? this.width,
      height: height ?? this.height,
      frameRate: identical(frameRate, _unset)
          ? this.frameRate
          : frameRate as double?,
      fileSizeBytes: fileSizeBytes ?? this.fileSizeBytes,
      rotationDegrees: rotationDegrees ?? this.rotationDegrees,
      posterRelativePath: clearPoster
          ? null
          : (posterRelativePath ?? this.posterRelativePath),
      exerciseId: identical(exerciseId, _unset)
          ? this.exerciseId
          : exerciseId as String?,
      liftSetId: identical(liftSetId, _unset)
          ? this.liftSetId
          : liftSetId as String?,
      note: identical(note, _unset) ? this.note : note as String?,
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'id': id,
    'relativePath': relativePath,
    'source': source.name,
    'recordedAt': recordedAt.toIso8601String(),
    'durationUs': duration.inMicroseconds,
    'trimStartUs': trimStart.inMicroseconds,
    'trimEndUs': trimEnd.inMicroseconds,
    'width': width,
    'height': height,
    'frameRate': frameRate,
    'fileSizeBytes': fileSizeBytes,
    'rotationDegrees': rotationDegrees,
    'posterRelativePath': posterRelativePath,
    'exerciseId': exerciseId,
    'liftSetId': liftSetId,
    'note': note,
  };

  /// Tolerant parser: a missing or corrupt field degrades to a safe default
  /// instead of losing the whole clip. Durations are stored in microseconds so
  /// sub-frame precision survives a JSON round-trip.
  factory VideoClip.fromJson(Map<String, dynamic> json) {
    return VideoClip(
      id: asString(json['id']),
      relativePath: asString(json['relativePath']),
      source: enumByNameOr(
        ClipSource.values,
        json['source'],
        ClipSource.camera,
      ),
      recordedAt: asDateTime(json['recordedAt']),
      duration: microsToDuration(json['durationUs']),
      trimStart: microsToDuration(json['trimStartUs']),
      trimEnd: microsToDuration(json['trimEndUs']),
      width: asInt(json['width']),
      height: asInt(json['height']),
      frameRate: asDoubleOrNull(json['frameRate']),
      fileSizeBytes: asInt(json['fileSizeBytes']),
      rotationDegrees: asInt(json['rotationDegrees']),
      posterRelativePath: asStringOrNull(json['posterRelativePath']),
      exerciseId: asStringOrNull(json['exerciseId']),
      liftSetId: asStringOrNull(json['liftSetId']),
      note: asStringOrNull(json['note']),
    );
  }

  @override
  String toString() =>
      'VideoClip($id, ${source.name}, $resolutionLabel@$frameRateLabel, '
      '${trimmedDuration.inMilliseconds}ms)';
}

/// Thresholds used by [VideoClip] and the storage layer.
///
/// Grouped separately from [MediaStorageLayout] because these are *semantic*
/// limits about the video, not about where it is kept.
abstract final class CompressionLimits {
  /// Trims smaller than this are treated as "no edit" so rounding noise from
  /// the timeline does not mark every clip as trimmed.
  static const Duration ignoredTrimSlop = Duration(milliseconds: 50);

  /// Short-edge pixel count at or above which a clip counts as 720p.
  static const int hdShortEdgePx = 720;

  /// Short-edge pixel count at or above which a clip counts as 1080p.
  static const int fullHdShortEdgePx = 1080;

  /// Short-edge pixel count at or above which a clip counts as 4K.
  static const int ultraHdShortEdgePx = 2160;
}

String _trimTrailingZero(double value) {
  final rounded = value.roundToDouble();
  if ((value - rounded).abs() < 0.05) {
    return rounded.toInt().toString();
  }
  return value.toStringAsFixed(1);
}
