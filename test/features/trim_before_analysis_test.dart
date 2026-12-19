import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lift_judge/core/constants/analysis_constants.dart';
import 'package:lift_judge/core/constants/storage_keys.dart';
import 'package:lift_judge/core/di/providers.dart';
import 'package:lift_judge/core/error/app_exception.dart';
import 'package:lift_judge/core/theme/app_theme.dart';
import 'package:lift_judge/data/local/in_memory_database.dart';
import 'package:lift_judge/data/repositories/hive_video_clip_repository.dart';
import 'package:lift_judge/domain/entities/app_settings.dart';
import 'package:lift_judge/domain/entities/exercise.dart';
import 'package:lift_judge/domain/entities/rep.dart';
import 'package:lift_judge/domain/entities/user_profile.dart';
import 'package:lift_judge/domain/entities/video_clip.dart';
import 'package:lift_judge/features/tracking/application/analysis_controller.dart';
import 'package:lift_judge/features/tracking/application/analysis_setup_controller.dart';
import 'package:lift_judge/features/tracking/application/auto_trim_controller.dart';
import 'package:lift_judge/features/tracking/application/save_trimmed_video_controller.dart';
import 'package:lift_judge/features/tracking/application/set_finder_controller.dart';
import 'package:lift_judge/features/tracking/application/tracking_providers.dart';
import 'package:lift_judge/features/tracking/data/ffmpeg_video_trimming_service.dart';
import 'package:lift_judge/features/tracking/domain/analysis/analysis_pipeline.dart';
import 'package:lift_judge/features/tracking/domain/analysis/analysis_profile.dart';
import 'package:lift_judge/features/tracking/domain/analysis/analysis_result.dart';
import 'package:lift_judge/features/tracking/domain/analysis/plate_region.dart';
import 'package:lift_judge/features/tracking/domain/analysis/scale_calibration.dart';
import 'package:lift_judge/features/tracking/domain/analysis/tracked_point.dart';
import 'package:lift_judge/features/tracking/domain/video_gallery_service.dart';
import 'package:lift_judge/features/tracking/domain/video_trimming_service.dart';
import 'package:lift_judge/features/tracking/presentation/analysis/analysis_panel.dart';
import 'package:lift_judge/features/tracking/presentation/player/set_finder_card.dart';

import '../support/fixtures.dart';
import '../support/media_fakes.dart';
import '../support/signal_fixtures.dart';

/// Pipeline that answers each request with [answer] and remembers what it was asked.
class _ScriptedPipeline implements AnalysisPipeline {
  _ScriptedPipeline(this.answer);

  Stream<AnalysisProgress> Function(AnalysisRequest request) answer;
  final List<AnalysisRequest> requests = <AnalysisRequest>[];

  @override
  String get backendName => 'scripted';

  @override
  bool get isAvailable => true;

  @override
  Stream<AnalysisProgress> analyse(AnalysisRequest request) {
    requests.add(request);
    return answer(request);
  }
}

class _FakeTrimmer implements VideoTrimmingService {
  final List<TrimRequest> requests = <TrimRequest>[];
  Object? error;

  /// When set, a trim waits for it.
  Completer<void>? gate;

  @override
  bool get isAvailable => true;

  @override
  Future<void> trim(TrimRequest request) async {
    requests.add(request);
    await gate?.future;
    if (error case final error?) {
      throw error;
    }
    File(request.outputPath).writeAsStringSync('video');
  }
}

class _FakeGallery implements VideoGalleryService {
  final List<String> saved = <String>[];
  Object? error;

  @override
  Future<void> saveVideo(String path) async {
    if (error case final error?) {
      throw error;
    }
    expect(File(path).existsSync(), isTrue);
    saved.add(path);
  }
}

/// Two reps in a 40 s clip: 12.0–14.0 s and 15.0–17.0 s of the recording.
AnalysisResult _result(VideoClip clip) {
  final reps = <Rep>[
    for (final (index, start) in const <int>[12, 15].indexed)
      buildRep(
        index: index,
        startOffset: Duration(seconds: start) - clip.trimStart,
        endOffset: Duration(seconds: start + 2) - clip.trimStart,
      ),
  ];
  return AnalysisResult(
    clip: clip,
    profile: AnalysisProfile.generic,
    reps: reps,
    metrics: buildMetrics(),
    calibration: ScaleCalibration.none,
    trackedSource: TrackedPointSource.shoulders,
    coverage: 0.9,
    frameRate: 30,
    discardedReps: 0,
    processedFrames: 300,
    elapsed: const Duration(seconds: 2),
    backendName: 'test',
  );
}

Stream<AnalysisProgress> _succeed(AnalysisRequest request) =>
    Stream<AnalysisProgress>.value(AnalysisSucceeded(_result(request.clip)));

void main() {
  late HiveVideoClipRepository repository;
  late _ScriptedPipeline pipeline;
  late _FakeTrimmer trimmer;
  late _FakeGallery gallery;
  late AppSettings settings;
  final clip = buildVideoClip(duration: const Duration(seconds: 40));

  const trimStart = Duration(milliseconds: 10500);

  // The first rep starts at 12 s, so the lead-in puts the cut at 11.2 s; the quick pass
  // saw a frame every 4/30 s, and the cut moves back to the last of those at or before
  // it, to the millisecond below.
  final scannedTrimStart = Duration(
    milliseconds: (((12000 - MediaProcessing.setLeadIn.inMilliseconds) * 30 / 4000)
                    .floor() *
                4000 /
                30)
            .floor(),
  );
  final trimEnd = const Duration(seconds: 17) + MediaProcessing.setLeadOut;

  setUp(() async {
    final database = InMemoryDatabase();
    await database.open();
    repository = HiveVideoClipRepository(database.store(HiveBoxes.videoClips));
    await repository.save(clip);
    pipeline = _ScriptedPipeline(_succeed);
    trimmer = _FakeTrimmer();
    gallery = _FakeGallery();
    settings = const AppSettings();
  });

  ProviderContainer container() {
    final container = ProviderContainer(
      overrides: [
        videoClipRepositoryProvider.overrideWithValue(repository),
        videoStorageProvider.overrideWithValue(FakeVideoStorage()),
        analysisPipelineProvider.overrideWithValue(pipeline),
        videoTrimmingServiceProvider.overrideWithValue(trimmer),
        videoGalleryServiceProvider.overrideWithValue(gallery),
        appSettingsProvider.overrideWith((ref) => settings),
        userProfileProvider.overrideWith(
          (ref) => UserProfile(
            id: 'me',
            displayName: 'Athlete',
            createdAt: DateTime.utc(2026),
          ),
        ),
        exercisesProvider.overrideWith((ref) => const <Exercise>[]),
      ],
    );
    addTearDown(container.dispose);
    container.listen(analysisControllerProvider, (_, _) {});
    container.listen(setFinderProvider, (_, _) {});
    return container;
  }

  Future<VideoClip> stored() async => (await repository.getById(clip.id))!;

  group('run', () {
    test('trims to the reps and waits before analysing', () async {
      final c = container();
      await c.read(analysisControllerProvider.notifier).run(clip: clip);
      await pumpEventQueue();

      final state = c.read(analysisControllerProvider);
      expect(state, isA<AnalysisTrimReady>());
      expect((state as AnalysisTrimReady).trim.window.repCount, 2);
      expect((await stored()).trimStart, scannedTrimStart);
      expect((await stored()).trimEnd, trimEnd);

      // Only the quick pass has run, over the whole clip and at a lower frame rate.
      final scan = pipeline.requests.single;
      expect(scan.plan!.effectiveFrameRate, 7.5);
      expect(scan.plan!.windowStart, Duration.zero);
      expect(scan.plan!.windowEnd, clip.duration);
      expect(scan.evidence?.clipId, clip.id);
    });

    test('then analyses the trimmed window at the full frame rate', () async {
      final c = container();
      final controller = c.read(analysisControllerProvider.notifier);
      await controller.run(clip: clip);
      await pumpEventQueue();
      await controller.analyse(clip: await stored());
      await pumpEventQueue();

      expect(pipeline.requests, hasLength(2));
      expect(pipeline.requests.last.plan, isNull);
      expect(pipeline.requests.last.clip.trimStart, scannedTrimStart);
      // What the quick pass saw is handed on, so those frames are not looked at twice.
      expect(pipeline.requests.last.evidence, same(pipeline.requests.first.evidence));
      final state = c.read(analysisControllerProvider) as AnalysisReady;
      expect(
        state.result.reps.first.startOffset,
        const Duration(milliseconds: 12000) - scannedTrimStart,
      );
      // The analysis itself never moves the window again.
      expect((await stored()).trimStart, scannedTrimStart);
    });

    test('hands what the quick pass saw to one analysis only', () async {
      final c = container();
      final controller = c.read(analysisControllerProvider.notifier);
      await controller.run(clip: clip);
      await pumpEventQueue();
      await controller.analyse(clip: await stored());
      await pumpEventQueue();
      await controller.analyse(clip: await stored());
      await pumpEventQueue();

      expect(pipeline.requests, hasLength(3));
      expect(pipeline.requests[1].evidence, isNotNull);
      expect(pipeline.requests[2].evidence, isNull);
    });

    test('leaves a clip the athlete trimmed by hand alone', () async {
      final byHand = clip.copyWith(
        trimStart: const Duration(seconds: 5),
        trimEnd: const Duration(seconds: 30),
      );
      await repository.save(byHand);
      final c = container();
      await c.read(analysisControllerProvider.notifier).run(clip: byHand);
      await pumpEventQueue();

      expect(c.read(analysisControllerProvider), isA<AnalysisReady>());
      expect(pipeline.requests.single.plan, isNull);
      expect((await stored()).trimStart, const Duration(seconds: 5));
    });

    test('analyses straight away when auto-trim is off', () async {
      settings = const AppSettings(autoTrimVideo: false);
      final c = container();
      await c.read(appSettingsProvider.future);
      await c.read(analysisControllerProvider.notifier).run(clip: clip);
      await pumpEventQueue();

      expect(c.read(analysisControllerProvider), isA<AnalysisReady>());
      expect(pipeline.requests.single.plan, isNull);
      expect((await stored()).isTrimmed, isFalse);
    });

    for (final (name, scan) in <(String, AnalysisProgress)>[
      (
        'finds nothing',
        const AnalysisCompleted(frameCount: 10, elapsed: Duration.zero),
      ),
      ('fails', const AnalysisFailed('no body found')),
    ]) {
      test('analyses the whole clip when the quick pass $name', () async {
        pipeline.answer = (request) => request.plan != null
            ? Stream<AnalysisProgress>.value(scan)
            : _succeed(request);
        final c = container();
        await c.read(analysisControllerProvider.notifier).run(clip: clip);
        await pumpEventQueue();

        expect(pipeline.requests, hasLength(2));
        expect(c.read(analysisControllerProvider), isA<AnalysisReady>());
        expect((await stored()).isTrimmed, isFalse);
      });
    }

    test('cancelling the quick pass trims nothing', () async {
      final events = StreamController<AnalysisProgress>();
      pipeline.answer = (_) => events.stream;
      final c = container();
      final controller = c.read(analysisControllerProvider.notifier);
      await controller.run(clip: clip);
      events.add(
        const AnalysisFrameProcessed(
          frameIndex: 4,
          timestamp: Duration.zero,
          totalFrames: 100,
        ),
      );
      await pumpEventQueue();
      final running = c.read(analysisControllerProvider) as AnalysisRunning;
      expect(running.isFindingReps, isTrue);

      await controller.cancel();
      expect(events.hasListener, isFalse);
      expect(c.read(analysisControllerProvider), isA<AnalysisIdle>());
      expect((await stored()).isTrimmed, isFalse);
    });

    test('cancelling while the trim is being stored takes it back', () async {
      final c = container();
      final controller = c.read(analysisControllerProvider.notifier);
      // Cancel as soon as the trim has been written, before the controller sees it.
      c.listen(autoTrimControllerProvider, (_, next) {
        if (next is AutoTrimApplied) {
          unawaited(controller.cancel());
        }
      });
      await controller.run(clip: clip);
      await pumpEventQueue();

      expect(c.read(analysisControllerProvider), isA<AnalysisIdle>());
      expect((await stored()).isTrimmed, isFalse);
    });

    test('undo restores the clip and does not cut it again', () async {
      final c = container();
      final controller = c.read(analysisControllerProvider.notifier);
      await controller.run(clip: clip);
      await pumpEventQueue();
      await controller.undoTrim();

      expect(c.read(analysisControllerProvider), isA<AnalysisIdle>());
      expect((await stored()).isTrimmed, isFalse);

      await controller.run(clip: await stored());
      await pumpEventQueue();
      expect(c.read(analysisControllerProvider), isA<AnalysisReady>());
      expect((await stored()).isTrimmed, isFalse);
    });

    test('a marked plate is used by both passes', () async {
      const region = PlateRegion(
        centerX: 0.5,
        centerY: 0.4,
        radiusFraction: 0.1,
      );
      final c = container();
      final controller = c.read(analysisControllerProvider.notifier);
      c.read(analysisSetupProvider.notifier).setPlateRegion(region);
      await controller.run(clip: clip);
      await pumpEventQueue();
      await controller.analyse(clip: await stored());
      await pumpEventQueue();

      expect(
        pipeline.requests.map((request) => request.setup.plateRegion),
        <PlateRegion>[region, region],
      );
    });
  });

  group('set finder on its own', () {
    test('trims the whole recording to the set without analysing', () async {
      // Trimmed by hand too tightly: the search still looks at the whole recording.
      final tight = clip.copyWith(
        trimStart: const Duration(seconds: 13),
        trimEnd: const Duration(seconds: 16),
      );
      await repository.save(tight);
      final c = container();
      final outcome = await c
          .read(setFinderProvider.notifier)
          .find(clip: tight);

      expect(outcome, isA<SetFinderTrimmed>());
      expect((outcome! as SetFinderTrimmed).isQuiet, isFalse);
      expect((await stored()).trimStart, scannedTrimStart);
      expect((await stored()).trimEnd, trimEnd);
      final scan = pipeline.requests.single;
      expect(scan.plan!.windowStart, Duration.zero);
      expect(scan.plan!.windowEnd, clip.duration);
      expect(scan.clip.isTrimmed, isFalse);
      expect(c.read(analysisControllerProvider), isA<AnalysisIdle>());
      expect(c.read(detectedSetWindowsProvider)[clip.id]?.repCount, 2);
    });

    test('the analysis after it reuses what the search saw', () async {
      final c = container();
      await c.read(setFinderProvider.notifier).find(clip: clip);
      await c
          .read(analysisControllerProvider.notifier)
          .run(clip: await stored());
      await pumpEventQueue();

      expect(pipeline.requests, hasLength(2));
      expect(pipeline.requests.last.plan, isNull);
      expect(pipeline.requests.last.evidence, same(pipeline.requests.first.evidence));
    });

    test('undo puts the clip back', () async {
      final c = container();
      final finder = c.read(setFinderProvider.notifier);
      await finder.find(clip: clip);
      await finder.undo();

      expect(c.read(setFinderProvider), isA<SetFinderIdle>());
      expect((await stored()).isTrimmed, isFalse);
    });

    test('can only find the window, for the trim screen', () async {
      final c = container();
      final outcome = await c
          .read(setFinderProvider.notifier)
          .find(clip: clip, apply: false, quiet: true);

      expect(outcome, isA<SetFinderUnchanged>());
      expect((outcome! as SetFinderUnchanged).window!.start, scannedTrimStart);
      expect((await stored()).isTrimmed, isFalse);
    });

    test('says so when there are no reps', () async {
      pipeline.answer = (_) => Stream<AnalysisProgress>.value(
        const AnalysisCompleted(frameCount: 10, elapsed: Duration.zero),
      );
      final c = container();
      final outcome = await c.read(setFinderProvider.notifier).find(clip: clip);

      expect((outcome! as SetFinderUnchanged).reason, SetFinderMiss.noReps);
      expect((await stored()).isTrimmed, isFalse);
    });

    test('cancelling stops the search and trims nothing', () async {
      final events = StreamController<AnalysisProgress>();
      pipeline.answer = (_) => events.stream;
      final c = container();
      final finder = c.read(setFinderProvider.notifier);
      final outcome = finder.find(clip: clip);
      await pumpEventQueue();
      expect(c.read(setFinderProvider), isA<SetFinderSearching>());

      await finder.cancel();
      expect(await outcome, isNull);
      expect(events.hasListener, isFalse);
      expect((await stored()).isTrimmed, isFalse);
    });
  });

  group('saving the trimmed video', () {
    final trimmed = clip.copyWith(trimStart: trimStart, trimEnd: trimEnd);

    test('writes the window to the gallery and cleans up', () async {
      final c = container();
      await c.read(saveTrimmedVideoControllerProvider.notifier).save(trimmed);

      final state = c.read(saveTrimmedVideoControllerProvider)!;
      expect(state.status, SaveTrimmedVideoStatus.saved);
      expect(state.key, trimmedVideoKeyOf(trimmed));
      expect(trimmer.requests.single.start, trimStart);
      expect(trimmer.requests.single.end, trimEnd);
      expect(gallery.saved.single, endsWith('LiftJudge-20261203-181500.mp4'));
      expect(File(gallery.saved.single).parent.existsSync(), isFalse);
    });

    test('reports a refused permission as such', () async {
      gallery.error = const PermissionException('denied');
      final c = container();
      await c.read(saveTrimmedVideoControllerProvider.notifier).save(trimmed);

      final state = c.read(saveTrimmedVideoControllerProvider)!;
      expect(state.status, SaveTrimmedVideoStatus.failed);
      expect(state.failure!.userMessage, contains('permission'));
      expect(
        File(trimmer.requests.single.outputPath).parent.existsSync(),
        isFalse,
      );
    });

    test('does not start twice', () async {
      trimmer.gate = Completer<void>();
      final c = container();
      final saver = c.read(saveTrimmedVideoControllerProvider.notifier);
      final first = saver.save(trimmed);
      await saver.save(trimmed);
      trimmer.gate!.complete();
      await first;

      expect(trimmer.requests, hasLength(1));
      expect(gallery.saved, hasLength(1));
    });
  });

  group('FFmpeg arguments', () {
    const request = TrimRequest(
      sourcePath: '/in put.mov',
      outputPath: '/out.mp4',
      start: Duration(milliseconds: 10500),
      end: Duration(seconds: 18),
    );

    test('the copy seeks before the input and re-encodes nothing', () {
      final arguments = FfmpegVideoTrimmingService.copyArguments(request);
      expect(arguments.indexOf('-ss'), lessThan(arguments.indexOf('-i')));
      expect(arguments[arguments.indexOf('-ss') + 1], '10.500');
      expect(arguments[arguments.indexOf('-t') + 1], '7.500');
      expect(arguments[arguments.indexOf('-c') + 1], 'copy');
      expect(arguments, contains('0:a?'));
      expect(arguments.last, '/out.mp4');
    });
  });

  testWidgets('the panel offers to save before the analysis starts', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(900, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final c = container();

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: c,
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: Scaffold(
            body: SingleChildScrollView(
              child: Consumer(
                builder: (context, ref, _) => AnalysisPanel(
                  clip: ref.watch(videoClipProvider(clip.id)).value ?? clip,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Save trimmed video'), findsNothing);

    await tester.ensureVisible(find.text('Analyse reps'));
    await tester.tap(find.text('Analyse reps'));
    await tester.pumpAndSettle();

    expect(find.text('Trimmed to 2 reps'), findsOneWidget);
    expect(pipeline.requests, hasLength(1));

    await tester.runAsync(() async {
      await tester.tap(find.text('Save trimmed video'));
      while (c.read(saveTrimmedVideoControllerProvider)?.status !=
          SaveTrimmedVideoStatus.saved) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
    });
    await tester.pumpAndSettle();
    expect(gallery.saved, hasLength(1));
    expect(find.text('Saved to your gallery'), findsOneWidget);

    await tester.tap(find.text('Undo trim'));
    await tester.pumpAndSettle();
    expect(find.text('Analyse reps'), findsOneWidget);
    expect(find.text('Trimmed to 2 reps'), findsNothing);
    expect((await stored()).isTrimmed, isFalse);
  });

  testWidgets('the player card finds the set, offers a copy, and undoes', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(900, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final c = container();

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: c,
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: Scaffold(
            body: SingleChildScrollView(
              child: Consumer(
                builder: (context, ref, _) => SetFinderCard(
                  clip: ref.watch(videoClipProvider(clip.id)).value ?? clip,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Find set'));
    await tester.pumpAndSettle();
    expect(find.text('Set found · 2 reps'), findsOneWidget);
    expect(find.text('Save trimmed video'), findsOneWidget);
    expect((await stored()).isTrimmed, isTrue);

    await tester.tap(find.text('Undo trim'));
    await tester.pumpAndSettle();
    expect(find.text('Find set'), findsOneWidget);
    expect((await stored()).isTrimmed, isFalse);
  });
}
