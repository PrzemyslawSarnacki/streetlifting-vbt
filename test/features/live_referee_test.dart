import 'package:flutter_test/flutter_test.dart';
import 'package:lift_judge/domain/entities/depth_standard.dart';
import 'package:lift_judge/features/live_judge/domain/competition_lift.dart';
import 'package:lift_judge/features/live_judge/domain/judge_call.dart';
import 'package:lift_judge/features/live_judge/domain/live_plate_tracker.dart';
import 'package:lift_judge/features/live_judge/domain/live_referee.dart';
import 'package:lift_judge/features/live_judge/domain/set_plan.dart';
import 'package:lift_judge/features/tracking/domain/analysis/tracked_point.dart';
import 'package:lift_judge/features/tracking/domain/pose_estimator.dart';

import 'live_judge_poses.dart';

List<JudgeCall> _play(
  LiveReferee referee,
  List<(Duration, double)> moves,
  Map<String, P> Function(double q) pose, {
  PlateSighting? Function(double q)? plate,
}) => <JudgeCall>[
  for (final (at, q) in moves)
    ...referee.observe(poseAt(at, pose(q)), plate: plate?.call(q)),
];

/// [seconds] into a scripted movement, after its still lead.
Duration _lead(double seconds) =>
    Duration(milliseconds: ((seconds + setupLead) * 1000).round());

List<String> _said(List<JudgeCall> calls) => <String>[
  for (final call in calls) call.text,
];

/// Held still, one rep down and back, held still.
List<(Duration, double)> _oneRep({double fps = 10, double reach = 1}) => script(
  <(double, double)>[(0, 0), (1, 0), (2, reach), (2.2, reach), (3.2, 0), (4.5, 0)],
  fps: fps,
);

void main() {
  group('dip', () {
    test('a deep dip is a good lift', () {
      final referee = LiveReferee(
        lift: CompetitionLift.dip,
        mode: JudgingMode.attempt,
      );
      final calls = _play(referee, _oneRep(), dipPose);
      expect(_said(calls), <String>['Start!', 'Finish!', 'Good lift!']);
      expect(calls.last.isGood, isTrue);
      // Start once still, finish once still again.
      expect(calls.first.at, lessThan(_lead(1)));
      expect(calls[1].at, greaterThan(_lead(3.2)));
    });

    test('a shallow dip is no lift for the angle', () {
      final referee = LiveReferee(
        lift: CompetitionLift.dip,
        mode: JudgingMode.attempt,
      );
      final calls = _play(referee, _oneRep(), (q) => dipPose(q, depth: -0.30));
      expect(_said(calls), <String>['Start!', 'Finish!', 'No lift! Angle!']);
      expect(calls.last.fault, JudgeFault.angle);
    });

    test('the strict standard wants the shoulder clearly below the elbow', () {
      final lenient = LiveReferee(lift: CompetitionLift.dip, mode: JudgingMode.attempt);
      final strict = LiveReferee(
        lift: CompetitionLift.dip,
        mode: JudgingMode.attempt,
        dipStandard: DipDepthStandard.shoulderBelowElbow,
      );
      // Shoulder level with the elbow: parallel, not below.
      Map<String, P> level(double q) => dipPose(q, depth: 0);
      expect(_play(lenient, _oneRep(), level).last.isGood, isTrue);
      expect(_play(strict, _oneRep(), level).last.fault, JudgeFault.angle);
    });

    test('nothing starts until the athlete is still', () {
      final referee = LiveReferee(
        lift: CompetitionLift.dip,
        mode: JudgingMode.attempt,
      );
      // Bouncing in the start position for two seconds.
      final calls = _play(
        referee,
        script(<(double, double)>[
          for (var i = 0; i < 10; i++) (i * 0.2, i.isEven ? 0.0 : 0.25),
        ], lead: 0),
        dipPose,
      );
      expect(calls, isEmpty);
      expect(referee.prompt, isNotEmpty);
    });

    test('counts a set the ISF way, faults repeating the count', () {
      final referee = LiveReferee(
        lift: CompetitionLift.dip,
        mode: JudgingMode.reps,
      );
      final keys = <(double, double)>[(0, 0), (1, 0)];
      var t = 1.0;
      // Deep, deep, shallow, deep — no pause at the top.
      for (final reach in <double>[1, 1, 0.45, 1]) {
        // Through the lockout for a moment, without stopping.
        keys
          ..add((t + 0.9, reach))
          ..add((t + 1.8, 0))
          ..add((t + 2.0, 0));
        t += 2.0;
      }
      keys.add((t + 1, 0));
      final calls = _play(referee, script(keys), (q) {
        return q <= 0.5 ? dipPose(q * 2 * 0.5, depth: 0.10) : dipPose(q, depth: 0.10);
      });
      expect(_said(calls), <String>['Start!', 'One!', 'Two!', 'Two! Angle!', 'Three!']);
      expect(referee.count, 3);
    });

    test('coming up without locking out and going again is elbows', () {
      final referee = LiveReferee(
        lift: CompetitionLift.dip,
        mode: JudgingMode.reps,
      );
      // Up to 0.15 only (arms still bent), then straight into the next rep.
      final calls = _play(
        referee,
        script(<(double, double)>[
          (0, 0), (1, 0), (2, 1), (3, 0.15), (4, 1), (5, 0), (6.5, 0),
        ]),
        dipPose,
      );
      expect(_said(calls), <String>['Start!', 'Zero! Elbows!', 'One!']);
    });

    test('going down again on the way up is a double move', () {
      final referee = LiveReferee(
        lift: CompetitionLift.dip,
        mode: JudgingMode.attempt,
      );
      final calls = _play(
        referee,
        script(<(double, double)>[
          (0, 0), (1, 0), (2, 1), (2.6, 0.55), (3.0, 0.85), (4, 0), (5.5, 0),
        ]),
        dipPose,
      );
      expect(calls.last.fault, JudgeFault.doubleMove);
    });

    test('a jittering pose does not make a rep', () {
      final referee = LiveReferee(
        lift: CompetitionLift.dip,
        mode: JudgingMode.reps,
      );
      final still = script(<(double, double)>[(0, 0), (4, 0)]);
      final calls = <JudgeCall>[];
      for (final (index, (at, _)) in still.indexed) {
        // One frame in ten jumps by a quarter of a rep.
        calls.addAll(referee.observe(poseAt(at, dipPose(index % 10 == 5 ? 0.3 : 0))));
      }
      expect(_said(calls), <String>['Start!']);
    });

    test('at 15 fps it calls the same', () {
      final referee = LiveReferee(
        lift: CompetitionLift.dip,
        mode: JudgingMode.attempt,
      );
      expect(
        _said(_play(referee, _oneRep(fps: 15), dipPose)),
        <String>['Start!', 'Finish!', 'Good lift!'],
      );
    });

    test('gets ready for the next attempt once the athlete steps off', () {
      final referee = LiveReferee(
        lift: CompetitionLift.dip,
        mode: JudgingMode.attempt,
      );
      _play(referee, _oneRep(), dipPose);
      expect(referee.phase, RefereePhase.done);
      // Off the bars (out of the picture), then back.
      var at = const Duration(seconds: 5);
      for (var i = 0; i < 30; i++) {
        referee.observe(PoseFrame(timestamp: at, joints: const <Joint>[]));
        at += const Duration(milliseconds: 100);
      }
      for (var i = 0; i < 25; i++) {
        referee.observe(poseAt(at, dipPose(0.6)));
        at += const Duration(milliseconds: 100);
      }
      expect(referee.phase, RefereePhase.waiting);
    });
  });

  group('squat', () {
    test('squat, rack, good lift', () {
      final referee = LiveReferee(
        lift: CompetitionLift.squat,
        mode: JudgingMode.attempt,
      );
      expect(
        _said(_play(referee, _oneRep(), squatPose)),
        <String>['Squat!', 'Rack!', 'Good lift!'],
      );
    });

    test('high squat is no lift for depth', () {
      final referee = LiveReferee(
        lift: CompetitionLift.squat,
        mode: JudgingMode.attempt,
      );
      final calls = _play(referee, _oneRep(), (q) => squatPose(q, bottom: -0.06));
      expect(calls.last.text, 'No lift! Depth!');
    });

    test('follows the plate when it is given', () {
      final referee = LiveReferee(
        lift: CompetitionLift.squat,
        mode: JudgingMode.attempt,
      );
      final calls = _play(
        referee,
        _oneRep(),
        squatPose,
        plate: (q) => (x: 0.55, y: 0.20 + 0.30 * q, radius: 0.05),
      );
      expect(_said(calls), <String>['Squat!', 'Rack!', 'Good lift!']);
    });
  });

  group('bench', () {
    PlateSighting bar(double q) => (x: 0.5, y: 0.40 + 0.15 * q, radius: 0.05);
    Map<String, P> nobody(double q) => const <String, P>{};

    test('start, press once still on the chest, rack', () {
      final referee = LiveReferee(
        lift: CompetitionLift.bench,
        mode: JudgingMode.attempt,
      );
      final calls = _play(
        referee,
        script(<(double, double)>[
          (0, 0), (1, 0), (2, 1), (3, 1), (4, 0), (5.5, 0),
        ]),
        nobody,
        plate: bar,
      );
      expect(_said(calls), <String>['Start!', 'Press!', 'Rack!', 'Good lift!']);
      final press = calls[1].at;
      expect(press, greaterThan(_lead(2.2)));
      expect(press, lessThan(_lead(3)));
    });

    test('pressing before the command is no lift', () {
      final referee = LiveReferee(
        lift: CompetitionLift.bench,
        mode: JudgingMode.attempt,
      );
      final calls = _play(referee, _oneRep(), nobody, plate: bar);
      expect(calls.last.text, 'No lift! Press!');
    });

    test('touch and go counts in a set for reps', () {
      final referee = LiveReferee(
        lift: CompetitionLift.bench,
        mode: JudgingMode.reps,
      );
      final calls = _play(
        referee,
        script(<(double, double)>[
          (0, 0), (1, 0), (2, 1), (3, 0), (4, 1), (5, 0), (6, 0),
        ]),
        nobody,
        plate: bar,
      );
      expect(_said(calls), <String>['Start!', 'One!', 'Two!']);
    });
  });

  group('pull-up', () {
    test('chin over the bar is a good lift', () {
      final referee = LiveReferee(
        lift: CompetitionLift.pullUp,
        mode: JudgingMode.attempt,
      );
      expect(
        _said(_play(referee, _oneRep(), hangPose)),
        <String>['Start!', 'Finish!', 'Good lift!'],
      );
    });

    test('chin under the bar is no lift', () {
      final referee = LiveReferee(
        lift: CompetitionLift.pullUp,
        mode: JudgingMode.attempt,
      );
      final calls = _play(referee, _oneRep(), (q) => hangPose(q, top: 0.12));
      expect(calls.last.text, 'No lift! Chin!');
    });

    test('counts at the dead hang', () {
      final referee = LiveReferee(
        lift: CompetitionLift.pullUp,
        mode: JudgingMode.reps,
      );
      final calls = _play(
        referee,
        script(<(double, double)>[
          (0, 0), (1, 0), (2, 1), (3, 0), (3.2, 0), (4.2, 1), (5.2, 0), (6.2, 0),
        ]),
        hangPose,
      );
      expect(_said(calls), <String>['Start!', 'One!', 'Two!']);
    });
  });

  group('muscle-up', () {
    test('finish once still above the bar with the arms locked', () {
      final referee = LiveReferee(
        lift: CompetitionLift.muscleUp,
        mode: JudgingMode.attempt,
      );
      final calls = _play(
        referee,
        script(<(double, double)>[(0, 0), (1, 0), (2.5, 1), (4, 1)]),
        (q) => hangPose(q, top: -0.30),
      );
      expect(_said(calls), <String>['Start!', 'Finish!', 'Good lift!']);
    });

    test('not getting over the bar is no lift', () {
      final referee = LiveReferee(
        lift: CompetitionLift.muscleUp,
        mode: JudgingMode.attempt,
      );
      final calls = _play(
        referee,
        script(<(double, double)>[(0, 0), (1, 0), (2, 1), (3, 0), (4.5, 0)]),
        (q) => hangPose(q, top: 0.05),
      );
      expect(calls.last.text, 'No lift! Transition!');
    });
  });

  group('plate tracker', () {
    test('locks on, follows, and ignores a far circle', () {
      final tracker = LivePlateTracker();
      PlateDetection at(double x, double y, {double r = 0.1, double c = 0.9}) =>
          PlateDetection(centerX: x, centerY: y, radiusFraction: r, confidence: c);

      final first = tracker.update(
        <PlateDetection>[at(0.5, 0.4), at(0.1, 0.1, c: 0.6)],
        width: 100,
        height: 100,
      );
      expect(first!.y, 0.4);
      // The plate moved a little; a stronger circle appeared far away.
      final next = tracker.update(
        <PlateDetection>[at(0.9, 0.9, c: 0.99), at(0.52, 0.45)],
        width: 100,
        height: 100,
      );
      expect(next!.y, 0.45);
    });
  });

  group('set plan', () {
    PlateSighting bar(double q) => (x: 0.5, y: 0.40 + 0.15 * q, radius: 0.05);
    Map<String, P> nobody(double q) => const <String, P>{};

    /// Still for a second, then [reps] reps: down in [down] s, held [hold] s at the
    /// bottom, up in a second, half a second at the top.
    List<(Duration, double)> pausedSet({
      int reps = 1,
      double down = 1,
      double hold = 2.5,
    }) {
      final keys = <(double, double)>[(0, 0), (1, 0)];
      var t = 1.0;
      for (var i = 0; i < reps; i++) {
        keys
          ..add((t + down, 1))
          ..add((t + down + hold, 1))
          ..add((t + down + hold + 1, 0))
          ..add((t + down + hold + 1.5, 0));
        t += down + hold + 1.5;
      }
      keys.add((t + 1, 0));
      return script(keys);
    }

    test('a 2-second paused bench for 3: press after the pause, rack after the third', () {
      final referee = LiveReferee(
        lift: CompetitionLift.bench,
        mode: JudgingMode.reps,
        plan: const SetPlan(pause: Duration(seconds: 2), reps: 3),
      );
      final calls = _play(referee, pausedSet(reps: 3), nobody, plate: bar);
      expect(_said(calls), <String>[
        'Start!',
        'Press!', 'One!',
        'Press!', 'Two!',
        'Press!', 'Three!', 'Rack!',
      ]);
      expect(referee.phase, RefereePhase.done);

      // The bar reaches the chest at 2.0 s: "Press!" two seconds later, not before.
      final press = calls[1].at;
      expect(press, greaterThanOrEqualTo(_lead(4)));
      expect(press, lessThan(_lead(4.4)));

      final tempo = calls[2].tempo!;
      expect(tempo.down.inMilliseconds, closeTo(1000, 250));
      expect(tempo.pause.inMilliseconds, closeTo(2500, 300));
      expect(tempo.up.inMilliseconds, closeTo(1000, 300));
    });

    test('pressing before the command is a no-rep for the pause', () {
      final referee = LiveReferee(
        lift: CompetitionLift.bench,
        mode: JudgingMode.reps,
        plan: const SetPlan(pause: Duration(seconds: 2), reps: 3),
      );
      final calls = _play(referee, pausedSet(hold: 1), nobody, plate: bar);
      expect(_said(calls), <String>['Start!', 'Zero! Pause!']);
      expect(calls.last.fault, JudgeFault.pause);
    });

    test('a paused squat attempt: squat, up, rack', () {
      final referee = LiveReferee(
        lift: CompetitionLift.squat,
        mode: JudgingMode.attempt,
        plan: const SetPlan(pause: Duration(seconds: 2)),
      );
      expect(
        _said(_play(referee, pausedSet(), squatPose)),
        <String>['Squat!', 'Up!', 'Rack!', 'Good lift!'],
      );
    });

    test('a pull-up paused over the bar is sent down', () {
      final referee = LiveReferee(
        lift: CompetitionLift.pullUp,
        mode: JudgingMode.reps,
        plan: const SetPlan(pause: Duration(seconds: 1)),
      );
      expect(
        _said(_play(referee, pausedSet(hold: 1.5), hangPose)),
        <String>['Start!', 'Down!', 'One!'],
      );
    });

    test('lowering faster than the tempo is a no-rep', () {
      SetPlan threeDown() => const SetPlan(lowering: Duration(seconds: 3));
      final fast = LiveReferee(
        lift: CompetitionLift.dip,
        mode: JudgingMode.reps,
        plan: threeDown(),
      );
      final slow = LiveReferee(
        lift: CompetitionLift.dip,
        mode: JudgingMode.reps,
        plan: threeDown(),
      );
      expect(
        _said(_play(fast, pausedSet(down: 1, hold: 0.3), dipPose)),
        <String>['Start!', 'Zero! Tempo!'],
      );
      expect(
        _said(_play(slow, pausedSet(down: 3, hold: 0.3), dipPose)),
        <String>['Start!', 'One!'],
      );
    });

    test('free reps still report their tempo', () {
      final referee = LiveReferee(lift: CompetitionLift.dip, mode: JudgingMode.reps);
      final calls = _play(referee, pausedSet(down: 1.5, hold: 1), dipPose);
      final tempo = calls.last.tempo!;
      expect(tempo.down.inMilliseconds, closeTo(1500, 300));
      expect(tempo.pause.inMilliseconds, closeTo(1000, 300));
    });

    test('the next set counts from one again', () {
      final referee = LiveReferee(
        lift: CompetitionLift.dip,
        mode: JudgingMode.reps,
        plan: const SetPlan(reps: 1),
      );
      final first = pausedSet(hold: 0.3);
      final calls = _play(referee, first, dipPose);
      expect(_said(calls), <String>['Start!', 'One!', 'Finish!']);
      // Off the bars for three seconds, then a second set.
      var at = first.last.$1;
      for (var i = 0; i < 30; i++) {
        at += const Duration(milliseconds: 100);
        referee.observe(PoseFrame(timestamp: at, joints: const <Joint>[]));
        referee.observe(poseAt(at, dipPose(0.7)));
      }
      final again = <JudgeCall>[
        for (final (offset, q) in first)
          ...referee.observe(poseAt(at + offset, dipPose(q))),
      ];
      expect(_said(again), <String>['Start!', 'One!', 'Finish!']);
    });

    test('a muscle-up ignores pause and tempo but keeps the rep target', () {
      final plan = const SetPlan(
        pause: Duration(seconds: 2),
        lowering: Duration(seconds: 3),
        reps: 2,
      ).forLift(CompetitionLift.muscleUp);
      expect(plan.hasPause, isFalse);
      expect(plan.hasLowering, isFalse);
      expect(plan.reps, 2);
    });

    test('plan and tempo survive the VAR', () {
      final log = JudgeLog(
        clipId: 'c',
        lift: CompetitionLift.bench,
        mode: JudgingMode.reps,
        recordedAt: DateTime.utc(2026),
        plan: const SetPlan(pause: Duration(seconds: 2), reps: 3),
        calls: const <JudgeCall>[
          JudgeCall(
            at: Duration(seconds: 5),
            kind: JudgeCallKind.count,
            text: 'One!',
            rep: 1,
            isGood: true,
            tempo: RepTempo(
              down: Duration(milliseconds: 1200),
              pause: Duration(milliseconds: 2100),
              up: Duration(milliseconds: 800),
            ),
          ),
        ],
      );
      final back = JudgeLog.fromJson(log.toJson());
      expect(
        back.plan.summaryFor(CompetitionLift.bench),
        '2 s pause at the bottom · 3 reps',
      );
      expect(back.calls.single.tempo!.label, '1.2 ↓  2.1 ‖  0.8 ↑');
    });
  });

  group('judge log', () {
    test('survives a round trip and counts the verdicts', () {
      final log = JudgeLog(
        clipId: 'c',
        lift: CompetitionLift.dip,
        mode: JudgingMode.reps,
        recordedAt: DateTime.utc(2026, 12, 19),
        calls: const <JudgeCall>[
          JudgeCall(at: Duration.zero, kind: JudgeCallKind.command, text: 'Start!'),
          JudgeCall(
            at: Duration(seconds: 3),
            kind: JudgeCallKind.count,
            text: 'One!',
            rep: 1,
            isGood: true,
          ),
          JudgeCall(
            at: Duration(seconds: 6),
            kind: JudgeCallKind.count,
            text: 'One! Angle!',
            rep: 2,
            isGood: false,
            fault: JudgeFault.angle,
          ),
        ],
      );
      final back = JudgeLog.fromJson(log.toJson());
      expect(back.lift, CompetitionLift.dip);
      expect(back.mode, JudgingMode.reps);
      expect(back.calls.map((call) => call.text), <String>['Start!', 'One!', 'One! Angle!']);
      expect(back.calls.last.fault, JudgeFault.angle);
      expect(back.goodReps, 1);
      expect(back.noReps, 1);
    });
  });
}
