import 'dart:js_interop';
import 'dart:typed_data';

/// The browser's half of the web app: `web/vision.js`, which loads MediaPipe and does
/// the video work. These are its functions as Dart sees them.
@JS('liftJudgeVision')
external VisionBridge? get _bridge;

/// `window.liftJudgeVision`, waiting for the module script to have run.
Future<VisionBridge> visionBridge() async {
  for (var i = 0; i < 200; i++) {
    final bridge = _bridge;
    if (bridge != null) {
      return bridge;
    }
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
  throw StateError(
    'The video tools did not load. Check the connection and reload.',
  );
}

extension type VisionBridge._(JSObject _) implements JSObject {
  external JSPromise<JSAny?> init();
  external JSPromise<JsVideo> openVideo(String url);
  external JSPromise<JsFrame> frameAt(
    JsVideo video,
    double seconds,
    int shortEdge,
    int grayShortEdge,
  );
  external JSFloat32Array? detectPose(JSObject canvas, double timestampMs);
  external JSPromise<JSUint8Array> stillJpeg(
    JsVideo video,
    double seconds,
    int shortEdge,
  );
  external JSPromise<JsMask?> segmentJpeg(JSUint8Array jpeg);
}

/// A video element ready to seek, with its picture size and length.
extension type JsVideo._(JSObject _) implements JSObject {
  external double get duration;
  external int get width;
  external int get height;
}

/// One decoded frame: the picture for the pose model and a grayscale copy for the
/// plate search.
extension type JsFrame._(JSObject _) implements JSObject {
  external JSObject get canvas;
  external int get width;
  external int get height;
  external JSFloat32Array get gray;
  external int get grayWidth;
  external int get grayHeight;
}

extension type JsMask._(JSObject _) implements JSObject {
  external int get width;
  external int get height;
  external JSFloat32Array get data;
}

extension JsFrameData on JsFrame {
  Float32List get grayPixels => gray.toDart;
}
