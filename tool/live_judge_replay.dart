// Plays recorded poses through the live referee, as a phone would see them.
//
//   dart run tool/live_judge_replay.dart <pose.json> <lift> [attempt|reps] [fps] [hold-s]
//
// <pose.json> is a list of frames at 30 fps, each a map of joint name to
// [x / width, y / height, confidence] on a 720×1280 frame. [hold-s] seconds of the first
// pose are played first, because the example clips start at the rep. They show no
// walk-out either, so the referee wants the start held for 4 s: use a hold of 5.
// HOLD_AT=<frame> holds that frame instead of the first.
//
// PAUSE=<s> LOWER=<s> REPS=<n> judge against a set plan: a pause, the least lowering
// time, and a rep target. PAUSE_AT=turn|start|belowKnee|aboveKnee says where the pause
// is held, FROM=floor|belowKnee|aboveKnee where a deadlift starts, SETUP=<s> a setup
// countdown. Each judged rep prints its tempo.
import 'dart:convert';
import 'dart:io';

import 'package:lift_judge/features/live_judge/domain/competition_lift.dart';
import 'package:lift_judge/features/live_judge/domain/live_plate_tracker.dart';
import 'package:lift_judge/features/tracking/data/circle_plate_detector.dart';
import 'package:lift_judge/features/tracking/domain/analysis/gray_image.dart';
import 'package:lift_judge/features/live_judge/domain/live_referee.dart';
import 'package:lift_judge/features/live_judge/domain/set_plan.dart';
import 'package:lift_judge/features/tracking/domain/pose_estimator.dart';

void main(List<String> args) {
  if (args.length < 2) {
    stderr.writeln(
      'usage: live_judge_replay <pose.json> <lift> [attempt|reps] [fps] [hold-s]',
    );
    exit(64);
  }
  final frames = (jsonDecode(File(args[0]).readAsStringSync()) as List)
      .cast<Map<String, dynamic>>();
  final lift = CompetitionLift.fromName(args[1])!;
  final mode = JudgingMode.fromName(args.length > 2 ? args[2] : 'attempt');
  final fps = args.length > 3 ? double.parse(args[3]) : 10;
  final hold = args.length > 4 ? double.parse(args[4]) : 1.0;
  final tail = (hold * 30).round();
  const width = 720.0;
  const height = 1280.0;
  const sourceFps = 30.0;

  Duration seconds(String name) => Duration(
    milliseconds:
        ((double.tryParse(Platform.environment[name] ?? '') ?? 0) * 1000)
            .round(),
  );
  final referee = LiveReferee(
    lift: lift,
    mode: mode,
    plan: SetPlan(
      pause: seconds('PAUSE'),
      pauseAt: PausePoint.fromName(Platform.environment['PAUSE_AT']),
      lowering: seconds('LOWER'),
      reps: int.tryParse(Platform.environment['REPS'] ?? ''),
      setupTime: seconds('SETUP'),
      deadliftFrom: DeadliftStart.fromName(Platform.environment['FROM']),
    ),
  );
  final stride = (sourceFps / fps).round().clamp(1, 30);
  final holdFrames = (hold * sourceFps).round();
  var lastPrompt = '';
  final tracker = LivePlateTracker();
  var searchMs = 0.0;
  var searches = 0;
  for (var i = 0; i < holdFrames + frames.length + tail; i += stride) {
    final holdAt = int.tryParse(Platform.environment['HOLD_AT'] ?? '') ?? 0;
    final source = i < holdFrames
        ? frames[holdAt]
        : frames[(i - holdFrames).clamp(0, frames.length - 1)];
    final at = Duration(
      microseconds: ((i - holdFrames) / sourceFps * 1e6).round(),
    );
    final joints = <Joint>[
      for (final entry in source.entries)
        Joint(
          name: entry.key,
          // Both axes in pixels over the height, so angles are true.
          x: (entry.value[0] as num) * width / height,
          y: (entry.value[1] as num).toDouble(),
          confidence: (entry.value[2] as num).toDouble(),
        ),
    ];
    PlateSighting? plate;
    final luma = Platform.environment['LUMA'];
    if (luma != null) {
      final index = i < holdFrames
          ? holdAt
          : (i - holdFrames).clamp(0, frames.length - 1);
      final file = File(
        '$luma/luma_${(index + 1).toString().padLeft(5, '0')}.pgm',
      );
      final gray = file.existsSync()
          ? GrayImage.fromPgm(file.readAsBytesSync())
          : null;
      if (gray != null) {
        final watch = Stopwatch()..start();
        final scan = CirclePlateDetector.scanGray(gray);
        searchMs += watch.elapsedMicroseconds / 1000;
        searches++;
        plate = tracker.update(
          scan.candidates,
          width: gray.width.toDouble(),
          height: gray.height.toDouble(),
        );
      }
    }
    final calls = referee.observe(
      PoseFrame(timestamp: at, joints: joints),
      plate: plate,
    );
    for (final call in calls) {
      stdout.writeln(
        '  ${call.toString().padRight(28)} ${call.fault?.name ?? ''}'
        '${call.tempo == null ? '' : '  ${call.tempo!.label}'}',
      );
    }
    final trace = referee.lastTrace;
    if (Platform.environment['TRACE'] == '1' && trace != null) {
      String f(double? v) =>
          v == null ? '  - ' : v.toStringAsFixed(0).padLeft(4);
      stdout.writeln(
        '    ${(at.inMilliseconds / 1000).toStringAsFixed(2).padLeft(6)} ${referee.phase.name.padRight(8)} '
        'tr ${trace.travel.toStringAsFixed(2).padLeft(5)} el ${f(trace.elbow)} kn ${f(trace.knee)} hp ${f(trace.hip)} '
        '${trace.inStart ? 'S' : '.'}${trace.target ? 'T' : '.'}${trace.still ? 'still' : ''}',
      );
    }
    if (Platform.environment['PROMPTS'] == '1' &&
        referee.prompt != lastPrompt) {
      lastPrompt = referee.prompt;
      stdout.writeln(
        '    ${(at.inMilliseconds / 1000).toStringAsFixed(2)}s · ${referee.phase.name} · $lastPrompt',
      );
    }
  }
  stdout.writeln(
    '  end: ${referee.phase.name}, count ${referee.count}'
    '${searches > 0 ? ', plate search ${(searchMs / searches).toStringAsFixed(1)} ms/frame' : ''}',
  );
}
