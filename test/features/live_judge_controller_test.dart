import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lift_judge/core/di/providers.dart';
import 'package:lift_judge/domain/entities/app_settings.dart';
import 'package:lift_judge/features/live_judge/application/capture_live_camera.dart';
import 'package:lift_judge/features/live_judge/application/live_judge_controller.dart';
import 'package:lift_judge/features/live_judge/application/live_judge_providers.dart';
import 'package:lift_judge/features/live_judge/data/isolate_live_plate_finder.dart';
import 'package:lift_judge/features/live_judge/domain/competition_session.dart';
import 'package:lift_judge/features/live_judge/domain/competition_lift.dart';
import 'package:lift_judge/features/live_judge/domain/judge_call.dart';
import 'package:lift_judge/features/live_judge/domain/live_ports.dart';
import 'package:lift_judge/features/live_judge/domain/set_plan.dart';
import 'package:lift_judge/features/tracking/domain/analysis/tracked_point.dart';
import 'package:lift_judge/features/tracking/domain/pose_estimator.dart';

import 'live_judge_poses.dart';

/// A clock the test moves by hand.
class _Clock implements Stopwatch {
  Duration now = Duration.zero;
  @override
  Duration get elapsed => now;
  @override
  void reset() => now = Duration.zero;
  @override
  void start() {}
  @override
  void stop() {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Poses implements LivePoseEstimator {
  _Poses(this.at);
  final PoseFrame? Function(Duration at) at;
  @override
  Future<void> initialize() async {}
  @override
  Future<PoseFrame?> detect(LiveCameraFrame frame) async => at(frame.timestamp);
  @override
  Future<void> dispose() async {}
}

class _NoPlates implements LivePlateFinder {
  @override
  Future<List<PlateDetection>> find(LiveCameraFrame frame) async =>
      const <PlateDetection>[];
}

class _Voice implements RefereeVoice {
  final said = <String>[];
  @override
  Future<void> initialize() async {}
  @override
  Future<void> say(String text) async => said.add(text);
  @override
  Future<void> stop() async {}
}

class _Logs implements JudgeLogRepository {
  final saved = <String, JudgeLog>{};
  @override
  Future<JudgeLog?> forClip(String clipId) async => saved[clipId];
  @override
  Future<void> save(JudgeLog log) async => saved[log.clipId] = log;
  @override
  Future<void> delete(String clipId) async => saved.remove(clipId);
}

class _Camera implements LiveCamera {
  void Function(LiveFrameSource frame)? onFrame;
  bool recording = false;
  CompetitionLift? recorded;

  @override
  Future<void> startFrames(
    void Function(LiveFrameSource frame) onFrame,
  ) async => this.onFrame = onFrame;
  @override
  Future<void> stopFrames() async => onFrame = null;
  @override
  Future<void> startRecording(
    CompetitionLift lift,
    void Function(LiveFrameSource frame) onFrame,
  ) async {
    recording = true;
    recorded = lift;
    this.onFrame = onFrame;
  }

  @override
  Future<void> stopRecording() async {
    recording = false;
    onFrame = null;
  }
}

LiveCameraFrame _blank(Duration at) => LiveCameraFrame(
  bytes: Uint8List(4),
  width: 2,
  height: 2,
  bytesPerRow: 2,
  format: LiveFrameFormat.nv21,
  rotationDegrees: 90,
  timestamp: at,
);

void main() {
  late _Clock clock;
  late _Voice voice;
  late _Logs logs;
  late _Camera camera;

  ProviderContainer container(PoseFrame? Function(Duration at) poses) {
    final container = ProviderContainer(
      overrides: [
        liveJudgeClockProvider.overrideWithValue(clock),
        livePoseEstimatorProvider.overrideWithValue(_Poses(poses)),
        livePlateFinderProvider.overrideWithValue(_NoPlates()),
        refereeVoiceProvider.overrideWithValue(voice),
        judgeLogRepositoryProvider.overrideWithValue(logs),
        appSettingsProvider.overrideWith((ref) => const AppSettings()),
      ],
    );
    addTearDown(container.dispose);
    container.listen(liveJudgeControllerProvider, (_, _) {});
    return container;
  }

  /// Delivers camera frames every [gap] until [end], letting each be judged.
  Future<void> feed(
    Duration end, {
    Duration gap = const Duration(milliseconds: 33),
  }) async {
    while (clock.now < end) {
      clock.now += gap;
      camera.onFrame?.call(_blank);
      await pumpEventQueue();
    }
  }

  setUp(() {
    clock = _Clock();
    voice = _Voice();
    logs = _Logs();
    camera = _Camera();
  });

  // A good dip: still 1 s after the lead, down by 2 s, up by 3.2 s, still to 4.5 s.
  final moves = script(<(double, double)>[
    (0, 0),
    (1, 0),
    (2, 1),
    (2.2, 1),
    (3.2, 0),
    (4.5, 0),
  ]);
  PoseFrame? dip(Duration at) {
    var q = 0.0;
    for (final (time, value) in moves) {
      if (time <= at) {
        q = value;
      }
    }
    return poseAt(at, dipPose(q));
  }

  test(
    'judges from camera frames, speaks, and keeps the calls with the clip',
    () async {
      final ref = container(dip);
      final judge = ref.read(liveJudgeControllerProvider.notifier)
        ..selectLift(CompetitionLift.dip);
      await judge.start(camera);
      expect(camera.recording, isTrue);
      expect(camera.recorded, CompetitionLift.dip);

      await feed(Duration(milliseconds: 4600 + (setupLead * 1000).round()));
      expect(voice.said, <String>['Start!', 'Finish! Good lift!']);

      final state = ref.read(liveJudgeControllerProvider);
      expect(state.goodReps, 1);
      // Camera frames come every 33 ms; the referee looks at most every 60 ms.
      expect(state.framesPerSecond, inInclusiveRange(10, 16));

      await judge.stop(camera);
      expect(camera.recording, isFalse);
      await judge.recordingSaved('clip-1');
      final log = logs.saved['clip-1']!;
      expect(log.lift, CompetitionLift.dip);
      expect(log.calls.map((call) => call.text), <String>[
        'Start!',
        'Finish!',
        'Good lift!',
      ]);
      expect(ref.read(liveJudgeControllerProvider).savedClipId, 'clip-1');
    },
  );

  test('follows the set plan and keeps it with the VAR', () async {
    // A dip held 1.5 s at the bottom.
    final paused = script(<(double, double)>[
      (0, 0),
      (1, 0),
      (2, 1),
      (3.5, 1),
      (4.5, 0),
      (6, 0),
    ]);
    PoseFrame? pausedDip(Duration at) {
      var q = 0.0;
      for (final (time, value) in paused) {
        if (time <= at) {
          q = value;
        }
      }
      return poseAt(at, dipPose(q));
    }

    final ref = container(pausedDip);
    final judge = ref.read(liveJudgeControllerProvider.notifier)
      ..selectLift(CompetitionLift.dip)
      ..selectMode(JudgingMode.reps)
      ..setPause(const Duration(seconds: 1))
      ..setRepTarget(1);
    await judge.start(camera);
    await feed(Duration(milliseconds: 6000 + (setupLead * 1000).round()));
    expect(voice.said, <String>['Start!', 'Up!', 'One! Finish!']);

    final state = ref.read(liveJudgeControllerProvider);
    expect(state.setDone, isTrue);
    expect(state.lastTempo!.pause.inMilliseconds, greaterThan(1000));

    await judge.stop(camera);
    await judge.recordingSaved('clip-3');
    final log = logs.saved['clip-3']!;
    expect(log.plan.pause, const Duration(seconds: 1));
    expect(log.plan.reps, 1);
    expect(log.calls.last.text, 'Finish!');
    expect(
      log.calls.firstWhere((call) => call.text == 'One!').tempo,
      isNotNull,
    );
  });

  test('a rep target only applies when counting reps', () {
    const state = LiveJudgeState(
      plan: SetPlan(reps: 3, pause: Duration(seconds: 2)),
    );
    expect(state.effectivePlan.reps, isNull);
    expect(state.copyWith(mode: JudgingMode.reps).effectivePlan.reps, 3);
    expect(
      state.copyWith(lift: CompetitionLift.muscleUp).effectivePlan.hasPause,
      isFalse,
    );
  });

  test('without the VAR it only watches, and saves nothing', () async {
    final ref = container(dip);
    final judge = ref.read(liveJudgeControllerProvider.notifier)
      ..selectLift(CompetitionLift.dip)
      ..setSaveVar(false);
    await judge.start(camera);
    expect(camera.recording, isFalse);
    expect(camera.onFrame, isNotNull);
    await feed(Duration(milliseconds: 4600 + (setupLead * 1000).round()));
    await judge.stop(camera);
    await judge.recordingSaved('clip-2');
    expect(logs.saved, isEmpty);
    expect(voice.said, isNotEmpty);
  });

  test('a muted referee still judges', () async {
    final ref = container(dip);
    final judge = ref.read(liveJudgeControllerProvider.notifier)
      ..selectLift(CompetitionLift.dip)
      ..setVoice(false);
    await judge.start(camera);
    await feed(Duration(milliseconds: 4600 + (setupLead * 1000).round()));
    expect(voice.said, isEmpty);
    expect(ref.read(liveJudgeControllerProvider).lastCall?.text, 'Good lift!');
  });

  test('frames that arrive while one is judged are dropped', () async {
    var detections = 0;
    final ref = container((at) {
      detections++;
      return dip(at);
    });
    final judge = ref.read(liveJudgeControllerProvider.notifier);
    await judge.start(camera);
    // Ten frames at once: only the first is taken.
    for (var i = 0; i < 10; i++) {
      clock.now += const Duration(milliseconds: 100);
      camera.onFrame?.call(_blank);
    }
    await pumpEventQueue();
    expect(detections, 1);
  });

  group('camera geometry', () {
    test(
      'rotation on Android takes the device rotation off the back sensor',
      () {
        int rotation(DeviceOrientation device, {bool front = false}) =>
            rotationOf(
              sensorOrientation: 90,
              isFront: front,
              deviceOrientation: device,
              isIos: false,
            );
        expect(rotation(DeviceOrientation.portraitUp), 90);
        expect(rotation(DeviceOrientation.landscapeLeft), 0);
        expect(rotation(DeviceOrientation.landscapeRight), 180);
        expect(rotation(DeviceOrientation.portraitUp, front: true), 90);
        expect(rotation(DeviceOrientation.landscapeLeft, front: true), 180);
      },
    );

    test('a frame is measured in its long side, upright', () {
      final frame = LiveCameraFrame(
        bytes: Uint8List(0),
        width: 1280,
        height: 720,
        bytesPerRow: 1280,
        format: LiveFrameFormat.nv21,
        rotationDegrees: 90,
        timestamp: Duration.zero,
      );
      expect(frame.uprightWidth, 720);
      expect(frame.uprightHeight, 1280);
      expect(frame.longSide, 1280);
    });

    test('plate candidates turn upright with the picture', () {
      const found = PlateDetection(
        centerX: 0.2,
        centerY: 0.3,
        radiusFraction: 0.1,
        confidence: 0.9,
      );
      PlateDetection turned(int rotation) => upright(found, rotation);
      void expectAt(int rotation, double x, double y) {
        expect(turned(rotation).centerX, closeTo(x, 1e-9));
        expect(turned(rotation).centerY, closeTo(y, 1e-9));
      }

      expectAt(0, 0.2, 0.3);
      expectAt(90, 0.7, 0.2);
      expectAt(180, 0.8, 0.7);
      expectAt(270, 0.3, 0.8);
    });

    test('luma is box-averaged, BGRA weighted like the eye', () {
      // 4 × 2 NV21 luma, rows padded to 6 bytes.
      final nv21 = Uint8List.fromList(<int>[
        10, 20, 30, 40, 0, 0, //
        30, 40, 50, 60, 0, 0, //
      ]);
      final gray = shrinkLuma(
        nv21,
        width: 4,
        height: 2,
        bytesPerRow: 6,
        isBgra: false,
        shortEdge: 1,
      );
      expect((gray.width, gray.height), (2, 1));
      expect(gray.data, <double>[25, 45]);

      final white = Uint8List.fromList(<int>[255, 255, 255, 255]);
      final bgra = shrinkLuma(
        white,
        width: 1,
        height: 1,
        bytesPerRow: 4,
        isBgra: true,
        shortEdge: 1,
      );
      expect(bgra.data.single, closeTo(254, 1));
    });
  });

  test('a judge log keeps its calls in order', () {
    final log = JudgeLog(
      clipId: 'x',
      lift: CompetitionLift.pullUp,
      mode: JudgingMode.attempt,
      recordedAt: DateTime.utc(2026),
      calls: const <JudgeCall>[],
    );
    expect(JudgeLog.fromJson(log.toJson()).lift, CompetitionLift.pullUp);
  });

  group('competition', () {
    final afterDip = Duration(milliseconds: 4600 + (setupLead * 1000).round());

    test('judges one attempt, keeps it and stops by itself', () async {
      final ref = container(dip);
      final judge = ref.read(liveJudgeControllerProvider.notifier)
        ..selectLift(CompetitionLift.dip)
        ..selectKind(SessionKind.competition);
      await judge.start(camera);
      expect(ref.read(liveJudgeControllerProvider).attempt, 1);
      // The minute to start runs until the start command.
      await feed(const Duration(seconds: 1));
      expect(
        ref.read(liveJudgeControllerProvider).timeLeft!.inSeconds,
        inInclusiveRange(58, 59),
      );

      await feed(afterDip);
      expect(voice.said, <String>['Start!', 'Finish! Good lift!']);
      expect(ref.read(liveJudgeControllerProvider).timeLeft, isNull);
      final session = ref.read(competitionSessionProvider);
      expect(session.attempts.single.good, isTrue);
      expect(session.attempts.single.lift, CompetitionLift.dip);
      expect(session.next, 2);

      // The verdict stays up a moment, then the attempt is over.
      expect(ref.read(liveJudgeControllerProvider).isJudging, isTrue);
      await feed(afterDip + const Duration(seconds: 3));
      expect(ref.read(liveJudgeControllerProvider).isJudging, isFalse);
      expect(camera.recording, isFalse);

      await judge.recordingSaved('attempt-1');
      final log = logs.saved['attempt-1']!;
      expect(log.attempt, 1);
      expect(log.kg, isNull);
      expect(
        ref.read(competitionSessionProvider).attempts.single.clipId,
        'attempt-1',
      );
    });

    test('ignores the training plan', () async {
      final ref = container(dip);
      final judge = ref.read(liveJudgeControllerProvider.notifier)
        ..selectLift(CompetitionLift.dip)
        ..selectMode(JudgingMode.reps)
        ..setPause(const Duration(seconds: 2))
        ..selectKind(SessionKind.competition);
      final state = ref.read(liveJudgeControllerProvider);
      expect(state.effectiveMode, JudgingMode.attempt);
      expect(state.effectivePlan.isFree, isTrue);
      await judge.start(camera);
      await feed(afterDip);
      expect(voice.said, <String>['Start!', 'Finish! Good lift!']);
    });

    test('out of time is a no lift', () async {
      final ref = container((at) => null);
      final judge = ref.read(liveJudgeControllerProvider.notifier)
        ..selectLift(CompetitionLift.pullUp)
        ..selectKind(SessionKind.competition);
      await judge.start(camera);
      await feed(
        const Duration(seconds: 61),
        gap: const Duration(milliseconds: 250),
      );
      expect(voice.said, <String>['No lift! Time!']);
      final result = ref.read(competitionSessionProvider).attempts.single;
      expect(result.good, isFalse);
      expect(result.fault, JudgeFault.time);
    });

    test('judges one lifter after another, good lift or not', () async {
      final ref = container((at) => null);
      final judge = ref.read(liveJudgeControllerProvider.notifier)
        ..selectLift(CompetitionLift.pullUp)
        ..selectKind(SessionKind.competition);
      final session = ref.read(competitionSessionProvider.notifier);
      // Many lifters, each with their three attempts and more.
      for (var i = 0; i < 9; i++) {
        session.record(
          lift: CompetitionLift.pullUp,
          good: i.isEven,
          fault: i.isEven ? null : JudgeFault.chin,
        );
      }
      await judge.start(camera);
      final state = ref.read(liveJudgeControllerProvider);
      expect(state.isJudging, isTrue);
      expect(state.attempt, 10);
      await judge.stop(camera);

      // A new competition numbers from 1 again.
      session.reset();
      await judge.start(camera);
      expect(ref.read(liveJudgeControllerProvider).attempt, 1);
      await judge.stop(camera);
    });
  });
}
