/// Adds videos to the phone's own gallery.
abstract interface class VideoGalleryService {
  /// Copies the video at [path] into the gallery, asking for permission if needed.
  ///
  /// Throws an `AppException` when it could not be saved.
  Future<void> saveVideo(String path);
}
