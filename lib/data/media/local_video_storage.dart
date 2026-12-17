import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../core/constants/media_constants.dart';
import '../../core/error/app_exception.dart';
import '../../core/logging/app_logger.dart';
import '../../domain/media/media_paths.dart';
import '../../domain/repositories/video_storage.dart';

/// [VideoStorage] backed by the app documents directory.
///
/// ## Why `documents` and not `temp` or `external`
///
/// * `temp` is purged by the OS whenever it wants — recordings would vanish.
/// * Android's external storage is world-readable and frequently cloud-backed;
///   a gym clip is personal, and iOS has no equivalent.
/// * Documents is app-private, backed up (small clips only, controlled by the
///   platform) and always writable without a permission prompt.
///
/// ## Atomic adopt
///
/// [adopt] copies into `.staging/` and then renames. A rename within the same
/// volume is atomic, so an interrupted copy can never leave a half-written file
/// that the library would happily list and then fail to play.
class LocalVideoStorage implements VideoStorage {
  LocalVideoStorage({required this._logger});

  final AppLogger _logger;
  Directory? _root;

  @override
  Future<void> initialise() async {
    final root = await this.root();
    await Directory(p.join(root.parent.path, MediaStorageLayout.stagingDirectory))
        .create(recursive: true);
  }

  @override
  Future<Directory> root() async {
    final cached = _root;
    if (cached != null) {
      return cached;
    }

    final documents = await getApplicationDocumentsDirectory();
    final directory = Directory(
      p.join(
        documents.path,
        MediaStorageLayout.mediaRootDirectory,
        MediaStorageLayout.videoDirectory,
      ),
    );
    await directory.create(recursive: true);
    _root = directory;
    return directory;
  }

  @override
  Future<File> resolve(String relativePath) async {
    final root = await this.root();
    // Relative paths are stored POSIX-style; `p.join` re-anchors them to the
    // current platform's separators.
    return File(p.joinAll(<String>[root.path, ...p.posix.split(relativePath)]));
  }

  @override
  Future<StoredVideo> adopt(
    File source, {
    required String clipId,
    required DateTime timestamp,
  }) async {
    if (!await source.exists()) {
      throw VideoProcessingException(
        'The video file could not be found: ${p.basename(source.path)}',
      );
    }

    final relativePath = MediaPaths.buildClipPath(
      timestamp: timestamp,
      id: clipId,
    );
    final destination = await resolve(relativePath);
    await destination.parent.create(recursive: true);

    final root = await this.root();
    final staging = File(
      p.join(
        root.parent.path,
        MediaStorageLayout.stagingDirectory,
        '$clipId${MediaStorageLayout.videoExtension}',
      ),
    );
    await staging.parent.create(recursive: true);

    try {
      await source.copy(staging.path);
      final finalFile = await _moveIntoPlace(staging, destination);
      final size = await finalFile.length();
      _logger.info('Adopted clip into library: $relativePath ($size bytes)');
      return StoredVideo(relativePath: relativePath, sizeBytes: size);
    } on FileSystemException catch (error, stackTrace) {
      // Clean up the staged copy; leaving it behind would leak a full-size file
      // that the orphan sweep cannot attribute to anything.
      await _deleteQuietly(staging);
      throw StorageException(
        'Could not save the recording to the device.',
        cause: error,
        stackTrace: stackTrace,
      );
    }
  }

  @override
  Future<void> writeDerived(String relativePath, Uint8List bytes) async {
    final file = await resolve(relativePath);
    await file.parent.create(recursive: true);
    await file.writeAsBytes(bytes, flush: true);
  }

  /// Deletes a staging artefact without letting the cleanup failure mask the
  /// original error.
  Future<void> _deleteQuietly(File file) async {
    try {
      if (await file.exists()) {
        await file.delete();
      }
    } on FileSystemException catch (error) {
      _logger.warning('Could not remove staging file ${file.path}: $error');
    }
  }

  /// Renames [staged] to [destination], tolerating a pre-existing file.
  ///
  /// A collision means two recordings produced the same id suffix in the same
  /// second. Overwriting would destroy a clip, so the new one is disambiguated
  /// instead.
  Future<File> _moveIntoPlace(File staged, File destination) async {
    if (!await destination.exists()) {
      return staged.rename(destination.path);
    }

    final withoutExtension = p.withoutExtension(destination.path);
    final extension = p.extension(destination.path);
    for (var attempt = 1; attempt < _maxCollisionAttempts; attempt++) {
      final candidate = File('$withoutExtension-$attempt$extension');
      if (!await candidate.exists()) {
        return staged.rename(candidate.path);
      }
    }

    throw StorageException(
      'Could not allocate a unique file name for the recording.',
    );
  }

  static const int _maxCollisionAttempts = 100;

  @override
  Future<void> delete(String relativePath) async {
    final file = await resolve(relativePath);
    if (!await file.exists()) {
      return;
    }
    try {
      await file.delete();
      _logger.info('Deleted clip file: $relativePath');
    } on FileSystemException catch (error, stackTrace) {
      throw StorageException(
        'Could not delete the video file.',
        cause: error,
        stackTrace: stackTrace,
      );
    }
  }

  @override
  Future<bool> exists(String relativePath) async =>
      (await resolve(relativePath)).exists();

  @override
  Future<int> sizeOf(String relativePath) async {
    final file = await resolve(relativePath);
    if (!await file.exists()) {
      return 0;
    }
    return file.length();
  }

  @override
  Future<List<String>> listStoredPaths() async {
    final root = await this.root();
    if (!await root.exists()) {
      return const <String>[];
    }

    final paths = <String>[];
    await for (final entity in root.list(recursive: true, followLinks: false)) {
      if (entity is! File) {
        continue;
      }
      final relative = p.posix.joinAll(
        p.split(p.relative(entity.path, from: root.path)).toList(),
      );
      if (!MediaPaths.hasSupportedExtension(relative)) {
        continue;
      }
      paths.add(relative);
    }
    return paths;
  }

  @override
  Future<void> deleteAll() async {
    final root = await this.root();
    final staging = Directory(
      p.join(root.parent.path, MediaStorageLayout.stagingDirectory),
    );

    try {
      // Removing the directory (rather than each file) also collects empty date
      // folders, which is what keeps a long-lived install from accumulating
      // thousands of directories.
      if (await root.exists()) {
        await root.delete(recursive: true);
      }
      if (await staging.exists()) {
        await staging.delete(recursive: true);
      }
    } on FileSystemException catch (error, stackTrace) {
      throw StorageException(
        'Could not delete the recorded videos.',
        cause: error,
        stackTrace: stackTrace,
      );
    } finally {
      // The cached directory handle now points at a deleted path; drop it so the
      // next write recreates the tree instead of failing.
      _root = null;
    }

    await this.root();
    _logger.info('Deleted all stored media.');
  }
}
