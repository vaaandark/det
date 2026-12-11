import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/push_service.dart';
import '../../l10n/l10n.dart';
import '../../ui/theme.dart';

class UnifiedPushPage extends StatelessWidget {
  const UnifiedPushPage({super.key});

  Future<void> _enable(BuildContext context) async {
    try {
      await PushService.enable();
    } catch (error) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.unifiedPushFailed('$error'))),
      );
    }
  }

  Future<void> _disable(BuildContext context) async {
    try {
      await PushService.disable();
    } catch (error) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.unifiedPushFailed('$error'))),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: Text(context.l10n.unifiedPush)),
      body: ValueListenableBuilder<PushStatus>(
        valueListenable: PushService.status,
        builder: (context, status, _) {
          return RefreshIndicator(
            onRefresh: () => PushService.refreshDistributors(),
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.all(20),
              children: [
                Text(
                  context.l10n.unifiedPushDescription,
                  style: textTheme.bodyMedium,
                ),
                const SizedBox(height: 16),
                if (!PushService.supported)
                  _box(context, context.l10n.unifiedPushUnsupported)
                else ...[
                  if (status == PushStatus.noDistributor) ...[
                    _box(
                      context,
                      '${context.l10n.unifiedPushNoDistributor}\n\n'
                      '${context.l10n.unifiedPushNoDistributorHint}',
                      danger: true,
                    ),
                    const SizedBox(height: 12),
                    OutlinedButton.icon(
                      onPressed: () => PushService.refreshDistributors(),
                      icon: const Icon(Icons.refresh),
                      label: Text(context.l10n.unifiedPushRefresh),
                    ),
                  ] else if (status == PushStatus.error) ...[
                    _box(
                      context,
                      context.l10n.unifiedPushFailed(PushService.error ?? ''),
                      danger: true,
                    ),
                    const SizedBox(height: 12),
                    OutlinedButton.icon(
                      onPressed: () => PushService.refreshDistributors(),
                      icon: const Icon(Icons.refresh),
                      label: Text(context.l10n.unifiedPushRefresh),
                    ),
                  ] else ...[
                    _box(
                      context,
                      status == PushStatus.enabled ||
                              status == PushStatus.registering
                          ? context.l10n.unifiedPushEnabled
                          : context.l10n.unifiedPushAndroidOnly,
                    ),
                    if (PushService.availableDistributors.length > 1) ...[
                      const SizedBox(height: 12),
                      Text(
                        context.l10n.unifiedPushDistributor,
                        style: Theme.of(context).textTheme.labelSmall,
                      ),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final dist in PushService.availableDistributors)
                            ChoiceChip(
                              label: Text(dist),
                              selected: dist == PushService.distributor,
                              onSelected: (selected) async {
                                if (!selected ||
                                    dist == PushService.distributor) {
                                  return;
                                }
                                try {
                                  await PushService.selectDistributor(dist);
                                } catch (error) {
                                  if (!context.mounted) return;
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      content: Text(
                                        context.l10n.unifiedPushFailed(
                                          '$error',
                                        ),
                                      ),
                                    ),
                                  );
                                }
                              },
                            ),
                        ],
                      ),
                    ] else if (PushService.distributor != null) ...[
                      const SizedBox(height: 12),
                      _field(
                        context,
                        context.l10n.unifiedPushDistributor,
                        PushService.distributor!,
                      ),
                    ],
                    if (PushService.endpoint != null) ...[
                      const SizedBox(height: 12),
                      _field(
                        context,
                        context.l10n.unifiedPushEndpoint,
                        PushService.endpoint!,
                      ),
                    ],
                    const SizedBox(height: 18),
                    if (status == PushStatus.enabled ||
                        status == PushStatus.registering ||
                        PushService.endpoint != null)
                      OutlinedButton.icon(
                        onPressed: () => _disable(context),
                        icon: const Icon(Icons.notifications_off_outlined),
                        label: Text(context.l10n.unifiedPushDisable),
                      )
                    else
                      FilledButton.icon(
                        onPressed: () => _enable(context),
                        icon: const Icon(Icons.notifications_active_outlined),
                        label: Text(context.l10n.unifiedPushEnable),
                      ),
                  ],
                ],
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _box(BuildContext context, String message, {bool danger = false}) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: danger
            ? context.det.danger.withValues(alpha: 0.08)
            : context.det.surfaceHigh,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: danger
              ? context.det.danger.withValues(alpha: 0.3)
              : context.det.line,
        ),
      ),
      child: Text(message, style: Theme.of(context).textTheme.bodySmall),
    );
  }

  Widget _field(BuildContext context, String label, String value) {
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: () async {
        HapticFeedback.selectionClick();
        await Clipboard.setData(ClipboardData(text: value));
        if (!context.mounted) return;
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(context.l10n.copied)));
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text(label, style: Theme.of(context).textTheme.labelSmall),
                const SizedBox(width: 5),
                Icon(Icons.copy_rounded, size: 12, color: context.det.textDim),
              ],
            ),
            const SizedBox(height: 4),
            Text(value, style: Theme.of(context).textTheme.bodySmall),
          ],
        ),
      ),
    );
  }
}
