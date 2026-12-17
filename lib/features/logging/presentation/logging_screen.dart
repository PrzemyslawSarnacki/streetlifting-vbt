import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/di/providers.dart';
import '../../../core/routing/app_routes.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/widgets/app_button.dart';
import '../../../core/widgets/app_card.dart';
import '../../../core/widgets/app_empty_state.dart';
import '../../../core/widgets/app_error_view.dart';
import '../../../core/widgets/lift_app_bar.dart';
import '../../../core/widgets/velocity_zone_pill.dart';
import '../../../domain/entities/lift_set.dart';
import '../../../domain/entities/rep.dart';
import '../../analysis/application/analysis_providers.dart';
import '../../analysis/domain/rpe_model.dart';
import '../../analysis/presentation/export/export_sheet.dart';
import '../application/logged_sets_provider.dart';
import 'widgets/log_filter_bar.dart';

/// Training history: every logged set, searchable and filterable.
///
/// ## Why the header reports a filtered count
///
/// "42 sets" is the number that tells the athlete whether their filter worked. A count of
/// what is merely *on screen* would be a lie whenever a page is truncated, so the total
/// comes from a separate count query.
class LoggingScreen extends ConsumerStatefulWidget {
  const LoggingScreen({super.key});

  @override
  ConsumerState<LoggingScreen> createState() => _LoggingScreenState();
}

class _LoggingScreenState extends ConsumerState<LoggingScreen> {
  late final SearchDebouncer _debounce = SearchDebouncer(_onSearch);

  @override
  void dispose() {
    _debounce.dispose();
    super.dispose();
  }

  void _onSearch(String value) {
    ref.read(logQueryProvider.notifier).setSearch(value);
  }

  @override
  Widget build(BuildContext context) {
    final sets = ref.watch(loggedSetsProvider);
    final count = ref.watch(loggedSetCountProvider);
    final query = ref.watch(logQueryProvider);
    final imperial = ref.watch(appSettingsProvider).value?.isImperial ?? false;

    return Scaffold(
      appBar: const LiftAppBar(title: 'Log'),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => context.go(AppRoutes.tracking),
        backgroundColor: AppColors.lime,
        foregroundColor: AppColors.ink,
        icon: const Icon(Icons.videocam_rounded),
        label: const Text('Record'),
      ),
      body: Column(
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.screenPadding,
              AppSpacing.sm,
              AppSpacing.screenPadding,
              AppSpacing.sm,
            ),
            child: LogFilterBar(onSearchChanged: _debounce.call),
          ),
          Expanded(
            child: sets.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (error, stackTrace) => AppErrorView(
                error: error,
                onRetry: () => ref.invalidate(loggedSetsProvider),
              ),
              data: (items) {
                if (items.isEmpty) {
                  return query.hasActiveFilters
                      ? AppEmptyState(
                          icon: Icons.filter_alt_off_rounded,
                          title: 'Nothing matches',
                          message:
                              'No sets match these filters. Widen the period or '
                              'clear the filters to see your whole log.',
                          action: AppButton(
                            label: 'Clear filters',
                            icon: Icons.restart_alt_rounded,
                            expand: false,
                            onPressed: () => ref
                                .read(logQueryProvider.notifier)
                                .clearAll(),
                          ),
                        )
                      : AppEmptyState(
                          icon: Icons.list_alt_rounded,
                          title: 'Your log is empty',
                          message:
                              'Every set you record is stored on this device. '
                              'Nothing to see yet — your first rep is one tap away.',
                          action: AppButton(
                            label: 'Go to tracker',
                            icon: Icons.videocam_rounded,
                            expand: false,
                            onPressed: () => context.go(AppRoutes.tracking),
                          ),
                        );
                }

                return _SetList(
                  sets: items,
                  totalCount: count.value ?? items.length,
                  imperial: imperial,
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _SetList extends ConsumerWidget {
  const _SetList({
    required this.sets,
    required this.totalCount,
    required this.imperial,
  });

  final List<LiftSet> sets;
  final int totalCount;
  final bool imperial;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.screenPadding,
        AppSpacing.sm,
        AppSpacing.screenPadding,
        96,
      ),
      itemCount: sets.length + 1,
      separatorBuilder: (_, _) => const SizedBox(height: AppSpacing.sm),
      itemBuilder: (context, index) {
        if (index == 0) {
          return Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.xs),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    totalCount == 1 ? '1 set' : '$totalCount sets',
                    style: Theme.of(context).textTheme.labelSmall,
                  ),
                ),
                TextButton.icon(
                  onPressed: () => showExportSheet(
                    context: context,
                    ref: ref,
                    sets: sets,
                  ),
                  icon: const Icon(Icons.ios_share_rounded, size: 16),
                  label: const Text('Export'),
                ),
              ],
            ),
          );
        }

        final set = sets[index - 1];
        return _SetRow(liftSet: set, imperial: imperial);
      },
    );
  }
}

class _SetRow extends ConsumerWidget {
  const _SetRow({required this.liftSet, required this.imperial});

  final LiftSet liftSet;
  final bool imperial;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final textTheme = Theme.of(context).textTheme;
    final metrics = liftSet.aggregateMetrics;
    final unit = Formatters.weightUnit(imperial: imperial);

    final estimationEnabled =
        ref.watch(appSettingsProvider).value?.rpeEstimationEnabled ?? true;
    final profile = estimationEnabled
        ? ref.watch(velocityProfileProvider(liftSet.exerciseId)).value
        : null;
    final estimate = ref.watch(rpeModelProvider).estimate(
      metrics: metrics,
      repCount: liftSet.repCount,
      loadKg: liftSet.weightKg,
      profile: profile,
      manualRpe: liftSet.rpe,
    );

    return Dismissible(
      key: ValueKey<String>(liftSet.id),
      direction: DismissDirection.endToStart,
      background: Container(
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: AppSpacing.lg),
        decoration: BoxDecoration(
          color: AppColors.danger.withValues(alpha: 0.18),
          borderRadius: BorderRadius.circular(AppRadius.lg),
        ),
        child: const Icon(Icons.delete_outline_rounded, color: AppColors.danger),
      ),
      // Confirmed, not immediate: a logged set is an hour of training and a swipe is
      // too cheap a gesture to destroy one.
      confirmDismiss: (_) => _confirmDelete(context),
      onDismissed: (_) => ref.read(deleteLiftSetProvider)(liftSet.id),
      child: AppCard(
        onTap: () => context.push(AppRoutes.setDetailPath(liftSet.id)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          Flexible(
                            child: Text(
                              liftSet.exerciseName,
                              style: textTheme.titleSmall,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          if (liftSet.isWarmup) ...<Widget>[
                            const SizedBox(width: AppSpacing.xs),
                            Text('W', style: textTheme.labelSmall),
                          ],
                        ],
                      ),
                      const SizedBox(height: AppSpacing.xxs),
                      Text(
                        Formatters.dateTime(liftSet.performedAt),
                        style: textTheme.labelSmall,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                VelocityZonePill(zone: metrics.zone),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
            Row(
              children: <Widget>[
                _Stat(
                  label: 'Load',
                  value:
                      '${Formatters.weightValue(liftSet.weightKg, imperial: imperial)} $unit',
                ),
                _Stat(label: 'Reps', value: '${liftSet.repCount}'),
                _Stat(
                  label: 'Mean vel',
                  value: metrics.hasVelocity
                      ? Formatters.velocity(metrics.meanConcentricVelocity)
                      : '—',
                ),
                _Stat(
                  label: 'RPE',
                  value: _rpeLabel(
                    liftSet,
                    estimate: estimate,
                    estimationEnabled: estimationEnabled,
                  ),
                ),
                _DepthTick(reps: liftSet.reps),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// Manual RPE wins over the estimate, and a manual value is marked so the athlete can
  /// tell their own annotation from the app's inference at a glance.
  static String _rpeLabel(
    LiftSet set, {
    required RpeEstimate estimate,
    required bool estimationEnabled,
  }) {
    final manual = set.rpe;
    if (manual != null) {
      return '${manual.toStringAsFixed(1)}*';
    }
    if (!estimationEnabled || !estimate.isReliable) {
      return '—';
    }
    return estimate.rpe.toStringAsFixed(1);
  }

  Future<bool> _confirmDelete(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete this set?'),
        content: Text(
          '${liftSet.exerciseName} · ${liftSet.repCount} reps. '
          '${AppConstants.deleteSetWarning}',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Keep'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    return confirmed ?? false;
  }
}

class _Stat extends StatelessWidget {
  const _Stat({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(label, style: textTheme.labelSmall),
          const SizedBox(height: AppSpacing.xxs),
          Text(value, style: textTheme.titleSmall),
        ],
      ),
    );
  }
}

/// Per-rep depth verdict, compressed to one icon.
///
/// A log row is not the place for ten individual verdicts — the set detail screen has
/// those. What matters here is spotting a set worth opening.
class _DepthTick extends StatelessWidget {
  const _DepthTick({required this.reps});

  final List<Rep> reps;

  @override
  Widget build(BuildContext context) {
    final judged = reps.where((rep) => !rep.depth.isInconclusive).toList();
    if (judged.isEmpty) {
      return const SizedBox(width: 16);
    }
    final allPassed = judged.every((rep) => rep.isDepthValid);

    return Tooltip(
      message: allPassed ? 'All reps reached depth' : 'Some reps were high',
      child: Icon(
        allPassed ? Icons.check_circle_rounded : Icons.error_rounded,
        size: 16,
        color: allPassed ? AppColors.success : AppColors.danger,
      ),
    );
  }
}
