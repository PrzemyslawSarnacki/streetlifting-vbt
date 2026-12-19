/// A request to write part of a recording to a new file.
class TrimRequest {
  const TrimRequest({
    required this.sourcePath,
    required this.outputPath,
    required this.start,
    required this.end,
  });

  final String sourcePath;

  /// Where the copy is written. An existing file is replaced.
  final String outputPath;

  final Duration start;
  final Duration end;

  Duration get duration => end - start;
}

/// Writes a trimmed copy of a video. The source file is never modified.
///
/// Separate from the trim *window* on a clip, which is only metadata: this is for the
/// athlete who wants the short video itself, to keep or to send to a coach.
abstract interface class VideoTrimmingService {
  bool get isAvailable;

  /// Throws an `AppException` when the copy could not be written.
  Future<void> trim(TrimRequest request);
}
