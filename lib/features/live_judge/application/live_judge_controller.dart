import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/di/providers.dart';
import '../../../domain/entities/depth_standard.dart';
import '../domain/competition_card.dart';
import '../domain/competition_lift.dart';
import '../domain/judge_call.dart';
import '../domain/live_plate_tracker.dart';
import '../domain/live_ports.dart';
import '../domain/live_referee.dart';
import '../domain/set_plan.dart';
import '../../tracking/domain/pose_estimator.dart';
import 'live_judge_providers.dart';

/// What the live referee screen shows.
class LiveJudgeState {
  const LiveJudgeState({
    this.kind = SessionKind.training,
    this.lift = CompetitionLift.squat,
    this.mode = JudgingMode.attempt,
    this.attemptClock = true,
    this.timeLeft,
    this.attempt,
    this.plan = SetPlan.free,
    this.voiceOn = true,
    this.saveVar = true,
    this.isJudging = false,
    this.prompt = '',
    this.count = 0,
    this.lastCall,
    this.lastTempo,
    this.setDone = false,
    this.calls = const <JudgeCall>[],
    this.framesPerSecond = 0,
    this.seesPlate = false,
    this.savedClipId,
    this.error,
  });

  /// Training, or a competition's attempts.
  final SessionKind kind;
  final CompetitionLift lift;

  /// Attempt or reps, as chosen for training. [effectiveMode] is what is judged.
  final JudgingMode mode;

  /// Competition: one minute to start each attempt.
  final bool attemptClock;

  /// What is left of the minute to start, while it runs.
  final Duration? timeLeft;

  /// The competition attempt being judged, 1 to 3.
  final int? attempt;

  bool get isCompetition => kind == SessionKind.competition;

  /// A competition judges single attempts.
  JudgingMode get effectiveMode => isCompetition ? JudgingMode.attempt : mode;

  /// Pause, lowering tempo and rep target, as chosen. [effectivePlan] is what the
  /// referee follows.
  final SetPlan plan;
  final bool voiceOn;

  /// Whether the camera records while judging, so the set can be reviewed (VAR).
  final bool saveVar;
  final bool isJudging;
  final String prompt;
  final int count;
  final JudgeCall? lastCall;

  /// How long the last judged rep took.
  final RepTempo? lastTempo;

  /// The rep target was reached.
  final bool setDone;
  final List<JudgeCall> calls;

  /// Frames the referee looked at in the last second.
  final double framesPerSecond;
  final bool seesPlate;

  /// The recording saved with the referee's calls, ready to open.
  final String? savedClipId;
  final String? error;

  /// The plan as this lift and mode can follow it: a rep target only counts reps.
  SetPlan get effectivePlan {
    if (isCompetition) {
      // The rulebook's lift: no pauses, tempo, variations or countdown.
      return SetPlan.free;
    }
    final forLift = plan.forLift(lift);
    return mode == JudgingMode.reps
        ? forLift
        : forLift.copyWith(clearReps: true);
  }

  int get goodReps => calls.where((call) => call.isGood ?? false).length;
  int get noReps => calls.where((call) => call.isGood == false).length;

  LiveJudgeState copyWith({
    SessionKind? kind,
    CompetitionLift? lift,
    JudgingMode? mode,
    bool? attemptClock,
    Duration? timeLeft,
    bool clearTimeLeft = false,
    int? attempt,
    bool clearAttempt = false,
    SetPlan? plan,
    bool? voiceOn,
    bool? saveVar,
    bool? isJudging,
    String? prompt,
    int? count,
    JudgeCall? lastCall,
    bool clearLastCall = false,
    RepTempo? lastTempo,
    bool clearLastTempo = false,
    bool? setDone,
    List<JudgeCall>? calls,
    double? framesPerSecond,
    bool? seesPlate,
    String? savedClipId,
    bool clearSavedClip = false,
    String? error,
    bool clearError = false,
  }) => LiveJudgeState(
    kind: kind ?? this.kind,
    lift: lift ?? this.lift,
    mode: mode ?? this.mode,
    attemptClock: attemptClock ?? this.attemptClock,
    timeLeft: clearTimeLeft ? null : (timeLeft ?? this.timeLeft),
    attempt: clearAttempt ? null : (attempt ?? this.attempt),
    plan: plan ?? this.plan,
    voiceOn: voiceOn ?? this.voiceOn,
    saveVar: saveVar ?? this.saveVar,
    isJudging: isJudging ?? this.isJudging,
    prompt: prompt ?? this.prompt,
    count: count ?? this.count,
    lastCall: clearLastCall ? null : (lastCall ?? this.lastCall),
    lastTempo: clearLastTempo ? null : (lastTempo ?? this.lastTempo),
    setDone: setDone ?? this.setDone,
    calls: calls ?? this.calls,
    framesPerSecond: framesPerSecond ?? this.framesPerSecond,
    seesPlate: seesPlate ?? this.seesPlate,
    savedClipId: clearSavedClip ? null : (savedClipId ?? this.savedClipId),
    error: clearError ? null : (error ?? this.error),
  );
}

/// Runs the live referee: frames in, calls out loud, the set kept for the VAR.
///
/// ## Keeping up with the camera
///
/// The camera delivers 30 frames a second; the referee takes the newest frame whenever
/// it is free and drops the rest, so a slow phone judges fewer frames rather than falling
/// behind. Pose and plate are searched at the same time. On the example clips the
/// referee calls the same at 8, 10 and 15 frames a second.
///
/// The camera itself is opened and recorded by the record screen's controller; this one
/// only feeds on its frames. The UI talks to that controller through [LiveCamera].
class LiveJudgeController extends Notifier<LiveJudgeState> {
  LiveReferee? _referee;
  final LivePlateTracker _plates = LivePlateTracker();
  late Stopwatch _clock;
  late LivePoseEstimator _poses;
  late LivePlateFinder _plateFinder;
  late RefereeVoice _voice;
  bool _busy = false;
  Duration _lastFrameAt = Duration.zero;
  final List<Duration> _recentFrames = <Duration>[];
  int _session = 0;

  /// Calls waiting to be saved with the recording.
  List<JudgeCall>? _pendingLog;
  ({
    CompetitionLift lift,
    JudgingMode mode,
    SetPlan plan,
    DateTime at,
    int? attempt,
    double? kg,
  })?
  _pendingInfo;

  /// The camera judging now, to stop after a competition attempt.
  LiveCamera? _camera;

  /// When to stop after a competition attempt's verdict, on the frame clock.
  Duration? _stopAt;

  /// How long the verdict stays up before a competition attempt stops.
  static const Duration verdictShown = Duration(milliseconds: 2500);

  /// Time to start a competition attempt.
  static const Duration timeToStart = Duration(minutes: 1);

  /// The least time between two frames the referee looks at: at most about 15 a second.
  static const Duration minimumFrameGap = Duration(milliseconds: 60);

  @override
  LiveJudgeState build() {
    // Watched, not read: the pose model stays open as long as the referee does.
    _clock = ref.watch(liveJudgeClockProvider);
    _poses = ref.watch(livePoseEstimatorProvider);
    _plateFinder = ref.watch(livePlateFinderProvider);
    _voice = ref.watch(refereeVoiceProvider);
    final voice = _voice;
    ref.onDispose(() {
      _session++;
      unawaited(voice.stop());
    });
    return const LiveJudgeState();
  }

  void selectLift(CompetitionLift lift) {
    if (!state.isJudging) {
      state = state.copyWith(lift: lift);
    }
  }

  void selectKind(SessionKind kind) {
    if (!state.isJudging) {
      state = state.copyWith(kind: kind);
    }
  }

  void setAttemptClock(bool on) {
    if (!state.isJudging) {
      state = state.copyWith(attemptClock: on);
    }
  }

  void selectMode(JudgingMode mode) {
    if (!state.isJudging) {
      state = state.copyWith(mode: mode);
    }
  }

  /// How long to pause; zero for none.
  void setPause(Duration pause) {
    if (!state.isJudging) {
      state = state.copyWith(plan: state.plan.copyWith(pause: pause));
    }
  }

  /// Where in the rep the pause is held.
  void setPauseAt(PausePoint point) {
    if (!state.isJudging) {
      state = state.copyWith(plan: state.plan.copyWith(pauseAt: point));
    }
  }

  /// Time to get to the bar after pressing start, before any command.
  void setSetupTime(Duration setupTime) {
    if (!state.isJudging) {
      state = state.copyWith(plan: state.plan.copyWith(setupTime: setupTime));
    }
  }

  /// Where the deadlift's bar starts.
  void setDeadliftFrom(DeadliftStart from) {
    if (!state.isJudging) {
      state = state.copyWith(plan: state.plan.copyWith(deadliftFrom: from));
    }
  }

  /// Least lowering time; zero for any speed.
  void setLowering(Duration lowering) {
    if (!state.isJudging) {
      state = state.copyWith(plan: state.plan.copyWith(lowering: lowering));
    }
  }

  /// Good reps to do; `null` for an open set.
  void setRepTarget(int? reps) {
    if (!state.isJudging) {
      state = state.copyWith(
        plan: reps == null
            ? state.plan.copyWith(clearReps: true)
            : state.plan.copyWith(reps: reps.clamp(1, 30)),
      );
    }
  }

  void setVoice(bool on) => state = state.copyWith(voiceOn: on);

  void setSaveVar(bool on) {
    if (!state.isJudging) {
      state = state.copyWith(saveVar: on);
    }
  }

  void clearSaved() => state = state.copyWith(clearSavedClip: true);

  /// Starts judging, and recording when the VAR is on.
  Future<void> start(LiveCamera camera) async {
    if (state.isJudging) {
      return;
    }
    final card =
        ref.read(competitionCardsProvider)[state.lift] ??
        const CompetitionCard();
    final competition = state.isCompetition;
    if (competition && card.isOver) {
      return;
    }
    final session = ++_session;
    final settings = ref.read(appSettingsProvider).value;
    _referee = LiveReferee(
      lift: state.lift,
      mode: state.effectiveMode,
      plan: state.effectivePlan,
      dipStandard:
          settings?.dipDepthStandard ??
          DipDepthStandard.upperArmBelowHorizontal,
      timeToStart: competition && state.attemptClock ? timeToStart : null,
      rearms: !competition,
    );
    _camera = camera;
    _stopAt = null;
    _plates.reset();
    _recentFrames.clear();
    _busy = false;
    state = state.copyWith(
      isJudging: true,
      prompt: 'Get into position',
      count: 0,
      calls: const <JudgeCall>[],
      clearLastCall: true,
      clearLastTempo: true,
      setDone: false,
      clearSavedClip: true,
      clearError: true,
      clearTimeLeft: true,
      attempt: competition ? card.next : null,
      clearAttempt: !competition,
    );

    try {
      await _voice.initialize();
      await _poses.initialize();
    } on Object catch (error) {
      state = state.copyWith(
        isJudging: false,
        error: 'The pose model could not start.',
      );
      _log('Live judging could not start: $error');
      return;
    }
    if (session != _session) {
      return;
    }

    _clock
      ..reset()
      ..start();
    if (state.saveVar) {
      _pendingLog = <JudgeCall>[];
      _pendingInfo = (
        lift: state.lift,
        mode: state.effectiveMode,
        plan: state.effectivePlan,
        at: DateTime.now(),
        attempt: competition ? card.next : null,
        kg: competition ? card.nextKg : null,
      );
      await camera.startRecording(
        state.lift,
        (frame) => _onFrame(session, frame),
      );
    } else {
      _pendingLog = null;
      await camera.startFrames((frame) => _onFrame(session, frame));
    }
  }

  /// Stops judging; a recording is saved, with the calls, once the camera has it.
  Future<void> stop(LiveCamera camera) async {
    if (!state.isJudging) {
      return;
    }
    _session++;
    _clock.stop();
    _stopAt = null;
    state = state.copyWith(isJudging: false, prompt: '', clearTimeLeft: true);
    await _voice.stop();
    if (_pendingLog != null) {
      await camera.stopRecording();
    } else {
      await camera.stopFrames();
    }
  }

  /// Keeps the calls with the clip the camera just saved.
  Future<void> recordingSaved(String clipId) async {
    final calls = _pendingLog;
    final info = _pendingInfo;
    _pendingLog = null;
    _pendingInfo = null;
    if (calls == null || info == null) {
      return;
    }
    await ref
        .read(judgeLogRepositoryProvider)
        .save(
          JudgeLog(
            clipId: clipId,
            lift: info.lift,
            mode: info.mode,
            calls: calls,
            recordedAt: info.at,
            plan: info.plan,
            attempt: info.attempt,
            kg: info.kg,
          ),
        );
    final attempt = info.attempt;
    if (attempt != null) {
      ref
          .read(competitionCardsProvider.notifier)
          .attachClip(info.lift, attempt, clipId);
    }
    ref.invalidate(judgeLogProvider(clipId));
    state = state.copyWith(savedClipId: clipId);
  }

  /// Takes a camera frame if the referee is free, and drops it otherwise.
  void _onFrame(int session, LiveFrameSource source) {
    if (session != _session || _busy) {
      return;
    }
    final at = _clock.elapsed;
    if (at - _lastFrameAt < minimumFrameGap) {
      return;
    }
    final frame = source(at);
    if (frame == null) {
      return;
    }
    _busy = true;
    _lastFrameAt = at;
    unawaited(_judge(session, frame));
  }

  Future<void> _judge(int session, LiveCameraFrame frame) async {
    try {
      final lift = state.lift;
      final pose = _poses.detect(frame);
      final plates = lift.isBarbell ? _plateFinder.find(frame) : null;
      final body = await pose;
      final candidates = await plates;
      if (session != _session) {
        return;
      }
      final plate = candidates == null
          ? null
          : _plates.update(
              candidates,
              width: frame.uprightWidth.toDouble(),
              height: frame.uprightHeight.toDouble(),
            );
      final referee = _referee;
      if (referee == null) {
        return;
      }
      final stopAt = _stopAt;
      final camera = _camera;
      if (stopAt != null && frame.timestamp >= stopAt && camera != null) {
        // The competition attempt is judged and its verdict has been shown.
        unawaited(stop(camera));
        return;
      }
      final calls = referee.observe(
        body ?? PoseFrame(timestamp: frame.timestamp, joints: const <Joint>[]),
        plate: plate,
      );
      if (calls.isNotEmpty) {
        if (state.voiceOn) {
          unawaited(_voice.say(calls.map((call) => call.text).join(' ')));
        }
        _pendingLog?.addAll(calls);
      }

      _recentFrames.add(frame.timestamp);
      while (_recentFrames.isNotEmpty &&
          frame.timestamp - _recentFrames.first > const Duration(seconds: 1)) {
        _recentFrames.removeAt(0);
      }
      final tempo = calls.reversed
          .map((call) => call.tempo)
          .whereType<RepTempo>()
          .firstOrNull;
      if (state.isCompetition && _stopAt == null) {
        final verdict = calls
            .where((call) => call.kind == JudgeCallKind.verdict)
            .firstOrNull;
        if (verdict != null) {
          final cards = ref.read(competitionCardsProvider.notifier);
          cards.record(
            state.lift,
            AttemptResult(
              good: verdict.isGood ?? false,
              fault: verdict.fault,
              kg: cards.cardFor(state.lift).nextKg,
            ),
          );
          _stopAt = frame.timestamp + verdictShown;
        }
      }
      state = state.copyWith(
        timeLeft: referee.timeLeft,
        clearTimeLeft: referee.timeLeft == null,
        prompt: referee.prompt,
        lastTempo: tempo,
        setDone:
            state.effectivePlan.reps != null &&
            referee.phase == RefereePhase.done,
        count: referee.count,
        lastCall: calls.isEmpty ? null : calls.last,
        calls: calls.isEmpty ? null : <JudgeCall>[...state.calls, ...calls],
        framesPerSecond: _recentFrames.length.toDouble(),
        seesPlate: plate != null,
      );
    } on Object catch (error) {
      _log('Live judging skipped a frame: $error');
    } finally {
      if (session == _session) {
        _busy = false;
      }
    }
  }

  void _log(String message) {
    if (ref.mounted) {
      ref.read(appLoggerProvider).warning(message);
    }
  }
}

/// Builds a frame for the referee at a given time, or `null` when the buffer cannot be
/// read. A function, so a dropped frame costs nothing.
typedef LiveFrameSource = LiveCameraFrame? Function(Duration at);

/// The camera, as the live referee uses it.
abstract interface class LiveCamera {
  Future<void> startFrames(void Function(LiveFrameSource frame) onFrame);
  Future<void> stopFrames();

  /// Records [lift], handing the frames being recorded to [onFrame].
  Future<void> startRecording(
    CompetitionLift lift,
    void Function(LiveFrameSource frame) onFrame,
  );
  Future<void> stopRecording();
}

/// The attempts of the competition under way, one card per lift. Kept while the app
/// runs, so leaving the referee between attempts keeps them.
class CompetitionCards extends Notifier<Map<CompetitionLift, CompetitionCard>> {
  @override
  Map<CompetitionLift, CompetitionCard> build() =>
      const <CompetitionLift, CompetitionCard>{};

  CompetitionCard cardFor(CompetitionLift lift) =>
      state[lift] ?? const CompetitionCard();

  void _put(CompetitionLift lift, CompetitionCard card) =>
      state = <CompetitionLift, CompetitionCard>{...state, lift: card};

  /// Declares [kg] for [attempt] (1 to 3) of [lift].
  void declare(CompetitionLift lift, int attempt, double? kg) =>
      _put(lift, cardFor(lift).declare(attempt, kg));

  void record(CompetitionLift lift, AttemptResult result) =>
      _put(lift, cardFor(lift).record(result));

  void attachClip(CompetitionLift lift, int attempt, String clipId) =>
      _put(lift, cardFor(lift).withClip(attempt, clipId));

  /// Starts a new competition: every card cleared.
  void reset() => state = const <CompetitionLift, CompetitionCard>{};
}

final competitionCardsProvider =
    NotifierProvider<CompetitionCards, Map<CompetitionLift, CompetitionCard>>(
      CompetitionCards.new,
    );

final liveJudgeControllerProvider =
    NotifierProvider.autoDispose<LiveJudgeController, LiveJudgeState>(
      LiveJudgeController.new,
    );
