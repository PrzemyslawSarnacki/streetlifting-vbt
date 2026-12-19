import 'dart:io';

import 'package:ffmpeg_kit_flutter_new/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new/ffprobe_kit.dart';
import 'package:ffmpeg_kit_flutter_new/return_code.dart';

import '../../../core/constants/media_constants.dart';
import '../../../core/error/app_exception.dart';
import '../../../core/logging/app_logger.dart';
import '../domain/video_trimming_service.dart';

/// [VideoTrimmingService] implemented with FFmpeg.
///
/// ## Copy first, re-encode only when needed
///
/// Copying the streams takes a moment, loses no quality and keeps the rotation and HDR
/// data. Its one limit is that a copy has to begin on a keyframe, so it can start slightly
/// before the requested point. It never starts late, so no part of a rep is lost.
///
/// When the keyframes are so far apart that the copy would keep a lot of extra footage, or
/// when the streams do not fit in an MP4, the clip is re-encoded and starts exactly where
/// it was asked to.
class FfmpegVideoTrimmingService implements VideoTrimmingService {
  const FfmpegVideoTrimmingService({required AppLogger logger})
    : _logger = logger;

  final AppLogger _logger;

  @override
  bool get isAvailable => Platform.isAndroid || Platform.isIOS;

  @override
  Future<void> trim(TrimRequest request) async {
    if (!isAvailable) {
      throw const UnsupportedException(
        'Saving a trimmed video is only available on Android and iOS.',
      );
    }
    if (request.duration <= Duration.zero) {
      throw const ValidationException('There is nothing left to save.');
    }
    if (!await File(request.sourcePath).exists()) {
      throw const ValidationException(
        'The video file for this clip is missing from the device.',
      );
    }

    if (await _run(copyArguments(request))) {
      final written = await _durationOf(request.outputPath);
      if (written != null &&
          written > Duration.zero &&
          written - request.duration <= TrimmingLimits.maximumCopyOverrun) {
        return;
      }
      _logger.debug('Trimmed copy lasts $written, re-encoding instead');
    }

    if (!await _run(encodeArguments(request))) {
      throw const VideoProcessingException(
        'The trimmed video could not be written.',
      );
    }
  }

  /// Arguments for the lossless copy.
  ///
  /// `-ss` comes before `-i` so FFmpeg starts on the keyframe at or before the window.
  /// `0:a?` keeps the sound when there is any.
  static List<String> copyArguments(TrimRequest request) => <String>[
    ..._input(request),
    '-c',
    'copy',
    '-avoid_negative_ts',
    'make_zero',
    ..._output(request),
  ];

  /// Arguments for the exact, re-encoded version.
  static List<String> encodeArguments(TrimRequest request) => <String>[
    ..._input(request),
    '-c:v',
    'libx264',
    '-preset',
    'veryfast',
    '-crf',
    '18',
    '-pix_fmt',
    'yuv420p',
    '-c:a',
    'aac',
    ..._output(request),
  ];

  static List<String> _input(TrimRequest request) => <String>[
    '-y',
    '-ss',
    _seconds(request.start),
    '-i',
    request.sourcePath,
    '-t',
    _seconds(request.duration),
    '-map',
    '0:v:0',
    '-map',
    '0:a?',
  ];

  static List<String> _output(TrimRequest request) => <String>[
    '-movflags',
    '+faststart',
    request.outputPath,
  ];

  static String _seconds(Duration duration) =>
      (duration.inMicroseconds / Duration.microsecondsPerSecond)
          .toStringAsFixed(3);

  Future<bool> _run(List<String> arguments) async {
    final session = await FFmpegKit.executeWithArguments(arguments);
    if (ReturnCode.isSuccess(await session.getReturnCode())) {
      return true;
    }
    _logger.warning('FFmpeg trim failed: ${await session.getOutput()}');
    return false;
  }

  Future<Duration?> _durationOf(String path) async {
    final session = await FFprobeKit.getMediaInformation(path);
    final seconds = double.tryParse(
      session.getMediaInformation()?.getDuration() ?? '',
    );
    return seconds == null
        ? null
        : Duration(
            microseconds: (seconds * Duration.microsecondsPerSecond).round(),
          );
  }
}
