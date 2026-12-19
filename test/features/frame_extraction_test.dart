import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:lift_judge/core/error/app_exception.dart';
import 'package:lift_judge/core/logging/app_logger.dart';
import 'package:lift_judge/features/tracking/data/circle_plate_detector.dart';
import 'package:lift_judge/features/tracking/data/ffmpeg_video_frame_source.dart';
import 'package:lift_judge/features/tracking/domain/analysis/gray_image.dart';
import 'package:lift_judge/features/tracking/domain/analysis/video_frame.dart';

import '../domain/plate_detector_test.dart' show fits, gym;
import '../support/media_fakes.dart';
import '../support/signal_fixtures.dart';

/// A storage whose clip file really exists, so the frame source gets past its check.
class _RealFileStorage extends FakeVideoStorage {
  _RealFileStorage(this.file);
  final File file;
  @override
  Future<File> resolve(String relativePath) async => file;
}

Uint8List _pgm(img.Image image, {String header = 'P5\n'}) {
  final pixels = <int>[
    for (final pixel in image) img.getLuminance(pixel).round(),
  ];
  return Uint8List.fromList(<int>[
    ...header.codeUnits,
    ...'${image.width} ${image.height}\n255\n'.codeUnits,
    ...pixels,
  ]);
}

/// Writes a frame's two files the way FFmpeg does, one after the other.
void _writeFrame(String folder, int index) {
  final n = (index + 1).toString().padLeft(5, '0');
  File('$folder/frame_$n.jpg').writeAsBytesSync(
    img.encodeJpg(img.Image(width: 48, height: 64)),
  );
  File('$folder/luma_$n.pgm').writeAsBytesSync(
    _pgm(img.Image(width: 24, height: 32)),
  );
}

String _folderOf(List<String> arguments) =>
    File(arguments.lastWhere((a) => a.endsWith('.pgm'))).parent.path;

void main() {
  group('GrayImage.fromPgm', () {
    test('reads a binary PGM, comments included', () {
      final bytes = Uint8List.fromList(<int>[
        ...'P5\n# made by FFmpeg\n3 2\n255\n'.codeUnits,
        0, 10, 20, 30, 40, 255,
      ]);

      final gray = GrayImage.fromPgm(bytes)!;

      expect(gray.width, 3);
      expect(gray.height, 2);
      expect(gray.data, <double>[0, 10, 20, 30, 40, 255]);
    });

    test('stretches a smaller maximum to 0..255', () {
      final bytes = Uint8List.fromList(<int>[...'P5 1 1 15\n'.codeUnits, 15]);

      expect(GrayImage.fromPgm(bytes)!.data.single, 255);
    });

    test('refuses what is not a whole 8-bit PGM', () {
      expect(GrayImage.fromPgm(Uint8List.fromList('P6 1 1 255\n...'.codeUnits)), isNull);
      expect(GrayImage.fromPgm(Uint8List.fromList(<int>[...'P5 4 4 255\n'.codeUnits, 1, 2])), isNull);
      expect(GrayImage.fromPgm(Uint8List(0)), isNull);
    });
  });

  group('CirclePlateDetector on grayscale frames', () {
    test('finds the same plate in the decoder grayscale as in the picture', () {
      final picture = gym(plate: (28, 28, 30));

      final fromPicture = CirclePlateDetector.scanImage(picture);
      final fromGray = CirclePlateDetector.scanGray(GrayImage.fromPgm(_pgm(picture))!);

      expect(fromPicture.candidates.first, fits());
      expect(fromGray.candidates.first, fits());
    });

    test('reads the grayscale file instead of the JPEG', () async {
      final folder = await Directory.systemTemp.createTemp('luma_test_');
      addTearDown(() => folder.delete(recursive: true));
      final luma = File('${folder.path}/luma_00001.pgm')
        ..writeAsBytesSync(_pgm(gym(plate: (28, 28, 30))));

      final scan = await CirclePlateDetector(logger: AppLogger()).scan(
        VideoFrame(
          index: 0,
          timestamp: Duration.zero,
          width: 360,
          height: 640,
          // A JPEG that is not there: only the grayscale file can have been read.
          filePath: '${folder.path}/missing.jpg',
          lumaFilePath: luma.path,
        ),
      );

      expect(scan.candidates.first, fits());
    });
  });

  group('FfmpegVideoFrameSource', () {
    late Directory clipFolder;
    late VideoSamplingPlan plan;

    setUp(() async {
      clipFolder = await Directory.systemTemp.createTemp('clip_test_');
      File('${clipFolder.path}/clip.mp4').writeAsBytesSync(<int>[0]);
      plan = VideoSamplingPlan.forWindow(
        windowStart: const Duration(seconds: 12),
        windowEnd: const Duration(seconds: 14),
        sourceFrameRate: 30,
        sourceShortEdgePx: 1080,
        maxShortEdgePx: 480,
      );
    });
    tearDown(() => clipFolder.delete(recursive: true));

    FfmpegVideoFrameSource source(FrameExtractor extractor) =>
        FfmpegVideoFrameSource(
          storage: _RealFileStorage(File('${clipFolder.path}/clip.mp4')),
          logger: AppLogger(),
          extractor: extractor,
          isAvailable: true,
          pollInterval: const Duration(milliseconds: 1),
        );

    test('seeks before decoding and writes a pose JPEG and a plate grayscale', () {
      final arguments = FfmpegVideoFrameSource.extractionArguments(
        inputPath: '/in.mp4',
        plan: plan,
        framePattern: '/w/frame_%05d.jpg',
        lumaPattern: '/w/luma_%05d.pgm',
      );

      expect(arguments.indexOf('-ss'), lessThan(arguments.indexOf('-i')));
      expect(arguments.indexOf('-t'), lessThan(arguments.indexOf('-i')));
      expect(arguments[arguments.indexOf('-ss') + 1], '12.000');
      expect(arguments[arguments.indexOf('-t') + 1], '2.000');
      final graph = arguments[arguments.indexOf('-filter_complex') + 1];
      expect(graph, contains('fps=30.000,split=2'));
      expect(graph, contains('min(480,iw)'));
      expect(graph, contains('min(288,iw)'));
      expect(graph, contains('format=gray'));
      expect(arguments.where((a) => a == '-map'), hasLength(2));
      expect(arguments, containsAllInOrder(<String>['/w/frame_%05d.jpg', '/w/luma_%05d.pgm']));
    });

    test('hands out each frame once the next one is being written', () async {
      final done = Completer<bool>();
      late String folder;
      final handedOut = <int>[];
      var written = 0;

      final frames = source((arguments) async {
        folder = _folderOf(arguments);
        return (done: done.future, cancel: () async {});
      }).frames(buildVideoClip(), plan);

      final finished = Completer<void>();
      frames.listen(
        (frame) {
          // Never a frame whose successor has not been started, until FFmpeg is done.
          expect(frame.index, lessThan(written - (done.isCompleted ? 0 : 1)));
          expect(File(frame.filePath!).existsSync(), isTrue);
          expect(frame.lumaFilePath, endsWith('.pgm'));
          handedOut.add(frame.index);
        },
        onDone: finished.complete,
        onError: finished.completeError,
      );

      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(handedOut, isEmpty);
      while (written < 5) {
        _writeFrame(folder, written);
        written++;
        await Future<void>.delayed(const Duration(milliseconds: 15));
      }
      expect(handedOut, <int>[0, 1, 2, 3]);

      done.complete(true);
      await finished.future;

      expect(handedOut, <int>[0, 1, 2, 3, 4]);
      expect(Directory(folder).existsSync(), isFalse);
    });

    test('stamps frames with clip time', () async {
      final frames = await source((arguments) async {
        final folder = _folderOf(arguments);
        for (var i = 0; i < 3; i++) {
          _writeFrame(folder, i);
        }
        return (done: Future<bool>.value(true), cancel: () async {});
      }).frames(buildVideoClip(), plan).toList();

      expect(
        frames.map((frame) => frame.timestamp.inMicroseconds),
        <int>[12000000, 12033333, 12066667],
      );
      expect(frames.first.width, 48);
    });

    test('stops FFmpeg and cleans up when the analysis is cancelled', () async {
      final done = Completer<bool>();
      var cancelled = false;
      late String folder;

      final subscription = source((arguments) async {
        folder = _folderOf(arguments);
        for (var i = 0; i < 4; i++) {
          _writeFrame(folder, i);
        }
        return (
          done: done.future,
          cancel: () async {
            cancelled = true;
          },
        );
      }).frames(buildVideoClip(), plan).listen((_) {});

      await Future<void>.delayed(const Duration(milliseconds: 30));
      // A cancel is noticed at the next frame, which FFmpeg writes within milliseconds.
      final stopping = subscription.cancel();
      _writeFrame(folder, 4);
      await stopping;

      expect(cancelled, isTrue);
      expect(Directory(folder).existsSync(), isFalse);
    });

    test('reports a clip FFmpeg could not decode', () async {
      final frames = source(
        (_) async => (done: Future<bool>.value(false), cancel: () async {}),
      ).frames(buildVideoClip(), plan);

      await expectLater(frames.toList(), throwsA(isA<VideoProcessingException>()));
    });
  });
}
