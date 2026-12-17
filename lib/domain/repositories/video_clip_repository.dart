import '../entities/video_clip.dart';

/// Storage contract for video clip metadata.
///
/// Metadata only: the bytes live in [VideoStorage]. Keeping the two apart means
/// the library still opens (with "file missing" markers) if the media directory
/// is partially evicted, and lets a future cloud backend sync rows without
/// touching the filesystem abstraction.
abstract interface class VideoClipRepository {
  /// Most recent first. [limit] `<= 0` means "all".
  Future<List<VideoClip>> getRecent({int limit});

  /// Clips attached to a logged set, most recent first.
  Future<List<VideoClip>> getForLiftSet(String liftSetId);

  Future<VideoClip?> getById(String id);

  /// Inserts or replaces a clip by id.
  Future<void> save(VideoClip clip);

  Future<void> delete(String id);

  Future<int> count();
}
