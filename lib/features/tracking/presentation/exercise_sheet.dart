import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../domain/entities/exercise.dart';

/// Lets the athlete pick an exercise, grouped by sport. Returns the chosen id, or
/// `null` when dismissed.
Future<String?> showExerciseSheet(
  BuildContext context, {
  required List<Exercise> exercises,
  String? selectedId,
}) {
  return showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    builder: (context) =>
        _ExerciseSheet(exercises: exercises, selectedId: selectedId),
  );
}

class _ExerciseSheet extends StatelessWidget {
  const _ExerciseSheet({required this.exercises, required this.selectedId});

  final List<Exercise> exercises;
  final String? selectedId;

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
