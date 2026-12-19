import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/constants/rpe_constants.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../domain/repositories/lift_set_query.dart';
import '../../../analysis/application/analysis_providers.dart';
import '../../application/logged_sets_provider.dart';

/// Search + filter controls for the training log.
///
/// ## Why the search box is local state and the filter is global
///
/// The text field needs to feel immediate and must not be re-created on every keystroke,
/// so it owns a `TextEditingController`. The *query* is global (`logQueryProvider`) so the
/// Log screen and any other consumer agree on what is being shown. Writes from the field
/// go through a debounce owned by the screen, not this widget.
class LogFilterBar extends ConsumerStatefulWidget {
  const LogFilterBar({super.key, required this.onSearchChanged});

  /// Called after the debounce elapses, or immediately when the field is cleared.
  final ValueChanged<String> onSearchChanged;

  @override
  ConsumerState<LogFilterBar> createState() => _LogFilterBarState();
}

class _LogFilterBarState extends ConsumerState<LogFilterBar> {
  late final TextEditingController _controller = TextEditingController(
    text: ref.read(logQueryProvider).searchText ?? '',
  );
  bool _showFilters = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final query = ref.watch(logQueryProvider);
    final exercises = ref.watch(loggedExercisesProvider).value ??
        const <LoggedExercise>[];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(
              child: TextField(
                controller: _controller,
                onChanged: widget.onSearchChanged,
                textInputAction: TextInputAction.search,
                style: Theme.of(context).textTheme.bodyMedium,
                decoration: InputDecoration(
                  hintText: 'Search exercises and notes',
                  prefixIcon: const Icon(Icons.search_rounded, size: 18),
                  suffixIcon: _controller.text.isEmpty
                      ? null
                      : IconButton(
                          icon: const Icon(Icons.close_rounded, size: 16),
                          onPressed: () {
                            _controller.clear();
                            widget.onSearchChanged('');
                          },
                        ),
                  isDense: true,
                ),
              ),
            ),
            const SizedBox(width: AppSpacing.sm),
            _FilterButton(
              activeCount: query.activeFilterCount,
              isOpen: _showFilters,
              onPressed: () =>
                  setState(() => _showFilters = !_showFilters),
            ),
          ],
        ),
        if (query.activeFilterCount > 0) ...<Widget>[
          const SizedBox(height: AppSpacing.sm),
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.sm,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: <Widget>[
              for (final id in query.exerciseIds)
                if (_nameFor(exercises, id) != null)
                  _Chip(
                    label: _nameFor(exercises, id)!,
                    onRemove: () => ref
                        .read(logQueryProvider.notifier)
                        .toggleExercise(id),
                  ),
              if (query.dateRange != LogDateRange.all)
                _Chip(
                  label: query.dateRange.label,
                  onRemove: () => ref
                      .read(logQueryProvider.notifier)
                      .setDateRange(LogDateRange.all),
                ),
              if (query.depthFilter != DepthFilter.any)
                _Chip(
                  label: query.depthFilter.label,
                  onRemove: () => ref
                      .read(logQueryProvider.notifier)
                      .setDepthFilter(DepthFilter.any),
                ),
              if (query.minimumWeightKg != null ||
                  query.maximumWeightKg != null)
                _Chip(
                  label: _weightLabel(query),
                  onRemove: () {
                    final notifier = ref.read(logQueryProvider.notifier);
                    notifier
                      ..setMinimumWeight(null)
                      ..setMaximumWeight(null);
                  },
                ),
              TextButton(
                onPressed: () {
                  _controller.clear();
                  widget.onSearchChanged('');
                  ref.read(logQueryProvider.notifier).clearAll();
                },
                child: const Text('Clear all'),
              ),
            ],
          ),
        ],
        if (_showFilters) ...<Widget>[
          const SizedBox(height: AppSpacing.md),
          _FilterPanel(exercises: exercises),
        ],
      ],
    );
  }

  static String? _nameFor(List<LoggedExercise> exercises, String id) {
    for (final exercise in exercises) {
      if (exercise.exerciseId == id) {
        return exercise.exerciseName;
      }
    }
    return null;
  }

  static String _weightLabel(LiftSetQuery query) {
    final minimum = query.minimumWeightKg;
    final maximum = query.maximumWeightKg;
    if (minimum != null && maximum != null) {
      return '${minimum.round()}–${maximum.round()} kg';
    }
    if (minimum != null) {
      return '≥ ${minimum.round()} kg';
    }
    return '≤ ${maximum?.round()} kg';
  }
}

class _FilterButton extends StatelessWidget {
  const _FilterButton({
    required this.activeCount,
    required this.isOpen,
    required this.onPressed,
  });

  final int activeCount;
  final bool isOpen;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final active = activeCount > 0;

    return Material(
      color: isOpen
          ? AppColors.accent.withValues(alpha: 0.16)
          : AppColors.surfaceHigh,
      borderRadius: BorderRadius.circular(AppSpacing.md),
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(AppSpacing.md),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.md,
            vertical: AppSpacing.md,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(
                Icons.tune_rounded,
                size: 18,
                color: active ? AppColors.accent : AppColors.textSecondary,
              ),
              if (active) ...<Widget>[
                const SizedBox(width: AppSpacing.xs),
                Text(
                  '$activeCount',
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: AppColors.accent,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _FilterPanel extends ConsumerWidget {
  const _FilterPanel({required this.exercises});

  final List<LoggedExercise> exercises;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final query = ref.watch(logQueryProvider);

    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: AppColors.surfaceHigh.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(AppSpacing.md),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          _FilterLabel('Exercise'),
          const SizedBox(height: AppSpacing.sm),
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.sm,
            children: <Widget>[
              for (final exercise in exercises)
                _SelectableChip(
                  label: exercise.exerciseName,
                  count: exercise.setCount,
                  selected: query.exerciseIds.contains(exercise.exerciseId),
                  onTap: () => ref
                      .read(logQueryProvider.notifier)
                      .toggleExercise(exercise.exerciseId),
                ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          _FilterLabel('Period'),
          const SizedBox(height: AppSpacing.sm),
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.sm,
            children: <Widget>[
              for (final range in LogDateRange.values)
                _SelectableChip(
                  label: range.label,
                  selected: query.dateRange == range,
                  onTap: () => ref
                      .read(logQueryProvider.notifier)
                      .setDateRange(range),
                ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          _FilterLabel('Depth'),
          const SizedBox(height: AppSpacing.sm),
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.sm,
            children: <Widget>[
              for (final filter in DepthFilter.values)
                _SelectableChip(
                  label: filter.label,
                  selected: query.depthFilter == filter,
                  onTap: () => ref
                      .read(logQueryProvider.notifier)
                      .setDepthFilter(filter),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _FilterLabel extends StatelessWidget {
  const _FilterLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(text, style: Theme.of(context).textTheme.labelSmall);
  }
}

class _SelectableChip extends StatelessWidget {
  const _SelectableChip({
    required this.label,
    required this.selected,
    required this.onTap,
    this.count,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final int? count;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;

    return Material(
      color: selected
          ? AppColors.accent.withValues(alpha: 0.18)
          : AppColors.surface,
      borderRadius: BorderRadius.circular(AppRadius.pill),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadius.pill),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.md,
            vertical: AppSpacing.sm,
          ),
          child: Text(
            count == null ? label : '$label · $count',
            style: textTheme.labelSmall?.copyWith(
              color: selected ? AppColors.accent : AppColors.textSecondary,
            ),
          ),
        ),
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip({required this.label, required this.onRemove});

  final String label;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.accent.withValues(alpha: 0.18),
      borderRadius: BorderRadius.circular(AppRadius.pill),
      child: InkWell(
        onTap: onRemove,
        borderRadius: BorderRadius.circular(AppRadius.pill),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.md,
            vertical: AppSpacing.xs,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(
                label,
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: AppColors.accent,
                ),
              ),
              const SizedBox(width: AppSpacing.xs),
              const Icon(Icons.close_rounded, size: 12, color: AppColors.accent),
            ],
          ),
        ),
      ),
    );
  }
}

/// Debounce for the search field.
///
/// [LogFilterConstants.searchDebounceMs] rather than instance-controlled so every caller
/// feels the same, and so the value can be tuned in one place.
class SearchDebouncer {
  SearchDebouncer(this._onElapsed);

  final ValueChanged<String> _onElapsed;
  int? _token;

  void call(String value) {
    final token = (_token ?? 0) + 1;
    _token = token;
    Future<void>.delayed(
      const Duration(milliseconds: LogFilterConstants.searchDebounceMs),
      () {
        // A later keystroke bumped the token, so this one is stale.
        if (_token == token) {
          _onElapsed(value);
        }
      },
    );
  }

  void dispose() => _token = null;
}
