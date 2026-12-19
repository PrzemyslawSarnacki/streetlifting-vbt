import 'dart:js_interop';
import 'dart:typed_data';

import '../core/constants/tracking_constants.dart';
import '../domain/entities/video_clip.dart';
import '../features/tracking/data/circle_plate_detector.dart';
import '../features/tracking/domain/analysis/arm_outline.dart';
import '../features/tracking/domain/analysis/gray_image.dart';
import '../features/tracking/domain/analysis/tracked_point.dart';
import '../features/tracking/domain/analysis/video_frame.dart';
import '../features/tracking/domain/analysis/video_frame_source.dart';
import '../features/tracking/domain/person_segmenter.dart';
import '../features/tracking/domain/pose_estimator.dart';
import 'vision_bridge.dart';

/// The browser stand-ins for the phone's decoder and models, around one video.
///
/// A clip here is the friend's own video, opened from a blob URL that stays on the
/// device; its `relativePath` is that URL.
class WebVideoSession {
  WebVideoSession._(this.bridge, this.url, this._video);

  final VisionBridge bridge;
  final String url;
  final JsVideo _video;

  /// A second element for stills, so drawing one never moves the analysis.
  JsVideo? _stills;

  /// The video on screen, whose stills the results show.
  static WebVideoSession? current;

  static Future<WebVideoSession> open(String url) async {
    final bridge = await visionBridge();
    final video = await bridge.openVideo(url).toDart;
    if (video.width <= 0 || video.height <= 0 || !video.duration.isFinite) {
      throw StateError('This video could not be read. Try an MP4 or MOV file.');
    }
    return WebVideoSession._(bridge, url, video);
  }

  int get width => _video.width;
  int get height => _video.height;
  Duration get duration =>
      Duration(microseconds: (_video.duration * 1e6).round());

  /// A JPEG of the frame at [at] (file time), as the phone's poster service gives.
  Future<Uint8List?> still(Duration at, {int shortEdge = 540}) async {
    final video = _stills ??= await bridge.openVideo(url).toDart;
    final jpeg = await bridge
        .stillJpeg(video, at.inMicroseconds / 1e6, shortEdge)
        .toDart;
    return jpeg.toDart;
  }

  /// Frames of [plan], decoded by seeking the video element.
  Stream<VideoFrame> frames(VideoSamplingPlan plan) async* {
    final shortEdge = plan.maxShortEdgePx ?? _analysisShortEdge;
    for (var i = 0; i < plan.estimatedFrameCount; i++) {
      final at = plan.timestampOfSample(i);
      if (at > duration) {
        break;
      }
      final frame = await bridge
          .frameAt(
            _video,
            at.inMicroseconds / 1e6,
            shortEdge < _analysisShortEdge ? shortEdge : _analysisShortEdge,
            PlateGeometry.rimAnalysisShortEdgePx,
          )
          .toDart;
      yield VideoFrame(
        index: i,
        timestamp: at,
        width: frame.width,
        height: frame.height,
        bytes: frame,
      );
    }
  }

  /// Short edge the frames are analysed at: what the phone decodes to.
  static const int _analysisShortEdge = 540;
}

/// [VideoFrameSource] on a [WebVideoSession].
class WebFrameSource implements VideoFrameSource {
  WebFrameSource(this.session);

  final WebVideoSession session;

  @override
  String get backendName => 'Browser video';

  @override
  bool get isAvailable => true;

  @override
  Stream<VideoFrame> frames(VideoClip clip, VideoSamplingPlan plan) =>
      session.frames(plan);
}

/// MediaPipe's pose model in the browser: the "full" BlazePose the app was tuned on.
class WebPoseEstimator implements PoseEstimator {
  WebPoseEstimator(this.bridge);

  final VisionBridge bridge;
  bool _ready = false;

  @override
  String get name => 'MediaPipe BlazePose (browser)';

  @override
  bool get isReady => _ready;

  @override
  Future<void> initialize() async {
    if (_ready) return;
    await bridge.init().toDart;
    _ready = true;
  }

  @override
  Future<PoseFrame?> detect(VideoFrame frame) async {
    final pixels = frame.bytes;
    if (pixels is! JSObject) {
      return null;
    }
    final landmarks = bridge.detectPose(
      (pixels as JsFrame).canvas,
      frame.timestamp.inMicroseconds / 1000,
    );
    if (landmarks == null) {
      return null;
    }
    final values = landmarks.toDart;
    return PoseFrame(
      timestamp: frame.timestamp,
      joints: <Joint>[
        for (var i = 0; i < _names.length && i * 3 + 2 < values.length; i++)
          Joint(
            name: _names[i],
            x: values[i * 3],
            y: values[i * 3 + 1],
            confidence: values[i * 3 + 2],
          ),
      ],
    );
  }

  @override
  Future<void> dispose() async => _ready = false;

  /// BlazePose's 33 landmarks, in its order, by the names the app uses.
  static const List<String> _names = <String>[
    'nose',
    'left_eye_inner',
    'left_eye',
    'left_eye_outer',
    'right_eye_inner',
    'right_eye',
    'right_eye_outer',
    'left_ear',
    'right_ear',
    'mouth_left',
    'mouth_right',
    'left_shoulder',
    'right_shoulder',
    'left_elbow',
    'right_elbow',
    'left_wrist',
    'right_wrist',
    'left_pinky',
    'right_pinky',
    'left_index',
    'right_index',
    'left_thumb',
    'right_thumb',
    'left_hip',
    'right_hip',
    'left_knee',
    'right_knee',
    'left_ankle',
    'right_ankle',
    'left_heel',
    'right_heel',
    'left_foot_index',
    'right_foot_index',
  ];
}

/// The phone's plate search, on the browser's grayscale copy of each frame.
class WebPlateDetector implements PlateDetector {
  const WebPlateDetector();

  @override
  String get backendName => 'Rim search (browser)';

  @override
  bool get isAvailable => true;

  @override
  Future<PlateScan> scan(VideoFrame frame) async {
    final pixels = frame.bytes;
    if (pixels is! JSObject) {
      return PlateScan.empty;
    }
    final js = pixels as JsFrame;
    return CirclePlateDetector.scanGray(
      GrayImage(
        width: js.grayWidth,
        height: js.grayHeight,
        data: js.grayPixels,
      ),
    );
  }

  @override
  Future<FrameGlance?> glance(VideoFrame frame) async => null;
}

/// MediaPipe's multiclass segmentation in the browser, as on the phone.
class WebPersonSegmenter implements PersonSegmenter {
  WebPersonSegmenter(this.bridge);

  final VisionBridge bridge;

  @override
  Future<PersonMask?> segment(Uint8List jpeg) async {
    try {
      final mask = await bridge.segmentJpeg(jpeg.toJS).toDart;
      if (mask == null) return null;
      return PersonMask(
        width: mask.width,
        height: mask.height,
        confidences: mask.data.toDart,
      );
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> dispose() async {}
}
