// Replays "Find set" on one recording on a desktop: the app's scan (every Nth frame,
// as the phone scans at MediaProcessing.repScanFrameRate), the shipping pipeline and
// the set window detector.
//
//   dart run tool/set_finder_replay.dart <framesDir> <pose.json> <exerciseId|none> [stride]
//
// Frames are JPEGs at 30 fps (see "Checking against real videos" in the README), and
// the pose file is what tool/extract_poses.py writes for them.
import 'dart:convert';
import 'dart:io';

import 'package:lift_judge/core/logging/app_logger.dart';
import 'package:lift_judge/domain/entities/exercise_catalog.dart';
import 'package:lift_judge/domain/entities/video_clip.dart';
import 'package:lift_judge/features/tracking/data/circle_plate_detector.dart';
import 'package:lift_judge/features/tracking/data/pipeline/local_analysis_pipeline.dart';
import 'package:lift_judge/features/tracking/domain/analysis/analysis_pipeline.dart';
import 'package:lift_judge/features/tracking/domain/analysis/set_window_detector.dart';
import 'package:lift_judge/features/tracking/domain/analysis/video_frame.dart';
import 'package:lift_judge/features/tracking/domain/analysis/video_frame_source.dart';
import 'package:lift_judge/features/tracking/domain/pose_estimator.dart';

const _fps = 30.0;

class _DiskFrames implements VideoFrameSource {
  _DiskFrames(this.files, this.stride);
  final List<File> files;
  final int stride;
  @override
  String get backendName => 'disk';
  @override
  bool get isAvailable => true;
  @override
  Stream<VideoFrame> frames(VideoClip clip, VideoSamplingPlan plan) async* {
    for (var i = 0; i < files.length; i += stride) {
      yield VideoFrame(
        index: i,
        timestamp: Duration(microseconds: (i * 1e6 / _fps).round()),
        width: 720,
        height: 1280,
        filePath: files[i].path,
      );
    }
  }
}

class _DiskPose implements PoseEstimator {
  _DiskPose(File file)
    : _frames = (jsonDecode(file.readAsStringSync()) as List)
          .cast<Map<String, dynamic>>();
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
    if (frame.index >= _frames.length || _frames[frame.index].isEmpty) {
      return null;
    }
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

String _s(Duration d) => (d.inMilliseconds / 1000).toStringAsFixed(2);

Future<void> main(List<String> args) async {
  final files = Directory(args[0]).listSync().whereType<File>().toList()
    ..sort((a, b) => a.path.compareTo(b.path));
  final exercise = args[2] == 'none' ? null : ExerciseCatalog.byId(args[2]);
  final stride = args.length > 3 ? int.parse(args[3]) : 4;
  final clip = VideoClip(
    id: args[0],
    relativePath: args[0],
    recordedAt: DateTime(2026),
    duration: Duration(microseconds: (files.length * 1e6 / _fps).round()),
    width: 720,
    height: 1280,
    frameRate: _fps,
  );
  final pipeline = LocalAnalysisPipeline(
    frameSource: _DiskFrames(files, stride),
    poseEstimator: _DiskPose(File(args[1])),
    plateDetector: CirclePlateDetector(
      logger: AppLogger(level: LogLevel.error),
    ),
  );
  await for (final event in pipeline.analyse(
    AnalysisRequest(clip: clip, exercise: exercise),
  )) {
    switch (event) {
      case AnalysisFailed(:final error):
        stdout.writeln('FAILED $error');
      case AnalysisCompleted():
        stdout.writeln('NO REPS');
      case AnalysisSucceeded(:final result):
        stdout.writeln(
          '${exercise?.name ?? 'no exercise'}: ${result.reps.length} reps via '
          '${result.trackedSource?.name}',
        );
        stdout.writeln(
          '  discarded ${result.discardedReps}; '
          'warnings: ${result.warnings.join(' | ')}',
        );
        for (final rep in result.reps) {
          stdout.writeln(
            '  #${rep.index + 1} ${_s(rep.startOffset)}-${_s(rep.endOffset)}s '
            'rom=${rep.metrics.romMeters.toStringAsFixed(2)}m '
            'mcv=${rep.metrics.meanConcentricVelocity.toStringAsFixed(2)}',
          );
          final depth = rep.depth;
          final evidence = depth.evidence;
          stdout.writeln(
            '     depth ${depth.status.name} '
            '${(depth.marginMeters * 100).toStringAsFixed(1)}cm'
            '${evidence == null ? '' : ' decided at ${_s(evidence.at)}s'}'
            '${evidence?.joint == null ? '' : ' joint ${evidence!.joint!.x.toStringAsFixed(3)},${evidence.joint!.y.toStringAsFixed(3)}'
                      ' reference ${evidence.reference!.x.toStringAsFixed(3)},${evidence.reference!.y.toStringAsFixed(3)}'}'
            '${depth.note == null ? '' : ' (${depth.note})'}',
          );
        }
        if (Platform.environment['DUMP'] == '1') {
          for (final m in result.motionSeries) {
            stdout.writeln(
              '    ${_s(m.timestamp)} ${m.positionMeters.toStringAsFixed(3)}',
            );
          }
        }
        final window = const SetWindowDetector().fromScan(
          scan: result,
          origin: Duration.zero,
          clipDuration: clip.duration,
        );
        stdout.writeln(
          window == null
              ? 'set: none'
              : 'set: ${_s(window.start)}-${_s(window.end)}s, '
                    '${window.repCount} reps (of ${_s(clip.duration)}s)',
        );
      default:
        break;
    }
  }
}
