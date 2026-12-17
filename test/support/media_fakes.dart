import 'dart:io';
import 'dart:typed_data';

import 'package:lift_judge/domain/media/media_paths.dart';
import 'package:lift_judge/features/tracking/domain/media_picker_service.dart';
import 'package:lift_judge/features/tracking/domain/video_probe_service.dart';
import 'package:lift_judge/domain/repositories/video_storage.dart';

/// In-memory [VideoStorage] for tests.
///
/// It reproduces the parts of the contract that matter to the use cases — path
/// generation, size reporting, idempotent deletes and failure injection — without
/// touching the filesystem, so the import/delete workflows are testable on CI in
/// any order.
class FakeVideoStorage implements VideoStorage {
  FakeVideoStorage({this.bytesPerFile = 1024});

  /// Map of relative path -> size in bytes. Acts as the fake filesystem.
  final Map<String, int> files = <String, int>{};

  /// Size reported for every adopted file.
  final int bytesPerFile;

  int adoptCalls = 0;
  int deleteCalls = 0;

  /// When true, [adopt] throws so the compensating-delete path can be tested.
  bool failOnAdopt = false;

  /// When true, [delete] throws so the "file first, metadata second" ordering
  /// can be verified.
  bool failOnDelete = false;

  @override
  Future<void> initialise() async {}

  @override
  Future<Directory> root() async => Directory.systemTemp;

  @override
  Future<File> resolve(String relativePath) async =>
      File('/fake/${relativePath.replaceAll('/', '_')}');

  @override
  Future<StoredVideo> adopt(
    File source, {
    required String clipId,
    required DateTime timestamp,
  }) async {
    adoptCalls++;
    if (failOnAdopt) {
      throw StateError('adopt failed');
    }
    final path = MediaPaths.buildClipPath(timestamp: timestamp, id: clipId);
    files[path] = bytesPerFile;
    return StoredVideo(relativePath: path, sizeBytes: bytesPerFile);
  }

  @override
  Future<void> writeDerived(String relativePath, Uint8List bytes) async {
    files[relativePath] = bytes.length;
  }

  @override
  Future<void> delete(String relativePath) async {
    deleteCalls++;
    if (failOnDelete) {
      throw StateError('delete failed');
    }
    files.remove(relativePath);
  }

  @override
  Future<bool> exists(String relativePath) async =>
      files.containsKey(relativePath);

  @override
  Future<int> sizeOf(String relativePath) async => files[relativePath] ?? 0;

  @override
  Future<List<String>> listStoredPaths() async => files.keys.toList();

  @override
  Future<void> deleteAll() async {
    files.clear();
  }
}

/// [VideoProbeService] returning a fixed result.
class FakeVideoProbeService implements VideoProbeService {
  FakeVideoProbeService({
    this.duration = const Duration(seconds: 12),
    this.width = 1920,
    this.height = 1080,
    this.frameRate = 60,
    this.rotationDegrees = 0,
    this.error,
  });

  final Duration duration;
  final int width;
  final int height;
  final double? frameRate;
  final int rotationDegrees;

  /// When set, [probe] throws it.
  final Object? error;

  int probeCalls = 0;

  @override
  String get backendName => 'fake';

  @override
  Future<ProbedVideoMetadata> probe(File file) async {
    probeCalls++;
    final failure = error;
    if (failure != null) {
      throw failure;
    }
    return ProbedVideoMetadata(
      duration: duration,
      width: width,
      height: height,
      frameRate: frameRate,
      rotationDegrees: rotationDegrees,
    );
  }
}

/// [MediaPickerService] that returns a scripted result.
class FakeMediaPickerService implements MediaPickerService {
  FakeMediaPickerService({this.result, this.throws = false});

  PickedVideo? result;
  bool throws;

  int pickCalls = 0;

  @override
  bool get isAvailable => true;

  @override
  Future<PickedVideo?> pickVideoFromGallery() async {
    pickCalls++;
    if (throws) {
      throw StateError('picker unavailable');
    }
    return result;
  }
}
