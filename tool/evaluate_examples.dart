// Runs the real analysis pipeline over example clips on a desktop.
//
// ML Kit and FFmpegKit only exist on a phone, so the two platform pieces are replaced by
// files on disk: JPEG frames extracted with the same filter the app uses, and BlazePose
// landmarks computed offline. Everything else (plate detector, tracking, segmentation,
// metrics, judging) is the shipping code.
//
//   dart run tool/evaluate_examples.dart <framesDir> <poseDir> [poseModel] [lumaDir]
//
// With lumaDir (one folder of luma_NNNNN.pgm per clip, as the app's FFmpeg command writes
// them), the plate search reads those instead of decoding the JPEGs.
//
// With REUSE=1 in the environment (and lumaDir), each clip is first scanned at half the
// frame rate, as the app does to find the reps, and the analysis then reuses those frames.
import 'dart:convert';
import 'dart:io';

import 'package:lift_judge/core/logging/app_logger.dart';
import 'package:lift_judge/domain/entities/exercise_catalog.dart';
import 'package:lift_judge/domain/entities/video_clip.dart';
import 'package:lift_judge/features/tracking/data/circle_plate_detector.dart';
import 'package:lift_judge/features/tracking/data/pipeline/local_analysis_pipeline.dart';
import 'package:lift_judge/features/tracking/domain/analysis/analysis_pipeline.dart';
import 'package:lift_judge/features/tracking/domain/analysis/frame_evidence_cache.dart';
import 'package:lift_judge/features/tracking/domain/analysis/set_window_detector.dart';
import 'package:lift_judge/features/tracking/domain/analysis/tracked_point.dart';
import 'package:lift_judge/features/tracking/domain/analysis/video_frame.dart';
import 'package:lift_judge/features/tracking/domain/analysis/video_frame_source.dart';
import 'package:lift_judge/features/tracking/domain/pose_estimator.dart';

const _exerciseByClip = <String, String>{
  'VID_20261128_153124': 'streetlifting-weighted-dip',
  'VID_20261128_153755': 'streetlifting-weighted-dip',
  'VID_20261130_193157': 'barbell-back-squat',
  'VID_20261202_195657': 'streetlifting-weighted-dip',
  'VID_20261204_185330': 'barbell-bench-press',
  'VID_20261205_133213': 'barbell-bench-press',
  'VID_20261209_200838': 'streetlifting-weighted-dip',
  'VID_20261209_201757': 'streetlifting-weighted-dip',
};

class _DiskFrames implements VideoFrameSource {
  _DiskFrames(this.directory, [this.luma, this.stride = 1]);
  final Directory directory;
  final Directory? luma;
  final int stride;
  @override
  String get backendName => 'disk';
  @override
  bool get isAvailable => true;
  @override
  Stream<VideoFrame> frames(VideoClip clip, VideoSamplingPlan plan) async* {
    final files = directory.listSync().whereType<File>().toList()
      ..sort((a, b) => a.path.compareTo(b.path));
    for (var i = 0; i < files.length; i += stride) {
      yield VideoFrame(
        index: i,
        timestamp: Duration(microseconds: (i * 1e6 / 30).round()),
        width: 720,
        height: 1280,
        filePath: files[i].path,
        lumaFilePath: luma == null
            ? null
            : '${luma!.path}/luma_${(i + 1).toString().padLeft(5, '0')}.pgm',
      );
    }
  }
}

class _DiskPose implements PoseEstimator {
  _DiskPose(File file)
    : _frames = (jsonDecode(file.readAsStringSync()) as List).cast<Map<String, dynamic>>();
  final List<Map<String, dynamic>> _frames;
  @override
  String get name => 'disk pose';
  @override
  bool get isReady => true;
  @override
  Future<void> initialize() async {}
  @override
  Future<void> dispose() async {}
  @override
  Future<PoseFrame?> detect(VideoFrame frame) async {
    if (Platform.environment['NOPOSE'] == '1') return null;
    if (frame.index >= _frames.length || _frames[frame.index].isEmpty) return null;
    return PoseFrame(
      timestamp: frame.timestamp,
      joints: <Joint>[
        for (final e in _frames[frame.index].entries)
          Joint(
            name: e.key,
            x: ((e.value as List)[0] as num).toDouble().clamp(0.0, 1.0),
            y: ((e.value as List)[1] as num).toDouble().clamp(0.0, 1.0),
            confidence: ((e.value as List)[2] as num).toDouble(),
          ),
      ],
    );
  }
}

Future<void> main(List<String> args) async {
  final model = args.length > 2 ? args[2] : 'lite';
  for (final entry in _exerciseByClip.entries) {
    final frames = Directory('${args[0]}/${entry.key}');
    final pose = File('${args[1]}/${entry.key}.$model.json');
    final count = frames.listSync().length;
    final clip = VideoClip(
      id: entry.key,
      relativePath: entry.key,
      recordedAt: DateTime(2026),
      duration: Duration(microseconds: (count * 1e6 / 30).round()),
      width: 720,
      height: 1280,
      frameRate: 30,
    );
    final PlateDetector detector = CirclePlateDetector(logger: AppLogger(level: LogLevel.error));
    final luma = args.length > 3 ? Directory('${args[3]}/${entry.key}') : null;
    LocalAnalysisPipeline pipelineFor(int stride) => LocalAnalysisPipeline(
      frameSource: _DiskFrames(frames, luma, stride),
      poseEstimator: _DiskPose(pose),
      plateDetector: detector,
    );
    final exercise = ExerciseCatalog.byId(entry.value);
    FrameEvidenceCache? evidence;
    var scanMs = 0;
    if (Platform.environment['REUSE'] == '1') {
      evidence = FrameEvidenceCache(clipId: clip.id);
      final scanWatch = Stopwatch()..start();
      await pipelineFor(2)
          .analyse(AnalysisRequest(clip: clip, exercise: exercise, evidence: evidence))
          .drain<void>();
      scanMs = scanWatch.elapsedMilliseconds;
    }
    final pipeline = pipelineFor(int.parse(Platform.environment['STRIDE'] ?? '1'));
    final watch = Stopwatch()..start();
    await for (final event in pipeline.analyse(
      AnalysisRequest(clip: clip, exercise: exercise, evidence: evidence),
    )) {
      if (event is AnalysisFailed) stdout.writeln('${entry.key} FAILED ${event.error}');
      if (event is AnalysisCompleted) stdout.writeln('${entry.key} ${entry.value}: NO REPS');
      if (event is AnalysisSucceeded) {
        final r = event.result;
        stdout.writeln(
          '${entry.key} ${entry.value}: ${r.reps.length} reps via ${r.trackedSource?.name} '
          'scale=${r.calibration} plate=${r.plateReference} '
          '(${watch.elapsedMilliseconds ~/ r.processedFrames} ms/frame'
          '${evidence == null ? '' : ', scan ${scanMs}ms, analysis ${watch.elapsedMilliseconds}ms, reused ${evidence.reused}/${r.processedFrames}'})',
        );
        final set = const SetWindowDetector().fromScan(
          scan: r,
          origin: Duration.zero,
          clipDuration: clip.duration,
        );
        stdout.writeln('   set: $set of ${clip.duration.inMilliseconds}ms');
        for (final warning in r.warnings) {
          stdout.writeln('   ! $warning');
        }
        for (final rep in r.reps) {
          final m = rep.metrics;
          stdout.writeln(
            '   #${rep.index + 1} ${(rep.startOffset.inMilliseconds / 1000).toStringAsFixed(2)}'
            '-${(rep.endOffset.inMilliseconds / 1000).toStringAsFixed(2)}s '
            'mcv=${m.meanConcentricVelocity.toStringAsFixed(2)} '
            'pk=${m.peakConcentricVelocity.toStringAsFixed(2)} rom=${m.romMeters.toStringAsFixed(3)} '
            'con=${m.concentricDuration.inMilliseconds} ecc=${m.eccentricDuration.inMilliseconds} '
            '${rep.depth.status.name} margin=${(rep.depth.marginMeters * 100).toStringAsFixed(1)}cm '
            'VERDICT=${rep.verdict.name} ${rep.depth.note ?? ''} '
            '${rep.checks.map((c) => '${c.kind.name}:${c.status.name} ${c.detail ?? ''}').join(' | ')}',
          );
        }
      }
    }
  }
}
