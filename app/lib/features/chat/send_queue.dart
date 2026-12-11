import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import '../../l10n/l10n.dart';
import '../../ui/theme.dart';

/// Snapshot of local-echo events in a room that are currently queued or failed.
class SendQueueSummary {
  const SendQueueSummary({required this.pending, required this.failed});

  final List<Event> pending;
  final List<Event> failed;

  bool get hasItems => pending.isNotEmpty || failed.isNotEmpty;
  int get totalCount => pending.length + failed.length;
}

/// Collects unsent (`EventStatus.sending`) and failed (`EventStatus.error`)
/// events in chronological oldest-first order so retries preserve message order.
SendQueueSummary summarizeSendQueue(Iterable<Event> events) {
  final pending = <Event>[];
  final failed = <Event>[];
  for (final event in events) {
    if (event.status == EventStatus.error) {
      failed.add(event);
    } else if (event.status == EventStatus.sending) {
      pending.add(event);
    }
  }
  int byChronology(Event a, Event b) {
    final ts = a.originServerTs.compareTo(b.originServerTs);
    return ts != 0 ? ts : a.eventId.compareTo(b.eventId);
  }

  pending.sort(byChronology);
  failed.sort(byChronology);
  return SendQueueSummary(pending: pending, failed: failed);
}

/// Compact banner docked above the chat composer whenever local messages are
/// queued for delivery or failed to send, offering one-tap Retry All / Discard.
class SendQueueBanner extends StatelessWidget {
  const SendQueueBanner({
    super.key,
    required this.summary,
    required this.retrying,
    required this.onRetryAll,
    required this.onDiscardAll,
  });

  final SendQueueSummary summary;
  final bool retrying;
  final VoidCallback onRetryAll;
  final VoidCallback onDiscardAll;

  @override
  Widget build(BuildContext context) {
    if (!summary.hasItems) return const SizedBox.shrink();
    final palette = context.det;
    final l10n = context.l10n;
    final hasFailed = summary.failed.isNotEmpty;

    return Container(
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 6),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: BoxDecoration(
        color: hasFailed
            ? palette.danger.withValues(alpha: 0.1)
            : palette.surfaceHigh,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: hasFailed
              ? palette.danger.withValues(alpha: 0.35)
              : palette.line,
        ),
      ),
      child: Row(
        children: [
          if (hasFailed)
            Icon(Icons.cloud_off_rounded, size: 16, color: palette.danger)
          else
            SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: palette.accent,
              ),
            ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              hasFailed
                  ? l10n.sendQueueFailed(summary.failed.length)
                  : l10n.sendQueuePending(summary.pending.length),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.labelMedium
                  ?.copyWith(color: hasFailed ? palette.danger : palette.text),
            ),
          ),
          if (hasFailed) ...[
            TextButton(
              onPressed: retrying ? null : onRetryAll,
              style: TextButton.styleFrom(
                minimumSize: const Size(0, 28),
                padding: const EdgeInsets.symmetric(horizontal: 8),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: Text(l10n.sendQueueRetryAll),
            ),
            TextButton(
              onPressed: retrying ? null : onDiscardAll,
              style: TextButton.styleFrom(
                foregroundColor: palette.danger,
                minimumSize: const Size(0, 28),
                padding: const EdgeInsets.symmetric(horizontal: 8),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: Text(l10n.sendQueueDiscardAll),
            ),
          ],
        ],
      ),
    );
  }
}
