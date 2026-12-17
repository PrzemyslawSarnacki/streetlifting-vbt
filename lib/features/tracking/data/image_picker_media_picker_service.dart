import 'dart:io';

import 'package:image_picker/image_picker.dart';

import '../../../core/error/app_exception.dart';
import '../../../core/logging/app_logger.dart';
import '../domain/media_picker_service.dart';

/// [MediaPickerService] backed by `image_picker`.
///
/// `image_picker` uses the system photo picker (PHPicker on iOS, the Photo
/// Picker API on Android 13+), which means **no runtime permission is
/// required** to read a video the athlete explicitly selected. That is the main
/// reason it is preferred over a raw storage-permission based picker: one fewer
/// permission prompt in a gym where the phone is being handled with chalky
/// hands.
class ImagePickerMediaPickerService implements MediaPickerService {
  ImagePickerMediaPickerService({required this._logger});

  final AppLogger _logger;
  final ImagePicker _picker = ImagePicker();

  @override
  bool get isAvailable => true;

  @override
  Future<PickedVideo?> pickVideoFromGallery() async {
    try {
      final picked = await _picker.pickVideo(source: ImageSource.gallery);
      if (picked == null) {
        return null;
      }

      final file = File(picked.path);
      if (!await file.exists()) {
        throw const VideoProcessingException(
          'The selected video is no longer available.',
        );
      }

      return PickedVideo(
        file: file,
        createdAt: await _readCreationDate(file),
        displayName: picked.name,
      );
    } on VideoProcessingException {
      rethrow;
    } catch (error, stackTrace) {
      _logger.warning('Gallery pick failed: $error');
      throw VideoProcessingException(
        'Could not open the gallery on this device.',
        cause: error,
        stackTrace: stackTrace,
      );
    }
  }

  /// Reads the file's modification time as a proxy for when it was recorded.
  ///
  /// Cheap and dependency-free. `image_picker` exposes the photo's media-store
  /// creation date only on some platforms; where it is missing, mtime is a far
  /// better guess than "now" for placing an import in history.
  static Future<DateTime?> _readCreationDate(File file) async {
    try {
      return (await file.stat()).modified;
    } on FileSystemException {
      return null;
    }
  }
}
