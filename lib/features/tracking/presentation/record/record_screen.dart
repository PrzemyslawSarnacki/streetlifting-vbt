import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/routing/app_routes.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/utils/formatters.dart';
import '../../../../core/widgets/app_button.dart';
import '../../../../core/widgets/app_error_view.dart';
import '../../../../domain/entities/exercise.dart';
import '../../application/capture_state.dart';
import '../../application/clip_import_controller.dart';
import '../../application/tracking_providers.dart';
import 'camera_guidelines_overlay.dart';
import 'filming_tips_sheet.dart';
import 'record_button.dart';

/// Full-screen capture experience.
///
/// Designed for the actual gym loop: prop the phone, pick the movement, film the
/// set, watch it back, film the next set. That is why
///
/// * it is full-bleed with no bottom navigation and no scroll: nothing is
///   competing with the preview;
/// * the one primary control is an 88 dp record button reachable by thumb;
/// * chrome collapses while recording, so the athlete sees their lift and not
///   a settings panel;
/// * returning from the player lands back here, already warm, so set two costs
///   one tap.
class RecordScreen extends ConsumerStatefulWidget {
  const RecordScreen({super.key});

  @override
  ConsumerState<RecordScreen> createState() => _RecordScreenState();
}

class _RecordScreenState extends ConsumerState<RecordScreen> {
  GuidelineStyle _guidelines = GuidelineStyle.fullBody;

  @override
  void initState() {
    super.initState();
    // Opening the camera is platform work; doing it here (rather than in the
    // provider's build) keeps it out of the widget-build phase.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      ref.read(cameraCaptureControllerProvider.notifier).initialise();
    });
  }

  @override
  Widget build(BuildContext context) {
    // React to a finished import exactly once: navigate, then tell the
    // controller the clip has been seen so the preview returns for the next set.
    ref.listen<CaptureStatus>(cameraCaptureControllerProvider, (previous, next) {
      if (next is CaptureSaved) {
        final clip = next.clip;
        ref.read(cameraCaptureControllerProvider.notifier).acknowledgeSaved();
        context.pushReplacement(AppRoutes.clipDetailPath(clip.id));
      }
    });

    final status = ref.watch(cameraCaptureControllerProvider);

    return Scaffold(
      backgroundColor: Colors.black,
      body: switch (status) {
        CaptureInitialising() => const _CameraLoading(),
        CaptureFailed(:final error) => _CameraFailure(
          error: error,
          onRetry: () =>
              ref.read(cameraCaptureControllerProvider.notifier).retry(),
        ),
        CaptureReady() => _livePreview(status, isRecording: false),
        CaptureRecording() => _livePreview(status, isRecording: true),
        CaptureSaving(:final elapsed) => _SavingOverlay(elapsed: elapsed),
        CaptureSaved() => const _CameraLoading(),
      },
    );
  }

  /// Opens the filming guide for the currently selected lift.
  ///
  /// Falls back to the generic squat guide when nothing is selected, because the squat
  /// guidance (side-on, full body, low camera) is the safe default for any lift.
  void _showTips(BuildContext context) {
    final exerciseId = ref.read(selectedExerciseIdProvider);
    final exercise = ref
        .watch(exercisesProvider)
        .value
        ?.where((item) => item.id == exerciseId)
        .firstOrNull;

    showFilmingTips(
      context: context,
      movement: exercise?.movement ?? MovementPattern.squat,
    );
  }

  Widget _livePreview(CaptureStatus status, {required bool isRecording}) {
    final controller = ref
        .read(cameraCaptureControllerProvider.notifier)
        .camera;

    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        if (controller != null)
          _CameraPreviewSurface(controller: controller)
        else
          const ColoredBox(color: Colors.black),

        CameraGuidelinesOverlay(
          style: _guidelines,
          isRecording: isRecording,
        ),

        // Top scrim keeps the controls legible over a bright gym ceiling.
        const _TopScrim(),

        SafeArea(
          child: Column(
            children: <Widget>[
              AnimatedOpacity(
                opacity: isRecording ? 0 : 1,
                duration: const Duration(milliseconds: 200),
                child: IgnorePointer(
                  ignoring: isRecording,
                  child: _TopBar(
                    status: status,
                    guidelines: _guidelines,
                    onClose: () => context.pop(),
                    onCycleGuidelines: () {
                      setState(() => _guidelines = _guidelines.next);
                    },
                    onToggleFlash: () => ref
                        .read(cameraCaptureControllerProvider.notifier)
                        .toggleFlash(),
                    onSwitchLens: () => ref
                        .read(cameraCaptureControllerProvider.notifier)
                        .switchLens(),
                    onShowTips: () => _showTips(context),
                  ),
                ),
              ),
              const Spacer(),
              _CaptureFooter(
                status: status,
                isRecording: isRecording,
                onRecord: () {
                  final notifier = ref.read(
                    cameraCaptureControllerProvider.notifier,
                  );
                  if (isRecording) {
                    notifier.stopRecording();
                  } else {
                    // A short haptic confirms the press without requiring the
                    // athlete to look at the screen.
                    HapticFeedback.mediumImpact();
                    notifier.startRecording();
                  }
                },
              ),
              const SizedBox(height: AppSpacing.xl),
            ],
          ),
        ),
      ],
    );
  }
}

/// Camera preview that fills the screen without distorting the image.
///
/// `CameraPreview` renders at the sensor's aspect ratio. Letting it size itself
/// letterboxes the preview and, worse, misaligns the guidelines overlay with the
/// real frame. `FittedBox` + `BoxFit.cover` crops instead, which is the correct
/// behaviour for a capture surface.
class _CameraPreviewSurface extends StatelessWidget {
  const _CameraPreviewSurface({required this.controller});

  final CameraController controller;

  @override
  Widget build(BuildContext context) {
    final previewSize = controller.value.previewSize;
    if (previewSize == null) {
      return const ColoredBox(color: Colors.black);
    }

    // `previewSize` is reported in landscape orientation; swap it when the app is
    // portrait so the crop is computed against the real display.
    final isPortrait =
        MediaQuery.orientationOf(context) == Orientation.portrait;
    final width = isPortrait ? previewSize.height : previewSize.width;
    final height = isPortrait ? previewSize.width : previewSize.height;

    return ClipRect(
      child: SizedBox.expand(
        child: FittedBox(
          fit: BoxFit.cover,
          child: SizedBox(
            width: width,
            height: height,
            child: CameraPreview(controller),
          ),
        ),
      ),
    );
  }
}

class _TopScrim extends StatelessWidget {
  const _TopScrim();

  @override
  Widget build(BuildContext context) {
    return const IgnorePointer(
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.center,
            colors: <Color>[Color(0xB3000000), Color(0x00000000)],
          ),
        ),
      ),
    );
  }
}

class _TopBar extends StatelessWidget {
  const _TopBar({
    required this.status,
    required this.guidelines,
    required this.onClose,
    required this.onCycleGuidelines,
    required this.onToggleFlash,
    required this.onSwitchLens,
    required this.onShowTips,
  });

  final CaptureStatus status;
  final GuidelineStyle guidelines;
  final VoidCallback onClose;
  final VoidCallback onCycleGuidelines;
  final VoidCallback onToggleFlash;
  final VoidCallback onSwitchLens;
  final VoidCallback onShowTips;

  @override
  Widget build(BuildContext context) {
    final ready = status is CaptureReady ? status as CaptureReady : null;

    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: AppSpacing.sm,
      ),
      child: Row(
        children: <Widget>[
          _RoundIconButton(
            icon: Icons.close_rounded,
            tooltip: 'Close',
            onPressed: onClose,
          ),
          const SizedBox(width: AppSpacing.sm),
          if (ready != null)
            _QualityChip(
              label: ready.qualityLabel,
              isAnalysisGrade: ready.isAnalysisGrade,
            ),
          const Spacer(),
          // Placed first among the actions because it is the only one that prevents a
          // bad measurement rather than compensating for one.
          _RoundIconButton(
            icon: Icons.help_outline_rounded,
            tooltip: 'How to film this lift',
            onPressed: onShowTips,
          ),
          const SizedBox(width: AppSpacing.sm),
          _RoundIconButton(
            icon: guidelines == GuidelineStyle.off
                ? Icons.grid_off_rounded
                : Icons.grid_on_rounded,
            tooltip: 'Guides: ${guidelines.label}',
            onPressed: onCycleGuidelines,
          ),
          if (ready?.hasFlash ?? false) ...<Widget>[
            const SizedBox(width: AppSpacing.sm),
            _RoundIconButton(
              icon: ready!.flashEnabled
                  ? Icons.flashlight_on_rounded
                  : Icons.flashlight_off_rounded,
              tooltip: 'Torch',
              isActive: ready.flashEnabled,
              onPressed: onToggleFlash,
            ),
          ],
          const SizedBox(width: AppSpacing.sm),
          _RoundIconButton(
            icon: Icons.cameraswitch_rounded,
            tooltip: 'Switch camera',
            onPressed: onSwitchLens,
          ),
        ],
      ),
    );
  }
}

class _RoundIconButton extends StatelessWidget {
  const _RoundIconButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.isActive = false,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;
  final bool isActive;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.black.withValues(alpha: 0.45),
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onPressed,
          child: SizedBox(
            height: 44,
            width: 44,
            child: Icon(
              icon,
              size: 21,
              color: isActive ? AppColors.lime : AppColors.textPrimary,
            ),
          ),
        ),
      ),
    );
  }
}

class _QualityChip extends StatelessWidget {
  const _QualityChip({required this.label, required this.isAnalysisGrade});

  final String label;
  final bool isAnalysisGrade;

  @override
  Widget build(BuildContext context) {
    final color = isAnalysisGrade ? AppColors.teal : AppColors.warning;

    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: 6,
      ),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(AppRadius.pill),
        border: Border.all(color: color.withValues(alpha: 0.6)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(
            isAnalysisGrade
                ? Icons.check_circle_rounded
                : Icons.warning_amber_rounded,
            size: 13,
            color: color,
          ),
          const SizedBox(width: 6),
          Text(
            label,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: color,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

class _CaptureFooter extends StatelessWidget {
  const _CaptureFooter({
    required this.status,
    required this.isRecording,
    required this.onRecord,
  });

  final CaptureStatus status;
  final bool isRecording;
  final VoidCallback onRecord;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final recording = status is CaptureRecording ? status as CaptureRecording : null;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        AnimatedSwitcher(
          duration: const Duration(milliseconds: 180),
          child: recording == null
              ? Text(
                  'Side view · full body in frame',
                  key: const ValueKey<String>('hint'),
                  style: textTheme.labelMedium?.copyWith(
                    color: AppColors.textPrimary.withValues(alpha: 0.85),
                    shadows: const <Shadow>[Shadow(blurRadius: 6)],
                  ),
                )
              : _RecordingReadout(recording: recording),
        ),
        const SizedBox(height: AppSpacing.md),
        RecordButton(
          isRecording: isRecording,
          enabled: status is CaptureReady || status is CaptureRecording,
          onPressed: onRecord,
        ),
        const SizedBox(height: AppSpacing.xs),
        SizedBox(
          height: 18,
          child: AnimatedOpacity(
            opacity: isRecording ? 0 : 1,
            duration: const Duration(milliseconds: 180),
            child: Text(
              'Tap to start · tap again to finish and save',
              style: textTheme.labelSmall?.copyWith(
                color: AppColors.textPrimary.withValues(alpha: 0.6),
                shadows: const <Shadow>[Shadow(blurRadius: 6)],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _RecordingReadout extends StatelessWidget {
  const _RecordingReadout({required this.recording});

  final CaptureRecording recording;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;

    return Row(
      key: const ValueKey<String>('recording'),
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Container(
          height: 10,
          width: 10,
          decoration: const BoxDecoration(
            color: AppColors.danger,
            shape: BoxShape.circle,
          ),
        ),
        const SizedBox(width: AppSpacing.sm),
        Text(
          Formatters.clock(recording.elapsed),
          style: textTheme.titleLarge?.copyWith(
            color: AppColors.textPrimary,
            fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
            shadows: const <Shadow>[Shadow(blurRadius: 8)],
          ),
        ),
        if (recording.isApproachingLimit) ...<Widget>[
          const SizedBox(width: AppSpacing.sm),
          Text(
            'finishing soon',
            style: textTheme.labelSmall?.copyWith(color: AppColors.warning),
          ),
        ],
      ],
    );
  }
}

class _CameraLoading extends StatelessWidget {
  const _CameraLoading();

  @override
  Widget build(BuildContext context) {
    return const ColoredBox(
      color: Colors.black,
      child: Center(child: CircularProgressIndicator()),
    );
  }
}

class _SavingOverlay extends StatelessWidget {
  const _SavingOverlay({required this.elapsed});

  final Duration elapsed;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;

    return ColoredBox(
      color: Colors.black,
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const CircularProgressIndicator(),
            const SizedBox(height: AppSpacing.xl),
            Text('Saving clip…', style: textTheme.titleMedium),
            const SizedBox(height: AppSpacing.xs),
            Text(
              '${Formatters.clock(elapsed)} recorded · copied to your library',
              style: textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }
}

class _CameraFailure extends ConsumerWidget {
  const _CameraFailure({required this.error, required this.onRetry});

  final Object error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.screenPadding),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            AppErrorView(error: error, onRetry: onRetry),
            const SizedBox(height: AppSpacing.xl),
            AppButton(
              label: 'Import a video instead',
              icon: Icons.photo_library_rounded,
              tone: AppButtonTone.outline,
              onPressed: () async {
                final outcome = await ref
                    .read(clipImportControllerProvider.notifier)
                    .importFromGallery(
                      exerciseId: ref.read(selectedExerciseIdProvider),
                    );
                if (outcome is! ClipImportSucceeded || !context.mounted) {
                  return;
                }
                context.pushReplacement(
                  AppRoutes.clipDetailPath(outcome.clip.id),
                );
              },
            ),
            const SizedBox(height: AppSpacing.sm),
            TextButton(
              onPressed: () => context.pop(),
              child: const Text('Back'),
            ),
          ],
        ),
      ),
    );
  }
}
