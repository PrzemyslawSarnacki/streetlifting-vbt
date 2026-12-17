import '../../../../core/constants/media_constants.dart';

/// A concrete attempt at configuring the camera.
///
/// The camera plugin cannot be asked what it supports — `availableCameras()`
/// returns lenses only, and `initialize()` either works or throws. So "handle
/// different frame rates and resolutions gracefully" has to be implemented as an
/// ordered ladder of attempts rather than a capability query.
class CaptureProfile {
  const CaptureProfile({
    required this.frameRate,
    required this.shortEdgePx,
    required this.label,
  });

  /// Requested capture rate (fps).
  final int frameRate;

  /// Requested short edge (pixels).
  final int shortEdgePx;

  /// Copy for the diagnostics line, e.g. `1080p · 60 fps`.
  final String label;

  /// Whether this profile meets the accuracy bar for velocity work.
  bool get isAnalysisGrade => frameRate >= CaptureLimits.fallbackFrameRate;
}

/// Builds the ordered list of camera configurations to try.
///
/// This is pure arithmetic, which is the point: the degradation policy is
/// unit-tested without a camera, and the UI can explain exactly which rung the
/// device landed on.
///
/// The order encodes real device behaviour:
///
/// 1. **1080p60** — the ideal. Some mid-range sensors advertise 60 fps but only
///    at 720p.
/// 2. **720p60** — keeps the frame rate, sacrifices detail; still better for
///    velocity than a sharp 30 fps clip.
/// 3. **1080p30** — keeps detail, loses timing resolution.
/// 4. **720p30** — the safe fallback that works on essentially every phone.
/// 5. **480p30** — last resort so recording is never impossible; the UI flags
///    the clip as below analysis grade.
abstract final class CaptureProfileResolver {
  /// Requests that are clamped/expanded from user configuration.
  static List<CaptureProfile> fallbackLadder({
    required int requestedFrameRate,
    int preferredShortEdgePx = CaptureLimits.preferredShortEdgePx,
  }) {
    final requested = requestedFrameRate < CaptureLimits.minimumFrameRate
        ? CaptureLimits.fallbackFrameRate
        : requestedFrameRate;

    // Build the unique set in preference order. Using a list of tuples and
    // de-duplicating keeps the intent readable and guarantees that a device
    // configured for 30 fps does not try the same profile twice.
    final candidates = <(int fps, int shortEdge)>[
      (requested, preferredShortEdgePx),
      (requested, 720),
      (CaptureLimits.fallbackFrameRate, preferredShortEdgePx),
      (CaptureLimits.fallbackFrameRate, 720),
      (CaptureLimits.fallbackFrameRate, 480),
    ];

    final seen = <String>{};
    final profiles = <CaptureProfile>[];
    for (final (fps, shortEdge) in candidates) {
      if (shortEdge > preferredShortEdgePx) {
        continue;
      }
      final key = '$fps@$shortEdge';
      if (!seen.add(key)) {
        continue;
      }
      profiles.add(
        CaptureProfile(
          frameRate: fps,
          shortEdgePx: shortEdge,
          label: '${_shortEdgeLabel(shortEdge)} · $fps fps',
        ),
      );
    }
    return profiles;
  }

  /// Whether a measured profile is dense enough for depth judgement.
  static bool isAnalysisGrade({required int frameRate, required int shortEdgePx}) =>
      frameRate >= CaptureLimits.minimumFrameRate &&
      shortEdgePx >= 640;

  static String _shortEdgeLabel(int shortEdgePx) {
    if (shortEdgePx >= 2160) {
      return '4K';
    }
    if (shortEdgePx >= 1080) {
      return '1080p';
    }
    if (shortEdgePx >= 720) {
      return '720p';
    }
    return '${shortEdgePx}p';
  }
}

/// Which physical camera to film with.
enum CaptureLens {
  back,
  front;

  String get label => switch (this) {
    CaptureLens.back => 'Rear camera',
    CaptureLens.front => 'Front camera',
  };
}
