import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'theme.dart';

/// Crisp tap-only pill toggle matching det's palette.
///
/// Unlike Material's [Switch], [DetSwitch] does not attach a horizontal drag
/// recognizer that competes with modal sheets or makes taps feel drag-based.
/// When embedded inside a full-row [InkWell], set [interactive] to `false` so
/// tapping anywhere on the row or switch toggles cleanly once.
class DetSwitch extends StatelessWidget {
  const DetSwitch({
    super.key,
    required this.value,
    this.onChanged,
    this.interactive = true,
  });

  final bool value;
  final ValueChanged<bool>? onChanged;
  final bool interactive;

  @override
  Widget build(BuildContext context) {
    final palette = context.det;
    final enabled = !interactive || onChanged != null;
    final trackColor = value ? palette.accent : palette.inkSoft;
    final borderColor = value ? palette.accent : palette.line;
    final thumbColor = value
        ? Theme.of(context).colorScheme.onPrimary
        : palette.textDim;

    final pill = AnimatedContainer(
      duration: const Duration(milliseconds: 160),
      curve: Curves.easeOutCubic,
      width: 44,
      height: 25,
      padding: const EdgeInsets.all(2.5),
      decoration: BoxDecoration(
        color: trackColor,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: borderColor, width: 1.2),
      ),
      child: AnimatedAlign(
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOutCubic,
        alignment: value ? Alignment.centerRight : Alignment.centerLeft,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOutCubic,
          width: value ? 18 : 16,
          height: value ? 18 : 16,
          decoration: BoxDecoration(color: thumbColor, shape: BoxShape.circle),
        ),
      ),
    );

    if (!interactive) {
      return IgnorePointer(
        child: Semantics(toggled: value, child: pill),
      );
    }

    return Semantics(
      toggled: value,
      enabled: enabled,
      button: true,
      child: Opacity(
        opacity: enabled ? 1 : 0.45,
        child: InkWell(
          onTap: onChanged == null
              ? null
              : () {
                  HapticFeedback.selectionClick();
                  onChanged!(!value);
                },
          borderRadius: BorderRadius.circular(999),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 4),
            child: pill,
          ),
        ),
      ),
    );
  }
}
