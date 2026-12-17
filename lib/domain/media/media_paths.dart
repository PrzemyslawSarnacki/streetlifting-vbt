import 'package:path/path.dart' as p;

import '../../core/constants/media_constants.dart';

/// Pure path construction for the media library.
///
/// Kept separate from `VideoStorage` because it must be testable without a
/// filesystem and because the layout is a *contract*: the library browser, the
/// "reclaim space" feature and the future background sync all derive paths from
/// here instead of string-concatenating their own.
///
/// All relative paths are POSIX-style (`/`), never platform separators, so a
/// metadata document written on Android opens on iOS. `VideoStorage.resolve`
/// converts to a native path at the last moment.
abstract final class MediaPaths {
  /// Builds the relative path for a newly adopted clip.
  ///
  /// Layout: `videos/<yyyy>/<MM>/<dd>/<yyyyMMdd>--<HHmmss>--<suffix>.mp4`
  ///
  /// * Date folders make a manual recovery through a file manager tractable and
  ///   turn "delete last week" into one directory removal.
  /// * The leading date/time keeps files sortable by name alone, which matters
  ///   when the Hive index is lost.
  /// * The id suffix guarantees uniqueness when two clips start in the same
  ///   second (a common case when re-recording a failed lift).
  ///
  /// The clip source is deliberately *not* encoded in the name: an imported and
  /// a recorded clip of the same lift are equally valid evidence, and encoding
  /// it would tempt code to treat them differently.
  static String buildClipPath({
    required DateTime timestamp,
    required String id,
  }) {
    final year = _pad(timestamp.year, 4);
    final month = _pad(timestamp.month, 2);
    final day = _pad(timestamp.day, 2);
    final time = '${_pad(timestamp.hour, 2)}${_pad(timestamp.minute, 2)}'
        '${_pad(timestamp.second, 2)}';
    final suffix = suffixFor(id);

    return p.posix.join(
      MediaStorageLayout.videoDirectory,
      year,
      month,
      day,
      '$year$month$day--$time--$suffix${MediaStorageLayout.videoExtension}',
    );
  }

  /// Relative path of a physically exported (re-encoded) trim.
  ///
  /// Derived from the source path rather than a new random id so the export sits
  /// next to its source and is trivially garbage-collected with it.
  static String buildExportPath(String sourceRelativePath) {
    final withoutExtension = p.posix.withoutExtension(sourceRelativePath);
    return '$withoutExtension--trimmed${MediaStorageLayout.videoExtension}';
  }

  /// Relative path of a clip's poster (reference) still.
  ///
  /// Sits beside the clip with a deterministic name so it is collected by the same
  /// delete that removes the video, and so a lost metadata row never strands a stray
  /// image. The poster is a downscaled frame from the analysis run, shown wherever a
  /// still is more useful than playback — most importantly the plate confirmation, which
  /// is meaningless without a picture of the plate being confirmed.
  static String buildPosterPath(String sourceRelativePath) {
    final withoutExtension = p.posix.withoutExtension(sourceRelativePath);
    return '$withoutExtension--poster${MediaStorageLayout.posterExtension}';
  }

  /// Directory (relative) that holds a clip, used for de-duplicating empty
  /// folders after a delete.
  static String directoryOf(String relativePath) => p.posix.dirname(relativePath);

  /// Human-safe short suffix derived from an id.
  ///
  /// Only `[a-z0-9]` survives, so the name is valid on every filesystem and
  /// cannot accidentally contain a separator or a Windows-reserved character.
  static String suffixFor(String id) {
    final cleaned = id.toLowerCase().replaceAll(RegExp('[^a-z0-9]'), '');
    if (cleaned.isEmpty) {
      return 'clip';
    }
    final length = cleaned.length < MediaStorageLayout.uniqueSuffixLength
        ? cleaned.length
        : MediaStorageLayout.uniqueSuffixLength;
    return cleaned.substring(0, length);
  }

  /// Whether [relativePath] points at a file type the importer accepts.
  static bool hasSupportedExtension(String relativePath) {
    final extension = p.posix.extension(relativePath).toLowerCase();
    return MediaStorageLayout.supportedImportExtensions.contains(extension);
  }

  static String _pad(int value, int width) =>
      value.toString().padLeft(width, '0');
}
