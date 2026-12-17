import 'dart:typed_data';

import '../../../core/constants/media_constants.dart';

/// Contract for extracting a single still from a clip.
///
/// Separate from the frame source because its lifetime is different: analysis frames are
/// transient scratch files deleted before the result is even delivered, while a poster is
/// kept so the athlete can be shown *what the app looked at* long after the run finished.
/// Without that picture, "we used the plate" is an unfalsifiable claim.
abstract interface class PosterFrameService {
  String get backendName;

  bool get isAvailable;

  /// Extracts a poster at [at], downscaled to [PosterLimits.shortEdgePx].
  ///
  /// Returns `null` rather than throwing when the frame cannot be produced: a missing
  /// poster degrades the confirmation UI, it does not invalidate the measurement.
  Future<Uint8List?> extract({
    required String absolutePath,
    required Duration at,
  });
}
