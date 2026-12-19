import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/routing/app_routes.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/utils/build_context_extensions.dart';
import '../../../core/widgets/app_button.dart';
import '../../../core/widgets/app_error_view.dart';
import '../../../core/widgets/lift_app_bar.dart';
import '../../../core/widgets/section_header.dart';
import '../../../domain/entities/exercise.dart';
import '../application/clip_import_controller.dart';
import '../application/tracking_providers.dart';
import 'library/clip_library_section.dart';

/// The training hub: pick the movement, then film it, judge it live or import
/// it, and get back to the last clips.
///
/// Ordered by what you do between sets: the exercise and the three ways in are
/// above the fold, the clips below. Analysis lives on its own tab because it is
/// a between sessions activity, not a between sets one.
class TrackingScreen extends ConsumerWidget {
  const TrackingScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final exercises = ref.watch(exercisesProvider);
    final isImporting = ref.watch(clipImportControllerProvider);

    return Scaffold(
      appBar: const LiftAppBar(title: 'Train'),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.screenPadding,
          AppSpacing.sm,
          AppSpacing.screenPadding,
          AppSpacing.xxxl,
        ),
        children: <Widget>[
          exercises.when(
            loading: () => const SizedBox(height: 72),
            error: (error, stackTrace) => AppErrorView(
              error: error,
              onRetry: () => ref.invalidate(exercisesProvider),
            ),
            data: (items) => _ExerciseField(exercises: items),
          ),
          const SizedBox(height: AppSpacing.lg),
          AppButton(
            label: 'Record set',
            icon: Icons.fiber_manual_record,
            onPressed: () => context.push(AppRoutes.record),
          ),
          const SizedBox(height: AppSpacing.sm),
          Row(
            children: <Widget>[
              Expanded(
                child: AppButton(
                  label: 'Live referee',
                  icon: Icons.record_voice_over_outlined,
                  tone: AppButtonTone.outline,
                  onPressed: () => context.push(AppRoutes.liveJudge),
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: AppButton(
                  label: 'Import',
                  icon: Icons.photo_library_outlined,
                  tone: AppButtonTone.outline,
                  isLoading: isImporting,
                  onPressed: isImporting
                      ? null
                      : () => _importFromGallery(context, ref),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.xxl),
          const SectionHeader(title: 'Recent clips'),
          const SizedBox(height: AppSpacing.xs),
          const ClipLibrarySection(),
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

/// The selected movement as one tappable field; the list opens in a sheet.
///
/// Nine chips on the home screen were the loudest thing on it, for a choice
/// that rarely changes within a session.
class _ExerciseField extends ConsumerWidget {
  const _ExerciseField({required this.exercises});

  final List<Exercise> exercises;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final textTheme = Theme.of(context).textTheme;
    if (exercises.isEmpty) {
      return Text(
        'The exercise list could not be loaded. Reopen the app to restore it.',
        style: textTheme.bodySmall,
      );
    }

    final selectedId = ref.watch(selectedExerciseIdProvider);
    final selected = exercises.firstWhere(
      (exercise) => exercise.id == selectedId,
      orElse: () => exercises.first,
    );

    return Material(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(AppRadius.md),
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadius.md),
        onTap: () => _pick(context, ref, selected),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.lg,
            AppSpacing.md,
            AppSpacing.md,
            AppSpacing.md,
          ),
          child: Row(
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text('Exercise', style: textTheme.labelMedium),
                    const SizedBox(height: AppSpacing.xxs),
                    Text(selected.name, style: textTheme.titleLarge),
                    const SizedBox(height: AppSpacing.xxs),
                    Text(
                      'Depth: ${selected.depthRuleLabel.toLowerCase()}',
                      style: textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              const Icon(
                Icons.unfold_more_rounded,
                color: AppColors.textMuted,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _pick(
    BuildContext context,
    WidgetRef ref,
    Exercise selected,
  ) async {
    final picked = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (context) => _ExerciseSheet(
        exercises: exercises,
        selectedId: selected.id,
      ),
    );
    if (picked != null) {
      ref.read(selectedExerciseIdProvider.notifier).select(picked);
    }
  }
}

class _ExerciseSheet extends StatelessWidget {
  const _ExerciseSheet({required this.exercises, required this.selectedId});

  final List<Exercise> exercises;
  final String selectedId;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final groups = <String, List<Exercise>>{
      'Streetlifting': exercises.where((e) => e.isStreetlifting).toList(),
      'Powerlifting': exercises.where((e) => !e.isStreetlifting).toList(),
    }..removeWhere((_, items) => items.isEmpty);

    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.8,
        ),
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.only(bottom: AppSpacing.lg),
          children: <Widget>[
            for (final group in groups.entries) ...<Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.screenPadding,
                  AppSpacing.sm,
                  AppSpacing.screenPadding,
                  AppSpacing.xs,
                ),
                child: Text(group.key, style: textTheme.labelMedium),
              ),
              for (final exercise in group.value)
                ListTile(
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.screenPadding,
                  ),
                  title: Text(exercise.name),
                  trailing: exercise.id == selectedId
                      ? const Icon(Icons.check_rounded, color: AppColors.accent)
                      : null,
                  onTap: () => Navigator.of(context).pop(exercise.id),
                ),
            ],
          ],
        ),
      ),
    );
  }
}
