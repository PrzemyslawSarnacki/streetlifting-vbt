import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/di/providers.dart';
import '../../../core/routing/app_routes.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/widgets/app_card.dart';
import '../../../core/widgets/app_error_view.dart';
import '../../../core/widgets/lift_app_bar.dart';
import '../../../core/widgets/section_header.dart';
import '../../../domain/entities/app_settings.dart';
import '../../../domain/entities/depth_standard.dart';
import '../../../domain/entities/measurement_unit.dart';
import '../../../domain/entities/user_profile.dart';
import '../application/settings_controller.dart';
import 'widgets/profile_edit_sheet.dart';

/// Preferences, profile summary, diagnostics and the local-data reset.
class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(appSettingsProvider);
    final profile = ref.watch(userProfileProvider).value;

    return Scaffold(
      appBar: const LiftAppBar(title: 'Settings'),
      body: settings.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, stackTrace) => AppErrorView(
          error: error,
          onRetry: () => ref.invalidate(appSettingsProvider),
        ),
        data: (value) => ListView(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.screenPadding,
            0,
            AppSpacing.screenPadding,
            AppSpacing.xxxl,
          ),
          children: <Widget>[
            _ProfileCard(
              profile: profile,
              imperial: value.isImperial,
              onEdit: () => _editProfile(context, ref, profile, value),
            ),
            const SizedBox(height: AppSpacing.xxl),
            _PreferencesCard(settings: value, ref: ref),
            const SizedBox(height: AppSpacing.xxl),
            const SectionHeader(title: 'Data'),
            const SizedBox(height: AppSpacing.sm),
            _StorageCard(
              backendName: ref.watch(localDatabaseProvider).backendName,
              onErase: () => _erase(context, ref),
            ),
            const SizedBox(height: AppSpacing.xxl),
            _AboutCard(settings: value),
          ],
        ),
      ),
    );
  }

  Future<void> _erase(BuildContext context, WidgetRef ref) async {
    final confirmed = await _confirmErase(context);
    if (!confirmed) {
      return;
    }
    await ref.read(settingsControllerProvider).eraseLocalData();
    if (!context.mounted) {
      return;
    }
    context.go(AppRoutes.onboarding);
  }

  Future<bool> _confirmErase(BuildContext context) async {
    final result = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Erase local data?'),
        content: const Text(
          'This deletes every logged set, your profile and all settings from '
          'this device. It cannot be undone.',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            style: TextButton.styleFrom(foregroundColor: AppColors.danger),
            child: const Text('Erase'),
          ),
        ],
      ),
    );
    return result ?? false;
  }
}

/// Opens the athlete-parameter editor.
///
/// The card itself stays a summary — editing is one tap away rather than inline,
/// because a form with four fields is too much to keep permanently expanded on a
/// settings list and the values change rarely.
Future<void> _editProfile(
  BuildContext context,
  WidgetRef ref,
  UserProfile? profile,
  AppSettings settings,
) async {
  final current = profile;
  if (current == null) {
    return;
  }
  await showModalBottomSheet<void>(
    context: context,
    backgroundColor: AppColors.surface,
    isScrollControlled: true,
    builder: (sheetContext) => ProfileEditSheet(
      profile: current,
      weightUnit: settings.weightUnit,
      onSave:
          ({
            required displayName,
            required heightCm,
            required bodyweightKg,
            required experience,
          }) async {
            try {
              await ref
                  .read(settingsControllerProvider)
                  .updateProfile(
                    displayName: displayName,
                    heightCm: heightCm,
                    bodyweightKg: bodyweightKg,
                    experience: experience,
                  );
              return true;
            } on Object {
              return false;
            }
          },
    ),
  );
}

class _ProfileCard extends StatelessWidget {
  const _ProfileCard({
    required this.profile,
    required this.imperial,
    required this.onEdit,
  });

  final UserProfile? profile;
  final bool imperial;
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final name = profile?.displayName ?? AppConstants.defaultAthleteName;
    final details = <String>[
      profile?.experience.label ?? 'Intermediate',
      if (profile?.bodyweightKg != null)
        Formatters.weight(profile!.bodyweightKg!, imperial: imperial)
      else
        'Bodyweight not set',
      if (profile?.heightCm != null)
        Formatters.height(profile!.heightCm!, imperial: imperial)
      else
        'Height not set',
    ].join(' · ');

    return AppCard(
      onTap: onEdit,
      child: Row(
        children: <Widget>[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(name, style: textTheme.titleMedium),
                const SizedBox(height: AppSpacing.xxs),
                Text(details, style: textTheme.bodySmall),
              ],
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          const Icon(Icons.chevron_right_rounded, color: AppColors.textMuted),
        ],
      ),
    );
  }
}

class _PreferencesCard extends StatelessWidget {
  const _PreferencesCard({required this.settings, required this.ref});

  final AppSettings settings;
  final WidgetRef ref;

  @override
  Widget build(BuildContext context) {
    final controller = ref.read(settingsControllerProvider);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        const SectionHeader(title: 'Preferences'),
        const SizedBox(height: AppSpacing.sm),
        Row(
          children: <Widget>[
            Expanded(
              child: Text(
                'Weight unit',
                style: Theme.of(context).textTheme.bodyLarge,
              ),
            ),
            SegmentedButton<MeasurementUnit>(
              showSelectedIcon: false,
              style: const ButtonStyle(visualDensity: VisualDensity.compact),
              segments: <ButtonSegment<MeasurementUnit>>[
                for (final unit in MeasurementUnit.values)
                  ButtonSegment<MeasurementUnit>(
                    value: unit,
                    label: Text(unit.shortLabel),
                  ),
              ],
              selected: <MeasurementUnit>{settings.weightUnit},
              onSelectionChanged: (selection) =>
                  controller.setWeightUnit(selection.first),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.sm),
        SwitchListTile.adaptive(
          value: settings.hapticsEnabled,
          onChanged: controller.setHaptics,
          contentPadding: EdgeInsets.zero,
          title: const Text('Haptics'),
          subtitle: const Text('Vibrate when a rep is counted'),
        ),
        const SizedBox(height: AppSpacing.xs),
        SwitchListTile.adaptive(
          value: settings.autoTrimVideo,
          onChanged: controller.setAutoTrim,
          contentPadding: EdgeInsets.zero,
          title: const Text('Auto-trim video'),
          subtitle: const Text(
            'Cut camera setup and waiting from each clip before it is analysed.',
          ),
        ),
        const SizedBox(height: AppSpacing.xxl),
        const SectionHeader(title: 'Judging'),
        const SizedBox(height: AppSpacing.sm),
        _DipStandardTile(
          value: settings.dipDepthStandard,
          onChanged: controller.setDipDepthStandard,
        ),
        const SizedBox(height: AppSpacing.xxl),
        const SectionHeader(title: 'Effort'),
        const SizedBox(height: AppSpacing.sm),
        SwitchListTile.adaptive(
          value: settings.rpeEstimationEnabled,
          onChanged: controller.setRpeEstimation,
          contentPadding: EdgeInsets.zero,
          title: const Text('Estimate RPE from velocity'),
          subtitle: const Text(
            'From your load-velocity profile and velocity loss. Off: you rate '
            'every set.',
          ),
        ),
        SwitchListTile.adaptive(
          value: settings.showRepsInReserve,
          onChanged: settings.rpeEstimationEnabled
              ? controller.setShowRepsInReserve
              : null,
          contentPadding: EdgeInsets.zero,
          title: const Text('Show reps in reserve'),
          subtitle: const Text('How many reps you likely had left'),
        ),
      ],
    );
  }
}

/// Chooses the dip depth standard.
///
/// A radio group rather than a switch because the two standards are peers, not an
/// on/off: switching federations means selecting the other rule, and a switch would
/// imply one is the "disabled" state.
class _DipStandardTile extends StatelessWidget {
  const _DipStandardTile({required this.value, required this.onChanged});

  final DipDepthStandard value;
  final ValueChanged<DipDepthStandard> onChanged;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text('Dip depth', style: textTheme.bodyLarge),
        const SizedBox(height: AppSpacing.xxs),
        for (final standard in DipDepthStandard.values)
          RadioListTile<DipDepthStandard>(
            value: standard,
            // ignore: deprecated_member_use
            groupValue: value,
            // ignore: deprecated_member_use
            onChanged: (selected) {
              if (selected != null) {
                onChanged(selected);
              }
            },
            contentPadding: EdgeInsets.zero,
            dense: true,
            title: Text(standard.label, style: textTheme.bodyMedium),
            subtitle: Text(standard.description, style: textTheme.bodySmall),
          ),
      ],
    );
  }
}

class _StorageCard extends StatelessWidget {
  const _StorageCard({required this.backendName, required this.onErase});

  final String backendName;
  final VoidCallback onErase;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          'Videos and measurements stay on this phone.',
          style: textTheme.bodySmall,
        ),
        const SizedBox(height: AppSpacing.sm),
        TextButton(
          onPressed: onErase,
          style: TextButton.styleFrom(
            foregroundColor: AppColors.danger,
            padding: EdgeInsets.zero,
            alignment: Alignment.centerLeft,
          ),
          child: const Text('Erase all data on this device'),
        ),
      ],
    );
  }
}

class _AboutCard extends StatelessWidget {
  const _AboutCard({required this.settings});

  final AppSettings settings;

  @override
  Widget build(BuildContext context) {
    return Text(
      '${AppConstants.appName} ${AppConstants.version}\n'
      '${settings.poseEngine.label} · ${settings.effectiveFrameRate} fps · '
      'on device',
      style: Theme.of(context).textTheme.bodySmall,
    );
  }
}
