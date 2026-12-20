import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants/storage_keys.dart';
import '../../../core/di/providers.dart';
import '../data/hive_judge_log_repository.dart';
import '../data/isolate_live_plate_finder.dart';
import '../data/mlkit_live_pose_estimator.dart';
import '../data/tts_referee_voice.dart';
import '../domain/judge_call.dart';
import '../domain/live_ports.dart';

/// The pose model of the live referee, open while the referee screen is.
final livePoseEstimatorProvider = Provider.autoDispose<LivePoseEstimator>((
  ref,
) {
  final estimator = MlKitLivePoseEstimator(
    logger: ref.watch(appLoggerProvider),
  );
  ref.onDispose(estimator.dispose);
  return estimator;
});

final livePlateFinderProvider = Provider.autoDispose<LivePlateFinder>(
  (ref) => IsolateLivePlateFinder(),
);

final refereeVoiceProvider = Provider.autoDispose<RefereeVoice>(
  (ref) => TtsRefereeVoice(logger: ref.watch(appLoggerProvider)),
);

final judgeLogRepositoryProvider = Provider<JudgeLogRepository>(
  (ref) => HiveJudgeLogRepository(
    ref.watch(localDatabaseProvider).store(HiveBoxes.judgeLogs),
  ),
);

/// The referee's calls on a clip, when it was judged live.
final judgeLogProvider = FutureProvider.autoDispose.family<JudgeLog?, String>(
  (ref, clipId) => ref.watch(judgeLogRepositoryProvider).forClip(clipId),
);

/// Times the live referee's frames, from the start of judging (and of the recording).
final liveJudgeClockProvider = Provider.autoDispose<Stopwatch>(
  (ref) => Stopwatch(),
);
