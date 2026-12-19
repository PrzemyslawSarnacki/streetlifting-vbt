import 'package:flutter_test/flutter_test.dart';
import 'package:lift_judge/core/constants/media_constants.dart';
import 'package:lift_judge/domain/entities/video_clip.dart';

VideoClip buildClip({
  String id = 'clip-1',
  Duration duration = const Duration(seconds: 20),
  Duration trimStart = Duration.zero,
  Duration trimEnd = Duration.zero,
  int width = 1920,
  int height = 1080,
  double? frameRate = 60,
  int rotationDegrees = 0,
  ClipSource source = ClipSource.camera,
  int fileSizeBytes = 1024 * 1024,
  String? exerciseId,
}) {
  return VideoClip(
    id: id,
    relativePath: 'videos/2026/12/03/20261203--181500--clip1.mp4',
    source: source,
    recordedAt: DateTime.utc(2026, 12, 3, 18, 15),
    duration: duration,
    trimStart: trimStart,
    trimEnd: trimEnd,
    width: width,
    height: height,
    frameRate: frameRate,
    rotationDegrees: rotationDegrees,
    fileSizeBytes: fileSizeBytes,
    exerciseId: exerciseId,
  );
}

void main() {
  group('VideoClip trim window', () {
    test('treats a zero trimEnd as "never trimmed"', () {
      final clip = buildClip();

      expect(clip.effectiveTrimEnd, const Duration(seconds: 20));
      expect(clip.trimmedDuration, const Duration(seconds: 20));
      expect(clip.isTrimmed, isFalse);
    });

    test('reports a narrowed window as trimmed', () {
      final clip = buildClip(
        trimStart: const Duration(seconds: 5),
        trimEnd: const Duration(seconds: 12),
      );

      expect(clip.trimmedDuration, const Duration(seconds: 7));
      expect(clip.isTrimmed, isTrue);
    });

    test('ignores trims smaller than the slop threshold', () {
      final clip = buildClip(
        trimStart: const Duration(milliseconds: 20),
        trimEnd: const Duration(seconds: 20),
      );

      expect(clip.isTrimmed, isFalse);
    });

    test('clamps a window that runs past the end of the clip', () {
      final clip = buildClip(duration: const Duration(seconds: 10));

      final clamped = clip.clampTrim(
        const Duration(seconds: 4),
        const Duration(seconds: 30),
      );

      expect(clamped, isNotNull);
      expect(clamped!.start, const Duration(seconds: 4));
      expect(clamped.end, const Duration(seconds: 10));
    });

    test('rejects a window shorter than the minimum trim duration', () {
      final clip = buildClip();

      final clamped = clip.clampTrim(
        const Duration(seconds: 5),
        const Duration(milliseconds: 5100),
      );

      expect(clamped, isNull);
    });

    test('snaps a near-full window back to the whole clip', () {
      final clip = buildClip(duration: const Duration(seconds: 10));

      final clamped = clip.clampTrim(
        const Duration(milliseconds: 50),
        const Duration(seconds: 10) - const Duration(milliseconds: 50),
      );

      expect(clamped!.start, Duration.zero);
      expect(clamped.end, const Duration(seconds: 10));
    });
  });

  group('VideoClip frame rate handling', () {
    test('falls back to the capture fallback rate when unmeasured', () {
      final clip = buildClip(frameRate: null);

      expect(clip.hasMeasuredFrameRate, isFalse);
      expect(
        clip.effectiveFrameRate,
        CaptureLimits.fallbackFrameRate.toDouble(),
      );
      expect(clip.frameDuration.inMicroseconds, greaterThan(0));
    });

    test('flags a clip captured below the minimum frame rate', () {
      final clip = buildClip(frameRate: 15);

      expect(clip.hasSufficientFrameRate, isFalse);
    });

    test('labels an assumed frame rate explicitly', () {
      final clip = buildClip(frameRate: null);

      expect(clip.frameRateLabel, contains('assumed'));
    });

    test('labels a measured frame rate plainly', () {
      final clip = buildClip(frameRate: 60);

      expect(clip.frameRateLabel, '60 fps');
      expect(clip.frameRateLabel, isNot(contains('assumed')));
    });
  });

  group('VideoClip resolution handling', () {
    test('keeps the upright size the player reported, whatever the rotation', () {
      // A portrait recording on the Android texture path: Media3 reports 1080x1920
      // and the player still turns the frames by 90°. Swapping for the flag again
      // made this clip landscape and stretched it.
      final clip = buildClip(width: 1080, height: 1920, rotationDegrees: 90);

      final (width, height) = clip.displayDimensions;

      expect(width, 1080);
      expect(height, 1920);
      expect(clip.isPortrait, isTrue);
    });

    test('classifies 1080p as full HD', () {
      expect(buildClip().qualityTier, VideoQualityTier.fullHd);
      expect(buildClip().resolutionLabel, '1080p');
    });

    test('classifies a 480p clip as below analysis grade', () {
      final clip = buildClip(width: 854, height: 480);

      expect(clip.qualityTier, VideoQualityTier.low);
      expect(clip.qualityTier.isAnalysisGrade, isFalse);
      expect(clip.isAnalysable, isFalse);
    });

    test('reports unknown dimensions without throwing', () {
      final clip = buildClip(width: 0, height: 0);

      expect(clip.resolutionLabel, 'Unknown');
      expect(clip.aspectRatio, closeTo(9 / 16, 0.001));
    });
  });

  group('VideoClip serialisation', () {
    test('round-trips through JSON without losing precision', () {
      final original = buildClip(
        trimStart: const Duration(milliseconds: 1234),
        trimEnd: const Duration(milliseconds: 9876),
        frameRate: 59.94,
        rotationDegrees: 90,
        exerciseId: 'barbell-back-squat',
      );

      final restored = VideoClip.fromJson(original.toJson());

      expect(restored.id, original.id);
      expect(restored.relativePath, original.relativePath);
      expect(restored.recordedAt, original.recordedAt);
      expect(restored.duration, original.duration);
      expect(restored.trimStart, original.trimStart);
      expect(restored.trimEnd, original.trimEnd);
      expect(restored.frameRate, original.frameRate);
      expect(restored.rotationDegrees, original.rotationDegrees);
      expect(restored.exerciseId, original.exerciseId);
      expect(restored.source, original.source);
    });

    test('survives a corrupt document instead of throwing', () {
      final restored = VideoClip.fromJson(<String, dynamic>{
        'id': 42,
        'durationUs': 'not a number',
        'frameRate': 'sixty',
        'source': 'telepathy',
      });

      expect(restored.id, '42');
      expect(restored.duration, Duration.zero);
      expect(restored.frameRate, isNull);
      expect(restored.source, ClipSource.camera);
    });

    test('copyWith can clear an optional link', () {
      final clip = buildClip(exerciseId: 'squat');

      final cleared = clip.copyWith(exerciseId: null);

      expect(cleared.exerciseId, isNull);
      expect(clip.exerciseId, 'squat', reason: 'original must be untouched');
    });

    test('copyWith keeps values that were not passed', () {
      final clip = buildClip(exerciseId: 'squat');

      final updated = clip.copyWith(trimStart: const Duration(seconds: 2));

      expect(updated.exerciseId, 'squat');
      expect(updated.trimStart, const Duration(seconds: 2));
    });
  });
}
