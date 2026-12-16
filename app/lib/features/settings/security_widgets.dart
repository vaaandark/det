import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../../ui/theme.dart';

/// Single E2EE capability status row (enabled/disabled check indicator).
class SecurityStatusRow extends StatelessWidget {
  const SecurityStatusRow({super.key, required this.label, required this.ok});

  final String label;
  final bool ok;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Icon(
            ok ? Icons.check_circle_outline : Icons.radio_button_unchecked,
            size: 18,
            color: ok ? context.det.accent : context.det.textDim,
          ),
          const SizedBox(width: 10),
          Text(label),
          const Spacer(),
          Text(
            ok ? context.l10n.enabled : context.l10n.disabled,
            style: TextStyle(
              fontSize: 12,
              color: ok ? context.det.accent : context.det.textDim,
            ),
          ),
        ],
      ),
    );
  }
}

/// Tinted callout banner used across `SecurityPage` for health & warning states.
class SecurityBanner extends StatelessWidget {
  const SecurityBanner({
    super.key,
    required this.icon,
    required this.color,
    required this.title,
    required this.detail,
  });

  final IconData icon;
  final Color color;
  final String title;
  final String detail;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: color.withValues(alpha: 0.28)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: color, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(color: color, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 3),
                Text(
                  detail,
                  style: TextStyle(
                    color: context.det.textDim,
                    fontSize: 12.5,
                    height: 1.45,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Compact pill tag for device attributes (current session, verified, etc.).
class SecurityTag extends StatelessWidget {
  const SecurityTag({super.key, required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: context.det.surfaceHigh,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: context.det.line),
      ),
      child: Text(
        text,
        style: TextStyle(fontSize: 11, color: context.det.textDim),
      ),
    );
  }
}
