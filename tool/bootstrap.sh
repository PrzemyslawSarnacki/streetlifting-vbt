#!/usr/bin/env bash
#
# One-shot bootstrap for LiftJudge.
#
# The repository intentionally contains only the cross-platform Dart code plus
# project configuration. Platform shells (android/, ios/) are generated locally
# by `flutter create` so they always match the installed Flutter version.
#
# Usage:  ./tool/bootstrap.sh
#
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

ORG="com.liftjudge"
PROJECT_NAME="lift_judge"

command -v flutter >/dev/null 2>&1 || {
  echo "error: 'flutter' is not on PATH. Install Flutter 3.44+ first." >&2
  exit 1
}

if [[ ! -d "android" || ! -d "ios" ]]; then
  echo "==> Generating platform shells (android, ios)"
  flutter create . \
    --org "$ORG" \
    --project-name "$PROJECT_NAME" \
    --platforms=android,ios \
    --no-pub
else
  echo "==> Platform shells already present, skipping flutter create"
fi

# ---------------------------------------------------------------------------
# Platform configuration required by the native computer-vision stack:
#   * ML Kit Pose Detection (MediaPipe BlazePose): Android minSdk 21+, iOS 15.5+
#   * ffmpeg_kit_flutter_new / tflite_flutter: no extra requirements
# We use a slightly higher Android floor (24) because camera_android_camerax
# and modern devices perform best with it and it keeps the API surface uniform.
# ---------------------------------------------------------------------------
configure_android() {
  local gradle_file
  for gradle_file in "android/app/build.gradle.kts" "android/app/build.gradle"; do
    [[ -f "$gradle_file" ]] || continue
    echo "==> Patching $gradle_file (minSdk -> 24)"
    perl -0pi -e 's/minSdk\s*=\s*flutter\.minSdkVersion/minSdk = 24/g' "$gradle_file"
    perl -0pi -e 's/minSdkVersion\s+\d+/minSdkVersion 24/g' "$gradle_file"
  done
}

configure_ios() {
  [[ -f "ios/Podfile" ]] || return 0
  echo "==> Patching ios/Podfile (platform :ios, '15.5')"
  if grep -qE "^\s*#?\s*platform :ios" "ios/Podfile"; then
    perl -0pi -e "s/^\s*#?\s*platform :ios, '[0-9.]+'/platform :ios, '15.5'/m" "ios/Podfile"
  else
    printf "\nplatform :ios, '15.5'\n" >> "ios/Podfile"
  fi
}

configure_android
configure_ios

# ---------------------------------------------------------------------------
# Capture permissions.
#
# These are re-applied on every bootstrap because `flutter create` regenerates
# the platform shells. Every edit is idempotent, so running this repeatedly is
# safe and the checks keep hand-customised manifests from being duplicated.
# ---------------------------------------------------------------------------
configure_android_permissions() {
  local manifest="android/app/src/main/AndroidManifest.xml"
  [[ -f "$manifest" ]] || return 0

  echo "==> Patching $manifest (camera permissions)"

  if ! grep -q 'android.permission.CAMERA' "$manifest"; then
    perl -0pi -e 's|(\n)(\s*)<application|$1    <uses-permission android:name="android.permission.CAMERA" />\n    <uses-permission android:name="android.permission.RECORD_AUDIO" />\n\n    <!-- Optional so the app installs on devices without a camera. -->\n    <uses-feature android:name="android.hardware.camera" android:required="false" />\n$2<application|' "$manifest"
  fi

  # The generated label is the Dart package name; the launcher should read
  # "LiftJudge".
  perl -0pi -e 's|android:label="lift_judge"|android:label="LiftJudge"|g' "$manifest"
}

# Adds a string key to a plist only when it is missing.
add_plist_string() {
  local plist="$1"
  local key="$2"
  local value="$3"

  [[ -f "$plist" ]] || return 0
  if /usr/libexec/PlistBuddy -c "Print :$key" "$plist" >/dev/null 2>&1; then
    return 0
  fi
  /usr/libexec/PlistBuddy -c "Add :$key string ${value}" "$plist"
}

configure_ios_permissions() {
  local plist="ios/Runner/Info.plist"
  [[ -f "$plist" ]] || return 0

  echo "==> Patching $plist (usage descriptions)"

  # Missing usage descriptions are an immediate App Review rejection and, on
  # iOS 17+, a hard crash when the camera opens.
  add_plist_string "$plist" "NSCameraUsageDescription" \
    "LiftJudge records your sets so it can measure bar velocity and judge depth. Videos stay on this device."
  add_plist_string "$plist" "NSMicrophoneUsageDescription" \
    "Optional audio for your lifting clips. Analysis never uses sound, and audio capture is off unless you enable it."
  add_plist_string "$plist" "NSPhotoLibraryUsageDescription" \
    "Pick a lifting video from your gallery to analyse or trim it locally."
  add_plist_string "$plist" "NSPhotoLibraryAddUsageDescription" \
    "Save a trimmed clip back to your gallery."
}

configure_android_permissions
configure_ios_permissions

# ---------------------------------------------------------------------------
# Person segmentation model, used to judge a dip on the athlete's outline
# (TflitePersonSegmenter). Model files are not committed; without this one the
# app judges dips from the pose joints alone.
# ---------------------------------------------------------------------------
SEGMENTATION_MODEL="assets/models/selfie_multiclass_256x256.tflite"
if [[ ! -f "$SEGMENTATION_MODEL" ]]; then
  echo "==> Downloading the person segmentation model"
  curl -fsSL -o "$SEGMENTATION_MODEL" \
    "https://storage.googleapis.com/mediapipe-models/image_segmenter/selfie_multiclass_256x256/float32/latest/selfie_multiclass_256x256.tflite"
fi

echo "==> Resolving Dart dependencies"
flutter pub get

echo "==> Running static analysis"
# Non-blocking on purpose: bootstrap must survive fresh SDK versions that add
# new infos. CI should run `flutter analyze --fatal-infos`.
flutter analyze || echo "WARNING: analyzer reported issues (see above)."

echo "==> Running tests"
flutter test

cat <<'EOF'

Bootstrap complete.

Next steps:
  flutter run --dart-define=APP_ENV=development

Optional flags:
  --dart-define=USE_IN_MEMORY_STORAGE=true   Run against a volatile store
  --dart-define=POSE_ENGINE=mock             Select the pose engine (mock|mlkit)
  --dart-define=CAMERA_TARGET_FPS=60         Target capture frame rate
EOF
