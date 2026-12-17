import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import '../../../core/constants/tracking_constants.dart';
import '../../../core/logging/app_logger.dart';
import '../domain/analysis/plate_region.dart';
import '../domain/analysis/tracked_point.dart';
import '../domain/analysis/video_frame.dart';

/// Finds a barbell plate by colour and shape.
///
/// ## What this is, honestly
///
/// This is a **classical detector**, not a learned one: it segments saturated,
/// bright pixels and then asks whether the largest resulting blob is circular and
/// plausibly plate-sized. It works well on coloured bumper plates against a gym
/// floor, which is the common case for a filmed squat. It will miss black iron
/// plates, and it can be fooled by a saturated object that happens to be round.
///
/// That limitation is why the detector returns `null` far more readily than it
/// returns a low-confidence guess, why the hybrid tracker demands temporal
/// stability *and* proximity to the athlete before trusting it, and why the whole
/// thing sits behind [PlateDetector]: dropping a trained model in later is a
/// provider change, not a refactor.
///
/// ## Why colour at all
///
/// A plate's most reliable distinguishing property at phone resolution is not
/// its shape — a wheel, a bin lid and a projector screen are all round. It is that
/// competition plates are deliberately, highly saturated. That single property
/// removes almost the entire frame before any geometric test runs, which is also
/// what keeps the detector cheap enough to run on every frame.
class ColourPlateDetector implements PlateDetector {
  ColourPlateDetector({required AppLogger logger}) : _logger = logger;

  final AppLogger _logger;

  @override
  String get backendName => 'Colour blob (plate heuristic)';

  @override
  bool get isAvailable => true;

  @override
  Future<PlateDetection?> detect(VideoFrame frame, {PlateRegion? region}) async {
    final path = frame.filePath;
    if (path == null || path.isEmpty) {
      return null;
    }

    final Uint8List bytes;
    try {
      bytes = await File(path).readAsBytes();
    } on FileSystemException catch (error) {
      _logger.warning('Could not read a frame for plate detection: $error');
      return null;
    }

    final decoded = img.decodeImage(bytes);
    if (decoded == null) {
      return null;
    }
    return detectInImage(decoded, region: region);
  }

  /// Analyses an already-decoded image.
  ///
  /// Exposed separately from [detect] so the geometry and segmentation can be
  /// unit-tested against synthetic images with no filesystem and no plugins.
  PlateDetection? detectInImage(img.Image image, {PlateRegion? region}) {
    if (image.width <= 0 || image.height <= 0) {
      return null;
    }

    // Downscale once: segmentation cost is quadratic in the short edge, and a
    // centroid estimated from a 160 px-wide image is accurate to well under a
    // millimetre at full resolution.
    final scale = image.width > PlateGeometry.detectionWidthPx
        ? PlateGeometry.detectionWidthPx / image.width
        : 1.0;
    final small = scale < 1.0
        ? img.copyResize(
            image,
            width: PlateGeometry.detectionWidthPx,
            interpolation: img.Interpolation.average,
          )
        : image;

    return region == null
        ? _detectAutomatic(small, image)
        : _detectInRegion(small, image, region);
  }

  /// Automatic scan across the whole frame.
  ///
  /// Every plausible blob is evaluated, not just the largest: one saturated object
  /// anywhere in frame — a coloured wall, a banner, a bright towel — used to be the
  /// largest blob and hid the actual plate entirely.
  PlateDetection? _detectAutomatic(img.Image small, img.Image original) {
    final mask = _buildMask(
      small,
      minimumSaturation: PlateGeometry.minimumSaturation,
      minimumValue: PlateGeometry.minimumValue,
    );
    final blobs = _candidateBlobs(
      mask,
      small.width,
      small.height,
      maximumBlobs: PlateGeometry.maximumCandidateBlobs,
    );

    PlateDetection? best;
    var bestScore = double.negativeInfinity;
    for (final blob in blobs) {
      final detection = _toDetection(
        blob,
        analysisWidth: small.width,
        analysisHeight: small.height,
        original: original,
        automatic: true,
        offsetX: 0,
        offsetY: 0,
        checkBorder: true,
      );
      if (detection == null) {
        continue;
      }
      if (detection.confidence > bestScore) {
        bestScore = detection.confidence;
        best = detection;
      }
    }
    return best;
  }

  /// Scan confined to a hand-marked circle.
  ///
  /// The frame is **cropped to the circle before segmentation**. That is what makes
  /// marking a black or navy plate work: with a low colour floor the rest of the frame
  /// (skin, walls, floor) merges into one giant blob whose centroid lies outside the
  /// circle, so a whole-frame scan would find nothing *inside* it. Cropping means the only
  /// pixels considered are the ones the athlete pointed at, and the blob cannot merge with
  /// the background.
  PlateDetection? _detectInRegion(
    img.Image small,
    img.Image original,
    PlateRegion region,
  ) {
    final bounds = region.pixelBounds(
      width: small.width,
      height: small.height,
    );

    // Pad by a couple of pixels so a plate whose edge sits exactly on the circle is not
    // clipped into a non-circular shape.
    const pad = 3;
    final left = (bounds.left - pad).clamp(0, small.width - 1);
    final top = (bounds.top - pad).clamp(0, small.height - 1);
    final right = (bounds.right + pad).clamp(left, small.width - 1);
    final bottom = (bounds.bottom + pad).clamp(top, small.height - 1);
    final cropWidth = right - left + 1;
    final cropHeight = bottom - top + 1;
    if (cropWidth <= 0 || cropHeight <= 0) {
      return null;
    }

    final crop = img.copyCrop(
      small,
      x: left,
      y: top,
      width: cropWidth,
      height: cropHeight,
    );

    final mask = _buildMask(
      crop,
      // Relaxed so dark plates can be followed once the athlete has marked them.
      minimumSaturation: PlateGeometry.manualMinimumSaturation,
      minimumValue: PlateGeometry.manualMinimumValue,
    );
    final blobs = _candidateBlobs(
      mask,
      crop.width,
      crop.height,
      maximumBlobs: PlateGeometry.maximumRegionCandidateBlobs,
    );

    PlateDetection? best;
    var bestScore = double.negativeInfinity;
    for (final blob in blobs) {
      final detection = _toDetection(
        blob,
        analysisWidth: small.width,
        analysisHeight: small.height,
        original: original,
        automatic: false,
        offsetX: left,
        offsetY: top,
        // The crop edge is not the frame edge: a plate filling the marked circle touches
        // it legitimately, so the border rejection must not apply here.
        checkBorder: false,
      );
      if (detection == null) {
        continue;
      }

      // Closeness to the marked centre outranks shape quality: the search box has already
      // removed the false positives the geometric checks exist to reject, and the nearest
      // blob is almost always the same object one frame later.
      final score = detection.confidence -
          _regionPenalty(
            blob,
            region,
            small.width,
            small.height,
            offsetX: left,
            offsetY: top,
          );
      if (score > bestScore) {
        bestScore = score;
        best = detection;
      }
    }
    return best;
  }

  /// Confidence cost of a blob sitting away from the marked centre.
  ///
  /// Normalised by the window radius, so the penalty is a fraction of "how far across its
  /// own search box" the blob sits and does not change with frame resolution.
  static double _regionPenalty(
    _Blob blob,
    PlateRegion region,
    int width,
    int height, {
    required int offsetX,
    required int offsetY,
  }) {
    final shortEdge = width < height ? width : height;
    final radiusPx = region.radiusFraction * shortEdge;
    if (radiusPx <= 0) {
      return PlateGeometry.regionDistancePenalty;
    }
    // The blob's centre is crop-relative; bring it into the full analysis frame first.
    final dx = (blob.centerX + offsetX) - region.centerX * width;
    final dy = (blob.centerY + offsetY) - region.centerY * height;
    final distance = math.sqrt(dx * dx + dy * dy);
    return (distance / radiusPx).clamp(0.0, 1.0) *
        PlateGeometry.regionDistancePenalty;
  }

  /// Marks each pixel as plate-coloured and skin-toned, using HSV computed directly from
  /// RGB.
  ///
  /// `S = (max - min) / max` and `V = max` are the standard HSV definitions; the
  /// `image` package exposes RGB channels, so converting to a full HSV object per
  /// pixel would allocate a record per pixel for no gain.
  ///
  /// The per-pixel brightness is retained too, so a blob's *mean* brightness can be
  /// checked once it is a candidate — a dark object can clear the per-pixel floors yet
  /// still be obviously not a plate.
  _Segmentation _buildMask(
    img.Image image, {
    required double minimumSaturation,
    required double minimumValue,
  }) {
    final width = image.width;
    final height = image.height;
    final plate = List<bool>.filled(width * height, false);
    final skin = List<bool>.filled(width * height, false);
    final valueByPixel = List<double>.filled(width * height, 0);

    for (var y = 0; y < height; y++) {
      final rowOffset = y * width;
      for (var x = 0; x < width; x++) {
        final pixel = image.getPixel(x, y);
        final r = pixel.r.toDouble();
        final g = pixel.g.toDouble();
        final b = pixel.b.toDouble();

        final maximum = _max3(r, g, b);
        final minimum = _min3(r, g, b);

        if (maximum <= 0) {
          continue;
        }

        final value = maximum / 255;
        final saturation = (maximum - minimum) / maximum;
        final index = rowOffset + x;
        valueByPixel[index] = value;

        plate[index] = saturation >= minimumSaturation && value >= minimumValue;
        if (plate[index]) {
          skin[index] = _isSkinTone(r, g, b, saturation, value);
        }
      }
    }
    return _Segmentation(
      plate: plate,
      skin: skin,
      value: valueByPixel,
    );
  }

  /// Whether an RGB pixel is skin-toned, using the HSV bounds in [PlateGeometry].
  ///
  /// Hue is only meaningful when the pixel has any chroma; a neutral pixel is never skin
  /// and is rejected by the saturation floor here anyway.
  static bool _isSkinTone(
    double r,
    double g,
    double b,
    double saturation,
    double value,
  ) {
    if (saturation < PlateGeometry.skinMinimumSaturation ||
        saturation > PlateGeometry.skinMaximumSaturation ||
        value < PlateGeometry.skinMinimumValue ||
        value > PlateGeometry.skinMaximumValue) {
      return false;
    }

    final maximum = _max3(r, g, b);
    final minimum = _min3(r, g, b);
    final delta = maximum - minimum;
    if (delta <= 0) {
      return false;
    }

    double hue;
    if (maximum == r) {
      hue = ((g - b) / delta) % 6;
    } else if (maximum == g) {
      hue = (b - r) / delta + 2;
    } else {
      hue = (r - g) / delta + 4;
    }
    hue *= 60;
    if (hue < 0) {
      hue += 360;
    }

    return hue >= PlateGeometry.skinMinimumHueDegrees &&
        hue <= PlateGeometry.skinMaximumHueDegrees;
  }

  /// The largest 8-connected components of the mask, biggest first.
  ///
  /// Iterative flood fill with an explicit stack: a recursive fill would blow the
  /// Dart stack on a large uniform region (a saturated wall fills the frame).
  ///
  /// Only the top [maximumBlobs] are kept, because a gym frame can
  /// contain dozens of small saturated specks and evaluating all of them would dominate
  /// the per-frame cost.
  List<_Blob> _candidateBlobs(
    _Segmentation segmentation,
    int width,
    int height, {
    required int maximumBlobs,
  }) {
    final mask = segmentation.plate;
    final visited = List<bool>.filled(mask.length, false);
    final blobs = <_Blob>[];

    for (var index = 0; index < mask.length; index++) {
      if (!mask[index] || visited[index]) {
        continue;
      }

      final blob = _floodFill(segmentation, visited, width, height, index);
      // Sub-pixel-scale specks cannot be a plate at any usable resolution.
      if (blob.area < PlateGeometry.minimumCandidateAreaPx) {
        continue;
      }
      blobs.add(blob);
    }

    blobs.sort((a, b) => b.area.compareTo(a.area));
    if (blobs.length > maximumBlobs) {
      return blobs.sublist(0, maximumBlobs);
    }
    return blobs;
  }

  _Blob _floodFill(
    _Segmentation segmentation,
    List<bool> visited,
    int width,
    int height,
    int startIndex,
  ) {
    final mask = segmentation.plate;
    final skin = segmentation.skin;
    final valueByPixel = segmentation.value;
    final stack = <int>[startIndex];
    visited[startIndex] = true;

    var area = 0;
    var sumX = 0;
    var sumY = 0;
    var valueSum = 0.0;
    var skinPixels = 0;
    var minX = width;
    var maxX = 0;
    var minY = height;
    var maxY = 0;

    while (stack.isNotEmpty) {
      final index = stack.removeLast();
      final x = index % width;
      final y = index ~/ width;

      area++;
      sumX += x;
      sumY += y;
      valueSum += valueByPixel[index];
      if (skin[index]) {
        skinPixels++;
      }
      if (x < minX) minX = x;
      if (x > maxX) maxX = x;
      if (y < minY) minY = y;
      if (y > maxY) maxY = y;

      for (var dy = -1; dy <= 1; dy++) {
        for (var dx = -1; dx <= 1; dx++) {
          if (dx == 0 && dy == 0) {
            continue;
          }
          final nx = x + dx;
          final ny = y + dy;
          if (nx < 0 || ny < 0 || nx >= width || ny >= height) {
            continue;
          }
          final neighbour = ny * width + nx;
          if (mask[neighbour] && !visited[neighbour]) {
            visited[neighbour] = true;
            stack.add(neighbour);
          }
        }
      }
    }

    return _Blob(
      area: area,
      centerX: area == 0 ? 0 : sumX / area,
      centerY: area == 0 ? 0 : sumY / area,
      minX: minX,
      maxX: maxX,
      minY: minY,
      maxY: maxY,
      valueSum: valueSum,
      skinPixels: skinPixels,
    );
  }

  /// Applies the geometric checks and converts to normalised coordinates.
  ///
  /// [offsetX]/[offsetY] shift a blob found in a cropped image back into the full
  /// analysis frame, so a marker-confined scan reports the same centre it would have from
  /// a whole-frame scan. [checkBorder] is false for a crop, whose edge is not the frame's.
  PlateDetection? _toDetection(
    _Blob blob, {
    required int analysisWidth,
    required int analysisHeight,
    required img.Image original,
    required bool automatic,
    required int offsetX,
    required int offsetY,
    required bool checkBorder,
  }) {
    final boxWidth = blob.maxX - blob.minX + 1;
    final boxHeight = blob.maxY - blob.minY + 1;
    if (boxWidth <= 0 || boxHeight <= 0) {
      return null;
    }

    final aspectRatio = boxHeight / boxWidth;
    if (aspectRatio < PlateGeometry.minimumAspectRatio ||
        aspectRatio > PlateGeometry.maximumAspectRatio) {
      return null;
    }

    // A circle fills π/4 ≈ 0.785 of its bounding box; requiring most of that
    // rejects rings, bars and other bright rectangles.
    final circularity = blob.area / (boxWidth * boxHeight);
    if (circularity < PlateGeometry.minimumCircularity) {
      return null;
    }

    if (automatic) {
      // Skin is the false positive the athlete notices most: an arm bent at the elbow is
      // saturated, roughly round and plate-sized, and it moves during the rep, so every
      // other check (stability, proximity to the body) *confirms* it instead of rejecting
      // it. A plate never has a majority of skin pixels.
      final skinFraction = blob.skinPixels / blob.area;
      if (skinFraction > PlateGeometry.maximumSkinFraction) {
        return null;
      }

      // A dark navy object (a mat, a bag) clears the per-pixel floors but is far darker
      // than any painted plate. Rejecting it here is what keeps a static background
      // object from becoming the "bar".
      final meanValue = blob.valueSum / blob.area;
      if (meanValue < PlateGeometry.minimumBlobMeanValue) {
        return null;
      }
    }

    // A plate is surrounded by background. A wall, a floor mat or a banner is not: it runs
    // off the edge of the frame. Rejecting border-touching blobs removes the commonest
    // large false positive without costing a real plate, which always has a margin.
    if (checkBorder && _touchesBorder(blob, analysisWidth, analysisHeight)) {
      return null;
    }

    // A filled circle is concentric with its bounding box. An arm, a sleeve or a curved
    // patch of skin is not, and this is the check that stops a body part being called a
    // plate even when it happens to be saturated and roughly round.
    final boxCenterX = (blob.minX + blob.maxX) / 2;
    final boxCenterY = (blob.minY + blob.maxY) / 2;
    final centroidOffset = math.sqrt(
      math.pow(blob.centerX - boxCenterX, 2) +
          math.pow(blob.centerY - boxCenterY, 2),
    );
    final approximateRadius = math.sqrt(blob.area / math.pi);
    if (approximateRadius <= 0 ||
        centroidOffset / approximateRadius >
            PlateGeometry.maximumCentroidOffsetFraction) {
      return null;
    }

    // Radius in analysis pixels, derived from area rather than the bounding box so
    // an ellipse seen at an angle still yields the right effective size.
    final radiusAnalysis = math.sqrt(blob.area / math.pi);

    // Convert to a fraction of the *original* frame's short edge, which is what
    // ScaleCalibration.fromPlate expects. Width scales uniformly with the resize,
    // but the short edge may be the height, so the horizontal span factor is
    // needed.
    final shortEdge = original.width < original.height
        ? original.width
        : original.height;
    final horizontalSpan = original.width / shortEdge;
    final radiusFraction =
        (radiusAnalysis / analysisWidth) * horizontalSpan;

    if (radiusFraction < PlateGeometry.minimumRadiusFraction ||
        radiusFraction > PlateGeometry.maximumRadiusFraction) {
      return null;
    }

    // Confidence rewards a shape that is unambiguously a filled circle.
    final shapeQuality =
        ((circularity - PlateGeometry.minimumCircularity) /
                (0.785 - PlateGeometry.minimumCircularity))
            .clamp(0.0, 1.0);
    final confidence =
        (PlateGeometry.confidentDetectionScore - (1 - shapeQuality) * 0.3)
            .clamp(0.0, 1.0);

    return PlateDetection(
      centerX: ((blob.centerX + offsetX) / analysisWidth).clamp(0.0, 1.0),
      centerY: ((blob.centerY + offsetY) / analysisHeight).clamp(0.0, 1.0),
      radiusFraction: radiusFraction,
      confidence: confidence,
    );
  }

  /// Whether [blob] touches the frame edge.
  ///
  /// Uses the same analysis-space dimensions the blob was found in, so the margin is a
  /// fixed number of pixels rather than a fraction that would shrink for a wide frame.
  static bool _touchesBorder(_Blob blob, int width, int height) {
    const margin = PlateGeometry.borderMarginPx;
    return blob.minX <= margin ||
        blob.minY <= margin ||
        blob.maxX >= width - 1 - margin ||
        blob.maxY >= height - 1 - margin;
  }

  static double _max3(double a, double b, double c) {
    var result = a;
    if (b > result) result = b;
    if (c > result) result = c;
    return result;
  }

  static double _min3(double a, double b, double c) {
    var result = a;
    if (b < result) result = b;
    if (c < result) result = c;
    return result;
  }
}

/// One analysed frame, reduced to the three per-pixel facts the detector needs.
class _Segmentation {
  const _Segmentation({
    required this.plate,
    required this.skin,
    required this.value,
  });

  /// Whether each pixel is plate-coloured (saturated and bright enough).
  final List<bool> plate;

  /// Whether each pixel is skin-toned. Only meaningful where [plate] is true.
  final List<bool> skin;

  /// Per-pixel HSV value (0..1), so a blob's mean brightness can be evaluated.
  final List<double> value;
}

/// A connected component of the saturation mask.
class _Blob {
  const _Blob({
    required this.area,
    required this.centerX,
    required this.centerY,
    required this.minX,
    required this.maxX,
    required this.minY,
    required this.maxY,
    required this.valueSum,
    required this.skinPixels,
  });

  final int area;
  final double centerX;
  final double centerY;
  final int minX;
  final int maxX;
  final int minY;
  final int maxY;

  /// Sum of HSV value across this blob's pixels; divide by [area] for the mean.
  final double valueSum;

  /// How many of this blob's pixels are skin-toned.
  final int skinPixels;
}

