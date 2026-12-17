import 'dart:io';

/// A video the athlete chose from the system gallery.
class PickedVideo {
  const PickedVideo({required this.file, this.createdAt, this.displayName});

  /// A temporary copy the system made for us. It is *not* durable — the
  /// importer must copy it into the app's own storage immediately.
  final File file;

  /// Creation timestamp from the gallery, when the platform exposes it.
  ///
  /// Preferred over "now" so an imported clip lands in the right place in the
  /// history instead of jumping to the top of the library.
  final DateTime? createdAt;

  final String? displayName;
}

/// Contract for picking a video from the device.
///
/// Abstracted for three reasons: it keeps platform plugins out of the domain,
/// it lets the import flow be driven from a test with a fixture file, and it
/// leaves room for a document-picker or cloud-picker implementation later
/// without touching the importer.
abstract interface class MediaPickerService {
  /// Whether picking is available on this platform/build.
  bool get isAvailable;

  /// Returns the chosen video, or `null` when the athlete cancelled.
  Future<PickedVideo?> pickVideoFromGallery();
}
