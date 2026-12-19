# Architecture

## Goals

1. **Offline-first and privacy-first** — no network dependency in the core loop.
2. **Testable math** — the analysis pipeline must be verifiable without a camera.
3. **Swappable infrastructure** — pose backend, storage and video processing are behind contracts.
4. **Affordable on mid-range devices** — inference budget is a first-class constraint, not an afterthought.

## Layers and the dependency rule

```mermaid
flowchart TB
  subgraph Presentation
    F[features/*/presentation]
  end
  subgraph Application
    U[features/*/application<br/>use cases & controllers]
    A[application<br/>shared read models]
  end
  subgraph Domain
    D[domain/entities<br/>domain/repositories]
  end
  subgraph Infrastructure
    I[data/local<br/>data/repositories]
  end
  C[core<br/>shared kernel]

  F --> U
  F --> A
  U --> D
  A --> D
  I -.implements.-> D
  F --> C
  U --> C
  I --> C
  D --> C
```

* **Domain has no Flutter imports.** Entities and repository contracts are plain Dart, so they run in fast unit tests.
* **Data implements domain contracts.** `HiveLiftSetRepository implements LiftSetRepository`.
* **Features never touch Hive.** They read providers and call use cases.
* **Core is a shared kernel** (tokens, errors, JSON helpers, widgets). It contains no feature logic and imports nothing from `features/`.

## Why feature-first *and* a shared domain

A strict `features/<x>/{data,domain,presentation}` layout works when features own their entities. Here `Exercise`, `Metrics` and `LiftSet` are consumed by tracking, analysis and logging simultaneously. Duplicating them would create three divergent models of the same bar.

The compromise:

* `domain/` and `data/` hold the **shared model and its storage**.
* `features/<feature>/` holds the **feature-specific** domain services, use cases, controllers and UI (`tracking/domain/pose_estimator.dart`, `logging/domain/usecases/*`).
* `application/` holds read models shared by more than one feature.

This keeps the dependency direction intact while avoiding a "big ball of models" in `core`.

## State management and dependency injection

Riverpod is both. The graph starts at `lib/core/di/providers.dart`:

```mermaid
flowchart LR
  DB[LocalDatabase<br/>overridden in bootstrap] --> S[JsonKeyValueStore]
  S --> R[Repositories]
  R --> UC[Use cases]
  UC --> RM[Read models<br/>recentSetsProvider]
  R --> FE[FutureProviders<br/>settings / profile]
  RM --> UI[Widgets]
  FE --> UI
```

Rules:

* Providers are constructed in `core/di` (infrastructure) or next to the feature (feature state).
* Async infrastructure is injected, never constructed in a widget: `bootstrap()` opens the database and installs `localDatabaseProvider.overrideWithValue(...)`.
* Widgets read `AsyncValue` and render three states explicitly (loading / error / data). No `setState`-driven data fetching.
* Mutations go through a controller (`OnboardingController`, `SettingsController`), which writes and then invalidates the affected read model.

## Error strategy

```mermaid
flowchart LR
  Hive[Hive / native failure] --> EX[AppException subclass]
  EX --> G[GuardedUseCase / runGuarded]
  G --> RES[Result&lt;T&gt;<br/>AppFailure]
  RES -->|success| UI1[data]
  RES -->|failure| UI2[AppErrorView<br/>userMessage]
```

* Infrastructure throws typed `AppException`s (`StorageException`, `ValidationException`, …).
* Use cases extend `GuardedUseCase`, so `try/catch` exists in exactly one place (`runGuarded`).
* `Result<T>` is a sealed type: call sites switch exhaustively.
* Providers expose `AsyncValue`; a `ResultFailure` is surfaced as `FailureException`, which `AppErrorView` understands and maps to user copy.

## Persistence

```
LocalDatabase (contract)
├── HiveDatabase        → one Box<dynamic> per aggregate
└── InMemoryDatabase    → same layout, volatile (tests / demos)
        ↓
JsonKeyValueStore (contract)
├── HiveJsonStore
└── InMemoryJsonStore
```

* Documents are `Map<String, dynamic>`; entities serialize themselves.
* Reads normalise Hive's `Map<dynamic, dynamic>` results before handing them to entities.
* `json_reader.dart` supplies typed, fallback-first accessors, so schema drift degrades instead of crashing.
* Box names live in `HiveBoxes`; entity ids are document keys (`exercise.id`, `liftSet.id`).
  Eight boxes: `exercises`, `lift_sets`, `sessions`, `user_profiles`, `settings`,
  `video_clips`, `velocity_profiles`, `judge_logs` (the live referee's calls, keyed by clip id).
* When query volume grows, the repository implementation changes (index boxes, Isar, Drift) without touching features.
* `LiftSetRepository` additionally exposes `getForExercise`, `query` and `countMatching`
  so filtering happens behind the contract rather than in widgets.

## Routing

`go_router` with a `StatefulShellRoute.indexedStack`:

* `/` splash → data-driven redirect to `/onboarding` or `/tracking`.
* `/tracking`, `/analysis`, `/log`, `/settings` are branches: each keeps its own navigator and scroll position, which matters when switching tabs mid-workout.
* `/record`, `/clips/:clipId` and `/clips/:clipId/trim` are **top-level**, not branch children, so the camera and the player render full-bleed without a bottom navigation bar.
* `/log/:setId` (set analysis), `/analysis/profiles` and `/analysis/profiles/:exerciseId`
  are **branch children**, so the bottom navigation stays visible — reading your own
  training is not a modal task, and losing the tab bar to view a set would be a downgrade.
* Deep links are additive — add a `GoRoute` under the relevant branch.

## The media pipeline

Phase 2 turns a recording into an addressable, editable artefact. The flow is:

```mermaid
flowchart LR
  A[Camera] -->|XFile| P[VideoProbeService]
  B[Gallery] -->|XFile| P
  P -->|duration, size, rotation| I[ImportVideoClip]
  I -->|copy + rename| S[(VideoStorage)]
  I -->|metadata| R[(VideoClipRepository)]
  R --> L[Library / Player / Trim]
  R --> F[VideoFrameSource]
  F --> D[AnalysisPipeline]
```

### One import path for both sources

Camera recordings and gallery picks differ only in `ClipSource`. Probing,
validation, copying, naming and metadata registration are identical, so they are
one use case (`ImportVideoClip`). Two implementations would drift.

### Ordering and compensating actions

* **Import**: probe → adopt (copy into `.staging`, then rename) → write metadata.
  If the metadata write fails, the adopted file is deleted, so the library never
  contains a file nobody can reach. A leftover `.staging` file is recoverable by
  the orphan sweep (`VideoStorage.listStoredPaths`).
* **Delete**: file first, metadata second. The opposite order leaks an unreachable
  file when the delete fails, which is the expensive failure. This order can
  instead leave a row pointing at a missing file — cheap, visible and retryable.

### Frame-rate and resolution handling

The plugin exposes no capability query, so `initialise()` walks
`CaptureProfileResolver.fallbackLadder` (`1080p60 → 720p60 → 1080p30 → 720p30 →
480p30`) and keeps the first profile that initialises. The rung that won is shown
in the UI; a profile below the analysis bar is labelled as such rather than
silently producing a clip that cannot be judged confidently.

On the analysis side the same principle applies through `VideoSamplingPlan`:

```dart
final stride = sourceRate <= targetRate ? 1 : (sourceRate / targetRate).round();
```

* Never up-sample (duplicating frames fabricates motion and biases peak velocity low).
* Stride relative to the **window start**, so the first frame inside a trim window is never skipped.
* Estimate the frame count and cap it (`AnalysisLimits.maximumFramesPerClip`) instead of discovering the problem mid-run.

### Why trimming is metadata

`VideoClip.trimStart` / `trimEnd` describe a window inside the source file. Nothing
is re-encoded, so trimming is instant, lossless, reversible, and the decoder can
process exactly the same window. Re-encoding on every handle drag would be
several seconds per edit and would degrade the video before analysis ever saw it.

A trimmed *file* is only written when the athlete asks for one; see "Saving the trimmed
video".

## The tracking pipeline

Phase 3 replaces the stub pipeline with a real one. The stage graph is fixed; the
tuning is per-exercise data.

```mermaid
flowchart TD
  A[FFmpeg: decode + fps filter] --> B[ML Kit BlazePose]
  A --> C[Rim detector<br/>every round object, any colour]
  A --> M[Camera motion<br/>block matching]
  B --> S[Body side selector<br/>visible arm and leg only]
  C --> T[Plate track<br/>best moving path over the whole clip]
  M --> T
  T --> P[Perspective fit<br/>size vs height -> scale, camera tilt]
  P --> F[Signal samples<br/>metres, up-positive]
  S --> F
  F --> H[Robust local fit<br/>position + velocity]
  H --> I[Hysteresis segmenter]
  I --> J[Metrics calculator]
  S --> K[Rep judge<br/>depth, lockout, steady ascent]
  I --> K
  J --> L[AnalysisResult]
  K --> L
```

### The three coordinate systems

This is the part that silently breaks velocity code, so it is explicit:

| Space | Unit | Used by |
|---|---|---|
| Normalised | `0..1` per axis | pose landmarks, overlay drawing, stored `BarPathPoint` |
| Short-edge | 1 = frame short edge | all tracking math (`FrameGeometry`) |
| Metres | m | published metrics |

`x` is normalised against width and `y` against height, so a single pixels-per-metre
factor is meaningless on a non-square frame — on a portrait clip it would
overestimate vertical motion by the aspect ratio. `FrameGeometry` converts to a
**short-edge plane** where one scale factor is valid in both directions, and
`ScaleCalibration` is the only place a short edge becomes metres.

Image y grows downwards; the sign is flipped exactly once, when a sample is created,
so no algorithm below has to remember which way is up.

### How the plate is found

`CirclePlateDetector` votes for circle centres along image gradients, so a black rubber plate
on a dark floor is found as readily as a red bumper. It reports every round object it sees.

Which one is the load is decided by `PlateTrackBuilder` with the whole clip in view: dynamic
programming finds the path that is best supported by rims, moves plausibly, and travels up
and down. Circles that stay in one place are discounted as scenery. A second pass uses the
plate's size, now known, to bridge frames where it is half hidden.

The apparent size at each height gives the camera tilt (`PlatePerspective`). With a phone on
the floor a plate grows and shrinks by a quarter during a squat; a single scale would be
wrong by that much.

When the plate leaves the picture, the reps it missed are measured from the body instead and
flagged in `AnalysisResult.warnings`. Each rep still has exactly one source, because the two
points have different baselines and switching mid-rep invents a velocity.

### Why two phases

`ScaleCalibration` cannot be final until enough frames have been seen (plate
stability, or a frame with head *and* feet visible), but every stored sample needs it
in metres. So the run collects per-frame evidence first and measures afterwards. An
online estimate would put a discontinuity into the position series and corrupt the
exact derivative the app exists to compute.

### Failure philosophy

Three outcomes are kept distinct because the UI must not conflate them:

| Outcome | Meaning | UI |
|---|---|---|
| `AnalysisFailed` | unreadable clip, or no scale could be established | actionable message, retry |
| `AnalysisCompleted` | ran fine, this clip contains no repetition | "no reps found" + hint |
| `AnalysisSucceeded` (0 reps) | measured, nothing to report | results with warnings |

Nothing is ever reported as `0.00 m/s` — a zero is indistinguishable from "could
not measure", and the second is always the truth in that situation.

### Set finder: find the set, cut the setup

`SetFinderController` (`setFinderProvider`) is a feature of its own. It runs from three
places:

* **"Find set" on the player** (`SetFinderCard`): searches, trims, and shows what was cut,
  with save to gallery, adjust and undo. No analysis is started.
* **"Find the set for me" on the trim screen**: searches without saving and moves the
  handles to the set; the athlete saves the trim.
* **"Analyse reps" with auto-trim on** and an untrimmed clip: the analysis calls the same
  search first (`quiet`, so the player does not show it twice), then waits
  (`AnalysisTrimReady`).

```mermaid
flowchart LR
  A[Find set / Analyse reps] --> C[Quick pass over the whole recording, 7.5 fps]
  C --> G[Group reps by gap, keep the largest group]
  G --> P[Drop setup at either end]
  P --> E[Last still moment before the first descent − 0.8 s .. first lockout of the last rep + 0.8 s]
  E --> T[Trim stored]
  T -->|Save trimmed video| F[Copy in the phone's gallery]
  T -->|Adjust / Undo| E2[Athlete's window]
  T -->|Analyse reps| Z[Full analysis, reusing the quick pass]
```

* **The quick pass is the same pipeline at a quarter of the frame rate** (every 4th frame
  of a 30 fps video, `MediaProcessing.repScanFrameRate`). On the eight example clips it
  finds the same reps as the 30 fps analysis with the set edges within 0.4 s; at 6 fps it
  already missed a mid-set rep. Following the body alone would be cheaper, but it found
  nothing or the wrong moment on both bench clips, and the plate alone loses 153755, where
  the plate leaves the picture.
* **It searches the whole recording**, whatever the current trim, so a trim that was too
  tight can be corrected.
* **Setup is not a rep** (`SetWindowDetector.fromScan`). At either end of the set a
  movement is dropped when, for a lift that starts with the descent, it is a rise with no
  descent before it while the other reps do have one (climbing onto the dip bars), or when
  its travel is below 0.45× or above 2.2× the other reps' median (an unrack, a re-rack).
  A grinding last rep with less travel stays. Movement filmed while the phone moved is
  kept: an athlete may steady the phone mid-set, and on 153755 that is two real reps.
* **The edges come from the bar, not from the rep's bookkeeping.** The segmenter may put a
  rep's start back at the last time the bar moved before a long wait; the window instead
  starts at the last sample still near the top before the descent, and ends at the first
  sample back at the top, so waiting, chalking and walking away are cut. The 0.8 s on
  either side (`setLeadIn`, `setLeadOut`) lets the analysis see the bar still, plus one
  frame of the quick pass.
* **The analysis never moves the window.** Rep offsets are relative to it, so they are right
  from the start.
* **The analysis reuses what the quick pass saw** (`SetFinderController.takeEvidence`,
  once). The cut is moved back onto a frame of the quick pass, so every 4th frame of the
  analysis is one the quick pass already looked at. Its pose and plate candidates come from
  `FrameEvidenceCache` instead of the pose model and the rim search. Frames are matched by a
  hash of their pixels, not by time, so a frame is only reused when it is the same picture.

### Frame extraction

One FFmpeg run per pass writes two files per frame: a JPEG for the pose model (short edge
at most 480 px, `MediaProcessing.maxAnalysisShortEdgePx`) and a grayscale PGM at the rim
search's size (288 px), so the plate search no longer decodes JPEGs in Dart. FFmpeg seeks
before decoding (`-ss` and `-t` on the input), so a window late in a long clip does not
decode everything before it. Frames are handed to the analysis while FFmpeg is still
writing: a frame is complete once the next one has been started or FFmpeg has finished.

The pose model crops the athlete and scales the crop to 256 px whatever it is given; on the
example clips, joints found at 480 px moved no more than re-encoding the same 720 px frame
moves them, and the depth verdicts were the same.

### Saving the trimmed video

`SaveTrimmedVideoController` → `VideoTrimmingService` (FFmpeg, to a temporary file) →
`VideoGalleryService` (`gal`) → temporary file deleted. The stored clip is not touched.

The streams are copied, not re-encoded: fast, lossless, and rotation is kept. A copy can only
start on a keyframe, so it may begin up to about a second early, never late. If that would be
more than `TrimmingLimits.maximumCopyOverrun`, or the copy fails, the clip is re-encoded and
starts exactly on the window.

### Depth judgement and storage

Depth is a property of the **bottom position** (or of lockout, for
`DepthRule.fullLockout`), measured between two landmarks in a single frame — it is
independent of the velocity tracking, which is why a clip can honestly report
"0.62 m/s, depth unclear".

| Movement | Rule | Measurement |
|---|---|---|
| Squat | `hipCreaseBelowKnee` | visible hip vs visible knee |
| Dip | `upperArmBelowElbow` | visible shoulder vs visible elbow, threshold set by `DipDepthStandard` |

`RepJudge` looks at every frame around the bottom, not at one, and takes the deepest
position that held for a few frames. Passing needs that to be seen once; failing needs most
of the bottom to have been seen, and a skeleton that did not jump. Results within
`DepthTolerances.uncertaintyMeters` below the line are "too close to call".

Which frames count:

* **Plate in front of the joints, or a limb stretched or shrunk** (forearm, shin): dropped.
  A model that loses the athlete squeezes the skeleton into what is left visible.
* **The judged bone looks short** (upper arm, thigh). At the bottom of a deep, forward-leaning
  dip the upper arm hides the shoulder and the model draws it on the arm, next to the elbow.
  That pulls the margin towards zero: it can hide depth, not invent it. Such a frame can
  prove a pass, never a fail.
* **Rebuilt joint.** For those frames the shoulder is also put back where the bones say it
  must be: one upper arm from the elbow and one torso from the hip (for a squat, the hip from
  the knee and the shoulder). On 2,300 dip frames where the shoulder was clearly seen, the
  rebuilt one landed within about 3 cm of it with no bias, so a rebuilt joint gets no
  tolerance in the athlete's favour: it must be level with the elbow or below it.
* **Jumps.** A joint that leaps by more than a fast descent can move ends a run of frames,
  and a short run with a jump at both ends is dropped as a guess. The frames around it still
  count.

On the example clips (five sets of recorded poses: three BlazePose models, and the same
frames re-encoded and at 480 px), 17 of 65 judgements were unclear before these rules and 5
after; four of those are the squat whose hips the rack hides. None was failed.

Two more rules are judged per rep (`LiftCheck`): **lockout** (elbow angle for dips and
muscle-ups, return to the starting height for squat and bench) and **no downward movement**
during the ascent (only when the plate was tracked). `Rep.verdict` fails if any rule failed
and passes only if every rule was seen and met.

Verdicts have **three** states. `inconclusive` is amber, never green: green would
credit a rep that was never judged, red would fail one that may have been legal.

The verdict is copied onto every `Rep` by `SaveAnalysisAsSet`, which is what makes it
permanent. A depth judgement the athlete cannot look at next week is not a judgement,
and storing only a set-level aggregate would make "which rep was high?" unanswerable.

Because the upper arm runs from shoulder to elbow, "shoulder level with the elbow"
*is* "upper arm horizontal" — so both competition standards are thresholds on one
measured margin rather than two detectors.

### The computer-vision seams

Still interfaces, so a better model is a provider change rather than a refactor:

```dart
abstract interface class VideoFrameSource {
  Stream<VideoFrame> frames(VideoClip clip, VideoSamplingPlan plan);
}

abstract interface class AnalysisPipeline {
  Stream<AnalysisProgress> analyse(AnalysisRequest request);
}

abstract interface class PoseEstimator {
  Future<PoseFrame?> detect(VideoFrame frame);
}

abstract interface class PlateDetector {
  Future<PlateDetection?> detect(VideoFrame frame);
}

abstract interface class RepSegmenter {
  List<RepSegment> segment(SignalRun run, {required double minimumAmplitudeMeters});
}
```

Design notes:

* `Stream` (single-subscription, self-closing) so a consumer can apply backpressure by pausing, and so cancelling the subscription stops the decoder — a 60-second 60 fps clip is ~3600 frames and must not keep running after the screen is gone.
* `VideoFrame.timestamp` is the only clock analysis may use. Frame indices are not a clock: variable-frame-rate captures and dropped frames make `index / fps` wrong enough to corrupt velocity.
* `JointNames` is our own vocabulary, not ML Kit's/MediaPipe's enums: swapping the backend must not ripple into analysis code.
* `Unavailable*` implementations fail loudly with a typed error rather than emitting an empty stream, which would look like "this clip had no reps".

`MockPoseEstimator` still produces a deterministic squat cycle, so providers and
UI remain developable and testable without hardware. Selecting it is a build flag:
`--dart-define=POSE_ENGINE=mock`.

### Rep segmentation

A repetition is detected with **hysteresis**, not a threshold crossing. A direction
change is accepted only once the signal retraces `reversalHysteresisFraction` of the
current swing. Consequences, which are what "robust" means here:

* keypoint jitter below the band is invisible;
* a slow grind stays one continuous phase;
* the recorded turnaround is the true extreme, because it is tracked continuously
  rather than inferred from a crossing.

A minimum separation between turnarounds is enforced *inside* the state machine so
the up/down alternation invariant can never break — which is what lets peaks and
valleys be paired without extra validation.

A reversal smaller than `interruptionFraction` of the movement it sits in is merged back:
a bar that sinks during a grind is one rep with a fault, not two reps.

Velocity is then displacement ÷ time over the concentric phase, without the time spent
standing still; peak velocity is the 95th percentile of the smoothed velocity samples,
because a raw maximum is a single-sample outlier.

## The live referee (`features/live_judge`)

A separate function from recording and analysis: the camera watches the lift and the phone
calls it out loud, as a referee would. Nothing it does goes into the rep analysis.

```
camera frame (NV21 / BGRA, 720p30)
  └─ newest frame when free, at most ~15/s ── others dropped
       ├─ ML Kit pose, stream mode ─────────────┐
       └─ rim search in an isolate (bar lifts) ─┤→ LivePlateTracker
                                                 ↓
                         LiveReferee.observe(pose, plate) → JudgeCall[]
                                                 ↓
                 text to speech · on-screen call · JudgeLog (the VAR)
```

* **`LiveReferee`** is pure Dart, fed one frame at a time, so it is tested with synthetic
  athletes and replayed on the example clips (`tool/live_judge_replay.dart`). It calls the
  same at 8, 10 and 15 frames a second.
* **Commands.** Dips and pull-ups follow ISF streetlifting: *Start!* once still in the
  start position, *Finish!* once still at the end; for a set (*Reps*), the count at each
  lockout, a fault repeating the previous count (*"Two! Angle!"*). Squat and bench use the
  powerlifting commands (*Squat!/Rack!*, *Start!/Press!/Rack!*). The muscle-up, not an ISF
  lift, is judged like a pull-up that must finish locked out above the bar.
* **Units.** Coordinates are pixels over the frame's long side on both axes, so angles are
  true. Distances are in *rulers*: the torso, or the plate's diameter on bar lifts.
* **Depth from the raw pose, travel from a smoothed one.** Smoothing helps decide when the
  athlete is still, but would average a single bottom frame away; depth needs no smoothing,
  only a guard against a skeleton that jumped.
* **The plate leads bar lifts.** A lying athlete's pose is unreliable and the rack hides the
  squatter's hips, so bench and squat follow the plate (the same rim search as offline) and
  bench drops the arm checks while the plate is tracked.
* **Set plan: pause, tempo, reps.** A planned pause starts when the athlete is still at
  the turning point (bottom, or top of a pull-up) and ends with the command: *Press!* on the
  bench, *Up!* on squat and dip, *Down!* on the pull-up. Moving first is *Pause!*. A
  lowering tempo is checked with 0.5 s of slack (*Tempo!*), and a rep target ends the set
  with *Rack!* or *Finish!*. Every judged rep carries its measured down, pause and up times.
  They are shown live and kept in the VAR. Stillness is measured against the set's fixed
  ruler, not each frame's torso, which wobbles as the hips move, and a rep is dated from
  when the athlete left the start, not from when the movement crossed the threshold. On the
  example dips the times land within about 0.1 s of a frame-by-frame reading. The
  competition bench's *Press!* is the same mechanism with a hold of 0.4 s.
* **Jitter makes no rep.** A movement that missed the target and was either short or quick
  is ignored, not judged.
* **VAR.** With it on, the camera records while judging and the calls are timed from the
  recording's start, so the clip player's VAR panel seeks to each call. Deleting the clip
  deletes its calls.
* **Camera.** The record screen's controller opens a lighter profile (720p at 30 fps) for
  the referee: every streamed frame is copied into Dart, and 1080p60 would mostly be dropped.

## The analysis layer: profiles, RPE and export

The tracking pipeline answers *what did the bar do*. The analysis layer answers *what
does that mean* — and its governing constraint is that a number an athlete will act on
tomorrow must never look more certain than it is.

### Load-velocity profiles

For loads above roughly 55% 1RM, mean concentric velocity falls linearly with load. Fit
that line through the athlete's own sets and two things follow:

```text
  velocity = intercept + slope × load          (slope < 0)
  predicted 1RM = (MVT − intercept) / slope    (MVT = the movement's 1RM velocity)
```

`LoadVelocityProfile.fit` is deliberately suspicious of its own input, because every
failure mode below produces a *plausible* line rather than an error:

| Attack on the fit | Defence |
|---|---|
| Two points — a line, but no way to judge it | `ProfileLimits.minimumPoints = 3` |
| Three sets at the same weight — undefined slope | `minimumDistinctLoads = 2` |
| Loads 2.5 kg apart — slope is noise | `minimumLoadSpreadFraction = 0.10` |
| Warm-ups flattening the slope | loads below 55% of the best are excluded |
| Repeated sets outvoting distinct ones | loads are averaged before fitting |
| Velocity rising with load (bad data) | the fit is refused, not reported |
| A shallow slope extrapolating to a 2× 1RM | clamped to `[1.0, 1.6] × heaviest` |

The result carries its own `rSquared`, point count and `ProfileQuality`, and callers must
pass through `quality.canEstimate` before treating the output as a prescription. An
insufficient fit is still *stored* so the UI can say "2 of 3 sets logged" instead of
starting from nothing.

Profiles are rebuilt from history rather than accumulated, so deleting or editing one bad
set heals the line. That is the whole point: the commonest reason a profile is wrong is
one mis-logged set.

### RPE

RPE answers "how many more reps could I have done?", and two independent things limit
that, so the model uses both:

```text
  rir = repsToFailure(%1RM) − repsPerformed − velocityLossPenalty
  rpe = 10 − rir
```

* **%1RM** comes from the athlete's profile — where the set *started*.
* **Velocity loss** says how much was given away — how *fatigued* it got.

Using only the first misses grinders; only the second cannot tell a set of 2 at 95% from
a set of 2 at 70%. The velocity-loss penalty is converted through the local gradient of
the rep-max table, so 30% loss counts for more at 80% 1RM than at 60%, where reps are
cheaper.

Without a profile the model falls back to velocity loss alone and *says so*, with
`RpeSource.velocityLossOnly` and confidence at exactly
`RpeModelConstants.velocityLossOnlyConfidence`. `RpeEstimate.isReliable` is defined as
**strictly greater** than that value, so a loss-only estimate can never present itself as
reliable.

```mermaid
flowchart LR
  A[Metrics + rep count + load] --> B{Manual RPE?}
  B -->|yes| C[source = manual, confidence 1.0]
  B -->|no| D{Usable profile?}
  D -->|yes| E[%1RM from fit<br/>RIR from rep-max table<br/>minus velocity-loss penalty]
  D -->|no| F{fresh, with velocity loss}
  F -->|yes| G[velocity-loss-only, 0.40 confidence]
  F -->|no| H[placeholder guess, 0.10 confidence]
```

**Estimates are never written into `LiftSet.rpe`.** That field is the athlete's own
rating and the UI marks it as such. Estimates are computed live from the current profile,
which means a rebuilt profile immediately improves every past set instead of leaving
stale numbers frozen in history.

### Export

CSV generation is pure Dart with no Flutter or path dependency, so it is unit-testable in
isolation. It follows RFC 4180 (commas, quotes and newlines in athlete notes are the
common case), uses CRLF and ISO-8601 timestamps, and prefixes a UTF-8 BOM — without the
BOM, Excel opens the file in the system code page and mangles accented exercise names.

Video overlay export is the one place a re-encode is unavoidable: burning a trail changes
every frame. Each path point becomes a `drawbox` guarded by `enable='gte(t,T)'`, so at
time *t* the visible boxes are exactly the path traced so far — an accumulating trail from
a single filter, with no second input and no compositing pass. `drawline` would be the
obvious choice but is absent from the FFmpeg builds shipped with `ffmpeg-kit-flutter`;
overlapping boxes at full resolution are visually indistinguishable from a stroke once the
box size is derived from the stroke width.

`buildOverlayFilter` is a pure function precisely because it is the part of video export
most likely to break silently — the string can be asserted in a test.

### Auto-trim runs from the controller, not from a widget

Auto-trim used to be triggered by a `ref.listen` inside the results panel, calling an
`autoDispose` notifier. Such a notifier can be torn down before its state is seen, and the
symptom is "auto-trim does nothing". It now runs from `AnalysisController.run`, and
`AutoTrimController` is a plain `NotifierProvider`. `setFinderProvider` is `autoDispose`,
but the analysis controller listens to it from `build`, which keeps it alive between the
search and the analysis that takes its evidence.

### Trimming after the analysis

With auto-trim off, the results offer "Trim to set". That moves `trimStart`, and rep offsets
are measured relative to it, so the result is rebased with
`AnalysisResult.withWindowShiftedBy`, and rebased back on undo. Without that the overlay
highlights the wrong rep. The shift clamps at zero.

The detected window is also published through `detectedSetWindowsProvider`, so the manual
trim screen can offer "use detected set" even when automatic trimming is off.

### One rotation flag, three symptoms

Phones store a portrait recording as a landscape coded frame plus a 90° container flag.
`video_player` applies that flag as a `RotatedBox` but — this is the trap — **does not apply
an aspect ratio**, so the widget is stretched to fill whatever box it is given. Three bugs
had the same root:

* the **player and trim preview** built their box from the *stored* clip ratio, which was
  landscape, so a portrait texture was distorted. `ClipVideoView` now prefers
  `displayAspectRatioOf(controller.value)`, which is rotation-aware and therefore matches
  what will actually be rendered;
* the **analysis geometry** was seeded from `clip.width/height` (coded, landscape) and never
  corrected, so every vertical distance was measured against the wrong aspect;
* the same wrong aspect fed `FrameGeometry`, so a circular plate could fail a circularity
  test.

The geometry now seeds from the rotation-aware display size and is then **always** replaced
by the first decoded frame's real dimensions, because FFmpeg applies the rotation *and* the
scale cap — the frame on disk is the only ground truth about the pixel grid the landmarks
live in.

### Scrubbing seeks single-flight, not debounced

The trim preview used a cancel-and-restart debounce, which fires only once the finger
stops: the video appears frozen for the whole drag. It is now a **throttled single-flight**
seek — at most one `seekTo` in the decoder at a time, one remembered destination, and a
final exact seek on drag end. Intermediate previews are bounded by
`PlaybackLimits.scrubSeekThrottle` so the decoder can keep up.

### The plate is the reference, and the athlete confirms it

Every number in the app is a distance divided by a time, and the distance comes from one
calibration choice. If that choice is wrong, every metric is wrong by the same factor while
still looking plausible — a velocity 15% too high cannot be spotted by eye.

So calibration is now **plate-first**:

1. Per-frame plate detections are collapsed by **radius**, not by position
   (`PlateReferenceBuilder`). A plate on a barbell moves most of the frame height every rep;
   clustering by position would split one plate into a dozen "different" plates. Radius is
   constant for a given physical plate at a given distance.
2. If the resulting reference is usable, it **wins outright** — no confidence contest
   against body-height estimates. A plate is a known physical object; a body estimate also
   depends on a declared height and on the pose model seeing a full body, which a tight
   crop routinely defeats.
3. The athlete sees the **actual frame** the plate was found in — stored as a poster still
   via FFmpeg — with a ring drawn at the detected position, and can confirm, pick a
   different plate diameter, or dismiss it.

Confirming a different diameter does **not** re-run the pipeline. The scale is a single
multiplier, so `AnalysisResult.rescaleToPlateDiameter` re-derives every metre-valued field
(`meanConcentricVelocity`, `peakConcentricVelocity`, `romMeters`, depth margins) by
`newScale / oldScale`. Durations and the velocity-loss ratio are scale-invariant and are
left alone. That makes the correction instant and reversible, which is the only way an
athlete can build trust in a scale they cannot verify by hand.

### Velocity and depth use different evidence

For a weighted dip the two questions are answered from different things:

* **How far did the athlete move?** The load plate. It hangs from a belt, travels with the
  body, and is a physical object found in the image rather than a joint inferred by the
  pose model.
* **Did that count as depth?** The elbow and shoulder landmarks, compared by
  `UpperArmDepthJudge`, because "upper arm parallel to the floor" is a geometry question
  about the arm.

So `AnalysisProfile` for the dip sets `usePlateDetection: true` while the depth rule stays
`upperArmBelowElbow`. `TrackingContext` resolution never feeds the depth judge, which is
why the two can disagree safely — and why the app can report "0.62 m/s, depth unclear"
instead of inventing one from the other.

### Filming guidance as data

`FilmingGuide` holds the per-movement camera angle, framing, required landmarks and tips,
each with a `why`. The record screen, the onboarding flow and the error-recovery copy all
read from it, so they cannot drift apart — and the `why` is what gets followed, where a
bare instruction gets ignored.

## The log query

`LiftSetQuery` is a value object rather than a dozen optional parameters, for one specific
reason: the header reports a *count* and the list reports *rows*, and both must come from
the same `matches()` definition or the header will say "42 sets" while the list shows 51.
Six independent filter controls with ad-hoc parameters is exactly how those two drift.

Two rules are worth stating:

* **Inconclusive is not a failure.** A rep the pipeline could not judge asks the athlete to
  refilm; a rep that was high asks them to squat deeper. Folding the first into the second
  hides sets behind a filter they do not belong in.
* **Only exercises present in history are offered as filter chips.** Offering a chip that
  returns nothing is the commonest way a filter UI feels broken.

## The repository decode cache

`HiveLiftSetRepository` decodes JSON on every read, and the log performs *two* reads per
rebuild (the page plus the filtered count). Caching is invalidated by two independent
signals, because either alone leaves a hole:

* **A write through the repository** bumps a version counter. Saves and deletes do not
  change the row count, so a count check alone would miss them.
* **A change in row count** is detected on each read. That catches `clear()` and any write
  that bypassed the repository — notably "erase local data", which clears boxes directly.

A stale cache would therefore require an in-place edit of an existing row through some
path other than the repository, which does not exist. The invalidation rules are pinned by
tests rather than left as an argument.

## Pre-run setup (`AnalysisSetup`)

The scale decides every number the app reports, so it is now a *request* input rather than
a post-hoc correction. `AnalysisSetup` carries:

* `usePlateReference` — whether plates in shot are the ruler at all;
* `plateDiameterMeters` — 450 mm by default, the diameter of a competition plate;
* `plateRadiusFraction` — set when the athlete confirmed a specific detected plate, which
  also stops the run from choosing a different one;
* `autoTrim` — a per-clip override of the settings screen's standing auto-trim preference.

`AnalysisSetupController` (auto-disposed, one per clip) edits it from the panel shown before
the Analyse button. Correcting after the fact still works, but it means reading a wrong
number first, which is why the choice moved forward.

## One source per rep

A plate centre and a shoulder have different baselines, so a signal never mixes them. The
pipeline builds one signal from the plate and one from the body. Plate reps win; a body rep is
used only where the plate was out of view for a good part of it. If the plate signal holds no
rep at all the body is measured instead, from data already in memory.

## Manually marked plate

`PlateRegion` (normalised centre + short-edge radius) is the athlete pointing at the load.
`AnalysisSetup.plateRegion` carries it, and it changes three things:

* **Track choice.** Only a path that passes through the marked circle, at any moment of the
  clip, is accepted by `PlateTrackBuilder`.
* **Trust.** The marked plate skips the minimum-travel gate, which exists to reject scenery.
* **Plate-only velocity.** The run skips the "plate did not move, measure the body instead" retry, and fails with filming advice
  when the plate is tracked in under `minimumManualPlateCoverage` of the frames. A wrong
  number that looks plausible is the worst outcome available, so a failure is preferred.

The plate diameter is now threaded into every plate calibration
(`_plateCalibration`), including the pre-confirmed radius path, which previously assumed a
450 mm competition plate regardless of what the athlete chose.

## Constants policy

Anything that changes product behaviour lives in `core/constants`:

| File | Contents |
|---|---|
| `app_constants.dart` | naming, page sizes, unit conversion, splash timing |
| `analysis_constants.dart` | velocity-zone thresholds, velocity-loss cut-offs, depth tolerance, inference resolution |
| `media_constants.dart` | capture fps/resolution/bitrate, playback speeds, trim limits, storage layout, analysis sampling |
| `tracking_constants.dart` | plate geometry, body proportions, landmark confidence, smoothing windows, rep-detection thresholds, velocity limits, depth tolerances, overlay style |
| `rpe_constants.dart` | minimum velocity thresholds per lift, load-velocity fit limits, RPE model tuning, rep-max table, CSV formatting, log filter behaviour |
| `storage_keys.dart` | box names and singleton keys |

Algorithms receive these values; they never inline them. Tuning for a coach or an exercise means editing one constant or passing a different config object — not hunting through math.

## Testing strategy

| Layer | Approach |
|---|---|
| Entities / metrics | Pure Dart unit tests, including corrupt-JSON tolerance |
| Trim + sampling math | Pure functions (`VideoClip`, `VideoSamplingPlan`, `MediaPaths`) tested without a filesystem |
| Tracking math | `FrameGeometry`, `ScaleCalibration`, `AmplitudeRepSegmenter`, `RepMetricsCalculator` tested against analytically known signals |
| Plate detection | `CirclePlateDetector.scanImage` runs on synthetic `image` bitmaps; `PlateTrackBuilder` on synthetic candidate lists |
| Pipeline | Fakes for frames/pose/plate; asserts rep counts, velocity bands, depth verdicts and every failure mode |
| Repositories | `InMemoryDatabase` — no plugin bindings, no temp dirs |
| Media use cases | Fakes for `VideoStorage` / `VideoProbeService` / `MediaPickerService`; compensating deletes and ordering asserted |
| Use cases | Real repositories over in-memory storage; assert `Result` variants |
| Widgets | Design-system widgets pumped with `AppTheme.dark()` |

The platform-dependent edges are deliberately thin and behind interfaces
(`VideoProbeService`, `MediaPickerService`, `VideoStorage`, `VideoFrameSource`),
so nothing that requires a camera, a decoder or a plugin channel is reachable from
a unit test.
| Future: pipeline | Frame sequences into a fake `PoseEstimator`, golden velocity traces |

The in-memory store performs deep copies, mirroring Hive's value semantics so tests cannot alias stored documents.
