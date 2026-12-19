import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/widgets/app_button.dart';
import '../../../../domain/entities/video_clip.dart';
import '../../application/save_trimmed_video_controller.dart';

/// Saves the trimmed part of [clip] to the phone's gallery and reports how it went.
class SaveTrimmedVideoButton extends ConsumerWidget {
  const SaveTrimmedVideoButton({super.key, required this.clip});

  final VideoClip clip;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(saveTrimmedVideoControllerProvider);
    final status = state?.key == trimmedVideoKeyOf(clip) ? state?.status : null;
    final isSaved = status == SaveTrimmedVideoStatus.saved;
    final isBusy = state?.status == SaveTrimmedVideoStatus.saving;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        AppButton(
          label: isSaved ? 'Saved to your gallery' : 'Save trimmed video',
          icon: isSaved ? Icons.check_rounded : Icons.save_alt_rounded,
          tone: AppButtonTone.tonal,
          isLoading: isBusy,
          onPressed: isSaved || isBusy
              ? null
              : () => ref
                    .read(saveTrimmedVideoControllerProvider.notifier)
                    .save(clip),
        ),
        if (status == SaveTrimmedVideoStatus.failed) ...<Widget>[
          const SizedBox(height: AppSpacing.xs),
          Text(
            state?.failure?.userMessage ?? 'The video could not be saved.',
            textAlign: TextAlign.center,
            style: Theme.of(
              context,
            ).textTheme.labelSmall?.copyWith(color: AppColors.danger),
          ),
        ],
      ],
    );
  }
}
