import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:lift_judge/core/theme/app_theme.dart';
import 'package:lift_judge/domain/entities/exercise.dart';
import 'package:lift_judge/domain/entities/rep.dart';
import 'package:lift_judge/features/tracking/application/tracking_providers.dart';
import 'package:lift_judge/features/tracking/domain/analysis/rep_key_frames.dart';
import 'package:lift_judge/features/tracking/presentation/analysis/rep_key_frames_row.dart';

import '../support/fixtures.dart';
import '../support/signal_fixtures.dart';

void main() {
  Duration ms(int value) => Duration(milliseconds: value);

  group('keyFramesFor', () {
    test('shows the bottom for lifts judged at the bottom', () {
      for (final movement in <MovementPattern>[
        MovementPattern.dip,
        MovementPattern.squat,
        MovementPattern.benchPress,
      ]) {
        expect(keyFramesFor(movement), <RepKeyFrame>[RepKeyFrame.bottom]);
      }
    });

    test('adds the top for lifts judged at the top', () {
      for (final movement in <MovementPattern>[
        MovementPattern.pullUp,
        MovementPattern.muscleUp,
        MovementPattern.deadlift,
      ]) {
        expect(keyFramesFor(movement), <RepKeyFrame>[
          RepKeyFrame.bottom,
          RepKeyFrame.top,
        ]);
      }
    });
  });

  group('keyFrameOffset', () {
    test('puts the bottom where the descent ended, before the pause', () {
      // Down from 2.0 s for 1.2 s, a 1 s pause, up in 0.9 s.
      final rep = buildRep(
        startOffset: ms(2000),
        endOffset: ms(5100),
        metrics: buildMetrics(
          eccentricDuration: ms(1200),
          pauseDuration: ms(1000),
          concentricDuration: ms(900),
        ),
      );

      expect(keyFrameOffset(rep, RepKeyFrame.bottom), ms(3200));
      expect(keyFrameOffset(rep, RepKeyFrame.top), ms(5100));
    });

    test('puts the bottom at the start of a rep with no descent', () {
      final rep = buildRep(startOffset: ms(26300), endOffset: ms(27700));

      expect(keyFrameOffset(rep, RepKeyFrame.bottom), ms(26300));
    });

    test('keeps the bottom inside the rep when stored durations disagree', () {
      final rep = buildRep(
        startOffset: ms(1000),
        endOffset: ms(2000),
        metrics: buildMetrics(eccentricDuration: ms(5000)),
      );

      expect(keyFrameOffset(rep, RepKeyFrame.bottom), ms(2000));
    });
  });

  group('the frame the depth was decided on', () {
    Rep judged(DepthRule rule, Duration at) =>
        buildRep(
          rule: rule,
          startOffset: ms(2000),
          endOffset: ms(5000),
          metrics: buildMetrics(eccentricDuration: ms(1500)),
        ).copyWith(
          depth: DepthJudgement(
            status: DepthStatus.passed,
            rule: rule,
            evidence: DepthEvidence(
              at: at,
              joint: const JointMark(0.4, 0.52),
              reference: const JointMark(0.45, 0.50),
            ),
          ),
        );

    test('is the bottom still of a dip, with the shoulder and elbow', () {
      final rep = judged(DepthRule.upperArmBelowElbow, ms(3300));

      expect(keyFrameOffset(rep, RepKeyFrame.bottom), ms(3300));
      final joints = comparedJoints(rep, RepKeyFrame.bottom)!;
      expect(joints.jointLabel, 'Shoulder');
      expect(joints.referenceLabel, 'Elbow');
      expect(joints.joint, const JointMark(0.4, 0.52));
      expect(joints.status, DepthStatus.passed);
    });

    test('says how far the shoulder was from the elbow', () {
      String said(double marginMeters) {
        final rep = judged(DepthRule.upperArmBelowElbow, ms(3300));
        return comparedJoints(
          rep.copyWith(depth: rep.depth.copyWith(marginMeters: marginMeters)),
          RepKeyFrame.bottom,
        )!.measurement;
      }

      expect(said(0.021), 'Shoulder 2 cm below elbow');
      expect(said(-0.034), 'Shoulder 3 cm above elbow');
      expect(said(0.003), 'Shoulder level with elbow');
    });

    test('marks the hip and the knee on a squat', () {
      final rep = judged(DepthRule.hipCreaseBelowKnee, ms(3300));

      final joints = comparedJoints(rep, RepKeyFrame.bottom)!;
      expect(
        (joints.jointLabel, joints.referenceLabel),
        ('Hip crease', 'Top of knee'),
      );
      expect(joints.measurement, endsWith('top of knee'));
    });

    test('is the top still of a lift judged at lockout', () {
      final rep = judged(DepthRule.fullLockout, ms(4900));

      expect(keyFrameOffset(rep, RepKeyFrame.top), ms(4900));
      expect(keyFrameOffset(rep, RepKeyFrame.bottom), ms(3500));
      expect(comparedJoints(rep, RepKeyFrame.top), isNull);
    });

    test('is ignored when it lies outside the rep', () {
      final rep = judged(DepthRule.upperArmBelowElbow, ms(9000));

      expect(keyFrameOffset(rep, RepKeyFrame.bottom), ms(3500));
      expect(comparedJoints(rep, RepKeyFrame.bottom), isNull);
    });

    test('survives storage and moves with a trim', () {
      final depth = judged(DepthRule.upperArmBelowElbow, ms(3300)).depth;

      expect(DepthJudgement.fromJson(depth.toJson()), depth);
      expect(depth.withEvidenceShiftedBy(ms(1000)).evidence!.at, ms(2300));
      expect(depth.withEvidenceShiftedBy(ms(5000)).evidence!.at, Duration.zero);
    });
  });

  group('RepKeyFramesRow', () {
    final picture = Uint8List.fromList(
      img.encodePng(img.Image(width: 9, height: 16)),
    );

    Future<List<Duration>> pump(
      WidgetTester tester, {
      required MovementPattern movement,
      ValueChanged<Duration>? onSeek,
    }) async {
      final requested = <Duration>[];
      final clip = buildVideoClip().copyWith(trimStart: ms(10000));
      final rep = buildRep(
        index: 2,
        startOffset: ms(2000),
        endOffset: ms(4000),
        metrics: buildMetrics(eccentricDuration: ms(1000)),
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            clipStillProvider.overrideWith((ref, key) async {
              requested.add(key.at);
              return picture;
            }),
          ],
          child: MaterialApp(
            theme: AppTheme.dark(),
            home: Scaffold(
              body: RepKeyFramesRow(
                clip: clip,
                rep: rep,
                movement: movement,
                onSeekRequested: onSeek,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return requested;
    }

    testWidgets('shows the bottom of a dip, taken from the file', (
      tester,
    ) async {
      final requested = await pump(tester, movement: MovementPattern.dip);

      expect(find.text('Bottom · 3.00 s'), findsOneWidget);
      expect(find.textContaining('Top'), findsNothing);
      // The file still has the trimmed-off footage in front of the rep.
      expect(requested, <Duration>[ms(13000)]);
    });

    testWidgets('shows the bottom and the top of a pull-up', (tester) async {
      await pump(tester, movement: MovementPattern.pullUp);

      expect(find.text('Bottom · 3.00 s'), findsOneWidget);
      expect(find.text('Top · 4.00 s'), findsOneWidget);
    });

    testWidgets('opens a still full screen and sends the video there', (
      tester,
    ) async {
      final seeks = <Duration>[];
      await pump(tester, movement: MovementPattern.squat, onSeek: seeks.add);

      await tester.tap(find.text('Bottom · 3.00 s'));
      await tester.pumpAndSettle();
      expect(find.text('Rep 3 · Bottom · 3.00 s'), findsOneWidget);
      expect(find.byType(InteractiveViewer), findsOneWidget);

      await tester.tap(find.text('Show in video'));
      await tester.pumpAndSettle();
      expect(seeks, <Duration>[ms(3000)]);
      expect(find.byType(InteractiveViewer), findsNothing);
    });
  });
}
