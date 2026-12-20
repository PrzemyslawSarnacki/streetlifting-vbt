import 'package:flutter_test/flutter_test.dart';
import 'package:lift_judge/features/live_judge/domain/competition_lift.dart';
import 'package:lift_judge/features/live_judge/domain/judge_call.dart';
import 'package:lift_judge/features/live_judge/domain/live_referee.dart';
import 'package:lift_judge/features/live_judge/domain/set_plan.dart';
import 'package:lift_judge/features/tracking/domain/pose_estimator.dart';

import 'live_judge_poses.dart';

/// Plays [pose] at time t (seconds) for [seconds], at [fps].
List<JudgeCall> _run(
  LiveReferee referee,
  double seconds,
  Map<String, P> Function(double t) pose, {
  double fps = 10,
}) => <JudgeCall>[
  for (var frame = 0; frame / fps <= seconds + 1e-9; frame++)
    ...referee.observe(
      poseAt(
        Duration(microseconds: (frame / fps * 1e6).round()),
        pose(frame / fps),
      ),
    ),
];

/// Plays a scripted movement (see [script]) through [pose].
List<JudgeCall> _play(
  LiveReferee referee,
  List<(Duration, double)> moves,
  Map<String, P> Function(double q) pose,
) => <JudgeCall>[
  for (final (at, q) in moves) ...referee.observe(poseAt(at, pose(q))),
];

List<String> _said(List<JudgeCall> calls) => <String>[
  for (final call in calls) call.text,
];

double _seconds(JudgeCall call) => call.at.inMilliseconds / 1000;

/// Linear from [a] at [t0] to [b] at [t1], held outside.
double _ramp(double t, double t0, double t1, double a, double b) =>
    t <= t0 ? a : (t >= t1 ? b : a + (b - a) * (t - t0) / (t1 - t0));

void main() {
  group('getting set', () {
    test('the squat command waits for the walk-out', () {
      final referee = LiveReferee(
        lift: CompetitionLift.squat,
        mode: JudgingMode.attempt,
      );
      // Under the bar (knees bent) to 1 s, standing up with it in the rack to 3 s,
      // walking out (15 cm back) to 4.5 s, then still.
      final calls = _run(referee, 7, (t) {
        if (t < 1) {
          return squatPose(0.8);
        }
        return moved(squatPose(0), dx: _ramp(t, 3, 4.5, 0, -0.15));
      });
      expect(_said(calls), <String>['Squat!']);
      // Not while standing in the rack; a second after the walk-out.
      expect(_seconds(calls.single), inInclusiveRange(5.2, 6.0));
    });

    test('standing in the rack is not the start, however still', () {
      final referee = LiveReferee(
        lift: CompetitionLift.squat,
        mode: JudgingMode.attempt,
      );
      final calls = _run(
        referee,
        3.5,
        (t) => t < 1 ? squatPose(0.8) : squatPose(0),
      );
      expect(calls, isEmpty);
      expect(referee.prompt, 'Walk out, then hold still');
    });

    test('the bench starts a second after the unrack', () {
      final referee = LiveReferee(
        lift: CompetitionLift.bench,
        mode: JudgingMode.attempt,
      );
      // The plate on the hooks to 3 s, lifted out and carried over the
      // shoulders by 3.8 s (12 cm on a 45 cm plate), then held.
      final calls = <JudgeCall>[
        for (var frame = 0; frame <= 60; frame++)
          ...referee.observe(
            poseAt(Duration(milliseconds: frame * 100), const <String, P>{}),
            plate: (
              x: 0.50 + _ramp(frame / 10, 3, 3.8, 0, 0.06),
              y: 0.40 - _ramp(frame / 10, 3, 3.3, 0, 0.02),
              radius: 0.11,
            ),
          ),
      ];
      expect(_said(calls), <String>['Start!']);
      expect(_seconds(calls.single), inInclusiveRange(4.5, 5.3));
    });

    test('the dip waits until the athlete is up on the bars', () {
      final referee = LiveReferee(
        lift: CompetitionLift.dip,
        mode: JudgingMode.attempt,
      );
      // Standing on the floor, arms straight down to the bars, to 2 s; jumping up
      // into the support by 2.5 s.
      final calls = _run(
        referee,
        5,
        (t) => moved(dipPose(0), dy: _ramp(t, 2, 2.5, 0.10, 0)),
      );
      expect(_said(calls), <String>['Start!']);
      expect(_seconds(calls.single), inInclusiveRange(3.3, 4.0));
    });

    test('a pull-up starts a second after gripping the bar', () {
      final referee = LiveReferee(
        lift: CompetitionLift.pullUp,
        mode: JudgingMode.attempt,
      );
      // Hands down to 1.5 s, then hanging.
      final calls = _run(referee, 5, (t) {
        final hang = hangPose(0);
        if (t >= 1.5) {
          return hang;
        }
        final shoulder = hang[JointNames.leftShoulder]!;
        return <String, P>{
          ...hang,
          JointNames.leftElbow: (x: shoulder.x, y: shoulder.y + 0.16),
          JointNames.leftWrist: (x: shoulder.x, y: shoulder.y + 0.30),
        };
      });
      expect(_said(calls), <String>['Start!']);
      expect(_seconds(calls.single), inInclusiveRange(1.9, 3.0));
    });

    test('nothing is called before the setup countdown is over', () {
      final referee = LiveReferee(
        lift: CompetitionLift.dip,
        mode: JudgingMode.attempt,
        plan: const SetPlan(setupTime: Duration(seconds: 10)),
      );
      // Up on the bars at 2 s: set up, but the countdown runs to 10 s.
      final calls = _run(
        referee,
        12,
        (t) => moved(dipPose(0), dy: _ramp(t, 2, 2.5, 0.10, 0)),
      );
      expect(_said(calls), <String>['Start!']);
      expect(_seconds(calls.single), inInclusiveRange(10, 10.3));
    });

    test('the countdown shows on the screen', () {
      final referee = LiveReferee(
        lift: CompetitionLift.dip,
        mode: JudgingMode.attempt,
        plan: const SetPlan(setupTime: Duration(seconds: 10)),
      );
      _run(referee, 3, (t) => dipPose(0));
      expect(referee.prompt, 'Get set — 7 s');
    });
  });

  group('pauses', () {
    test('a paused dip: up after the pause at the bottom', () {
      final referee = LiveReferee(
        lift: CompetitionLift.dip,
        mode: JudgingMode.reps,
        plan: const SetPlan(pause: Duration(seconds: 2)),
      );
      final calls = _play(
        referee,
        script(<(double, double)>[
          (0, 0),
          (1, 0),
          (2, 1),
          (4.6, 1),
          (5.6, 0),
          (6.5, 0),
        ]),
        dipPose,
      );
      expect(_said(calls), <String>['Start!', 'Up!', 'One!']);
    });

    test('dead-hang pull-ups: "Up!" after the pause in the hang', () {
      final referee = LiveReferee(
        lift: CompetitionLift.pullUp,
        mode: JudgingMode.reps,
        plan: const SetPlan(
          pause: Duration(seconds: 2),
          pauseAt: PausePoint.start,
        ),
      );
      final calls = _play(
        referee,
        script(<(double, double)>[
          (0, 0),
          (1, 0),
          (2, 1),
          (3, 0),
          (5.8, 0),
          (6.8, 1),
          (7.8, 0),
          (8.5, 0),
        ]),
        hangPose,
      );
      expect(_said(calls), <String>['Start!', 'One!', 'Up!', 'Two!']);
      // Two seconds in the hang after the first rep.
      final up = calls[2].at - calls[1].at;
      expect(up.inMilliseconds, inInclusiveRange(2000, 2500));
    });

    test('pulling before "Up!" is a no-rep for the pause', () {
      final referee = LiveReferee(
        lift: CompetitionLift.pullUp,
        mode: JudgingMode.reps,
        plan: const SetPlan(
          pause: Duration(seconds: 2),
          pauseAt: PausePoint.start,
        ),
      );
      final calls = _play(
        referee,
        script(<(double, double)>[
          (0, 0),
          (1, 0),
          (2, 1),
          (3, 0),
          (3.5, 0),
          (4.5, 1),
          (5.5, 0),
          (6.5, 0),
        ]),
        hangPose,
      );
      expect(_said(calls), <String>['Start!', 'One!', 'One! Pause!']);
      expect(calls.last.fault, JudgeFault.pause);
    });

    test('a pause point the lift does not have falls back to its own', () {
      const plan = SetPlan(
        pause: Duration(seconds: 1),
        pauseAt: PausePoint.aboveKnee,
      );
      expect(plan.forLift(CompetitionLift.squat).pauseAt, PausePoint.turn);
      expect(
        plan.forLift(CompetitionLift.deadlift).pauseAt,
        PausePoint.aboveKnee,
      );
      expect(
        const SetPlan(
          pauseAt: PausePoint.start,
        ).forLift(CompetitionLift.deadlift).pauseAt,
        PausePoint.aboveKnee,
      );
    });

    test('the plan survives a round trip', () {
      const plan = SetPlan(
        pause: Duration(seconds: 2),
        pauseAt: PausePoint.aboveKnee,
        setupTime: Duration(seconds: 15),
        deadliftFrom: DeadliftStart.belowKnee,
        reps: 3,
      );
      final back = SetPlan.fromJson(plan.toJson());
      expect(back.pauseAt, PausePoint.aboveKnee);
      expect(back.setupTime, const Duration(seconds: 15));
      expect(back.deadliftFrom, DeadliftStart.belowKnee);
      expect(
        back.summaryFor(CompetitionLift.deadlift),
        'Blocks, below the knee · 2 s pause above the knee · 3 reps',
      );
    });
  });

  group('deadlift', () {
    List<(Duration, double)> pull({double hold = 1}) =>
        script(<(double, double)>[
          (0, 0),
          (1, 0),
          (2, 1),
          (2 + hold, 1),
          (3 + hold, 0),
          (4.5 + hold, 0),
        ]);

    test('no start command; down once locked out and still; good lift', () {
      final referee = LiveReferee(
        lift: CompetitionLift.deadlift,
        mode: JudgingMode.attempt,
      );
      final calls = _play(referee, pull(), deadliftPose);
      expect(_said(calls), <String>['Down!', 'Good lift!']);
      expect(calls.last.isGood, isTrue);
    });

    test('lowering before "Down!" is no lift', () {
      final referee = LiveReferee(
        lift: CompetitionLift.deadlift,
        mode: JudgingMode.attempt,
      );
      // Straight up and straight back down: near lockout the bar hardly moves, so
      // even this spends a quarter of a second there.
      final calls = _play(
        referee,
        script(<(double, double)>[(0, 0), (1, 0), (1.6, 1), (2.4, 0), (4, 0)]),
        deadliftPose,
      );
      expect(_said(calls), <String>['No lift! Too early!']);
    });

    test('not standing tall is no lift for the lockout', () {
      final referee = LiveReferee(
        lift: CompetitionLift.deadlift,
        mode: JudgingMode.attempt,
      );
      final calls = _play(referee, pull(), (q) => deadliftPose(q, top: 0.8));
      expect(_said(calls), <String>['No lift! Lockout!']);
    });

    test('a rack pull above the knee', () {
      final referee = LiveReferee(
        lift: CompetitionLift.deadlift,
        mode: JudgingMode.attempt,
        plan: const SetPlan(deadliftFrom: DeadliftStart.aboveKnee),
      );
      // The bar starts about 8 cm above the knee and travels about 19 cm.
      final calls = _play(referee, pull(), (q) => deadliftPose(q, from: 0.45));
      expect(_said(calls), <String>['Down!', 'Good lift!']);
    });

    test('a pull from above the knee is not a deadlift from the floor', () {
      final referee = LiveReferee(
        lift: CompetitionLift.deadlift,
        mode: JudgingMode.attempt,
      );
      final calls = _play(referee, pull(), (q) => deadliftPose(q, from: 0.45));
      expect(calls, isEmpty);
      expect(referee.prompt, 'Set up at the bar, hips down');
    });

    test('paused above the knee: "Go!" after the pause', () {
      final referee = LiveReferee(
        lift: CompetitionLift.deadlift,
        mode: JudgingMode.reps,
        plan: const SetPlan(
          pause: Duration(seconds: 1),
          pauseAt: PausePoint.aboveKnee,
        ),
      );
      final calls = _play(
        referee,
        script(<(double, double)>[
          (0, 0),
          (1, 0),
          (1.5, 0.5),
          (3, 0.5),
          (4, 1),
          (4.5, 1),
          (5.5, 0),
          (6.5, 0),
        ]),
        deadliftPose,
      );
      expect(_said(calls), <String>['Go!', 'One!']);
    });

    test('skipping the pause at the knee is a no-rep', () {
      final referee = LiveReferee(
        lift: CompetitionLift.deadlift,
        mode: JudgingMode.reps,
        plan: const SetPlan(
          pause: Duration(seconds: 1),
          pauseAt: PausePoint.aboveKnee,
        ),
      );
      final calls = _play(referee, pull(), deadliftPose);
      expect(_said(calls), <String>['Zero! Pause!']);
    });

    test('counts touch-and-go reps at the floor', () {
      final referee = LiveReferee(
        lift: CompetitionLift.deadlift,
        mode: JudgingMode.reps,
        plan: const SetPlan(reps: 2),
      );
      final calls = _play(
        referee,
        script(<(double, double)>[
          (0, 0),
          (1, 0),
          (2, 1),
          (2.3, 1),
          (3.2, 0),
          (4.2, 1),
          (4.5, 1),
          (5.4, 0),
          (6.5, 0),
        ]),
        deadliftPose,
      );
      expect(_said(calls), <String>['One!', 'Two!']);
      expect(referee.phase, RefereePhase.done);
    });
  });

  group('competition', () {
    test('not starting within the time is a no lift for time', () {
      final referee = LiveReferee(
        lift: CompetitionLift.dip,
        mode: JudgingMode.attempt,
        timeToStart: const Duration(seconds: 10),
        rearms: false,
      );
      // Still out of the picture when the time runs out.
      final calls = _run(referee, 12, (t) => const <String, P>{});
      expect(_said(calls), <String>['No lift! Time!']);
      expect(_seconds(calls.single), closeTo(10, 0.11));
      expect(calls.single.fault, JudgeFault.time);
      expect(referee.phase, RefereePhase.done);
    });

    test('the clock stops at the start command', () {
      final referee = LiveReferee(
        lift: CompetitionLift.dip,
        mode: JudgingMode.attempt,
        timeToStart: const Duration(seconds: 10),
        rearms: false,
      );
      final calls = _play(
        referee,
        script(<(double, double)>[(0, 0), (1, 0), (8, 0), (9, 1), (10, 0), (12, 0)]),
        dipPose,
      );
      expect(_said(calls), <String>['Start!', 'Finish!', 'Good lift!']);
      expect(referee.timeLeft, isNull);
    });

    test('the deadlift clock runs until the pull', () {
      final referee = LiveReferee(
        lift: CompetitionLift.deadlift,
        mode: JudgingMode.attempt,
        timeToStart: const Duration(seconds: 5),
        rearms: false,
      );
      // Set at the bar, but never pulling.
      final calls = _play(
        referee,
        script(<(double, double)>[(0, 0), (6, 0)], lead: 0),
        deadliftPose,
      );
      expect(_said(calls), <String>['No lift! Time!']);
    });

    test('one attempt only: stepping off and back does not start another', () {
      final referee = LiveReferee(
        lift: CompetitionLift.dip,
        mode: JudgingMode.attempt,
        rearms: false,
      );
      final calls = _run(referee, 20, (t) {
        if (t < 9) {
          // A dip after the 4 s settle.
          return dipPose(_ramp(t, 5, 6, 0, 1) - _ramp(t, 6.2, 7.2, 0, 1));
        }
        // Off the bars for 3 s, then back up and still.
        return moved(dipPose(0), dy: t < 12 ? 0.10 : 0);
      });
      expect(_said(calls), <String>['Start!', 'Finish!', 'Good lift!']);
    });
  });
}
