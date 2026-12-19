import 'dart:typed_data';

import '../../../core/logging/app_logger.dart';
import '../domain/analysis/arm_outline.dart';
import '../domain/person_segmenter.dart';

/// Stands in for `TflitePersonSegmenter` where TensorFlow Lite cannot run (a browser,
/// which has its own segmenter): finds nobody, so dips are judged from the joints.
class TflitePersonSegmenter implements PersonSegmenter {
  TflitePersonSegmenter({required AppLogger logger});

  @override
  Future<PersonMask?> segment(Uint8List jpeg) async => null;

  @override
  Future<void> dispose() async {}
}
