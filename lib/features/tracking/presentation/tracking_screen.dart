import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/constants/analysis_constants.dart';
import '../../../core/di/providers.dart';
import '../../../core/routing/app_routes.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/utils/build_context_extensions.dart';
import '../../../core/widgets/app_button.dart';
import '../../../core/widgets/app_card.dart';
import '../../../core/widgets/app_empty_state.dart';
import '../../../core/widgets/app_error_view.dart';
import '../../../core/widgets/lift_app_bar.dart';
import '../../../core/widgets/metric_tile.dart';
import '../../../core/widgets/section_header.dart';
import '../../../domain/entities/exercise.dart';
import '../application/clip_import_controller.dart';
import '../application/tracking_providers.dart';
import 'library/clip_library_section.dart';

/// The camera hub: pick the movement, film the set, review the last clips.
///
/// Everything the athlete needs between sets is on this one screen and reachable
/// with a thumb. Analysis lives on its own tab because it is a *between sessions*
/// activity, not a between sets one.
class TrackingScreen extends ConsumerWidget {
  const TrackingScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final exercises = ref.watch(exercisesProvider);
    final settings = ref.watch(appSettingsProvider).value;
    final engine = ref.watch(poseEstimatorProvider);
    final isImporting = ref.watch(clipImportControllerProvider);

    return Scaffold(
      appBar: const LiftAppBar(title: 'Track'),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.screenPadding,
          0,
          AppSpacing.screenPadding,
          AppSpacing.xxxl,
        ),
        children: <Widget>[
          _EngineBanner(
            engineName: engine.name,
            targetFps:
                settings?.effectiveFrameRate ?? TrackingLimits.preferredFrameRate,
          ),
          const SizedBox(height: AppSpacing.xl),
          const SectionHeader(
            title: 'Exercise',
            subtitle: 'Choose the movement you are about to film.',
          ),
          const SizedBox(height: AppSpacing.md),
          exercises.when(
            loading: () => const Padding(
              padding: EdgeInsets.symmetric(vertical: AppSpacing.xxl),
              child: Center(child: CircularProgressIndicator()),
            ),
            error: (error, stackTrace) => AppErrorView(
              error: error,
              onRetry: () => ref.invalidate(exercisesProvider),
            ),
            data: (items) => _ExercisePicker(exercises: items),
          ),
          const SizedBox(height: AppSpacing.xl),
          const SectionHeader(
            title: 'Capture',
            subtitle: 'Film from the side, whole body in frame.',
          ),
          const SizedBox(height: AppSpacing.md),
          AppButton(
            label: 'Record set',
            icon: Icons.fiber_manual_record_rounded,
            onPressed: () => context.push(AppRoutes.record),
          ),
          const SizedBox(height: AppSpacing.sm),
          AppButton(
            label: 'Live referee',
            icon: Icons.record_voice_over_rounded,
            tone: AppButtonTone.outline,
            onPressed: () => context.push(AppRoutes.liveJudge),
          ),
          const SizedBox(height: AppSpacing.sm),
          AppButton(
            label: isImporting ? 'Importing…' : 'Import from gallery',
            icon: Icons.photo_library_rounded,
            tone: AppButtonTone.outline,
            isLoading: isImporting,
            onPressed: isImporting
                ? null
                : () => _importFromGallery(context, ref),
          ),
          const SizedBox(height: AppSpacing.xl),
          SectionHeader(
            title: 'Recent clips',
            subtitle: 'Stored on this device. Tap to review in slow motion.',
            trailing: TextButton(
              onPressed: isImporting
                  ? null
                  : () => _importFromGallery(context, ref),
              child: const Text('Import'),
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          ClipLibrarySection(
            onImport: isImporting ? null : () => _importFromGallery(context, ref),
          ),
          const SizedBox(height: AppSpacing.xl),
          const SectionHeader(
            title: 'Rep metrics',
            subtitle: 'Computed on device once pose analysis is enabled.',
          ),
          const SizedBox(height: AppSpacing.md),
          const _MetricsPreview(),
        ],
      ),
    );
  }

  Future<void> _importFromGallery(BuildContext context, WidgetRef ref) async {
    final outcome = await ref
        .read(clipImportControllerProvider.notifier)
        .importFromGallery(exerciseId: ref.read(selectedExerciseIdProvider));

    if (!context.mounted) {
      return;
    }

    switch (outcome) {
      case ClipImportCancelled():
        // The athlete backed out of the picker; saying anything would be noise.
        break;
      case ClipImportSucceeded(:final clip):
        context.showSnack('Imported ${clip.resolutionLabel} clip.');
        context.push(AppRoutes.clipDetailPath(clip.id));
      case ClipImportFailed(:final failure):
        context.showSnack(failure.userMessage);
    }
  }
}

class _EngineBanner extends StatelessWidget {
  const _EngineBanner({required this.engineName, required this.targetFps});

  final String engineName;
  final int targetFps;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;

    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: AppSpacing.sm,
      ),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.pill),
        border: Border.all(color: AppColors.outlineSoft),
      ),
      child: Row(
        children: <Widget>[
          Container(
            height: 8,
            width: 8,
            decoration: const BoxDecoration(
              color: AppColors.teal,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Text(
              '$engineName · ${targetFps}fps target',
              style: textTheme.labelMedium,
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.sm,
              vertical: 3,
            ),
            decoration: BoxDecoration(
              color: AppColors.violet.withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(AppRadius.pill),
            ),
            child: Text(
              'Offline',
              style: textTheme.labelSmall?.copyWith(color: AppColors.violet),
            ),
          ),
        ],
      ),
    );
  }
}

class _ExercisePicker extends ConsumerWidget {
  const _ExercisePicker({required this.exercises});

  final List<Exercise> exercises;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (exercises.isEmpty) {
      return const AppEmptyState(
        icon: Icons.fitness_center_rounded,
        title: 'No exercises available',
        message: 'The built-in catalog could not be loaded. Reopen the app to '
            're-seed it.',
        compact: true,
      );
    }

    final selectedId = ref.watch(selectedExerciseIdProvider);
    final selected = exercises.firstWhere(
      (exercise) => exercise.id == selectedId,
      orElse: () => exercises.first,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Wrap(
          spacing: AppSpacing.sm,
          runSpacing: AppSpacing.sm,
          children: <Widget>[
            for (final exercise in exercises)
              ChoiceChip(
                label: Text(exercise.name),
                selected: exercise.id == selected.id,
                showCheckmark: false,
                backgroundColor: AppColors.surface,
                selectedColor: AppColors.lime.withValues(alpha: 0.18),
                side: BorderSide(
                  color: exercise.id == selected.id
                      ? AppColors.lime
                      : AppColors.outlineSoft,
                ),
                shape: const StadiumBorder(),
                labelStyle: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: exercise.id == selected.id
                      ? AppColors.lime
                      : AppColors.textSecondary,
                ),
                onSelected: (_) => ref
                    .read(selectedExerciseIdProvider.notifier)
                    .select(exercise.id),
              ),
          ],
        ),
        const SizedBox(height: AppSpacing.lg),
        _SelectedExerciseCard(exercise: selected),
      ],
    );
  }
}

class _SelectedExerciseCard extends StatelessWidget {
  const _SelectedExerciseCard({required this.exercise});

  final Exercise exercise;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                height: 42,
                width: 42,
                decoration: BoxDecoration(
                  color: AppColors.lime.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(AppRadius.sm),
                ),
                child: Icon(
                  exercise.isStreetlifting
                      ? Icons.sports_gymnastics_rounded
                      : Icons.fitness_center_rounded,
                  color: AppColors.lime,
                  size: 22,
                ),
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(exercise.name, style: textTheme.titleMedium),
                    const SizedBox(height: AppSpacing.xxs),
                    Text(
                      exercise.isStreetlifting
                          ? 'Streetlifting'
                          : 'Powerlifting',
                      style: textTheme.labelSmall,
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.lg),
          _DetailRow(label: 'Movement', value: exercise.movementLabel),
          _DetailRow(label: 'Load', value: exercise.loadingModeLabel),
          _DetailRow(label: 'Depth rule', value: exercise.depthRuleLabel),
          if (exercise.expectedRomMeters != null)
            _DetailRow(
              label: 'Expected ROM',
              value: '${exercise.expectedRomMeters!.toStringAsFixed(2)} m',
            ),
        ],
      ),
    );
  }
}

class _DetailRow extends StatelessWidget {
  const _DetailRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;

    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.sm),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Expanded(
            child: Text(label, style: textTheme.bodySmall),
          ),
          const SizedBox(width: AppSpacing.md),
          Text(
            value,
            textAlign: TextAlign.right,
            style: textTheme.titleSmall?.copyWith(
              color: AppColors.textSecondary,
            ),
          ),
        ],
      ),
    );
  }
}

class _MetricsPreview extends StatelessWidget {
  const _MetricsPreview();

  @override
  Widget build(BuildContext context) {
    return Column(
      children: <Widget>[
        const Row(
          children: <Widget>[
            Expanded(
              child: MetricTile(
                label: 'Mean velocity',
                value: '—',
                unit: 'm/s',
                icon: Icons.speed_rounded,
                isDimmed: true,
              ),
            ),
            SizedBox(width: AppSpacing.md),
            Expanded(
              child: MetricTile(
                label: 'Peak velocity',
                value: '—',
                unit: 'm/s',
                icon: Icons.bolt_rounded,
                isDimmed: true,
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.md),
        Row(
          children: <Widget>[
            Expanded(
              child: MetricTile(
                label: 'Range of motion',
                value: '—',
                unit: 'm',
                icon: Icons.straighten_rounded,
                isDimmed: true,
              ),
            ),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: MetricTile(
                label: 'Velocity loss',
                value: '—',
                unit: '%',
                icon: Icons.trending_down_rounded,
                isDimmed: true,
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.sm),
        Text(
          'Recording, import, playback and trimming work today. Pose analysis '
          'is the next phase and plugs into the same clips.',
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.labelSmall,
        ),
      ],
    );
  }
}
