import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter/services.dart';

import '../../tracking/application/capture_controller.dart';
import '../../tracking/application/tracking_providers.dart';
import '../domain/competition_lift.dart';
import '../domain/live_ports.dart';
import 'live_judge_controller.dart';

/// The record screen's camera controller, as the live referee uses it.
class CaptureLiveCamera implements LiveCamera {
  CaptureLiveCamera(this._capture, this._selectExercise);

  final CameraCaptureController _capture;
  final void Function(String exerciseId) _selectExercise;

  @override
  Future<void> startFrames(void Function(LiveFrameSource frame) onFrame) =>
      _capture.startFrames((image) => onFrame(_source(image)));

  @override
  Future<void> stopFrames() => _capture.stopFrames();

  @override
  Future<void> startRecording(
    CompetitionLift lift,
    void Function(LiveFrameSource frame) onFrame,
  ) {
    // The recording lands in the library as this lift, so its analysis uses the right
    // rules.
    _selectExercise(lift.exerciseId);
    return _capture.startRecording(onFrame: (image) => onFrame(_source(image)));
  }

  @override
  Future<void> stopRecording() => _capture.stopRecording();

  LiveFrameSource _source(CameraImage image) => (at) {
    final camera = _capture.camera;
    if (camera == null) {
      return null;
    }
    return liveFrameOf(
      image,
      sensorOrientation: camera.description.sensorOrientation,
      isFront: camera.description.lensDirection == CameraLensDirection.front,
      deviceOrientation: camera.value.deviceOrientation,
      at: at,
    );
  };
}

/// Reads a camera buffer for the referee, or `null` when it is not a format ML Kit
/// takes as it is (one NV21 plane on Android, one BGRA plane on iOS).
LiveCameraFrame? liveFrameOf(
  CameraImage image, {
  required int sensorOrientation,
  required bool isFront,
  required DeviceOrientation deviceOrientation,
  required Duration at,
  bool? isIos,
}) {
  final ios = isIos ?? Platform.isIOS;
  if (image.planes.length != 1) {
    return null;
  }
  final format = switch (image.format.group) {
    ImageFormatGroup.nv21 => LiveFrameFormat.nv21,
    ImageFormatGroup.bgra8888 => LiveFrameFormat.bgra8888,
    _ => null,
  };
  if (format == null) {
    return null;
  }
  return LiveCameraFrame(
    bytes: image.planes.first.bytes,
    width: image.width,
    height: image.height,
    bytesPerRow: image.planes.first.bytesPerRow,
    format: format,
    rotationDegrees: rotationOf(
      sensorOrientation: sensorOrientation,
      isFront: isFront,
      deviceOrientation: deviceOrientation,
      isIos: ios,
    ),
    timestamp: at,
  );
}

/// Clockwise rotation that makes the camera's buffer upright, as ML Kit wants it.
///
/// iOS reports the sensor's orientation as it is; Android needs the device's own
/// rotation taken off (added for the mirrored front camera).
int rotationOf({
  required int sensorOrientation,
  required bool isFront,
  required DeviceOrientation deviceOrientation,
  required bool isIos,
}) {
  if (isIos) {
    return sensorOrientation % 360;
  }
  final device = switch (deviceOrientation) {
    DeviceOrientation.portraitUp => 0,
    DeviceOrientation.landscapeLeft => 90,
    DeviceOrientation.portraitDown => 180,
    DeviceOrientation.landscapeRight => 270,
  };
  return isFront
      ? (sensorOrientation + device) % 360
      : (sensorOrientation - device + 360) % 360;
}

/// The adapter for the camera of [ref]'s scope.
CaptureLiveCamera liveCameraOf(
  CameraCaptureController capture,
  SelectedExerciseController selection,
) => CaptureLiveCamera(capture, selection.select);
