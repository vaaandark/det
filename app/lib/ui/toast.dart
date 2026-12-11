import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'theme.dart';

/// Non-blocking, auto-replacing top toast displayed in the root [Overlay].
///
/// Unlike bottom [SnackBar]s, [DetToast]:
/// - Floats cleanly at the top below the status bar so it never obscures the
///   chat composer or bottom action bars.
/// - Renders in the root overlay so it remains visible above modal bottom
///   sheets and dialogs.
/// - Immediately replaces any active toast instead of queuing multiple copies.
/// - Leaves the rest of the screen interactive and supports swipe-up dismiss.
abstract final class DetToast {
  static OverlayEntry? _entry;
  static Timer? _timer;

  static void show(
    BuildContext context,
    String message, {
    String? actionLabel,
    VoidCallback? onAction,
    Duration? duration,
    bool isError = false,
  }) {
    dismiss();

    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    if (overlay == null) {
      final messenger = ScaffoldMessenger.maybeOf(context);
      if (messenger != null) {
        messenger.clearSnackBars();
        messenger.showSnackBar(
          SnackBar(
            content: Text(message),
            duration: duration ?? const Duration(milliseconds: 2400),
            action: actionLabel != null && onAction != null
                ? SnackBarAction(label: actionLabel, onPressed: onAction)
                : null,
          ),
        );
      }
      return;
    }

    final palette = context.det;
    final effectiveDuration =
        duration ??
        (actionLabel != null
            ? const Duration(milliseconds: 4500)
            : const Duration(milliseconds: 2400));

    late final OverlayEntry entry;
    entry = OverlayEntry(
      builder: (overlayContext) {
        final topInset = MediaQuery.paddingOf(overlayContext).top;
        return Positioned(
          top: topInset + 10,
          left: 16,
          right: 16,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: Dismissible(
                key: ValueKey<int>(identityHashCode(entry)),
                direction: DismissDirection.up,
                onDismissed: (_) => _removeIfCurrent(entry),
                child: Material(
                  color: palette.surfaceHigh,
                  elevation: 6,
                  shadowColor: Colors.black.withValues(alpha: 0.16),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                    side: BorderSide(
                      color: isError
                          ? palette.danger.withValues(alpha: 0.45)
                          : palette.line,
                    ),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (isError) ...[
                          Icon(
                            Icons.info_outline_rounded,
                            size: 18,
                            color: palette.danger,
                          ),
                          const SizedBox(width: 8),
                        ],
                        Flexible(
                          child: Text(
                            message,
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: palette.text,
                              fontSize: 13.5,
                              height: 1.35,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                        if (actionLabel != null && onAction != null) ...[
                          const SizedBox(width: 8),
                          TextButton(
                            onPressed: () {
                              _removeIfCurrent(entry);
                              onAction();
                            },
                            style: TextButton.styleFrom(
                              foregroundColor: palette.accent,
                              minimumSize: const Size(0, 30),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                              ),
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                            child: Text(
                              actionLabel,
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                        IconButton(
                          onPressed: () => _removeIfCurrent(entry),
                          icon: Icon(
                            Icons.close_rounded,
                            size: 16,
                            color: palette.textDim,
                          ),
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.all(4),
                          constraints: const BoxConstraints(
                            minWidth: 28,
                            minHeight: 28,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );

    _entry = entry;
    overlay.insert(entry);
    _timer = Timer(effectiveDuration, () => _removeIfCurrent(entry));
  }

  static void _removeIfCurrent(OverlayEntry entry) {
    if (_entry != entry) return;
    dismiss();
  }

  static void dismiss() {
    _timer?.cancel();
    _timer = null;
    final entry = _entry;
    _entry = null;
    if (entry != null && entry.mounted) {
      entry.remove();
    }
  }
}
