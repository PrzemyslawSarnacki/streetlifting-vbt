import 'dart:io';
import 'dart:typed_data';

/// A file that has been copied into the app's media library.
class StoredVideo {
  const StoredVideo({
    required this.relativePath,
    required this.sizeBytes,
  });

  /// POSIX-style path relative to the media root.
  final String relativePath;

  final int sizeBytes;
}

/// Contract for the physical side of the video library.
///
/// Separated from the metadata repository so each can be tested independently:
/// the repository needs no filesystem, and the storage needs no database.
abstract interface class VideoStorage {
  /// Creates the directory tree once at startup. Idempotent.
  Future<void> initialise();

  /// Absolute path of the current install's media root.
  Future<Directory> root();

  /// Resolves a stored relative path to an absolute [File].
  Future<File> resolve(String relativePath);

  /// Copies [source] into the library under a generated name.
  ///
  /// The copy (rather than a move) is deliberate: the camera writes to a temp
  /// directory the OS may purge at any time, and gallery picks are
  /// system-managed caches. Owning our own copy is the only way the library
  /// survives.
  Future<StoredVideo> adopt(
    File source, {
    required String clipId,
    required DateTime timestamp,
  });

  /// Deletes a stored clip. Missing files are not an error (idempotent).
  Future<void> delete(String relativePath);

  /// Writes bytes to a derived path inside the library (a poster, a still).
  ///
  /// Derived files are overwritten in place rather than staged: they can always be
  /// regenerated from the clip, so an interrupted write costs a re-extraction, not a
  /// corrupted library. [relativePath] must stay inside the media root.
  Future<void> writeDerived(String relativePath, Uint8List bytes);

  Future<bool> exists(String relativePath);

  /// Size in bytes, or `0` when the file is missing.
  Future<int> sizeOf(String relativePath);

  /// Every video file currently on disk, as relative POSIX paths.
  ///
  /// Used by the orphan sweep: files with no metadata row are recoverable, and
  /// rows with no file are markable as missing. Without this, one interrupted
  /// import silently leaks storage forever.
  Future<List<String>> listStoredPaths();

  /// Deletes every stored clip, including staging leftovers, and recreates the
  /// empty directory tree.
  ///
  /// This exists because "erase local data" must not be a lie: clearing the Hive
  /// boxes while leaving gigabytes of video on disk is both a privacy failure
  /// and a support ticket.
  Future<void> deleteAll();
}
