// Renders the app's main screens to PNG files, with real fonts, for design review.
//
//   flutter test tool/screens/screens_test.dart --dart-define=OUT=/some/dir
//
// Not part of the test suite: it lives under tool/ and asserts nothing.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lift_judge/app.dart';
import 'package:lift_judge/core/di/providers.dart';
import 'package:lift_judge/core/routing/app_router.dart';
import 'package:lift_judge/data/local/in_memory_database.dart';
import 'package:lift_judge/domain/entities/app_settings.dart';
import 'package:lift_judge/domain/entities/exercise.dart';
import 'package:lift_judge/domain/entities/lift_set.dart';
import 'package:lift_judge/domain/entities/metrics.dart';
import 'package:lift_judge/domain/entities/rep.dart';
import 'package:lift_judge/domain/entities/video_clip.dart';
import 'package:lift_judge/features/tracking/application/capture_controller.dart';
import 'package:lift_judge/features/tracking/application/capture_state.dart';
import 'package:lift_judge/features/tracking/domain/capture_profile.dart';
import 'package:lift_judge/features/tracking/application/tracking_providers.dart';

const _out = String.fromEnvironment('OUT', defaultValue: 'build/screens');

class _ReadyCamera extends CameraCaptureController {
  @override
  CaptureStatus build() => const CaptureReady(
    requestedProfile: CaptureProfile(frameRate: 30, shortEdgePx: 720, label: '720p'),
    actualFrameRate: 30,
    actualShortEdgePx: 720,
    lens: CaptureLens.back,
    hasFlash: false,
  );

  @override
  Future<void> initialiseForLiveJudging() async {}
}

Future<void> _loadFonts() async {
  final root = Platform.environment['FLUTTER_ROOT'] ??
      File(Platform.resolvedExecutable).parent.parent.parent.parent.parent.parent.path;
  final fonts = Directory('$root/bin/cache/artifacts/material_fonts');
  Future<void> family(String name, List<String> files) async {
    final loader = FontLoader(name);
    for (final f in files) {
      final bytes = File('${fonts.path}/$f').readAsBytesSync();
      loader.addFont(Future.value(ByteData.view(bytes.buffer)));
    }
    await loader.load();
  }

  await family('Roboto', [
    'Roboto-Regular.ttf', 'Roboto-Medium.ttf', 'Roboto-Bold.ttf', 'Roboto-Black.ttf',
    'Roboto-Light.ttf', 'Roboto-Thin.ttf',
  ]);
  await family('MaterialIcons', ['MaterialIcons-Regular.otf']);
}

Rep _rep(int i, double v, {DepthStatus depth = DepthStatus.passed}) => Rep(
  index: i,
  metrics: Metrics(
    meanConcentricVelocity: v,
    peakConcentricVelocity: v * 1.4,
    romMeters: 0.42,
    concentricDuration: Duration(milliseconds: (900 / v).round()),
    eccentricDuration: const Duration(milliseconds: 1100),
    pauseDuration: Duration.zero,
    velocityLossPercent: 0,
  ),
  depth: DepthJudgement(
    status: depth,
    rule: DepthRule.hipCreaseBelowKnee,
    marginMeters: 0.03,
    confidence: 0.9,
  ),
  startOffset: Duration(seconds: i * 3),
  endOffset: Duration(seconds: i * 3 + 2),
);

Future<void> _seed(InMemoryDatabase db, ProviderContainer c) async {
  await c.read(settingsRepositoryProvider).save(
    const AppSettings(onboardingCompleted: true),
  );
  final now = DateTime.now();
  final sets = c.read(liftSetRepositoryProvider);
  await sets.save(LiftSet(
    id: 's1', exerciseId: 'barbell-back-squat', exerciseName: 'Barbell Back Squat',
    performedAt: now.subtract(const Duration(hours: 2)), weightKg: 140,
    reps: [_rep(0, 0.62), _rep(1, 0.55), _rep(2, 0.47, depth: DepthStatus.failed)],
    rpe: 8,
  ));
  await sets.save(LiftSet(
    id: 's2', exerciseId: 'streetlifting-weighted-dip', exerciseName: 'Weighted Dip',
    performedAt: now.subtract(const Duration(days: 1)), weightKg: 40,
    reps: [_rep(0, 0.7), _rep(1, 0.66), _rep(2, 0.6), _rep(3, 0.52)],
  ));
  await sets.save(LiftSet(
    id: 's3', exerciseId: 'barbell-back-squat', exerciseName: 'Barbell Back Squat',
    performedAt: now.subtract(const Duration(days: 3)), weightKg: 120,
    reps: [_rep(0, 0.8), _rep(1, 0.76), _rep(2, 0.71), _rep(3, 0.69), _rep(4, 0.64)],
  ));
  final clips = c.read(videoClipRepositoryProvider);
  await clips.save(VideoClip(
    id: 'c1', relativePath: 'videos/a.mp4', recordedAt: now.subtract(const Duration(hours: 2)),
    duration: const Duration(seconds: 34), width: 1080, height: 1920, frameRate: 30,
    exerciseId: 'barbell-back-squat',
  ));
  await clips.save(VideoClip(
    id: 'c2', relativePath: 'videos/b.mp4', recordedAt: now.subtract(const Duration(days: 1)),
    duration: const Duration(seconds: 51), width: 1080, height: 1920, frameRate: 60,
    trimStart: const Duration(seconds: 8), trimEnd: const Duration(seconds: 30),
    exerciseId: 'streetlifting-weighted-dip',
  ));
}

void main() {
  final shots = <String, String>{
    'track': '/tracking',
    'analysis': '/analysis',
    'profiles': '/analysis/profiles',
    'log': '/log',
    'set': '/log/s1',
    'settings': '/settings',
    'live': '/live-judge',
    'onboarding': '/onboarding',
    'clip': '/clips/c1',
    'record': '/record',
    'splash': '/',
  };
  final only = const String.fromEnvironment('ONLY');

  for (final entry in shots.entries) {
    if (only.isNotEmpty && !only.split(',').contains(entry.key)) continue;
    testWidgets(entry.key, (tester) async {
      await tester.runAsync(_loadFonts);
      tester.view.physicalSize = const Size(390 * 3, 844 * 3);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      final db = InMemoryDatabase();
      await db.open();
      final container = ProviderContainer(overrides: [
        localDatabaseProvider.overrideWithValue(db),
        cameraCaptureControllerProvider.overrideWith(_ReadyCamera.new),
      ]);
      addTearDown(container.dispose);
      await tester.runAsync(() => _seed(db, container));
      await tester.pumpWidget(UncontrolledProviderScope(
        container: container,
        child: const LiftJudgeApp(),
      ));
      await tester.pump(const Duration(seconds: 2));
      container.read(routerProvider).go(entry.value);
      for (var i = 0; i < 10; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
        await tester.pump(const Duration(milliseconds: 100));
      }
      final tall = const bool.fromEnvironment('TALL');
      if (tall) {
        // Grow the view so the whole scrolling page shows.
        tester.view.physicalSize = const Size(390 * 3, 2400 * 3);
        await tester.pump(const Duration(milliseconds: 100));
      }
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byType(RepaintBoundary).first,
      );
      final image = await tester.runAsync(() async {
        final img = await boundary.toImage(pixelRatio: 1.5);
        final data = await img.toByteData(format: ui.ImageByteFormat.png);
        return data!.buffer.asUint8List();
      });
      Directory(_out).createSync(recursive: true);
      File('$_out/${entry.key}.png').writeAsBytesSync(image!);
      // Overflows and other errors are worth seeing, not failing on.
      final error = tester.takeException();
      if (error != null) {
        // ignore: avoid_print
        print('${entry.key}: $error');
      }
    });
  }
}
