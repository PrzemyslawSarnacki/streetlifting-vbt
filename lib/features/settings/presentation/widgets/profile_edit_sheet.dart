import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/constants/app_constants.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/utils/build_context_extensions.dart';
import '../../../../core/utils/formatters.dart';
import '../../../../core/widgets/app_button.dart';
import '../../../../domain/entities/measurement_unit.dart';
import '../../../../domain/entities/user_profile.dart';

/// Edits the athlete's own parameters: name, height, bodyweight and experience.
///
/// ## Why height is in here and not buried in a calibration screen
///
/// Height is the fallback ruler for every clip where no plate is visible. It is not an
/// advanced setting — it changes every velocity the app reports for a bodyweight lift —
/// so it lives where a lifter looks for their own details, and it is editable at any
/// time rather than frozen at first run.
///
/// The sheet is a form rather than a list of one-off prompts so all four values are
/// saved in a single write: half-applied profile edits are how "my height keeps
/// resetting" bugs happen.
class ProfileEditSheet extends ConsumerStatefulWidget {
  const ProfileEditSheet({
    super.key,
    required this.profile,
    required this.weightUnit,
    required this.onSave,
  });

  final UserProfile profile;

  /// Display unit for the bodyweight field. Height uses the same unit system.
  final MeasurementUnit weightUnit;

  /// Persists the edit. Returns `true` on success.
  final Future<bool> Function({
    required String displayName,
    required double? heightCm,
    required double? bodyweightKg,
    required ExperienceLevel experience,
  })
  onSave;

  @override
  ConsumerState<ProfileEditSheet> createState() => _ProfileEditSheetState();
}

class _ProfileEditSheetState extends ConsumerState<ProfileEditSheet> {
  late final TextEditingController _name = TextEditingController(
    text: widget.profile.displayName,
  );
  late final TextEditingController _height = TextEditingController(
    text: widget.profile.heightCm == null
        ? ''
        : Formatters.heightValue(
            widget.profile.heightCm!,
            imperial: widget.weightUnit.isImperial,
          ),
  );
  late final TextEditingController _bodyweight = TextEditingController(
    text: widget.profile.bodyweightKg == null
        ? ''
        : Formatters.weightValue(
            widget.profile.bodyweightKg!,
            imperial: widget.weightUnit.isImperial,
          ),
  );
  late ExperienceLevel _experience = widget.profile.experience;

  bool _saving = false;
  String? _heightError;
  String? _bodyweightError;

  bool get _imperial => widget.weightUnit.isImperial;

  @override
  void dispose() {
    _name.dispose();
    _height.dispose();
    _bodyweight.dispose();
    super.dispose();
  }

  /// Parses a height field into centimetres.
  ///
  /// Returns `null` for an empty field, and throws a message for a value outside the
  /// plausible human range — a typo'd height silently corrupts every scale estimate on
  /// every clip, so it is better to reject it here than to be quietly wrong later.
  double? _parseHeight() {
    final raw = _height.text.trim();
    if (raw.isEmpty) {
      return null;
    }
    final value = double.tryParse(raw.replaceAll(',', '.'));
    if (value == null) {
      throw const _FieldError('Enter a number.');
    }
    final centimetres = _imperial ? value * 2.54 : value;
    if (centimetres < AppConstants.minimumAthleteHeightCm ||
        centimetres > AppConstants.maximumAthleteHeightCm) {
      throw _FieldError(
        'Enter a height between '
        '${AppConstants.minimumAthleteHeightCm.round()} and '
        '${AppConstants.maximumAthleteHeightCm.round()} cm.',
      );
    }
    return centimetres;
  }

  double? _parseBodyweight() {
    final raw = _bodyweight.text.trim();
    if (raw.isEmpty) {
      return null;
    }
    final value = double.tryParse(raw.replaceAll(',', '.'));
    if (value == null) {
      throw const _FieldError('Enter a number.');
    }
    final kilograms = _imperial ? value / AppConstants.poundsPerKilogram : value;
    if (kilograms <= 0 || kilograms > AppConstants.maximumAthleteBodyweightKg) {
      throw const _FieldError('Enter a realistic bodyweight.');
    }
    return kilograms;
  }

  Future<void> _save() async {
    double? heightCm;
    double? bodyweightKg;
    setState(() {
      _heightError = null;
      _bodyweightError = null;
    });

    try {
      heightCm = _parseHeight();
    } on _FieldError catch (error) {
      setState(() => _heightError = error.message);
    }
    try {
      bodyweightKg = _parseBodyweight();
    } on _FieldError catch (error) {
      setState(() => _bodyweightError = error.message);
    }

    if (_heightError != null || _bodyweightError != null) {
      return;
    }

    setState(() => _saving = true);
    final saved = await widget.onSave(
      displayName: _name.text,
      heightCm: heightCm,
      bodyweightKg: bodyweightKg,
      experience: _experience,
    );
    if (!mounted) {
      return;
    }
    setState(() => _saving = false);

    if (saved) {
      Navigator.of(context).pop();
      return;
    }
    context.showSnack('Your details could not be saved.');
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;

    return SafeArea(
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          AppSpacing.lg,
          AppSpacing.lg,
          AppSpacing.lg,
          AppSpacing.lg + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text('Your details', style: textTheme.titleMedium),
            const SizedBox(height: AppSpacing.xxs),
            Text(
              'Height keeps the measurements honest when no plate is visible.',
              style: textTheme.bodySmall,
            ),
            const SizedBox(height: AppSpacing.lg),
            TextField(
              controller: _name,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(
                labelText: 'Name',
                isDense: true,
              ),
            ),
            const SizedBox(height: AppSpacing.lg),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Expanded(
                  child: TextField(
                    controller: _height,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    inputFormatters: <TextInputFormatter>[
                      FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')),
                    ],
                    decoration: InputDecoration(
                      labelText: 'Height',
                      suffixText: Formatters.heightUnit(imperial: _imperial),
                      helperText: _heightError,
                      helperStyle: const TextStyle(color: AppColors.danger),
                      isDense: true,
                    ),
                  ),
                ),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: TextField(
                    controller: _bodyweight,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    inputFormatters: <TextInputFormatter>[
                      FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')),
                    ],
                    decoration: InputDecoration(
                      labelText: 'Bodyweight',
                      suffixText: Formatters.weightUnit(imperial: _imperial),
                      helperText: _bodyweightError,
                      helperStyle: const TextStyle(color: AppColors.danger),
                      isDense: true,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.xs),
            Text(
              'Leave a field empty if you would rather not store it.',
              style: textTheme.labelSmall,
            ),
            const SizedBox(height: AppSpacing.lg),
            Text('Experience', style: textTheme.labelSmall),
            const SizedBox(height: AppSpacing.sm),
            Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.sm,
              children: <Widget>[
                for (final level in ExperienceLevel.values)
                  ChoiceChip(
                    label: Text(level.label),
                    selected: _experience == level,
                    showCheckmark: false,
                    backgroundColor: AppColors.surfaceHigh,
                    selectedColor: AppColors.accent.withValues(alpha: 0.18),
                    side: BorderSide(
                      color: _experience == level
                          ? AppColors.accent
                          : AppColors.outlineSoft,
                    ),
                    labelStyle: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: _experience == level
                          ? AppColors.accent
                          : AppColors.textSecondary,
                    ),
                    onSelected: (_) =>
                        setState(() => _experience = level),
                  ),
              ],
            ),
            const SizedBox(height: AppSpacing.lg),
            Row(
              children: <Widget>[
                Expanded(
                  child: AppButton(
                    label: 'Cancel',
                    tone: AppButtonTone.ghost,
                    onPressed: _saving
                        ? null
                        : () => Navigator.of(context).pop(),
                  ),
                ),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  flex: 2,
                  child: AppButton(
                    label: 'Save',
                    icon: Icons.check_rounded,
                    isLoading: _saving,
                    onPressed: _saving ? null : _save,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Field-level validation message, thrown out of a parser and caught locally.
class _FieldError implements Exception {
  const _FieldError(this.message);

  final String message;
}
