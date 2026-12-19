import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/constants/tracking_constants.dart';
import '../../../../core/di/providers.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/utils/formatters.dart';
import '../../../../core/widgets/app_button.dart';
import '../../../../core/widgets/app_card.dart';
import '../../../../domain/entities/video_clip.dart';
import '../../domain/analysis/analysis_result.dart';
import '../../domain/analysis/plate_reference.dart';
import '../../domain/analysis/scale_calibration.dart';
import '../../application/analysis_setup_controller.dart';

/// Shows how the app decided its scale, and lets the athlete correct it.
///
/// ## Why this exists
///
/// Everything the app reports is a distance divided by a time. The distance comes from
/// one calibration choice, and if that choice is wrong every number is wrong by the same
/// factor while still looking plausible. A velocity that is 15% too high cannot be
/// spotted by eye — but a wrongly identified plate can be, instantly, if you are shown it.
///
/// So this card does three things:
///
/// 1. **States the source** in plain words, so "why is my velocity off" has an answer.
/// 2. **Shows the evidence** — the actual frame, with a ring where the plate was found.
/// 3. **Offers the alternatives**, including "no plate, use my height", and re-derives the
///    numbers live so the effect of the choice is visible rather than described.
class PlateScaleCard extends ConsumerStatefulWidget {
  const PlateScaleCard({
    super.key,
    required this.result,
    required this.clip,
    required this.onResultChanged,
  });

  final AnalysisResult result;
  final VideoClip clip;

  /// Receives a result re-derived with a different scale.
  final ValueChanged<AnalysisResult> onResultChanged;

  @override
  ConsumerState<PlateScaleCard> createState() => _PlateScaleCardState();
}

class _PlateScaleCardState extends ConsumerState<PlateScaleCard> {
  ScaleCalibration get _calibration => widget.result.calibration;

  PlateReference? get _reference => widget.result.plateReference;

  /// Plate diameter currently implied by the calibration.
  ///
  /// Derived from the calibration rather than remembered separately: after a rescale the
  /// implied diameter *is* the confirmed one, so a second field could only disagree.
  double? get _impliedDiameter {
    final reference = _reference;
    if (reference == null || !_calibration.isUsable) {
      return null;
    }
    return reference.diameterMetersFor(_calibration.metersPerShortEdge);
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final reference = _reference;
    final isPlate = _calibration.source == ScaleSource.plate;
    final hasPoster = widget.clip.hasPoster;
    // Several plates are genuinely common — a 450 on each side of the bar plus a change
    // plate on the floor. Listing them is what makes "the app picked the wrong circle"
    // a one-tap fix instead of a complaint.
    final candidates = widget.result.plateCandidates;

    return AppCard(
      backgroundColor: AppColors.surfaceHigh.withValues(alpha: 0.45),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(
                isPlate ? Icons.radio_button_checked_rounded : Icons.straighten_rounded,
                size: 16,
                color: isPlate ? AppColors.accent : AppColors.warning,
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Text('Scale · ${_calibration.source.label}', style: textTheme.titleSmall),
              ),
              if (reference != null)
                TextButton(
                  onPressed: () => _openConfirmation(context),
                  child: Text(isPlate ? 'Change' : 'Use plate'),
                ),
            ],
          ),
          const SizedBox(height: AppSpacing.xxs),
          Text(
            isPlate && _impliedDiameter != null
                ? 'Plate of ${_millimetres(_impliedDiameter!)} found in '
                      '${(reference!.presence * 100).round()}% of frames.'
                : _calibration.source.detail,
            style: textTheme.bodySmall,
          ),
          if (hasPoster) ...<Widget>[
            const SizedBox(height: AppSpacing.md),
            _PosterPreview(
              clip: widget.clip,
              reference: reference,
              candidates: candidates,
              isPlate: isPlate,
              onSelect: _selectCandidate,
            ),
          ],
          if (candidates.length > 1) ...<Widget>[
            const SizedBox(height: AppSpacing.sm),
            _CandidatePicker(
              candidates: candidates,
              selected: reference,
              onSelect: _selectCandidate,
            ),
          ],
          if (reference == null) ...<Widget>[
            const SizedBox(height: AppSpacing.sm),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                const Icon(Icons.info_outline_rounded, size: 13, color: AppColors.textMuted),
                const SizedBox(width: AppSpacing.xs),
                Expanded(
                  child: Text(
                    'To calibrate from a plate, keep the plates in frame and film from '
                    'the side. Plate-based scale turns every number from an estimate '
                    'into a measurement.',
                    style: textTheme.labelSmall,
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  /// Re-derives the result from a specific detected plate.
  ///
  /// Keeps the plate *size* the athlete is already using: they are correcting which
  /// circle is a plate, not how big their plates are. Changing the size stays in the
  /// confirmation sheet.
  void _selectCandidate(PlateReference candidate) {
    final diameter =
        _impliedDiameter ??
        ref.read(analysisSetupProvider).plateDiameterMeters;
    final next = widget.result.withPlateCandidate(
      candidate,
      diameterMeters: diameter,
    );
    if (!identical(next, widget.result)) {
      widget.onResultChanged(next);
    }
  }

  void _openConfirmation(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppColors.surface,
      isScrollControlled: true,
      builder: (_) => _PlateConfirmationSheet(
        clip: widget.clip,
        reference: _reference,
        calibration: _calibration,
        initialDiameter: _impliedDiameter,
        onConfirm: (diameter) {
          final next = widget.result.rescaleToPlateDiameter(diameter);
          if (!identical(next, widget.result)) {
            widget.onResultChanged(next);
          }
          // Remember the choice for the rest of the session so the next clip from the
          // same rack opens on the same plate size.
          ref.read(confirmedPlateDiameterProvider.notifier).set(diameter);
        },
      ),
    );
  }

  static String _millimetres(double meters) => '${(meters * 1000).round()} mm';
}

/// The saved still, with a ring drawn around every plate the app found.
///
/// The ring is the whole point: it converts "the app used a plate" into "the app used
/// *that* plate", which the athlete can accept or reject in half a second. Rings are
/// tappable because seeing that the circled object is a knee is useless if the only
/// recourse is to type a diameter.
class _PosterPreview extends ConsumerWidget {
  const _PosterPreview({
    required this.clip,
    required this.reference,
    required this.candidates,
    required this.isPlate,
    required this.onSelect,
  });

  final VideoClip clip;
  final PlateReference? reference;
  final List<PlateReference> candidates;
  final bool isPlate;
  final ValueChanged<PlateReference> onSelect;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final posterPath = clip.posterRelativePath;
    if (posterPath == null) {
      return const SizedBox.shrink();
    }

    final storage = ref.watch(videoStorageProvider);
    return FutureBuilder<File>(
      future: storage.resolve(posterPath),
      builder: (context, snapshot) {
        final file = snapshot.data;
        if (file == null) {
          return const SizedBox.shrink();
        }
        // Match the clip's own shape instead of a fixed box. With `contain` inside a
        // different shape the image is letterboxed, and a normalised plate coordinate no
        // longer lands where the plate is — the ring drifts off the plate it describes,
        // which is worse than no ring.
        return ClipRRect(
          borderRadius: BorderRadius.circular(AppSpacing.md),
          child: AspectRatio(
            aspectRatio: clip.aspectRatio,
            child: LayoutBuilder(
              builder: (context, constraints) {
                final box = Size(
                  constraints.maxWidth,
                  constraints.maxHeight,
                );
                return GestureDetector(
                  onTapDown: (details) {
                    final hit = _hitTest(details.localPosition, box);
                    if (hit != null && !identical(hit, reference)) {
                      onSelect(hit);
                    }
                  },
                  child: Stack(
                    fit: StackFit.expand,
                    children: <Widget>[
                      FutureBuilder<bool>(
                        future: file.exists(),
                        builder: (context, exists) {
                          if (exists.data != true) {
                            return const ColoredBox(color: AppColors.surface);
                          }
                          return Image.file(
                            file,
                            // `contain` never crops, so a ring can never be drawn on an
                            // area the frame does not actually show.
                            fit: BoxFit.contain,
                            // The poster is a convenience; a decode failure must not
                            // blank the card the numbers live in.
                            errorBuilder: (_, _, _) =>
                                const ColoredBox(color: AppColors.surface),
                          );
                        },
                      ),
                      if (candidates.isNotEmpty)
                        CustomPaint(
                          painter: _PlateRingPainter(
                            candidates: candidates,
                            selected: reference,
                            isActive: isPlate,
                          ),
                        ),
                    ],
                  ),
                );
              },
            ),
          ),
        );
      },
    );
  }

  /// Multiple of the plate radius that counts as a tap on that plate.
  static const double _tapToleranceFactor = 1.6;

  /// Finds the candidate whose ring the tap landed nearest to.
  ///
  /// Tolerance is generous on purpose: a plate can be a few percent of the frame, and
  /// demanding a pixel-perfect hit on a 20 px circle is a worse experience than
  /// occasionally snapping to a neighbour the athlete can see and correct.
  PlateReference? _hitTest(Offset position, Size box) {
    final shortEdge = box.width < box.height ? box.width : box.height;
    PlateReference? best;
    var bestDistance = double.infinity;
    for (final candidate in candidates) {
      final centre = Offset(
        candidate.centerX * box.width,
        candidate.centerY * box.height,
      );
      final distance = (position - centre).distance;
      final tolerance = candidate.radiusFraction * shortEdge * _tapToleranceFactor;
      if (distance <= tolerance && distance < bestDistance) {
        bestDistance = distance;
        best = candidate;
      }
    }
    return best;
  }
}

/// Draws a ring around every detected plate, highlighting the one in use.
///
/// Unselected rings are muted rather than hidden: the athlete needs to see the
/// alternatives to know they can be chosen.
class _PlateRingPainter extends CustomPainter {
  const _PlateRingPainter({
    required this.candidates,
    required this.selected,
    required this.isActive,
  });

  final List<PlateReference> candidates;
  final PlateReference? selected;
  final bool isActive;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) {
      return;
    }

    final shortEdge = size.width < size.height ? size.width : size.height;
    final selectedColour = isActive ? AppColors.accent : AppColors.warning;

    for (final candidate in candidates) {
      final isSelected = identical(candidate, selected) || candidate == selected;
      final centre = Offset(
        candidate.centerX * size.width,
        candidate.centerY * size.height,
      );
      final radius = candidate.radiusFraction * shortEdge;
      final colour = isSelected ? selectedColour : AppColors.textMuted;

      canvas
        ..drawCircle(
          centre,
          radius,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = isSelected ? _selectedStrokeWidth : _idleStrokeWidth
            ..color = colour,
        )
        ..drawCircle(centre, _dotRadius, Paint()..color = colour);
    }
  }

  static const double _selectedStrokeWidth = 2.4;
  static const double _idleStrokeWidth = 1.4;
  static const double _dotRadius = 2.5;

  @override
  bool shouldRepaint(covariant _PlateRingPainter oldDelegate) =>
      oldDelegate.candidates != candidates ||
      oldDelegate.selected != selected ||
      oldDelegate.isActive != isActive;
}

/// Numbered buttons for choosing between several detected plates.
///
/// Duplicates what the rings already say, deliberately: rings are small targets on a
/// phone, and the numbers also carry the frame count, which is the reason one candidate is
/// trusted over another.
class _CandidatePicker extends StatelessWidget {
  const _CandidatePicker({
    required this.candidates,
    required this.selected,
    required this.onSelect,
  });

  final List<PlateReference> candidates;
  final PlateReference? selected;
  final ValueChanged<PlateReference> onSelect;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          '${candidates.length} plates found · tap the right one',
          style: textTheme.labelSmall,
        ),
        const SizedBox(height: AppSpacing.xs),
        Wrap(
          spacing: AppSpacing.sm,
          runSpacing: AppSpacing.sm,
          children: <Widget>[
            for (var i = 0; i < candidates.length; i++)
              _CandidateChip(
                label: 'Plate ${i + 1} · '
                    '${(candidates[i].presence * 100).round()}%',
                selected:
                    identical(candidates[i], selected) ||
                    candidates[i] == selected,
                onTap: () => onSelect(candidates[i]),
              ),
          ],
        ),
      ],
    );
  }
}

class _CandidateChip extends StatelessWidget {
  const _CandidateChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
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
            label,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: selected ? AppColors.accent : AppColors.textSecondary,
            ),
          ),
        ),
      ),
    );
  }
}

/// Bottom sheet where the athlete confirms which plate the app should trust.
class _PlateConfirmationSheet extends StatefulWidget {
  const _PlateConfirmationSheet({
    required this.clip,
    required this.reference,
    required this.calibration,
    required this.initialDiameter,
    required this.onConfirm,
  });

  final VideoClip clip;
  final PlateReference? reference;
  final ScaleCalibration calibration;
  final double? initialDiameter;
  final ValueChanged<double> onConfirm;

  @override
  State<_PlateConfirmationSheet> createState() => _PlateConfirmationSheetState();
}

class _PlateConfirmationSheetState extends State<_PlateConfirmationSheet> {
  late double _diameter = _initialIndex();

  /// Snaps the current scale onto the closest standard diameter, so the sheet opens on a
  /// real plate size rather than a computed oddity like 437 mm.
  double _initialIndex() {
    final current = widget.initialDiameter ?? PlateGeometry.olympicPlateDiameterMeters;
    var best = PlateGeometry.standardPlateDiametersMeters.first;
    var bestDelta = double.infinity;
    for (final option in PlateGeometry.standardPlateDiametersMeters) {
      final delta = (option - current).abs();
      if (delta < bestDelta) {
        bestDelta = delta;
        best = option;
      }
    }
    return best;
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final reference = widget.reference;

    return SafeArea(
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          AppSpacing.lg,
          AppSpacing.lg,
          AppSpacing.lg,
          // Keyboard inset, so the diameter chips are not hidden behind the keyboard
          // when the sheet is opened on a short screen.
          AppSpacing.lg + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text('Which plate?', style: textTheme.titleMedium),
            const SizedBox(height: AppSpacing.xxs),
            Text(
              reference == null
                  ? 'No plate was found in this clip, so the app used your height in '
                        'frame instead.'
                  : 'The app measured the circled plate. If the ring is on a different '
                        'plate, or the plate is a different size, change it here.',
              style: textTheme.bodySmall,
            ),
            if (reference != null) ...<Widget>[
              const SizedBox(height: AppSpacing.md),
              _SheetSummary(reference: reference, calibration: widget.calibration),
              const SizedBox(height: AppSpacing.lg),
              Text('Plate diameter', style: textTheme.labelSmall),
              const SizedBox(height: AppSpacing.sm),
              Wrap(
                spacing: AppSpacing.sm,
                runSpacing: AppSpacing.sm,
                children: <Widget>[
                  for (final option in PlateGeometry.standardPlateDiametersMeters)
                    _DiameterChip(
                      millimetres: (option * 1000).round(),
                      selected: (_diameter - option).abs() < 1e-6,
                      onTap: () => setState(() => _diameter = option),
                    ),
                ],
              ),
              const SizedBox(height: AppSpacing.sm),
              Text(
                'Competition plates are 450 mm. Smaller training and change plates are '
                'not, and using the wrong size scales every velocity.',
                style: textTheme.labelSmall,
              ),
            ],
            const SizedBox(height: AppSpacing.lg),
            Row(
              children: <Widget>[
                Expanded(
                  child: AppButton(
                    label: 'Cancel',
                    tone: AppButtonTone.ghost,
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ),
                if (reference != null) ...<Widget>[
                  const SizedBox(width: AppSpacing.md),
                  Expanded(
                    flex: 2,
                    child: AppButton(
                      label: 'Use ${(_diameter * 1000).round()} mm',
                      icon: Icons.check_rounded,
                      onPressed: () {
                        widget.onConfirm(_diameter);
                        Navigator.of(context).pop();
                      },
                    ),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _SheetSummary extends StatelessWidget {
  const _SheetSummary({required this.reference, required this.calibration});

  final PlateReference reference;
  final ScaleCalibration calibration;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final impliedDiameter =
        reference.diameterMetersFor(calibration.metersPerShortEdge);

    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: AppColors.surfaceHigh.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(AppRadius.md),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          _SummaryRow(
            label: 'Frames with a plate',
            value: '${reference.detectedFrames} · '
                '${(reference.presence * 100).round()}%',
          ),
          _SummaryRow(
            label: 'Currently assumed',
            value: impliedDiameter > 0
                ? '${(impliedDiameter * 1000).round()} mm'
                : 'Not applied',
          ),
          _SummaryRow(
            label: 'Scale',
            value: calibration.isUsable
                ? '${Formatters.meters(calibration.metersPerShortEdge)} m per frame'
                : 'Unusable',
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(
            'A ring is drawn where the plate was detected. Compare it with the video '
            'before confirming.',
            style: textTheme.labelSmall,
          ),
        ],
      ),
    );
  }
}

class _SummaryRow extends StatelessWidget {
  const _SummaryRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.xxs),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Text(label, style: Theme.of(context).textTheme.labelSmall),
          ),
          Text(value, style: Theme.of(context).textTheme.labelSmall),
        ],
      ),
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
          : AppColors.surfaceHigh,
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

/// The plate size the athlete last confirmed.
///
/// In-memory only on purpose: it is a session hint, not a preference, and persisting it
/// would make one gym's plates silently govern a clip filmed somewhere else.
class ConfirmedPlateDiameter extends Notifier<double?> {
  @override
  double? build() => null;

  void set(double? diameterMeters) => state = diameterMeters;
}

final confirmedPlateDiameterProvider =
    NotifierProvider<ConfirmedPlateDiameter, double?>(
      ConfirmedPlateDiameter.new,
    );
