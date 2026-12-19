// LiftJudge in the browser: the video and vision work the phone app does natively.
//
// Loaded as a module by index.html; exposes `window.liftJudgeVision` for the Dart code
// (lib/web_app/vision_bridge.dart). Everything runs on the device: the video is read
// from a local blob URL and never uploaded. The pose and segmentation models are the
// same MediaPipe models the app is tuned on, fetched from Google's model storage.

import {
  FilesetResolver,
  PoseLandmarker,
  ImageSegmenter,
} from 'https://cdn.jsdelivr.net/npm/@mediapipe/tasks-vision@1.5.0/vision_bundle.mjs';

const WASM = 'https://cdn.jsdelivr.net/npm/@mediapipe/tasks-vision@1.5.0/wasm';
const POSE_MODEL =
  'https://storage.googleapis.com/mediapipe-models/pose_landmarker/pose_landmarker_full/float16/latest/pose_landmarker_full.task';
const SEGMENTER_MODEL =
  'https://storage.googleapis.com/mediapipe-models/image_segmenter/selfie_multiclass_256x256/float32/latest/selfie_multiclass_256x256.tflite';

let fileset = null;
let pose = null;
let segmenter = null;
let lastTimestamp = 0;
// With ?debug in the address, every pose the analysis got, for checking it offline.
const debugLog = new URLSearchParams(location.search).has('debug') ? [] : null;

// On the CPU (WebAssembly): it runs on every iPhone, and gives the same numbers as the
// CPU runs the judging was tuned on. Browser GPUs gave slightly different joints, and
// a squat right at parallel then came out unstable.
function create(kind, options) {
  return kind.createFromOptions(fileset, {
    ...options,
    baseOptions: { ...options.baseOptions, delegate: 'CPU' },
  });
}

async function init() {
  fileset ??= await FilesetResolver.forVisionTasks(WASM);
  pose ??= await create(PoseLandmarker, {
    baseOptions: { modelAssetPath: POSE_MODEL },
    runningMode: 'VIDEO',
    numPoses: 1,
  });
}

function once(target, event, timeoutMs) {
  return new Promise((resolve) => {
    const timer = setTimeout(resolve, timeoutMs);
    target.addEventListener(
      event,
      () => {
        clearTimeout(timer);
        resolve();
      },
      { once: true },
    );
  });
}

async function openVideo(url) {
  const video = document.createElement('video');
  video.muted = true;
  video.playsInline = true;
  video.setAttribute('playsinline', '');
  video.preload = 'auto';
  video.src = url;
  if (video.readyState < 1) await once(video, 'loadedmetadata', 15000);
  // iOS paints nothing to a canvas from a video that never played.
  try {
    await video.play();
    video.pause();
  } catch (_) {}
  return {
    video,
    duration: video.duration,
    width: video.videoWidth,
    height: video.videoHeight,
  };
}

async function seek(video, seconds) {
  const target = Math.min(Math.max(seconds, 0), Math.max(video.duration - 0.001, 0));
  if (Math.abs(video.currentTime - target) > 0.0005 || video.readyState < 2) {
    const seeked = once(video, 'seeked', 3000);
    video.currentTime = target;
    await seeked;
  }
  // Wait for the frame to be presented, where the browser can say so.
  if (video.requestVideoFrameCallback) {
    await Promise.race([
      new Promise((resolve) => video.requestVideoFrameCallback(resolve)),
      new Promise((resolve) => setTimeout(resolve, 60)),
    ]);
  }
}

function scaled(width, height, shortEdge) {
  const scale = Math.min(1, shortEdge / Math.min(width, height));
  return [Math.round(width * scale), Math.round(height * scale)];
}

const grayCanvas = document.createElement('canvas');

// The frame at `seconds`, at most `shortEdge` on its short side, with a grayscale copy
// at most `grayShortEdge` for the plate search. Each frame has its own canvas: the
// next one may be decoded while this one is still being looked at.
async function frameAt(handle, seconds, shortEdge, grayShortEdge) {
  const { video } = handle;
  await seek(video, seconds);
  const [w, h] = scaled(video.videoWidth, video.videoHeight, shortEdge);
  const frameCanvas = document.createElement('canvas');
  frameCanvas.width = w;
  frameCanvas.height = h;
  frameCanvas.getContext('2d').drawImage(video, 0, 0, w, h);

  const [gw, gh] = scaled(w, h, grayShortEdge);
  grayCanvas.width = gw;
  grayCanvas.height = gh;
  const context = grayCanvas.getContext('2d', { willReadFrequently: true });
  context.drawImage(frameCanvas, 0, 0, gw, gh);
  const rgba = context.getImageData(0, 0, gw, gh).data;
  const gray = new Float32Array(gw * gh);
  for (let i = 0, p = 0; i < gray.length; i++, p += 4) {
    gray[i] = 0.299 * rgba[p] + 0.587 * rgba[p + 1] + 0.114 * rgba[p + 2];
  }
  return { canvas: frameCanvas, width: w, height: h, gray, grayWidth: gw, grayHeight: gh };
}

// 33 landmarks as x, y, visibility (normalised), or null when nobody was found.
function detectPose(canvas, timestampMs) {
  lastTimestamp = Math.max(timestampMs, lastTimestamp + 1);
  const result = pose.detectForVideo(canvas, lastTimestamp);
  const landmarks = result.landmarks && result.landmarks[0];
  debugLog?.push([timestampMs, landmarks ? landmarks.map((l) => [l.x, l.y, l.visibility]) : null]);
  if (!landmarks) return null;
  const out = new Float32Array(landmarks.length * 3);
  landmarks.forEach((l, i) => {
    out[i * 3] = l.x;
    out[i * 3 + 1] = l.y;
    out[i * 3 + 2] = l.visibility ?? 0;
  });
  return out;
}

// A JPEG of the frame at `seconds`, at most `shortEdge` on its short side.
async function stillJpeg(handle, seconds, shortEdge) {
  const { video } = handle;
  await seek(video, seconds);
  const [w, h] = scaled(video.videoWidth, video.videoHeight, shortEdge);
  const canvas = document.createElement('canvas');
  canvas.width = w;
  canvas.height = h;
  canvas.getContext('2d').drawImage(video, 0, 0, w, h);
  const blob = await new Promise((resolve) => canvas.toBlob(resolve, 'image/jpeg', 0.9));
  return new Uint8Array(await blob.arrayBuffer());
}

// How sure the model is that each pixel of `jpeg` shows the person: everything but
// background, at the picture's size.
async function segmentJpeg(jpeg) {
  fileset ??= await FilesetResolver.forVisionTasks(WASM);
  segmenter ??= await create(ImageSegmenter, {
    baseOptions: { modelAssetPath: SEGMENTER_MODEL },
    runningMode: 'IMAGE',
    outputConfidenceMasks: true,
    outputCategoryMask: false,
  });
  const bitmap = await createImageBitmap(new Blob([jpeg], { type: 'image/jpeg' }));
  const result = segmenter.segment(bitmap);
  bitmap.close?.();
  const masks = result.confidenceMasks;
  if (!masks || masks.length === 0) return null;
  const background = masks[0];
  const values = background.getAsFloat32Array();
  const person = new Float32Array(values.length);
  for (let i = 0; i < values.length; i++) person[i] = 1 - values[i];
  const mask = { width: background.width, height: background.height, data: person };
  masks.forEach((m) => m.close());
  return mask;
}

window.liftJudgeVision = { init, openVideo, frameAt, detectPose, stillJpeg, segmentJpeg, debugLog };
