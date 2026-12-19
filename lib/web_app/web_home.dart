import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:image_picker/image_picker.dart';

import '../core/theme/app_colors.dart';
import '../core/theme/app_spacing.dart';
import '../domain/entities/exercise.dart';
import '../domain/entities/exercise_catalog.dart';
import '../domain/entities/rep.dart';
import '../domain/entities/video_clip.dart';
import '../features/analysis/domain/general_load_velocity.dart';
import '../features/tracking/application/tracking_providers.dart';
import '../features/tracking/data/pipeline/local_analysis_pipeline.dart';
import '../features/tracking/domain/analysis/analysis_pipeline.dart';
import '../features/tracking/domain/analysis/analysis_result.dart';
import '../features/tracking/presentation/analysis/rep_key_frames_row.dart';
import '../features/tracking/presentation/analysis/rep_verdict_strip.dart';
import 'web_services.dart';

/// The web app: pick a video of a set, have it judged and measured.
///
/// One screen, for friends checking a heavy attempt on their phone: the lift, the
/// weight, the video. Everything runs in the browser; the video is never uploaded.
class WebHome extends StatefulWidget {
  const WebHome({super.key});

  @override
  State<WebHome> createState() => _WebHomeState();
}

class _WebHomeState extends State<WebHome> {
  static final List<Exercise> _lifts = <Exercise>[
    for (final id in const <String>[
      'barbell-back-squat',
      'barbell-bench-press',
      'barbell-deadlift',
      'streetlifting-weighted-dip',
      'streetlifting-weighted-pull-up',
      'streetlifting-muscle-up',
    ])
      ExerciseCatalog.defaults.firstWhere((exercise) => exercise.id == id),
  ];

  Exercise _lift = _lifts.first;
  final TextEditingController _load = TextEditingController();
  final TextEditingController _height = TextEditingController(text: '175');

  WebVideoSession? _session;
  String? _videoName;
  VideoClip? _clip;
  bool _opening = false;

  StreamSubscription<AnalysisProgress>? _run;
  bool _running = false;
  double? _progress;
  AnalysisResult? _result;
  Rep? _selected;
  String? _error;

  @override
  void dispose() {
    _run?.cancel();
    _load.dispose();
    _height.dispose();
    super.dispose();
  }

  Future<void> _pickVideo() async {
    final file = await ImagePicker().pickVideo(source: ImageSource.gallery);
    if (file == null) return;
    setState(() {
      _opening = true;
      _error = null;
      _result = null;
      _selected = null;
    });
    try {
      final session = await WebVideoSession.open(file.path);
      WebVideoSession.current = session;
      setState(() {
        _session = session;
        _videoName = file.name;
        _clip = VideoClip(
          id: 'web-${DateTime.now().microsecondsSinceEpoch}',
          relativePath: session.url,
          recordedAt: DateTime.now(),
          duration: session.duration,
          source: ClipSource.gallery,
          width: session.width,
          height: session.height,
          exerciseId: _lift.id,
        );
      });
    } catch (error) {
      setState(() => _error = '$error');
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  Future<void> _analyse() async {
    final session = _session;
    final clip = _clip;
    if (session == null || clip == null) return;
    await _run?.cancel();
    setState(() {
      _running = true;
      _progress = 0;
      _result = null;
      _selected = null;
      _error = null;
    });
    final bridge = session.bridge;
    final pipeline = LocalAnalysisPipeline(
      frameSource: WebFrameSource(session),
      poseEstimator: WebPoseEstimator(bridge),
      plateDetector: const WebPlateDetector(),
      personSegmenter: WebPersonSegmenter(bridge),
      stillAt: (clip, at) => session.still(at),
      // A browser is slower than the app and a friend can wait: about ten frames a
      // second on a laptop, so this covers a few minutes of video.
      timeout: const Duration(minutes: 15),
    );
    final heightCm = double.tryParse(_height.text.replaceAll(',', '.'));
    _run = pipeline
        .analyse(
          AnalysisRequest(
            clip: clip,
            exercise: _lift,
            athleteHeightMeters: heightCm == null ? null : heightCm / 100,
          ),
        )
        .listen(
          (event) {
            if (!mounted) return;
            switch (event) {
              case AnalysisFrameProcessed(
                :final frameIndex,
                :final totalFrames,
              ):
                setState(
                  () => _progress = totalFrames <= 0
                      ? null
                      : (frameIndex + 1) / totalFrames,
                );
              case AnalysisSucceeded(:final result):
                setState(() {
                  _running = false;
                  _progress = null;
                  _result = result;
                  _selected = result.reps.isEmpty ? null : result.reps.first;
                });
              case AnalysisCompleted():
                setState(() {
                  _running = false;
                  _progress = null;
                  _error =
                      'No rep was found. Film from the side with the whole body '
                      'and the plate in the picture, and trim the video to the set.';
                });
              case AnalysisFailed(:final error):
                setState(() {
                  _running = false;
                  _progress = null;
                  _error = '$error';
                });
            }
          },
          onError: (Object error) {
            if (mounted) {
              setState(() {
                _running = false;
                _progress = null;
                _error = '$error';
              });
            }
          },
        );
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final running = _running;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: ListView(
              padding: const EdgeInsets.all(AppSpacing.screenPadding),
              children: <Widget>[
                Text('LiftJudge', style: text.headlineMedium),
                const SizedBox(height: AppSpacing.xs),
                Text(
                  'Check a lift: depth, lockout, bar speed and an estimated max. '
                  'Your video stays on your phone.',
                  style: text.bodyMedium?.copyWith(
                    color: AppColors.textSecondary,
                  ),
                ),
                const SizedBox(height: AppSpacing.xl),
                _Section(
                  title: 'Lift',
                  child: Wrap(
                    spacing: AppSpacing.sm,
                    runSpacing: AppSpacing.sm,
                    children: <Widget>[
                      for (final lift in _lifts)
                        ChoiceChip(
                          label: Text(lift.name),
                          selected: lift == _lift,
                          onSelected: (_) => setState(() {
                            _lift = lift;
                            _result = null;
                          }),
                        ),
                    ],
                  ),
                ),
                _Section(
                  title: 'You',
                  child: Row(
                    children: <Widget>[
                      Expanded(
                        child: _NumberField(
                          controller: _load,
                          label:
                              _lift.movement == MovementPattern.squat ||
                                  _lift.movement ==
                                      MovementPattern.benchPress ||
                                  _lift.movement == MovementPattern.deadlift
                              ? 'Bar weight (kg)'
                              : 'Added weight (kg)',
                        ),
                      ),
                      const SizedBox(width: AppSpacing.md),
                      Expanded(
                        child: _NumberField(
                          controller: _height,
                          label: 'Your height (cm)',
                        ),
                      ),
                    ],
                  ),
                ),
                _Section(
                  title: 'Video',
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      Text(
                        'Film from the side, at hip height, the whole body and a '
                        'plate in the picture. Trim it to the set in Photos first.',
                        style: text.bodySmall?.copyWith(
                          color: AppColors.textMuted,
                        ),
                      ),
                      const SizedBox(height: AppSpacing.md),
                      OutlinedButton.icon(
                        onPressed: _opening || running ? null : _pickVideo,
                        icon: const Icon(Icons.video_library_outlined),
                        label: Text(
                          _opening
                              ? 'Opening…'
                              : _videoName == null
                              ? 'Choose a video'
                              : 'Video: $_videoName',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(height: AppSpacing.sm),
                      FilledButton(
                        onPressed: _session == null || running
                            ? null
                            : _analyse,
                        child: Text(running ? 'Analysing…' : 'Analyse'),
                      ),
                      if (_progress != null) ...<Widget>[
                        const SizedBox(height: AppSpacing.md),
                        LinearProgressIndicator(value: _progress),
                        const SizedBox(height: AppSpacing.xs),
                        Text(
                          'Keep this page open. Each second of video takes a '
                          'few seconds to check.',
                          style: text.bodySmall?.copyWith(
                            color: AppColors.textMuted,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                if (_error case final error?)
                  Padding(
                    padding: const EdgeInsets.only(bottom: AppSpacing.lg),
                    child: Text(
                      error,
                      style: text.bodyMedium?.copyWith(color: AppColors.danger),
                    ),
                  ),
                if (_result case final result?) ..._results(result, text),
              ],
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _results(AnalysisResult result, TextTheme text) {
    final clip = _clip!;
    final selected = _selected;
    final loadKg = double.tryParse(_load.text.replaceAll(',', '.'));
    return <Widget>[
      Text(
        '${result.reps.length} ${result.reps.length == 1 ? 'rep' : 'reps'}',
        style: text.titleLarge,
      ),
      const SizedBox(height: AppSpacing.md),
      if (result.depthRule != DepthRule.none) ...<Widget>[
        DepthSummaryBadge(reps: result.reps),
        const SizedBox(height: AppSpacing.md),
      ],
      RepVerdictStrip(
        reps: result.reps,
        activeRepIndex: selected?.index,
        onRepTap: (rep) => setState(() => _selected = rep),
      ),
      if (selected != null) ...<Widget>[
        const SizedBox(height: AppSpacing.md),
        RepDetailCard(
          rep: selected,
          frames: RepKeyFramesRow(
            clip: clip,
            rep: selected,
            movement: result.profile.movement,
          ),
        ),
      ],
      const SizedBox(height: AppSpacing.lg),
      _OneRepMaxCard(
        movement: result.profile.movement,
        loadKg: loadKg,
        reps: result.reps,
      ),
      const SizedBox(height: AppSpacing.xxl),
    ];
  }
}

/// Estimated 1RM from the fastest rep, where the lift has a published equation.
class _OneRepMaxCard extends StatelessWidget {
  const _OneRepMaxCard({
    required this.movement,
    required this.loadKg,
    required this.reps,
  });

  final MovementPattern movement;
  final double? loadKg;
  final List<Rep> reps;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final fastest = reps.isEmpty
        ? null
        : reps
              .map((rep) => rep.metrics.meanConcentricVelocity)
              .reduce((a, b) => a > b ? a : b);
    final String body;
    String? figure;
    if (!GeneralLoadVelocity.covers(movement)) {
      body =
          'There is no published load–velocity equation for this lift, so no max is '
          'estimated. Bar speed above still shows how hard the set was.';
    } else if (loadKg == null || loadKg! <= 0) {
      body = 'Enter the weight on the bar to estimate your max.';
    } else if (fastest == null) {
      body = 'No rep to estimate from.';
    } else {
      final max = GeneralLoadVelocity.oneRepMax(
        movement: movement,
        loadKg: loadKg!,
        meanVelocity: fastest,
      );
      if (max == null) {
        body =
            'The bar moved too fast to estimate from: the equation covers loads from '
            '40 % of a max up.';
      } else {
        figure = '${max.estimate.round()} kg';
        body =
            'From your fastest rep, ${fastest.toStringAsFixed(2)} m/s with '
            '${_kg(loadKg!)} kg. Likely between ${max.low.round()} and '
            '${max.high.round()} kg: a general equation, so lifters differ from it. '
            'The closer the set is to a max, the closer the estimate.';
      }
    }
    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: AppColors.outline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text('Estimated max', style: text.titleSmall),
          if (figure != null) ...<Widget>[
            const SizedBox(height: AppSpacing.xs),
            Text(figure, style: text.headlineMedium),
          ],
          const SizedBox(height: AppSpacing.xs),
          Text(
            body,
            style: text.bodySmall?.copyWith(color: AppColors.textSecondary),
          ),
        ],
      ),
    );
  }

  static String _kg(double value) => value == value.roundToDouble()
      ? '${value.round()}'
      : value.toStringAsFixed(1);
}

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.xl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            title.toUpperCase(),
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: AppColors.textMuted,
              letterSpacing: 1.2,
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          child,
        ],
      ),
    );
  }
}

class _NumberField extends StatelessWidget {
  const _NumberField({required this.controller, required this.label});

  final TextEditingController controller;
  final String label;

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: controller,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      decoration: InputDecoration(labelText: label),
    );
  }
}

/// Stills for the bottom of each rep, drawn from the open video.
final Override webStillsOverride = clipStillProvider.overrideWith((
  ref,
  key,
) async {
  final session = WebVideoSession.current;
  if (session == null || session.url != key.relativePath) return null;
  return session.still(key.at);
});
