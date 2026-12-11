import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import '../core/network_monitor.dart';
import '../l10n/l10n.dart';
import 'theme.dart';

/// Live connection indicator dot in the sidebar/footer.
///
/// Reflects real Matrix sync & OS connectivity state instead of a static dot,
/// and lets the user tap to trigger an immediate reconnect.
class SyncStatusDot extends StatelessWidget {
  const SyncStatusDot({super.key, this.client});

  final Client? client;

  @override
  Widget build(BuildContext context) {
    final controller = DetNetworkController.instance;
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final palette = context.det;
        final l10n = context.l10n;
        final (color, tooltip) = switch (controller.state) {
          SyncConnectionState.connected => (
            palette.accent,
            l10n.connectionSynced,
          ),
          SyncConnectionState.connecting || SyncConnectionState.reconnecting =>
            (palette.secondary, l10n.connectionReconnecting),
          SyncConnectionState.offline => (
            palette.danger,
            l10n.connectionOffline,
          ),
          SyncConnectionState.error => (
            palette.danger,
            l10n.connectionSyncError,
          ),
        };
        return Tooltip(
          message: tooltip,
          child: InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: client == null
                ? null
                : () => DetNetworkController.instance.reconnectNow(client),
            child: Padding(
              padding: const EdgeInsets.all(4),
              child: Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(color: color, shape: BoxShape.circle),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Non-intrusive top status strip shown ONLY when offline, reconnecting, or
/// recovering from a sync error, with a one-tap "Reconnect" action.
class ConnectionStatusBanner extends StatelessWidget {
  const ConnectionStatusBanner({super.key, required this.client});

  final Client client;

  @override
  Widget build(BuildContext context) {
    final controller = DetNetworkController.instance;
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final state = controller.state;
        if (state == SyncConnectionState.connected ||
            state == SyncConnectionState.connecting) {
          return const SizedBox.shrink();
        }
        final palette = context.det;
        final textTheme = Theme.of(context).textTheme;
        final l10n = context.l10n;
        final isReconnecting = state == SyncConnectionState.reconnecting;
        final isOffline = state == SyncConnectionState.offline;
        final tint = isReconnecting ? palette.secondary : palette.danger;
        final label = isOffline
            ? l10n.connectionOffline
            : isReconnecting
            ? l10n.connectionReconnecting
            : l10n.connectionSyncError;

        return Container(
          padding: const EdgeInsets.fromLTRB(14, 6, 8, 6),
          decoration: BoxDecoration(
            color: tint.withValues(alpha: 0.10),
            border: Border(
              bottom: BorderSide(color: tint.withValues(alpha: 0.25)),
            ),
          ),
          child: Row(
            children: [
              if (isReconnecting)
                SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2, color: tint),
                )
              else
                Icon(
                  isOffline ? Icons.wifi_off_rounded : Icons.cloud_off_outlined,
                  size: 15,
                  color: tint,
                ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.labelSmall?.copyWith(
                    color: palette.text,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
              if (!isReconnecting)
                TextButton(
                  onPressed: () =>
                      DetNetworkController.instance.reconnectNow(client),
                  style: TextButton.styleFrom(
                    foregroundColor: tint,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: Text(l10n.reconnectNow),
                ),
            ],
          ),
        );
      },
    );
  }
}
