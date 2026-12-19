import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:lift_judge/features/tracking/domain/analysis/segmentation_tensors.dart';

void main() {
  test('feeds the model RGB in -1..1', () {
    final picture = img.Image(width: 4, height: 8)
      ..clear(img.ColorRgb8(255, 0, 255));

    final input = segmentationInput(picture, 2);

    expect(input.length, 2 * 2 * 3);
    expect(input.sublist(0, 3), <double>[1, -1, 1]);
  });

  test('a pixel is the person unless background wins', () {
    // Two by two scores, two classes: background, person. The left column is the
    // person, the right background.
    final scores = Float32List.fromList(<double>[
      -4, 4, 4, -4, //
      -4, 4, 4, -4,
    ]);

    final mask = personMaskFrom(
      scores,
      size: 2,
      classes: 2,
      width: 4,
      height: 4,
    );

    expect(mask.width, 4);
    expect(mask.covers(0, 0), isTrue);
    expect(mask.covers(0, 3), isTrue);
    expect(mask.covers(3, 0), isFalse);
    expect(mask.confidences[0], closeTo(1, 0.001));
    // Between the two columns the confidence is blended, not stepped.
    expect(mask.confidences[1], inExclusiveRange(0.5, 1));
  });
}
