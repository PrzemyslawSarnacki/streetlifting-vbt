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
            const SizedBox(height: AppSpacing.xl),
            const SectionHeader(title: 'Preferences'),
            const SizedBox(height: AppSpacing.md),
            _PreferencesCard(settings: value, ref: ref),
            const SizedBox(height: AppSpacing.xl),
            const SectionHeader(title: 'Tracking engine'),
            const SizedBox(height: AppSpacing.md),
            _EngineCard(settings: value),
            const SizedBox(height: AppSpacing.xl),
            const SectionHeader(title: 'Data'),
            const SizedBox(height: AppSpacing.md),
            _StorageCard(
              backendName: ref.watch(localDatabaseProvider).backendName,
              onErase: () => _erase(context, ref),
            ),
            const SizedBox(height: AppSpacing.xl),
            const _AboutCard(),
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
        backgroundColor: AppColors.surfaceHigh,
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
      onSave: ({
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
    final initial = name.trim().isEmpty ? 'A' : name.trim()[0].toUpperCase();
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
      backgroundColor: AppColors.surfaceHigh,
      onTap: onEdit,
      child: Row(
        children: <Widget>[
          Container(
            height: 54,
            width: 54,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: <Color>[AppColors.lime, AppColors.teal],
              ),
            ),
            child: Text(
              initial,
              style: textTheme.headlineSmall?.copyWith(
                color: AppColors.ink,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
          const SizedBox(width: AppSpacing.md),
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
          const Icon(
            Icons.edit_outlined,
            size: 18,
            color: AppColors.textMuted,
          ),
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

    return AppCard(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.lg,
        vertical: AppSpacing.md,
      ),
      child: Column(
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  'Weight unit',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
              ),
              for (final unit in MeasurementUnit.values)
                Padding(
                  padding: const EdgeInsets.only(left: AppSpacing.sm),
                  child: ChoiceChip(
                    label: Text(unit.shortLabel.toUpperCase()),
                    selected: settings.weightUnit == unit,
                    showCheckmark: false,
                    backgroundColor: AppColors.surfaceHigh,
                    selectedColor: AppColors.lime.withValues(alpha: 0.18),
                    side: BorderSide(
                      color: settings.weightUnit == unit
                          ? AppColors.lime
                          : AppColors.outlineSoft,
                    ),
                    shape: const StadiumBorder(),
                    labelStyle: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: settings.weightUnit == unit
                          ? AppColors.lime
                          : AppColors.textSecondary,
                    ),
                    onSelected: (_) => controller.setWeightUnit(unit),
                  ),
                ),
            ],
          ),
          const Divider(height: AppSpacing.xl),
          SwitchListTile.adaptive(
            value: settings.hapticsEnabled,
            onChanged: controller.setHaptics,
            contentPadding: EdgeInsets.zero,
            title: const Text('Haptics'),
            subtitle: const Text('Vibrate when a rep is detected'),
          ),
          const Divider(height: AppSpacing.md),
          SwitchListTile.adaptive(
            value: settings.autoTrimVideo,
            onChanged: controller.setAutoTrim,
            contentPadding: EdgeInsets.zero,
            title: const Text('Auto-trim video'),
            subtitle: const Text(
              'Trims each clip to the set before the analysis, cutting camera '
              'setup and getting ready. You can save the trimmed video or undo the '
              'cut first. "Find set" on the player does the same without analysing.',
            ),
          ),
          const Divider(height: AppSpacing.md),
          _DipStandardTile(
            value: settings.dipDepthStandard,
            onChanged: controller.setDipDepthStandard,
          ),
          const Divider(height: AppSpacing.md),
          SwitchListTile.adaptive(
            value: settings.rpeEstimationEnabled,
            onChanged: controller.setRpeEstimation,
            contentPadding: EdgeInsets.zero,
            title: const Text('Estimate RPE from velocity'),
            subtitle: const Text(
              'Uses your load-velocity profile and velocity loss. Turn off to '
              'rate every set yourself.',
            ),
          ),
          const Divider(height: AppSpacing.md),
          SwitchListTile.adaptive(
            value: settings.showRepsInReserve,
            onChanged: settings.rpeEstimationEnabled
                ? controller.setShowRepsInReserve
                : null,
            contentPadding: EdgeInsets.zero,
            title: const Text('Show reps in reserve'),
            subtitle: const Text(
              'Displays how many reps you likely had left next to RPE',
            ),
          ),
        ],
      ),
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
        Padding(
          padding: const EdgeInsets.only(bottom: AppSpacing.xs),
          child: Text('Dip depth standard', style: textTheme.titleSmall),
        ),
        Text(
          'How deep a dip must go to count as a valid rep.',
          style: textTheme.labelSmall,
        ),
        const SizedBox(height: AppSpacing.sm),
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
            subtitle: Text(standard.description, style: textTheme.labelSmall),
          ),
      ],
    );
  }
}

class _EngineCard extends StatelessWidget {
  const _EngineCard({required this.settings});

  final AppSettings settings;

  @override
  Widget build(BuildContext context) {
    return AppCard(
      child: Column(
        children: <Widget>[
          _SettingRow(label: 'Pose engine', value: settings.poseEngine.label),
          const Divider(height: AppSpacing.lg),
          _SettingRow(
            label: 'Capture rate',
            value: '${settings.effectiveFrameRate} fps target',
          ),
          const Divider(height: AppSpacing.lg),
          _SettingRow(
            label: 'Processing',
            value: 'On device · no uploads',
          ),
        ],
      ),
    );
  }
}

class _SettingRow extends StatelessWidget {
  const _SettingRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Expanded(child: Text(label, style: textTheme.bodyMedium)),
        const SizedBox(width: AppSpacing.md),
        Flexible(
          child: Text(
            value,
            textAlign: TextAlign.right,
            style: textTheme.titleSmall?.copyWith(
              color: AppColors.textSecondary,
            ),
          ),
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

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          _SettingRow(label: 'Local database', value: backendName),
          const SizedBox(height: AppSpacing.lg),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: onErase,
              icon: const Icon(Icons.delete_outline_rounded, size: 18),
              style: OutlinedButton.styleFrom(
                foregroundColor: AppColors.danger,
                side: BorderSide(
                  color: AppColors.danger.withValues(alpha: 0.45),
                ),
                minimumSize: const Size.fromHeight(48),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppRadius.md),
                ),
              ),
              label: const Text('Erase local data'),
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          Text(
            'Videos and metrics never leave this phone. Erasing is permanent.',
            style: textTheme.labelSmall,
          ),
        ],
      ),
    );
  }
}

class _AboutCard extends StatelessWidget {
  const _AboutCard();

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              const Icon(
                Icons.fitness_center_rounded,
                size: 18,
                color: AppColors.lime,
              ),
              const SizedBox(width: AppSpacing.sm),
              Text(
                '${AppConstants.appName} ${AppConstants.version}',
                style: textTheme.titleSmall,
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          Text(
            'Velocity-Based Training for streetlifting and powerlifting. '
            'MediaPipe pose estimation and a custom plate detector run entirely '
            'on device.',
            style: textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}
