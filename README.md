# LiftJudge

**Video-based velocity tracking, depth judging and RPE estimation for streetlifting and powerlifting — running entirely on the device.**

> Working name. Package: `lift_judge`.

LiftJudge measures what a bar actually did: mean and peak concentric velocity, range of motion, pause duration, velocity loss and movement path — then judges whether the rep counts (squat below parallel, chin over bar, bar to chest, full lockout) and estimates effort. No footage ever leaves the phone.

---

## Status: Phase 6 — All lifts, analysis and beta polish

Phases 1–4 built the pipeline that films, measures and judges a set. Phases 5 and 6 turn
those measurements into something an athlete can **act on**: a full set analysis screen,
a searchable training log, personal load-velocity profiles, an RPE model that explains
itself, CSV and video export, tuned tracking for all six lifts, and onboarding that
teaches the one thing the app cannot correct — how to film.

| Delivered | Notes |
|---|---|
| Clean Architecture + feature-first structure | `core` / `domain` / `data` / `features` |
| Riverpod 3 dependency injection & state | Single provider graph, fully overridable in tests |
| Domain model | `Exercise`, `LiftSet`, `Rep`, `Metrics`, `VideoClip`, `UserProfile`, `AppSettings` |
| Offline persistence | Hive CE, JSON documents, **no code generation** |
| Splash + onboarding | Units and experience are persisted for real |
| Bottom navigation + routing | go_router `StatefulShellRoute` (per-tab state) |
| Dark, gym-friendly design system | Tokens, semantic palette, shared widgets |
| **Live camera recording** | Full-bleed preview, framing guides, 88 dp record button, torch, lens flip |
| **Resilient capture profiles** | 1080p60 → 720p60 → 1080p30 → 720p30 → 480p30 fallback ladder |
| **Gallery import** | System photo picker (no storage permission), probed and copied into the library |
| **Slow-motion player** | 0.25× / 0.5× / 1×, frame stepping, loop inside the trim window |
| **Manual trimming** | Non-destructive, instant, frame-snapped, reversible |
| **Organised local storage** | `videos/<yyyy>/<MM>/<dd>/<timestamp>--<id>.mp4` + Hive metadata |
| **CV seams** | `VideoFrameSource`, `AnalysisPipeline`, `VideoSamplingPlan` |
| **Pose estimation** | MediaPipe BlazePose via ML Kit, normalised to our own joint vocabulary |
| **Plate tracking** | Plates of any colour found by their rim and followed over the whole clip; phone tilt and movement compensated; body landmarks fill reps where the plate was out of view |
| **Rep detection** | Hysteresis peak/valley segmentation, jitter- and pause-tolerant |
| **Kinematics** | Mean & peak concentric velocity, ROM, eccentric velocity, pause, velocity loss |
| **Rep judging** | Squat hip-vs-knee or dip shoulder-vs-elbow depth, lockout, and no downward movement, each with its reason |
| **Path overlay** | Movement path drawn on the video, coloured by velocity zone |
| **Auto-trim** | Finds the reps in a quick first pass and cuts the clip to them before the analysis (setting-controlled), 1.5 s lead-in / 1.0 s lead-out. Then waits, so the trimmed video can be checked, saved, adjusted or undone |
| **Live referee** | Judges while you lift and calls it out loud: competition squat, bench, deadlift, dip, pull-up and muscle-up, a single attempt or a counted set. Waits for you to get set: no *Squat!* until you have walked out and stood still, no *Start!* until you are up on the dip bars or hanging from the bar, with an optional countdown for placing the phone. Set plans for paused and tempo work ("2 s pause, 3 reps": *Press!* after the pause, *Rack!* after the third): paused squats, bench and dips at the bottom, pull-ups at the top or in the dead hang, dips at lockout, deadlifts paused below or above the knee (*Go!*), and block and rack pulls. Each rep's down / pause / up times show live. Optional VAR records the set with the calls and tempos, to review on the clip. **Competition mode** strips that back to the rulebook for the platform: single attempts with the full commands, one lifter after another with no limit, one minute to start each (*Time!* if not). After the verdict the attempt stops and saves as its own VAR, the verdict stays up, and *Next lifter* starts the next one. Names and weights stay in the meet's own software; attempts are numbered in the order judged, matching their VAR |
| **Save trimmed video** | Writes the trimmed part to the phone's gallery, without re-encoding in the normal case. The full recording stays in the app |
| **Fine-tune** | Draggable two-handle timeline with a **live frame preview while dragging**, one-frame nudge buttons, "use detected set", frame-snapped, non-destructive |
| **Configurable dip standard** | Upper-arm-parallel or shoulder-below-elbow, persisted in settings |
| **Dip: plate velocity, elbow depth** | Velocity comes from the hanging plate (a physical object in the image); depth still judged at the elbow |
| **Plate as the reference** | A detected plate outranks every body-derived scale, and is offered for confirmation with the frame it was found in |
| **Plate confirmation** | Ring drawn on the stored still; pick which plate or switch diameter (450/400/350/325/250 mm) and every metric is re-derived instantly |
| **Setup before the run** | Plate size, plate on/off and trim-to-the-reps are chosen before analysing, so the first numbers shown are already corrected |
| **Manual plate marking** | Circle the plate on the video; only a plate that passes through that circle is tracked, and velocity is measured from that object only |
| **Rotation-correct display and geometry** | Portrait clips (landscape coded frame plus a 90° flag) are no longer stretched in the player, the trim preview or the analysis geometry |
| **Athlete parameters** | Height, bodyweight, name and experience editable in Settings and offered during onboarding |
| **Per-rep verdicts** | Green pass / red fail / amber unclear chips with margins, tappable to seek |
| **Depth persisted** | Each rep's verdict and margin are stored in the logged set |
| **Set analysis screen** | Velocity, ROM, timing, velocity loss, depth strip, bar-path chart and RPE in one scroll |
| **Training log** | Debounced search, exercise/period/depth/load filters, filtered count, swipe-to-delete with confirmation |
| **Load-velocity profiles** | Per-exercise least-squares fit with R², confidence grading, predicted 1RM and a chart of measured vs fitted |
| **RPE model** | %1RM from the athlete's own profile × reps performed × velocity loss ⟶ RPE + reps in reserve, plus a documented velocity-loss-only fallback |
| **Manual RPE override** | Half-point picker, persisted separately from the estimate so the two never get confused |
| **CSV export** | RFC 4180 quoting, CRLF, ISO timestamps, UTF-8 BOM; set-level and rep-level files, opt-in column set |
| **Video-with-overlay export** | FFmpeg `drawbox` trail burned into a copy of the clip; original untouched |
| **All six lifts tuned** | Squat, bench, deadlift, weighted pull-up, dip and muscle-up each with their own tracked point, amplitude floor and depth timing |
| **Filming guidance** | Per-movement camera angle, framing, lighting and occlusion tips, reachable from the live camera |
| **Onboarding teaches filming** | Side-vs-front diagram plus the three setup rules, before any numbers are shown |
| **RPE preferences** | Estimation can be switched off entirely; reps-in-reserve is independently toggleable |
| **Repository decode cache** | `LiftSet` rows are decoded once per change instead of once per read, with count-based invalidation for out-of-band writes |
| Tests | 584 tests: entities, segmentation, velocity math, calibration, tracking, depth, auto-trim, persistence, pipeline, RPE model, profile fitting, queries, exports, per-movement config, trim-offset rebasing, set finding, plate grouping, rescaling, pre-run setup, assumed scale, plate fallback, manual plate regions, plate-only velocity, live referee (all six lifts, both modes, getting set, pauses, tempo, rep targets, competition attempts, lifter after lifter, and clock), live camera geometry, live referee screen layout, main tabs on a small phone |

See [Roadmap](#roadmap) for what is deliberately left for a later phase.

---

## Download

The phone apps are on the [Releases page](https://github.com/PrzemyslawSarnacki/streetlifting-vbt/releases/latest).

* **Android**: download `LiftJudge-vX.Y.Z-arm64.apk` on the phone and open it; allow installing from your browser or files app when asked. The `armv7-old-phones` APK is for phones from before about 2017.
* **iPhone**: use the [web app](https://przemyslawsarnacki.github.io/streetlifting-vbt/), with nothing to install. An App Store build needs a paid Apple developer account, so the release carries an **unsigned** `.ipa`, for sideloading with [AltStore](https://altstore.io) or [Sideloadly](https://sideloadly.io) under your own Apple ID (refreshed every 7 days with a free one).

### Making a release

1. Raise `version:` in `pubspec.yaml` and commit it.
2. `git tag v0.2.0 && git push origin v0.2.0` (the tag must match the version).
3. [`.github/workflows/release.yml`](.github/workflows/release.yml) tests, builds the signed APKs and the unsigned `.ipa`, and publishes the release.

The APKs are signed with the release key from the repository's secrets `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD` and `ANDROID_KEY_ALIAS`. Locally, `android/key.properties` (never committed) points release builds at the same key. Keep the keystore backed up: a release signed with any other key cannot update an installed app.

## Requirements

| Tool | Version |
|---|---|
| Flutter | **3.44.0+** |
| Dart | **3.12.0+** |
| Xcode (iOS) | 16+ with CocoaPods installed |
| JDK (Android) | **17–21**. Gradle 9.5 rejects JDK 27 ("Unsupported class file major version 71") |
| Android SDK | platform 36, build-tools 36, NDK (auto-installed by Gradle) |
| Android | SDK 24+ (`minSdk 24`) |

The pinned package set targets the current stable ecosystem (Riverpod 3.5, go_router 18, Hive CE 2.24, ML Kit Pose Detection 1.0, TFLite Flutter 0.12, FFmpegKit fork 5.0).

---

## Getting started

The repository contains the cross-platform Dart code and project configuration. Platform shells (`android/`, `ios/`) are generated on your machine so they always match your Flutter version.

```sh
./tool/bootstrap.sh
```

The script:

1. runs `flutter create . --org com.liftjudge --project-name lift_judge --platforms=android,ios`,
2. patches `android/app/build.gradle(.kts)` → `minSdk 24`,
3. patches `ios/Podfile` → `platform :ios, '15.5'`,
4. runs `flutter pub get`, `flutter analyze`, `flutter test`.

### Manual equivalent

```sh
flutter create . --org com.liftjudge --project-name lift_judge --platforms=android,ios
# Android: set minSdk = 24 in android/app/build.gradle(.kts)
# iOS: uncomment / set  platform :ios, '15.5'  in ios/Podfile
flutter pub get
flutter run
```

### Run without native computer vision

Phase 1 runs against a **deterministic mock pose engine**, so the app builds and runs on any device and in CI without model files or camera permissions:

```sh
flutter run --dart-define=APP_ENV=development --dart-define=POSE_ENGINE=mock
```

### Configuration flags

| Flag | Default | Purpose |
|---|---|---|
| `APP_ENV` | `development` | `development` / `staging` / `production`; affects log verbosity and router diagnostics |
| `USE_IN_MEMORY_STORAGE` | `false` | Volatile database (demos, guest mode, tests) |
| `POSE_ENGINE` | `mock` | `mock` or `mlkit` (ML Kit adapter lands in Phase 2) |
| `CAMERA_TARGET_FPS` | `60` | Target capture rate; clamped to 30–60 |

### Web app

A one-screen version for any phone's browser, iPhone included. Pick the lift, enter
the weight, choose a video, and get the rep verdicts, bottom stills with their lines,
bar speed and, for squat and bench press, an estimated 1RM. It runs the same pipeline
as the app, with MediaPipe's pose and segmentation models in the browser
(`web/vision.js`, bridged in `lib/web_app/`). The video never leaves the phone.

```bash
flutter run -d chrome -t lib/main_web.dart          # develop
flutter build web --release -t lib/main_web.dart    # build/web
```

**GitHub Pages.** `.github/workflows/pages.yml` tests, builds and publishes the site on
every push to `main`. Turn it on once under Settings → Pages → Source: GitHub Actions.
It is served at `https://<user>.github.io/<repo>/`. Pages needs a public repository
on a free plan, and the site is public.

The browser cannot read a video's frame rate, so videos are analysed at 30 fps. The
models load from jsDelivr and Google's model storage on first use, about 25 MB, then
come from the browser's cache. Add `?debug` to the address to keep every pose in
`window.liftJudgeVision.debugLog`.

---

## Why the project builds without code generation

There are no `build_runner` steps, `.g.dart` files or Hive adapters. Every entity owns `toJson` / `fromJson`, and Hive boxes store `Map<String, dynamic>`.

* `flutter pub get && flutter run` works immediately.
* Deserialization is defensive (`lib/core/utils/json_reader.dart`), so an old or partially corrupted document never crashes a screen.
* Adding `freezed`/`json_serializable` later is a mechanical migration, not an architectural one.

---

## Architecture at a glance

```
lib/
├── main.dart / bootstrap.dart / app.dart   # entry, DI overrides, root widget
├── application/                            # read models shared by >1 feature
├── core/                                   # shared kernel (no feature logic)
│   ├── config/        build-time flags
│   ├── constants/     app, analysis thresholds, storage keys
│   ├── di/            Riverpod provider graph
│   ├── error/         exceptions → failures → Result
│   ├── logging/       AppLogger (dart:developer)
│   ├── routing/        go_router routes
│   ├── theme/          colors, palette extension, spacing, typography, theme
│   ├── usecases/       UseCase contract + GuardedUseCase
│   ├── utils/          JSON readers, formatters, context extensions
│   └── widgets/        design-system primitives
├── domain/                                 # pure Dart, no Flutter
│   ├── entities/       Exercise, LiftSet, Rep, Metrics, ...
│   └── repositories/   contracts only
├── data/                                   # infrastructure
│   ├── local/          LocalDatabase + JsonKeyValueStore (Hive CE / in-memory)
│   └── repositories/   Hive implementations of the domain contracts
└── features/                               # feature-first presentation
    ├── splash/         bootstrap landing
    ├── onboarding/     use case + controller + 3-step UI
    ├── shell/          bottom navigation host
    ├── tracking/       camera, capture, media library, CV seams
    │   ├── domain/     capture profiles, probe/picker contracts, use cases,
    │   │              analysis/  frame_geometry, scale_calibration,
    │   │                         tracked_point, tracking_strategy, plate_track,
    │   │                         plate_perspective, camera_motion, body_side,
    │   │                         tracking_signal, rep_segmentation,
    │   │                         rep_metrics_calculator, depth_judge, rep_judge,
    │   │                         analysis_profile, analysis_result
    │   ├── data/       video probe, image_picker, ML Kit pose, FFmpeg frames,
    │   │              rim plate detector, pipeline/local_analysis_pipeline
    │   ├── application/ capture + import + analysis controllers, provider graph
    │   └── presentation/ record/, player/, library/, analysis/, tracking_screen
    ├── analysis/       set breakdown, velocity zones
    ├── logging/        history, use cases
    └── settings/       preferences, data reset
```

The dependency rule points inward: `features → domain ← data`, and `core` is a shared kernel imported by everyone. Details, diagrams and rationale: [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md).

### Data model

```
Exercise  ──┐
            ├── LiftSet ── Rep ── Metrics        (kinematics + depth)
WorkoutSession ┘   │
                   └── DepthJudgement, BarPathPoint

VideoClip ──────────┘  (file pointer + trim window + probe metadata)
UserProfile, AppSettings                        (preferences, identity)
```

Weights are stored **in kilograms** everywhere; only presentation converts. Velocity is m/s, ROM is metres, durations are wall-clock.

`VideoClip` stores a **relative** path (iOS rewrites the app container path on update) plus the trim window as `trimStart`/`trimEnd`. The clip is the link between a filmed rep and the set it belongs to (`liftSetId`, `exerciseId`).

### Where clips live on disk

```
<app documents>/lift_judge_media/
├── videos/2026/12/03/20261203--181500--a1b2c3d4.mp4
└── .staging/                      # copy-then-rename, so a crash never
                                   # leaves a half-written file in the library
```

Metadata lives in the `video_clips` Hive box; the bytes live on disk. Each can be
recovered independently: a lost index can be rebuilt by walking the tree, and a
missing file shows as "file missing" instead of losing the logged set.

### Naming note

The set entity is `LiftSet`, not `Set`, to avoid shadowing `dart:core`'s `Set` in every importing file.

---

## Testing

```sh
flutter test
```

* `test/domain/metrics_test.dart` — aggregation semantics, velocity zones, JSON round-trip.
* `test/domain/lift_set_test.dart` — derived values, depth validity, corrupt-JSON tolerance.
* `test/domain/exercise_catalog_test.dart` — catalog integrity and enum fallbacks.
* `test/domain/video_clip_test.dart` — trim window math, rotation-aware resolution, unknown frame rate, corrupt JSON.
* `test/domain/video_sampling_plan_test.dart` — frame-rate degradation (no up-sampling), stride, frame caps.
* `test/domain/media_paths_test.dart` — on-disk layout, name safety, export paths.
* `test/data/repositories_test.dart` — Hive repositories against an in-memory store.
* `test/features/usecases_test.dart` — validation failures, `Result` plumbing, onboarding transaction.
* `test/features/media_use_cases_test.dart` — import/delete/trim workflows, including compensating deletes.
* `test/domain/frame_geometry_test.dart` (in `tracking_math_test.dart`) — aspect correction, plate/body/torso calibration.
* `test/domain/rep_segmentation_test.dart` — jitter, pauses, partial reps, variable frame rate, spike rejection.
* `test/domain/rep_metrics_test.dart` — velocity against analytic answers, ROM, pause, glitch discarding.
* `test/domain/tracking_strategy_test.dart` — landmark chains and depth judges.
* `test/domain/plate_track_test.dart` — following the moving plate past scenery and gaps, phone tilt.
* `test/domain/camera_motion_test.dart` — a moved phone versus a large moving plate.
* `test/domain/rep_judge_test.dart`, `rep_verdict_test.dart` — depth, lockout and drop calls, and how they combine.
* `test/domain/plate_detector_test.dart` — synthetic images: black, iron, coloured and cut-off plates against clutter.
* `test/features/analysis_pipeline_test.dart` — end to end with fake frames/pose, including failure modes.
* `test/domain/set_window_detector_test.dart` — set grouping, buffer clamping, "nothing worth trimming".

* `test/domain/dip_standard_test.dart` — both dip standards, tolerance behaviour, inconclusive handling.
* `test/features/save_analysis_as_set_test.dart` — depth verdicts and metrics survive a repository round-trip.
* `test/domain/load_velocity_profile_test.dart` — least-squares fit, R², 1RM clamping, and every way real gym data produces a nonsense line.
* `test/features/rpe_model_test.dart` — RPE from profile + velocity loss, the velocity-loss-only fallback, manual override, rep-max interpolation.
* `test/domain/lift_set_query_test.dart` — every log filter, AND composition, paging, and "inconclusive is not a failure".
* `test/features/export_test.dart` — RFC 4180 quoting, BOM, row limits, depth columns, and the FFmpeg filter string.
* `test/features/movement_config_test.dart` — all six lifts have a profile, a filming guide, an amplitude floor and an MVT, and the landmark chains match each movement's depth rule.
* `test/widgets/app_empty_state_test.dart` — design-system widget behaviour.

### Checking against real videos

`tool/evaluate_examples.dart` runs the shipping analysis over the clips in `examples/` on a
desktop. Frames and poses have to be prepared once (needs `ffmpeg` and `pip install mediapipe`):

```sh
for f in examples/*.mp4; do n=$(basename "$f" .mp4); mkdir -p /tmp/ev/frames/$n /tmp/ev/pose
  ffmpeg -i "$f" -vf "fps=30,scale='if(gt(iw,ih),-2,720)':'if(gt(iw,ih),720,-2)'" -q:v 3 /tmp/ev/frames/$n/frame_%05d.jpg; done
python3 tool/extract_poses.py /tmp/ev .
dart run tool/evaluate_examples.dart /tmp/ev/frames /tmp/ev/pose full
```

MediaPipe stands in for ML Kit here, so joint positions differ slightly from the phone.

`tool/set_finder_replay.dart` replays **Find set** on one untrimmed recording the same way
(every 4th frame, as the phone scans), and prints the reps and the window it would keep.
Pass `none` as the exercise to see what an untagged clip gets; `DUMP=1` also prints the
tracked height over time:

```sh
dart run tool/set_finder_replay.dart /tmp/ev/frames/<clip> /tmp/ev/pose/<clip>.full.json barbell-deadlift
```

### Screenshots for design review

`tool/screens/screens_test.dart` renders the main screens with real fonts and seeded data to PNG files:

```sh
flutter test tool/screens/screens_test.dart --dart-define=OUT=/tmp/screens          # phone-sized
flutter test tool/screens/screens_test.dart --dart-define=OUT=/tmp/screens --dart-define=TALL=true --dart-define=ONLY=analysis,settings
```

Repositories depend on `JsonKeyValueStore`, and `VideoStorage`/`VideoProbeService`/`MediaPickerService` are interfaces, so the media workflows are tested against fakes without platform channels or temp directories.

---

## Roadmap

| Phase | Scope | Existing hook |
|---|---|---|
| ~~**2**~~ | ~~Camera recording, gallery import, slow-mo player, manual trim, local library~~ | ✅ delivered |
| ~~**3**~~ | ~~Frame decoding, pose inference, rep segmentation, velocity/ROM/pause, depth judging, path overlay~~ | ✅ delivered |
| ~~**4**~~ | ~~Auto-trim to the set, fine-tune, configurable dip standard, per-rep verdicts, depth persisted~~ | ✅ delivered |
| ~~**5**~~ | ~~Set analysis screen, searchable log, load-velocity profiles, RPE model, manual override, CSV and video export~~ | ✅ delivered |
| ~~**6**~~ | ~~All six lifts tuned, filming guidance, RPE preferences, onboarding that teaches filming, repository decode cache~~ | ✅ delivered |
| **7** | PR tracking and warm-up planning from the profiles | `UserProfile.personalRecords`, `LoadVelocityProfile.estimatedOneRepMaxKg` |
| **8** | Optional cloud sync (Supabase/Firebase) | repositories are contracts; `UserProfile` is the sync unit |

Deliberately not delivered, and why:

* **A shared file sheet for exports.** Exports are written to the app's documents
  directory and the path is shown. Wiring `share_plus` is a dependency addition and an
  iOS/Android configuration change that deserves its own review, and an unshared file the
  athlete can find is more honest than a share sheet that fails silently.
* **Replacing the recording with the trimmed video.** The trim inside the app stays metadata, so
  undoing it is instant. *Save trimmed video* writes a separate copy to the gallery.

`google_mlkit_pose_detection` finds the joints. `tflite_flutter` runs MediaPipe's multiclass
selfie segmentation model on a few stills around the bottom of each dip, so depth is judged on
the athlete's outline, where the pose model has to guess the hidden shoulder. The model is not
committed: `tool/bootstrap.sh` downloads it to `assets/models/`, and without it dips are judged
from the joints alone. `ffmpeg_kit_flutter_new` is used
for frame extraction and, behind `ENABLE_FFMPEG_EXPORT`, for burning the bar path into an
exported video. It also writes the copy for *Save trimmed video*, which `gal` adds to the gallery.

---

## Design decisions worth knowing

* **Hive CE instead of Hive/Isar** — Hive v2 is unmaintained; Hive CE is an API-compatible, active continuation. Documents are JSON, so no adapters.
* **Riverpod as the DI container** — no `GetIt` + `Provider` duplication; overrides make widget tests trivial.
* **Shared kernel for entities** — `Exercise`, `Metrics` etc. are consumed by three features; duplicating them per feature would fragment the model.
* **No magic numbers** — pacing, thresholds, fps, bitrates, trim limits and tolerance values live in `core/constants/` (`analysis_constants.dart`, `media_constants.dart`). Coaching thresholds are configurable, not inlined.
* **Non-destructive trimming** — a trim stores `trimStart`/`trimEnd`; nothing is re-encoded. It is instant on a 1080p60 file, lossless, reversible, and the analysis pipeline consumes the same window. *Save trimmed video* is a separate copy for the gallery.
* **Timestamps, not frame indices, drive analysis** — variable-frame-rate phone captures and dropped frames make `index / fps` wrong by enough to corrupt velocity. `VideoFrame.timestamp` is the only clock the pipeline trusts.
* **Never up-sample** — when the source is slower than the analysis target, the plan processes every frame instead of duplicating. Duplicated frames fabricate motion and bias peak velocity low.
* **Copy into the library, never reference in place** — camera output lives in an OS-purgeable cache and gallery picks are system-managed. Owning the bytes is the only way the library survives.
* **No filmstrip thumbnails yet** — extracting stills needs a decoder (Phase 3). A neutral plate plus live seeking gives real feedback without a second native dependency.
* **Fail loudly on unsupported features** — `UnavailableVideoFrameSource` and `UnavailableAnalysisPipeline` throw or emit a typed failure instead of silently returning "no reps".
* **One calibration object, not four doubles** — every metric is a distance divided by a time, and a wrong distance produces numbers that look fine and are silently 20% off. `ScaleCalibration` is the only place pixels become metres, and it carries its own confidence and provenance.
* **Short-edge coordinate space** — landmarks are normalised per-axis, so a single "pixels per metre" is meaningless on a non-square frame. `FrameGeometry` converts to a short-edge plane where one scale factor is valid in every direction.
* **Hysteresis over threshold-crossing for rep detection** — a threshold turns keypoint jitter and a mid-rep grind into phantom reps. Requiring the signal to retrace a fraction of the current swing makes jitter invisible and keeps a grind as one phase.
* **Peak velocity is a percentile, not a maximum** — one misdetected landmark otherwise defines the peak, and every velocity-loss comparison downstream is made against it.
* **Never splice two trackers into one signal** — a plate centre and a shoulder midpoint have different offsets. Each rep is therefore measured from exactly one of them.
* **Pointing beats guessing** — every automatic choice is wrong sometimes, because a second bar may be moving in the background. The athlete can circle the plate instead: only a plate passing through that circle is tracked, and velocity comes from that object alone. When they have said "this is the load", falling back to a shoulder midpoint would answer a different question.
* **A plate that does not move is not a rep** — committing to the plate means a wrong detection produces a flat line and zero reps. Every frame keeps its landmark-only reading as well, so when the plate signal has no reps the body is measured from data already in hand: no re-decode, no second model run.
* **Scale may be a guess, the body may not** — a clip with no plate and no usable height still gets an *assumed* scale, clearly marked unverified, because a measurement the athlete can correct beats a refusal. A clip where almost no pose was found fails instead, with filming advice, because there is nothing to measure.
* **Depth and velocity are independent** — a plate gives excellent velocity and says nothing about hip position. The app reports "0.62 m/s, depth unclear" rather than inferring one from the other.
* **Two-phase analysis** — calibration cannot be known until enough frames are seen, so frames are collected first and measured after. An online estimate would put a discontinuity in the position series and corrupt the derivative the app exists to compute.
* **Auto-trim stops before the analysis** — the cut is made automatically, but the run then waits. A missed rep is easiest to spot while watching the trimmed clip, and only then can it still be analysed. Adjusting or undoing is one tap, and a clip that is already trimmed is never cut again.
* **Set boundaries are time-based, not count-based** — a clip is not a set. Reps are grouped by gap, and the largest group wins, because a stray single has one rep against the working set's five. The 45 s threshold is a constant, so a superset rest stays inside one set.
* **Depth is stored per rep, not per set** — a set is not uniformly legal. Persisting only an aggregate would make "which rep was high?" unanswerable later, which is the question the athlete actually asks.
* **Three verdict states, not two** — an occluded rep is amber "unclear", never green. Green would credit a rep that was never judged; red would fail one that may have been legal.
* **The dip standard is a setting, not a code path** — the same weighted dip is legal in one federation and not another, so both standards are thresholds on one measured margin.
* **Monochrome interface, colour for meaning** — the UI is neutral greys with off-white for whatever can be pressed or is selected, the way a referee's lights are white for a good lift. Red, green and amber appear only for verdicts and warnings, and the saturated trace colours only on video overlays and charts, where they must stand out from the picture. Component styles live in `AppTheme`, so screens do not restyle chips or switches one by one.
* **Offline is enforced, not promised** — `INTERNET` and `ACCESS_NETWORK_STATE` are stripped at manifest-merge time (`tools:node="remove"`), so the claim holds even if a dependency would otherwise reach the network.

---

## Privacy

All processing is local. There is no account and no analytics.

**The network permission is removed, not merely unused.** FFmpeg and `video_player`
declare `INTERNET`/`ACCESS_NETWORK_STATE` because their libraries can stream from a
URL; LiftJudge only ever touches local files, so both are stripped at manifest-merge
time with `tools:node="remove"`. This is verifiable:

```sh
flutter build apk --release
aapt2 dump permissions build/app/outputs/flutter-apk/app-release.apk
# → CAMERA, RECORD_AUDIO, WAKE_LOCK, FOREGROUND_SERVICE, READ_PHONE_STATE
#   No INTERNET. No ACCESS_NETWORK_STATE.
#   No READ_EXTERNAL_STORAGE. No RECEIVE_BOOT_COMPLETED.
#   WRITE_EXTERNAL_STORAGE only with maxSdkVersion 28.
```

Remaining permissions, and why each exists:

| Permission | Why it is still here |
|---|---|
| `CAMERA` | Records a set. |
| `RECORD_AUDIO` | Declared so a `CAPTURE_AUDIO` build works without a second manifest change; audio capture is off by default. |
| `WAKE_LOCK`, `FOREGROUND_SERVICE` | Stop the OS killing a multi-minute frame-extraction or export run. |
| `WRITE_EXTERNAL_STORAGE` (Android 9 and older) | Needed there to save a trimmed video to the gallery. Newer versions need no permission for it. |
| `READ_PHONE_STATE` | Declared by `ffmpeg-kit`. Left in on purpose rather than removed speculatively — nothing in this app reads telephony state, but the alternative is a permission-denied crash inside the encoder on some devices. It is the one permission here that is inherited rather than wanted, and it is called out rather than glossed over. |

Three permissions were **removed** in Phase 6 because nothing used them:
`READ_EXTERNAL_STORAGE`/`WRITE_EXTERNAL_STORAGE` (gallery import goes through the system
photo picker, which needs no permission, and every file lives in the app's private
directory) and `RECEIVE_BOOT_COMPLETED` (ffmpeg-kit's optional background-job mode, which
this app does not use). They would have appeared in the store listing for zero function.

Clips are written to the app's private documents directory. "Erase local data" in
Settings deletes every Hive box **and** every stored video file. Deleting a clip
removes the file, the metadata row and any exported copy.
