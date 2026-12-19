import 'package:gal/gal.dart';

import '../../../core/error/app_exception.dart';
import '../domain/video_gallery_service.dart';

/// [VideoGalleryService] backed by the `gal` plugin.
class GalVideoGalleryService implements VideoGalleryService {
  const GalVideoGalleryService();

  @override
  Future<void> saveVideo(String path) async {
    try {
      await Gal.putVideo(path);
    } on GalException catch (error, stackTrace) {
      throw switch (error.type) {
        GalExceptionType.permissionDenied => PermissionException(
          'Gallery access was denied.',
          cause: error,
          stackTrace: stackTrace,
        ),
        GalExceptionType.notEnoughSpace => ValidationException(
          'There is not enough free space to save this video.',
          cause: error,
          stackTrace: stackTrace,
        ),
        _ => VideoProcessingException(
          'The gallery did not accept the video.',
          cause: error,
          stackTrace: stackTrace,
        ),
      };
    }
  }
}
