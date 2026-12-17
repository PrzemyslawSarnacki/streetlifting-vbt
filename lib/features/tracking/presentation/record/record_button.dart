import 'package:flutter/material.dart';

import '../../../../core/theme/app_colors.dart';

/// The primary capture control.
///
/// Deliberately oversized (88 dp) with a generous 120 dp touch area: it is
/// pressed with chalky, shaky hands between reps, often without looking. A
/// standard 48 dp button is the wrong shape for that context.
class RecordButton extends StatefulWidget {
  const RecordButton({
    super.key,
    required this.isRecording,
    required this.onPressed,
    this.enabled = true,
  });

  final bool isRecording;
  final bool enabled;
  final VoidCallback onPressed;

  /// Visual diameter of the button.
  static const double diameter = 88;

  /// Overall hit target, larger than the visual button.
  static const double hitTarget = 120;

  @override
  State<RecordButton> createState() => _RecordButtonState();
}

class _RecordButtonState extends State<RecordButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  );

  @override
  void initState() {
    super.initState();
    if (widget.isRecording) {
      _pulse.repeat(reverse: true);
    }
  }

  @override
  void didUpdateWidget(covariant RecordButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isRecording && !_pulse.isAnimating) {
      _pulse.repeat(reverse: true);
    } else if (!widget.isRecording && _pulse.isAnimating) {
      _pulse.stop();
      _pulse.value = 0;
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: widget.isRecording ? 'Stop recording' : 'Start recording',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.enabled ? widget.onPressed : null,
        child: SizedBox(
          height: RecordButton.hitTarget,
          width: RecordButton.hitTarget,
          child: Center(
            child: AnimatedBuilder(
              animation: _pulse,
              builder: (context, child) {
                final glow = widget.isRecording ? _pulse.value : 0.0;
                return Container(
                  height: RecordButton.diameter + glow * 12,
                  width: RecordButton.diameter + glow * 12,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: Colors.transparent,
                    border: Border.all(
                      color: AppColors.textPrimary.withValues(
                        alpha: widget.isRecording ? 0.5 + glow * 0.4 : 0.7,
                      ),
                      width: 3,
                    ),
                  ),
                  child: Center(child: child),
                );
              },
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                curve: Curves.easeOut,
                height: widget.isRecording ? 34 : 66,
                width: widget.isRecording ? 34 : 66,
                decoration: BoxDecoration(
                  color: widget.enabled
                      ? AppColors.danger
                      : AppColors.danger.withValues(alpha: 0.35),
                  // Square while recording reads unmistakably as "stop".
                  borderRadius: BorderRadius.circular(
                    widget.isRecording ? 8 : 999,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
