import 'package:flutter_test/flutter_test.dart';
import 'package:lift_judge/domain/media/media_paths.dart';

void main() {
  group('MediaPaths.buildClipPath', () {
    test('groups clips by year, month and day', () {
      final path = MediaPaths.buildClipPath(
        timestamp: DateTime(2026, 12, 3, 18, 15, 0),
        id: 'a1b2c3d4-e5f6-7890-abcd-ef1234567890',
      );

      expect(path, startsWith('videos/2026/12/03/'));
      expect(path, endsWith('.mp4'));
    });

    test('uses POSIX separators on every platform', () {
      final path = MediaPaths.buildClipPath(
        timestamp: DateTime(2026, 1, 2, 3, 4, 5),
        id: 'abc',
      );

      expect(path.contains(r'\'), isFalse);
    });

    test('sorts by name within a day', () {
      final early = MediaPaths.buildClipPath(
        timestamp: DateTime(2026, 12, 3, 8, 0, 0),
        id: 'aaa',
      );
      final late = MediaPaths.buildClipPath(
        timestamp: DateTime(2026, 12, 3, 18, 0, 0),
        id: 'bbb',
      );

      expect(early.compareTo(late), lessThan(0));
    });

    test('disambiguates two clips started in the same second', () {
      final first = MediaPaths.buildClipPath(
        timestamp: DateTime(2026, 12, 3, 18, 15, 0),
        id: 'aaaaaaaa-1111',
      );
      final second = MediaPaths.buildClipPath(
        timestamp: DateTime(2026, 12, 3, 18, 15, 0),
        id: 'bbbbbbbb-2222',
      );

      expect(first, isNot(second));
    });

    test('strips characters that are invalid in a file name', () {
      final path = MediaPaths.buildClipPath(
        timestamp: DateTime(2026, 12, 3),
        id: '../evil/../../name',
      );

      expect(path.contains('..'), isFalse);
      expect(path.contains('evil'), isTrue);
      expect(path.endsWith('.mp4'), isTrue);
    });

    test('falls back to a literal suffix for an empty id', () {
      final path = MediaPaths.buildClipPath(
        timestamp: DateTime(2026, 12, 3),
        id: '///',
      );

      expect(path, contains('clip.mp4'));
    });
  });

  group('MediaPaths.buildExportPath', () {
    test('places the export next to its source', () {
      const source = 'videos/2026/12/03/20261203--181500--abc.mp4';

      final export = MediaPaths.buildExportPath(source);

      expect(export, 'videos/2026/12/03/20261203--181500--abc--trimmed.mp4');
      expect(MediaPaths.directoryOf(export), MediaPaths.directoryOf(source));
    });
  });

  group('MediaPaths.hasSupportedExtension', () {
    test('accepts the documented container formats', () {
      expect(MediaPaths.hasSupportedExtension('a/b/c.mp4'), isTrue);
      expect(MediaPaths.hasSupportedExtension('a/b/c.MOV'), isTrue);
      expect(MediaPaths.hasSupportedExtension('a/b/c.m4v'), isTrue);
    });

    test('rejects non-video files', () {
      expect(MediaPaths.hasSupportedExtension('a/b/c.jpg'), isFalse);
      expect(MediaPaths.hasSupportedExtension('a/b/c'), isFalse);
    });
  });
}
