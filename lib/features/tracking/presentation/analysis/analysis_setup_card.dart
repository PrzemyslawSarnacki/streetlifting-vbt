import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/di/providers.dart';
import '../../../../core/routing/app_routes.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/utils/formatters.dart';
import '../../../../core/widgets/app_button.dart';
import '../../../../domain/entities/video_clip.dart';
import '../../application/analysis_setup_controller.dart';

/// Pre-analysis setup: the scale and the clip window, chosen before the run.
///
/// ## Why this is before the button rather than after the result
///
/// The scale decides every number the app reports, and the trim window decides what it
/// looks at. Both used to be decided *for* the athlete and corrected afterwards, which
/// meant reading a wrong velocity first. Making the choices explicit up front is the
/// difference between a measurement and a guess.
///
/// With "Trim to the reps" on, the button first finds the reps and cuts the clip to them,
/// then waits. The clip window row is for trimming by hand instead; a clip that is already
/// trimmed is never cut again automatically.
class AnalysisSetupCard extends ConsumerWidget {
  const AnalysisSetupCard({super.key, required this.clip});

  final VideoClip clip;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final textTheme = Theme.of(context).textTheme;
    final setup = ref.watch(analysisSetupProvider);
    final notifier = ref.read(analysisSetupProvider.notifier);
    final isTrimmed = clip.isTrimmed;
    // `null` follows the settings screen's standing preference, which is what the switch
    // must *show* — a switch whose position ignores the setting it resolves to is a lie.
    final autoTrim =
        setup.autoTrim ?? ref.watch(appSettingsProvider).value?.autoTrimVideo ?? true;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Container(
          padding: const EdgeInsets.all(AppSpacing.md),
          decoration: BoxDecoration(
            color: AppColors.surfaceHigh.withValues(alpha: 0.45),
            borderRadius: BorderRadius.circular(AppRadius.md),
            border: Border.all(color: AppColors.outlineSoft),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  const Icon(
                    Icons.straighten_rounded,
                    size: 15,
                    color: AppColors.textSecondary,
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: Text('Scale', style: textTheme.titleSmall),
                  ),
                  Switch.adaptive(
                    value: setup.usePlateReference,
                    onChanged: notifier.setUsePlateReference,
                  ),
                ],
              ),
              Text(
                setup.usePlateReference
                    ? 'Plates in frame are used as the ruler. Pick the size you are '
                          'lifting with.'
                    : 'Ignoring plates. Scale comes from your body height.',
                style: textTheme.labelSmall,
              ),
              if (setup.usePlateReference) ...<Widget>[
                const SizedBox(height: AppSpacing.sm),
                Wrap(
                  spacing: AppSpacing.sm,
                  runSpacing: AppSpacing.sm,
                  children: <Widget>[
                    // 450 mm is first in the shared list, so the competition size is
                    // also the default without a special case here.
                    for (final diameter
                        in AnalysisSetupController.standardDiameters)
                      _DiameterChip(
                        millimetres: (diameter * 1000).round(),
                        selected:
                            (setup.plateDiameterMeters - diameter).abs() < 1e-6,
                        onTap: () => notifier.setPlateDiameter(diameter),
                      ),
                  ],
                ),
                const SizedBox(height: AppSpacing.xxs),
                Text(
                  'Not sure? Tap the plate in the result to confirm it afterwards.',
                  style: textTheme.labelSmall,
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.sm),
        Container(
          padding: const EdgeInsets.all(AppSpacing.md),
          decoration: BoxDecoration(
            color: AppColors.surfaceHigh.withValues(alpha: 0.45),
            borderRadius: BorderRadius.circular(AppRadius.md),
            border: Border.all(color: AppColors.outlineSoft),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Icon(
                    setup.tracksPlateManually
                        ? Icons.gps_fixed_rounded
                        : Icons.gps_not_fixed_rounded,
                    size: 15,
                    color: setup.tracksPlateManually
                        ? AppColors.accent
                        : AppColors.textSecondary,
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: Text('Tracked object', style: textTheme.titleSmall),
                  ),
                  if (setup.tracksPlateManually)
                    IconButton(
                      tooltip: 'Clear the marked plate',
                      visualDensity: VisualDensity.compact,
                      icon: const Icon(Icons.close_rounded, size: 18),
                      onPressed: notifier.clearPlateRegion,
                    ),
                ],
              ),
              Text(
                setup.tracksPlateManually
                    ? 'Velocity is measured from the plate you marked, and from '
                          'nothing else. An arm cannot be mistaken for the load.'
                    : 'LiftJudge finds the moving plate by its round rim. If it keeps '
                          'locking onto an arm, a sleeve or a bottle, mark the plate '
                          'yourself.',
                style: textTheme.labelSmall,
              ),
              const SizedBox(height: AppSpacing.sm),
              AppButton(
                label: setup.tracksPlateManually
                    ? 'Adjust the marked plate'
                    : 'Mark the plate on the video',
                icon: Icons.ads_click_rounded,
                tone: AppButtonTone.tonal,
                onPressed: () =>
                    context.push(AppRoutes.plateMarkerPath(clip.id)),
              ),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.sm),
        Container(
          padding: const EdgeInsets.all(AppSpacing.md),
          decoration: BoxDecoration(
            color: AppColors.surfaceHigh.withValues(alpha: 0.45),
            borderRadius: BorderRadius.circular(AppRadius.md),
            border: Border.all(color: AppColors.outlineSoft),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  const Icon(
                    Icons.content_cut_rounded,
                    size: 15,
                    color: AppColors.textSecondary,
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: Text('Trim to the set', style: textTheme.titleSmall),
                  ),
                  Switch.adaptive(
                    value: autoTrim,
                    onChanged: notifier.setAutoTrim,
                  ),
                ],
              ),
              Text(
                !autoTrim
                    ? 'The clip is left exactly as recorded. You can still trim it '
                          'by hand.'
                    : isTrimmed
                    ? 'This clip is already trimmed, so it is analysed as it is.'
                    : 'LiftJudge finds your set first and cuts the setup before it '
                          'and everything after it. You can save the trimmed video, '
                          'adjust it or undo it before the analysis starts.',
                style: textTheme.labelSmall,
              ),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.sm),
        Container(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.md,
            AppSpacing.sm,
            AppSpacing.sm,
            AppSpacing.sm,
          ),
          decoration: BoxDecoration(
            color: AppColors.surfaceHigh.withValues(alpha: 0.45),
            borderRadius: BorderRadius.circular(AppRadius.md),
            border: Border.all(color: AppColors.outlineSoft),
          ),
          child: Row(
            children: <Widget>[
              const Icon(
                Icons.video_settings_rounded,
                size: 15,
                color: AppColors.textSecondary,
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text('Clip window', style: textTheme.titleSmall),
                    Text(
                      isTrimmed
                          ? '${Formatters.clipDuration(clip.trimmedDuration)} of '
                                '${Formatters.clipDuration(clip.duration)} selected.'
                          : 'Whole clip (${Formatters.clipDuration(clip.duration)}).',
                      style: textTheme.labelSmall,
                    ),
                  ],
                ),
              ),
              TextButton(
                onPressed: () =>
                    context.push(AppRoutes.trimClipPath(clip.id)),
                child: Text(isTrimmed ? 'Adjust' : 'Trim'),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _DiameterChip extends StatelessWidget {
  const _DiameterChip({
    required this.millimetres,
    required this.selected,
    required this.onTap,
  });

  final int millimetres;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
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
            vertical: AppSpacing.xs,
          ),
          child: Text(
            '$millimetres mm',
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: selected ? AppColors.accent : AppColors.textSecondary,
            ),
          ),
        ),
      ),
    );
  }
}
