import 'dart:typed_data';

import 'analysis/arm_outline.dart';

/// Finds where the athlete is in a picture, pixel by pixel.
///
/// Used on a handful of stills per rep, to judge a dip on the athlete's outline where
/// the pose model has to guess the joints; see `armTops`.
abstract interface class PersonSegmenter {
  /// The mask of the person in [jpeg], at the picture's own size; `null` when nobody
  /// was found or the picture could not be read.
  Future<PersonMask?> segment(Uint8List jpeg);

  Future<void> dispose();
}
