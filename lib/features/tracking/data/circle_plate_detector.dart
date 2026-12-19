import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import '../../../core/constants/tracking_constants.dart';
import '../../../core/logging/app_logger.dart';
import '../domain/analysis/gray_image.dart';
import '../domain/analysis/tracked_point.dart';
import '../domain/analysis/video_frame.dart';

/// Finds plates by their **round rim**, whatever colour they are.
///
/// ## Why not colour
///
/// The previous detector segmented saturated pixels. Most gyms — and every example clip
/// this app was tuned against — use black rubber or iron plates, which have no saturation
/// at all, so it found nothing and the app silently measured the body instead.
///
/// What every plate does have is a circular edge. Each edge pixel of a circle has a
/// gradient that points along a radius, so letting every edge pixel vote for the centres
/// it could belong to (a gradient Hough transform) makes the true centre stand out even
/// when a leg, a rack or the frame edge hides a good part of the rim.
///
/// ## Why it returns several candidates
///
/// A single frame cannot tell a plate on a belt from a plate on a rack: both are perfect
/// circles. Only *movement over the clip* can, so this class reports every plausible
/// circle and `PlateTrackBuilder` picks the one that travels with the lift.
class CirclePlateDetector implements PlateDetector {
  CirclePlateDetector({required AppLogger logger}) : _logger = logger;

  final AppLogger _logger;

  @override
  String get backendName => 'Rim detector';

  @override
  bool get isAvailable => true;

  @override
  Future<PlateScan> scan(VideoFrame frame) async {
    final luma = frame.lumaFilePath;
    final path = frame.filePath;
    try {
      // Read before the first await: the caller may already be decoding later frames, and
      // the frame files are deleted as soon as the last one has been handed out.
      //
      // The decoder's small grayscale copy is preferred: decoding a JPEG in Dart costs
      // about half as much again as the search itself.
      if (luma != null && luma.isNotEmpty) {
        final bytes = File(luma).readAsBytesSync();
        final scan = await Isolate.run(() => _scanPgm(bytes));
        if (scan != null) {
          return scan;
        }
      }
      if (path == null || path.isEmpty) {
        return PlateScan.empty;
      }
      final bytes = File(path).readAsBytesSync();
      // Decoding plus voting is tens of milliseconds per frame; on the UI isolate that
      // would freeze the progress screen for the whole run.
      return await Isolate.run(() => _scanBytes(bytes));
    } on FileSystemException catch (error) {
      _logger.warning('Could not read a frame for plate detection: $error');
      return PlateScan.empty;
    }
  }

  static PlateScan _scanBytes(Uint8List bytes) {
    final decoded = img.decodeImage(bytes);
    return decoded == null ? PlateScan.empty : scanImage(decoded);
  }

  static PlateScan? _scanPgm(Uint8List bytes) {
    final gray = GrayImage.fromPgm(bytes);
    if (gray == null) {
      return null;
    }
    final scan = scanGray(gray);
    return PlateScan(
      candidates: scan.candidates,
      thumbnail: scan.thumbnail,
      fingerprint: GrayImage.fingerprintOf(bytes),
    );
  }

  @override
  Future<FrameGlance?> glance(VideoFrame frame) async {
    final luma = frame.lumaFilePath;
    if (luma == null || luma.isEmpty) {
      // Without the decoder's grayscale copy, looking costs a JPEG decode: most of a scan.
      return null;
    }
    try {
      final bytes = File(luma).readAsBytesSync();
      final gray = GrayImage.fromPgm(bytes);
      if (gray == null || gray.width < 16 || gray.height < 16) {
        return null;
      }
      return FrameGlance(
        fingerprint: GrayImage.fingerprintOf(bytes),
        thumbnail: _shrunk(gray, PlateGeometry.rimAnalysisShortEdgePx).halved(),
      );
    } on FileSystemException {
      return null;
    }
  }

  /// Analyses an already-decoded image; separate from [scan] so it can be unit-tested
  /// with synthetic pictures.
  static PlateScan scanImage(img.Image image) {
    if (image.width < 16 || image.height < 16) {
      return PlateScan.empty;
    }
    return scanGray(_toGray(image, PlateGeometry.rimAnalysisShortEdgePx));
  }

  /// Analyses a grayscale frame, shrunk to the analysis size first when it is larger.
  static PlateScan scanGray(GrayImage source) {
    if (source.width < 16 || source.height < 16) {
      return PlateScan.empty;
    }
    final gray = _shrunk(source, PlateGeometry.rimAnalysisShortEdgePx);
    return PlateScan(
      candidates: _RimSearch(gray).run(),
      thumbnail: gray.halved(),
    );
  }

  /// Box-averaged copy with a short edge of at most [shortEdge].
  static GrayImage _shrunk(GrayImage source, int shortEdge) {
    final sourceShort = math.min(source.width, source.height);
    if (sourceShort <= shortEdge) {
      return source;
    }
    final scale = shortEdge / sourceShort;
    final width = (source.width * scale).round();
    final height = (source.height * scale).round();
    final sums = Float64List(width * height);
    final counts = Int32List(width * height);
    for (var y = 0; y < source.height; y++) {
      final int row = math.min(height - 1, (y * scale).floor()) * width;
      for (var x = 0; x < source.width; x++) {
        final int index = row + math.min(width - 1, (x * scale).floor());
        sums[index] += source.data[y * source.width + x];
        counts[index]++;
      }
    }
    final data = Float32List(width * height);
    for (var i = 0; i < data.length; i++) {
      data[i] = counts[i] == 0 ? 0 : sums[i] / counts[i];
    }
    return GrayImage(width: width, height: height, data: data);
  }

  /// Box-averaged luminance at the analysis size.
  static GrayImage _toGray(img.Image source, int shortEdge) {
    final sourceShort = math.min(source.width, source.height);
    final scale = sourceShort > shortEdge ? shortEdge / sourceShort : 1.0;
    final width = (source.width * scale).round();
    final height = (source.height * scale).round();
    final rgb = source.convert(numChannels: 3).getBytes(
      order: img.ChannelOrder.rgb,
    );
    final sums = Float64List(width * height);
    final counts = Int32List(width * height);
    for (var y = 0; y < source.height; y++) {
      final int row = math.min(height - 1, (y * scale).floor()) * width;
      var offset = y * source.width * 3;
      for (var x = 0; x < source.width; x++, offset += 3) {
        final int index = row + math.min(width - 1, (x * scale).floor());
        sums[index] +=
            0.299 * rgb[offset] + 0.587 * rgb[offset + 1] + 0.114 * rgb[offset + 2];
        counts[index]++;
      }
    }
    final data = Float32List(width * height);
    for (var i = 0; i < data.length; i++) {
      data[i] = counts[i] == 0 ? 0 : sums[i] / counts[i];
    }
    return GrayImage(width: width, height: height, data: data);
  }
}

/// One frame's circle search.
class _RimSearch {
  _RimSearch(this.image)
    : width = image.width,
      height = image.height,
      gx = Float32List(image.width * image.height),
      gy = Float32List(image.width * image.height),
      magnitude = Float32List(image.width * image.height);

  final GrayImage image;
  final int width;
  final int height;
  final Float32List gx;
  final Float32List gy;
  final Float32List magnitude;

  int get _shortEdge => math.min(width, height);

  /// Accumulator cell size in pixels. Two pixels tolerates slightly elliptical rims.
  static const int _cell = 2;

  static const int _rimSamples = 72;
  static final Float64List _cos = Float64List.fromList(<double>[
    for (var i = 0; i < _rimSamples; i++) math.cos(2 * math.pi * i / _rimSamples),
  ]);
  static final Float64List _sin = Float64List.fromList(<double>[
    for (var i = 0; i < _rimSamples; i++) math.sin(2 * math.pi * i / _rimSamples),
  ]);

  List<PlateDetection> run() {
    _gradients();

    final radii = <double>[];
    for (
      var r = PlateGeometry.minimumRimRadiusFraction * _shortEdge;
      r <= PlateGeometry.maximumRimRadiusFraction * _shortEdge;
      r *= PlateGeometry.rimRadiusStep
    ) {
      radii.add(r);
    }

    final cellsX = width ~/ _cell + 1;
    final cellsY = height ~/ _cell + 1;
    final layer = cellsX * cellsY;
    final votes = Float32List(layer * radii.length);

    for (var y = 1; y < height - 1; y++) {
      for (var x = 1; x < width - 1; x++) {
        final index = y * width + x;
        final m = magnitude[index];
        if (m < PlateGeometry.minimumRimGradient) {
          continue;
        }
        final ux = gx[index] / m;
        final uy = gy[index] / m;
        // Only the crest of an edge votes. The slopes either side point at the same centre
        // and would triple the work without adding information.
        final stepX = ux.abs() > 0.38 ? (ux > 0 ? 1 : -1) : 0;
        final stepY = uy.abs() > 0.38 ? (uy > 0 ? width : -width) : 0;
        if (magnitude[index + stepX + stepY] > m ||
            magnitude[index - stepX - stepY] >= m) {
          continue;
        }
        // Saturating weight: a black plate on a black floor must still be heard next to
        // a white rack upright.
        final weight = math.min(1.0, m / PlateGeometry.fullRimGradient);
        for (var k = 0; k < radii.length; k++) {
          final r = radii[k];
          for (var sign = -1; sign <= 1; sign += 2) {
            final cx = ((x + sign * r * ux) / _cell).round();
            final cy = ((y + sign * r * uy) / _cell).round();
            if (cx >= 0 && cy >= 0 && cx < cellsX && cy < cellsY) {
              votes[k * layer + cy * cellsX + cx] += weight;
            }
          }
        }
      }
    }

    final peaks = <({double score, int cx, int cy, int k})>[];
    for (var k = 0; k < radii.length; k++) {
      final blurred = _blur3(votes, k * layer, cellsX, cellsY);
      final circumference = 2 * math.pi * radii[k];
      for (var cy = 1; cy < cellsY - 1; cy++) {
        for (var cx = 1; cx < cellsX - 1; cx++) {
          final value = blurred[cy * cellsX + cx];
          final score = value / circumference;
          if (score < PlateGeometry.minimumRimVoteFraction) {
            continue;
          }
          var isPeak = true;
          for (var dy = -1; dy <= 1 && isPeak; dy++) {
            for (var dx = -1; dx <= 1; dx++) {
              if (blurred[(cy + dy) * cellsX + cx + dx] > value) {
                isPeak = false;
                break;
              }
            }
          }
          if (isPeak) {
            peaks.add((score: score, cx: cx, cy: cy, k: k));
          }
        }
      }
    }
    peaks.sort((a, b) => b.score.compareTo(a.score));

    // Small circles fit clutter far more easily than large ones, so each size band gets
    // its own quota; otherwise a busy gym background crowds the real plate out.
    final bands = PlateGeometry.rimSizeBands;
    final taken = List<int>.filled(bands.length + 1, 0);
    final found = <_Circle>[];
    for (final peak in peaks) {
      final band = _band(radii[peak.k] / _shortEdge);
      if (taken[band] >= PlateGeometry.maximumRimPeaksPerBand) {
        continue;
      }
      taken[band]++;
      final circle = _refine(
        (peak.cx * _cell).toDouble(),
        (peak.cy * _cell).toDouble(),
        radii[peak.k],
      );
      if (circle != null) {
        found.add(circle);
      }
    }
    found.sort((a, b) => b.support.compareTo(a.support));

    final kept = <_Circle>[];
    final keptPerBand = List<int>.filled(bands.length + 1, 0);
    for (final circle in found) {
      final band = _band(circle.r / _shortEdge);
      if (keptPerBand[band] >= PlateGeometry.maximumRimCandidatesPerBand) {
        continue;
      }
      final duplicate = kept.any(
        (other) =>
            _distance(circle.x, circle.y, other.x, other.y) < 0.12 * other.r &&
            (circle.r - other.r).abs() < 0.10 * other.r,
      );
      if (!duplicate) {
        kept.add(circle);
        keptPerBand[band]++;
      }
    }

    return <PlateDetection>[
      for (final circle in kept)
        PlateDetection(
          centerX: circle.x / width,
          centerY: circle.y / height,
          radiusFraction: circle.r / _shortEdge,
          confidence: circle.support.clamp(0.0, 1.0),
        ),
    ];
  }

  static int _band(double radiusFraction) {
    var band = 0;
    for (final limit in PlateGeometry.rimSizeBands) {
      if (radiusFraction >= limit) {
        band++;
      }
    }
    return band;
  }

  void _gradients() {
    final d = image.blurred().data;
    for (var y = 1; y < height - 1; y++) {
      for (var x = 1; x < width - 1; x++) {
        final i = y * width + x;
        final sx =
            (d[i - width + 1] + 2 * d[i + 1] + d[i + width + 1]) -
            (d[i - width - 1] + 2 * d[i - 1] + d[i + width - 1]);
        final sy =
            (d[i + width - 1] + 2 * d[i + width] + d[i + width + 1]) -
            (d[i - width - 1] + 2 * d[i - width] + d[i - width + 1]);
        gx[i] = sx / 8;
        gy[i] = sy / 8;
        magnitude[i] = math.sqrt(gx[i] * gx[i] + gy[i] * gy[i]);
      }
    }
  }

  static Float32List _blur3(Float32List votes, int offset, int w, int h) {
    final out = Float32List(w * h);
    for (var y = 1; y < h - 1; y++) {
      for (var x = 1; x < w - 1; x++) {
        final i = offset + y * w + x;
        out[y * w + x] =
            votes[i - w - 1] + votes[i - w] + votes[i - w + 1] +
            votes[i - 1] + votes[i] + votes[i + 1] +
            votes[i + w - 1] + votes[i + w] + votes[i + w + 1];
      }
    }
    return out;
  }

  /// Locks a coarse circle onto the rim with sub-pixel precision.
  ///
  /// For each direction it finds the strongest radially-aligned edge near the expected
  /// radius, then solves the least-squares circle through those points. Repeated with a
  /// shrinking band so a neighbouring edge (the second plate of a stack, a shin) is
  /// dropped instead of dragging the centre.
  _Circle? _refine(double cx, double cy, double r) {
    var x = cx;
    var y = cy;
    var radius = r;
    var support = 0.0;

    for (final band in const <double>[0.10, 0.06, 0.04]) {
      final px = <double>[];
      final py = <double>[];
      final weights = <double>[];
      final brighterOutside = <bool>[];
      var visible = 0;
      for (var a = 0; a < _rimSamples; a++) {
        final ex = x + radius * _cos[a];
        final ey = y + radius * _sin[a];
        if (ex < 2 || ey < 2 || ex >= width - 3 || ey >= height - 3) {
          continue;
        }
        visible++;
        final reach = math.max(1.5, band * radius);
        var best = 0.0;
        var bestOffset = 0.0;
        for (var offset = -reach; offset <= reach; offset += 0.5) {
          final value = _radialEdge(
            x + (radius + offset) * _cos[a],
            y + (radius + offset) * _sin[a],
            _cos[a],
            _sin[a],
          );
          if (value.abs() > best.abs()) {
            best = value;
            bestOffset = offset;
          }
        }
        if (best.abs() < PlateGeometry.minimumRimGradient) {
          continue;
        }
        final weight = math.min(1.0, best.abs() / PlateGeometry.fullRimGradient);
        brighterOutside.add(best > 0);
        px.add(x + (radius + bestOffset) * _cos[a]);
        py.add(y + (radius + bestOffset) * _sin[a]);
        weights.add(weight);
      }
      // At least half of the circle has to be inside the picture.
      if (visible < _rimSamples ~/ 2 || px.length < _rimSamples ~/ 4) {
        return null;
      }
      final fit = _fitCircle(px, py, weights);
      if (fit == null || (fit.r - radius).abs() > 0.2 * radius) {
        return null;
      }
      x = fit.x;
      y = fit.y;
      radius = fit.r;

      // Support is earned only by edges that really lie on the fitted circle, and a rim
      // whose edges agree on which side is brighter counts fully. Gym clutter produces
      // plenty of edges at roughly the right distance, but with random direction.
      var outside = 0.0;
      var inside = 0.0;
      final tolerance = math.max(0.8, 0.025 * radius);
      for (var i = 0; i < px.length; i++) {
        final residual = (_distance(px[i], py[i], x, y) - radius).abs();
        if (residual > tolerance) {
          continue;
        }
        final share = 0.5 + 0.5 * weights[i];
        if (brighterOutside[i]) {
          outside += share;
        } else {
          inside += share;
        }
      }
      support = math.max(outside, inside) + 0.35 * math.min(outside, inside);
      // The off-screen part counts half: a plate cut by the frame edge is weaker
      // evidence, not no evidence.
      support /= visible + (_rimSamples - visible) * 0.5;
    }
    final fraction = radius / _shortEdge;
    if (support < PlateGeometry.minimumRimSupport ||
        fraction < PlateGeometry.minimumRimRadiusFraction ||
        fraction > PlateGeometry.maximumRimRadiusFraction * 1.05) {
      return null;
    }
    return _Circle(x, y, radius, support);
  }

  /// Gradient at a point along the radius: positive when it gets brighter outwards, zero
  /// when the edge there is not aligned with the radius.
  double _radialEdge(double px, double py, double dx, double dy) {
    final x = px.round();
    final y = py.round();
    if (x < 1 || y < 1 || x >= width - 1 || y >= height - 1) {
      return 0;
    }
    final i = y * width + x;
    final m = magnitude[i];
    if (m <= 0) {
      return 0;
    }
    final alignment = (gx[i] * dx + gy[i] * dy) / m;
    return alignment.abs() < 0.88 ? 0 : m * alignment;
  }

  /// Weighted algebraic (Kåsa) circle fit.
  static _Circle? _fitCircle(List<double> xs, List<double> ys, List<double> ws) {
    var sw = 0.0, mx = 0.0, my = 0.0;
    for (var i = 0; i < xs.length; i++) {
      sw += ws[i];
      mx += ws[i] * xs[i];
      my += ws[i] * ys[i];
    }
    if (sw <= 0) {
      return null;
    }
    mx /= sw;
    my /= sw;
    var suu = 0.0, svv = 0.0, suv = 0.0, suz = 0.0, svz = 0.0;
    for (var i = 0; i < xs.length; i++) {
      final u = xs[i] - mx;
      final v = ys[i] - my;
      final z = u * u + v * v;
      suu += ws[i] * u * u;
      svv += ws[i] * v * v;
      suv += ws[i] * u * v;
      suz += ws[i] * u * z;
      svz += ws[i] * v * z;
    }
    final determinant = suu * svv - suv * suv;
    if (determinant.abs() < 1e-6) {
      return null;
    }
    final uc = (suz * svv - svz * suv) / (2 * determinant);
    final vc = (svz * suu - suz * suv) / (2 * determinant);
    final r = math.sqrt(uc * uc + vc * vc + (suu + svv) / sw);
    return r.isFinite ? _Circle(uc + mx, vc + my, r, 0) : null;
  }

  static double _distance(double ax, double ay, double bx, double by) =>
      math.sqrt((ax - bx) * (ax - bx) + (ay - by) * (ay - by));
}

class _Circle {
  const _Circle(this.x, this.y, this.r, this.support);
  final double x;
  final double y;
  final double r;
  final double support;
}
