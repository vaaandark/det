import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import '../../core/settings.dart';
import '../../core/sliding_sync.dart';
import '../../l10n/l10n.dart';
import '../../ui/controllers.dart';
import '../../ui/det_switch.dart';
import '../../ui/theme.dart';
import '../../ui/toast.dart';

import '../../core/error_log.dart';

/// Cinny-style Developer Tools for inspecting Room State Events, Room Account
/// Data, and Global Account Data, and sending custom state events.
class DevToolsPage extends StatefulWidget {
  const DevToolsPage({super.key, required this.client, this.room});

  final Client client;
  final Room? room;

  @override
  State<DevToolsPage> createState() => _DevToolsPageState();
}

class _DevToolsPageState extends State<DevToolsPage> {
  final _filter = TextEditingController();
  String _query = '';
  List<_StateEntry>? _remoteState;
  bool _loadingState = false;

  @override
  void initState() {
    super.initState();
    if (widget.room != null) {
      _loadRemoteState();
    }
  }

  Future<void> _loadRemoteState() async {
    final room = widget.room;
    if (room == null) return;
    setState(() => _loadingState = true);
    try {
      final events = await widget.client.getRoomState(room.id);
      if (!mounted) return;
      setState(() {
        _remoteState = [
          for (final ev in events)
            _StateEntry(
              type: ev.type,
              stateKey: ev.stateKey ?? '',
              json: ev.toJson(),
            ),
        ];
        _loadingState = false;
      });
    } on Object catch (e, s) {
      DetErrorLog.warn('dev_tools_page:60', e, s);
      // Fall back to locally cached room.states when offline or in tests.
      if (mounted) setState(() => _loadingState = false);
    }
  }

  @override
  void dispose() {
    _filter.dispose();
    super.dispose();
  }

  List<_StateEntry> _stateEntries(Room room) {
    final entries = <_StateEntry>[];
    final remote = _remoteState;
    if (remote != null) {
      entries.addAll(remote);
    } else {
      for (final byType in room.states.entries) {
        for (final byKey in byType.value.entries) {
          final ev = byKey.value;
          entries.add(
            _StateEntry(
              type: byType.key,
              stateKey: byKey.key,
              json: ev.toJson(),
            ),
          );
        }
      }
    }
    entries.sort((a, b) {
      final cmp = a.type.compareTo(b.type);
      return cmp != 0 ? cmp : a.stateKey.compareTo(b.stateKey);
    });
    if (_query.isEmpty) return entries;
    final q = _query.toLowerCase();
    return entries
        .where(
          (e) =>
              e.type.toLowerCase().contains(q) ||
              e.stateKey.toLowerCase().contains(q),
        )
        .toList();
  }

  List<_AccountEntry> _accountEntries() {
    final entries = <_AccountEntry>[];
    final room = widget.room;
    if (room != null) {
      for (final item in room.roomAccountData.entries) {
        entries.add(
          _AccountEntry(
            scope: 'room',
            type: item.key,
            json: item.value.toJson(),
          ),
        );
      }
    }
    for (final item in widget.client.accountData.entries) {
      entries.add(
        _AccountEntry(
          scope: 'global',
          type: item.key,
          json: item.value.toJson(),
        ),
      );
    }
    entries.sort((a, b) {
      final cmp = a.scope.compareTo(b.scope);
      return cmp != 0 ? cmp : a.type.compareTo(b.type);
    });
    if (_query.isEmpty) return entries;
    final q = _query.toLowerCase();
    return entries
        .where(
          (e) =>
              e.type.toLowerCase().contains(q) ||
              e.scope.toLowerCase().contains(q),
        )
        .toList();
  }

  void _inspectJson(String title, Map<String, Object?> data) {
    final pretty = const JsonEncoder.withIndent('  ').convert(data);
    final copiedText = context.l10n.copied;
    showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(title, maxLines: 2, overflow: TextOverflow.ellipsis),
        content: SizedBox(
          width: 560,
          child: SingleChildScrollView(
            child: SelectableText(
              pretty,
              style: const TextStyle(
                fontFamily: 'monospace',
                fontSize: 12,
                height: 1.45,
              ),
            ),
          ),
        ),
        actions: [
          TextButton.icon(
            onPressed: () async {
              HapticFeedback.selectionClick();
              await Clipboard.setData(ClipboardData(text: pretty));
              if (!dialogContext.mounted) return;
              DetToast.show(dialogContext, copiedText);
              Navigator.pop(dialogContext);
            },
            icon: const Icon(Icons.copy, size: 16),
            label: Text(dialogContext.l10n.copy),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text(dialogContext.l10n.close),
          ),
        ],
      ),
    );
  }

  Future<void> _sendStateEvent(Room room) async {
    final typeCtrl = TextEditingController();
    final keyCtrl = TextEditingController();
    final bodyCtrl = TextEditingController(text: '{\n  \n}');
    String? errorText;

    final payload =
        await showDialog<
          ({String type, String key, Map<String, Object?> content})
        >(
          context: context,
          builder: (dialogContext) => StatefulBuilder(
            builder: (dialogContext, setDialogState) => AlertDialog(
              title: Text(dialogContext.l10n.sendStateEvent),
              content: SizedBox(
                width: 440,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      TextField(
                        controller: typeCtrl,
                        autofocus: true,
                        decoration: InputDecoration(
                          labelText: dialogContext.l10n.eventType,
                          hintText: 'm.room.topic',
                        ),
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: keyCtrl,
                        decoration: InputDecoration(
                          labelText: dialogContext.l10n.stateKey,
                        ),
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: bodyCtrl,
                        minLines: 4,
                        maxLines: 10,
                        style: const TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 12.5,
                        ),
                        decoration: InputDecoration(
                          labelText: dialogContext.l10n.eventContentJson,
                          errorText: errorText,
                          alignLabelWithHint: true,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext),
                  child: Text(dialogContext.l10n.cancel),
                ),
                FilledButton(
                  onPressed: () {
                    final type = typeCtrl.text.trim();
                    if (type.isEmpty) return;
                    try {
                      final decoded = jsonDecode(bodyCtrl.text);
                      if (decoded is! Map) {
                        setDialogState(
                          () => errorText = dialogContext.l10n.invalidJson,
                        );
                        return;
                      }
                      Navigator.pop(dialogContext, (
                        type: type,
                        key: keyCtrl.text,
                        content: Map<String, Object?>.from(decoded),
                      ));
                    } on Object catch (e, s) {
                      DetErrorLog.warn('dev_tools_page:261', e, s);
                      setDialogState(
                        () => errorText = dialogContext.l10n.invalidJson,
                      );
                    }
                  },
                  child: Text(dialogContext.l10n.send),
                ),
              ],
            ),
          ),
        );
    disposeControllerLater(typeCtrl);
    disposeControllerLater(keyCtrl);
    disposeControllerLater(bodyCtrl);
    if (payload == null || !mounted) return;

    try {
      await widget.client.setRoomStateWithKey(
        room.id,
        payload.type,
        payload.key,
        payload.content,
      );
      await _loadRemoteState();
      if (!mounted) return;
      DetToast.show(context, context.l10n.stateEventSent);
    } catch (error) {
      if (!mounted) return;
      DetToast.show(context, context.l10n.actionFailed('$error'));
    }
  }

  Widget _filterBar(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      child: TextField(
        controller: _filter,
        onChanged: (value) => setState(() => _query = value.trim()),
        decoration: InputDecoration(
          hintText: context.l10n.filterEvents,
          prefixIcon: const Icon(Icons.search, size: 18),
          suffixIcon: _query.isEmpty
              ? null
              : IconButton(
                  onPressed: () {
                    _filter.clear();
                    setState(() => _query = '');
                  },
                  icon: const Icon(Icons.close, size: 16),
                ),
          isDense: true,
        ),
      ),
    );
  }

  Widget _buildStateList(Room room) {
    final palette = context.det;
    final items = _stateEntries(room);
    return Column(
      children: [
        _filterBar(context),
        if (_loadingState && _remoteState == null)
          const LinearProgressIndicator(minHeight: 2),
        Expanded(
          child: RefreshIndicator(
            onRefresh: _loadRemoteState,
            child: ListView.separated(
              physics: const AlwaysScrollableScrollPhysics(),
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
              itemCount: items.length,
              separatorBuilder: (_, _) => const SizedBox(height: 6),
              itemBuilder: (context, index) {
                final item = items[index];
                return Material(
                  color: palette.surface,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                    side: BorderSide(color: palette.line),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: ListTile(
                    dense: true,
                    title: Text(
                      item.type,
                      style: Theme.of(context).textTheme.bodyMedium
                          ?.copyWith(fontFamily: 'monospace', fontSize: 13),
                    ),
                    subtitle: item.stateKey.isEmpty
                        ? null
                        : Text(
                            item.stateKey,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.labelSmall,
                          ),
                    trailing: Icon(
                      Icons.data_object,
                      size: 18,
                      color: palette.textDim,
                    ),
                    onTap: () => _inspectJson(
                      item.stateKey.isEmpty
                          ? item.type
                          : '${item.type} (${item.stateKey})',
                      item.json,
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ],
    );
  }

  Widget _syncEngineCard(BuildContext context) {
    final palette = context.det;
    final settings = AppSettingsScope.maybeOf(context);
    final controller = SlidingSyncController.instance;
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final isSliding = controller.isSlidingSyncActive;
        final autoMode =
            (settings?.syncTransportMode ?? controller.mode) ==
            SyncTransportMode.auto;
        final total = controller.totalRoomsCount;
        final windowText = total != null
            ? '${context.l10n.syncEngineWindow(controller.roomRangeEnd)} / $total'
            : context.l10n.syncEngineWindow(controller.roomRangeEnd);
        final details = <String>[
          if (isSliding) windowText,
          if (isSliding)
            context.l10n.syncEngineSubscriptions(
              controller.subscribedRoomIds.length,
            ),
          if (isSliding && controller.pos != null) 'pos=${controller.pos}',
          if (!isSliding && controller.lastFallbackReason != null)
            controller.lastFallbackReason!,
        ];

        return Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: Container(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
            decoration: BoxDecoration(
              color: palette.surface,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: palette.line),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      isSliding ? Icons.bolt_rounded : Icons.sync_rounded,
                      size: 18,
                      color: isSliding ? palette.accent : palette.textDim,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        context.l10n.syncEngineTitle,
                        style: Theme.of(context).textTheme.titleSmall
                            ?.copyWith(fontWeight: FontWeight.w600),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: isSliding
                            ? palette.accent.withValues(alpha: 0.14)
                            : palette.surfaceHigh,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        isSliding
                            ? context.l10n.syncEngineSlidingSync
                            : context.l10n.syncEngineStandard,
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: isSliding ? palette.accent : palette.textDim,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: () {
                    final next = autoMode
                        ? SyncTransportMode.standardOnly
                        : SyncTransportMode.auto;
                    unawaited(settings?.setSyncTransportMode(next));
                    unawaited(controller.setMode(next));
                  },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                context.l10n.syncEngineAutoPrefer,
                                style: Theme.of(context).textTheme.bodyMedium,
                              ),
                              const SizedBox(height: 2),
                              Text(
                                context.l10n.syncEngineAutoHint,
                                style: Theme.of(context).textTheme.labelSmall
                                    ?.copyWith(color: palette.textDim),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 10),
                        DetSwitch(value: autoMode, interactive: false),
                      ],
                    ),
                  ),
                ),
                if (details.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(
                    details.join(' · '),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      fontFamily: 'monospace',
                      fontSize: 11,
                      color: palette.textDim,
                    ),
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildAccountList() {
    final palette = context.det;
    final items = _accountEntries();
    return Column(
      children: [
        if (widget.room == null) _syncEngineCard(context),
        _filterBar(context),
        if (_loadingState && _remoteState == null)
          const LinearProgressIndicator(minHeight: 2),
        Expanded(
          child: ListView.separated(
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
            itemCount: items.length,
            separatorBuilder: (_, _) => const SizedBox(height: 6),
            itemBuilder: (context, index) {
              final item = items[index];
              return Material(
                color: palette.surface,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                  side: BorderSide(color: palette.line),
                ),
                clipBehavior: Clip.antiAlias,
                child: ListTile(
                  dense: true,
                  leading: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: palette.surfaceHigh,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      item.scope,
                      style: Theme.of(context).textTheme.labelSmall
                          ?.copyWith(fontSize: 10.5, color: palette.accent),
                    ),
                  ),
                  title: Text(
                    item.type,
                    style: Theme.of(context).textTheme.bodyMedium
                        ?.copyWith(fontFamily: 'monospace', fontSize: 13),
                  ),
                  trailing: Icon(
                    Icons.data_object,
                    size: 18,
                    color: palette.textDim,
                  ),
                  onTap: () => _inspectJson(item.type, item.json),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.det;
    final room = widget.room;
    if (room == null) {
      return Scaffold(
        backgroundColor: palette.ink,
        appBar: AppBar(
          title: Text(context.l10n.devTools),
          bottom: PreferredSize(
            preferredSize: const Size.fromHeight(1),
            child: Divider(height: 1, color: palette.line),
          ),
        ),
        body: _buildAccountList(),
      );
    }

    return DefaultTabController(
      length: 2,
      child: Scaffold(
        backgroundColor: palette.ink,
        appBar: AppBar(
          title: Text(context.l10n.devTools),
          actions: [
            IconButton(
              tooltip: context.l10n.sendStateEvent,
              onPressed: () => _sendStateEvent(room),
              icon: const Icon(Icons.add_box_outlined, size: 20),
            ),
            const SizedBox(width: 4),
          ],
          bottom: TabBar(
            dividerColor: palette.line,
            indicatorColor: palette.accent,
            labelColor: palette.accent,
            unselectedLabelColor: palette.textDim,
            tabs: [
              Tab(text: context.l10n.roomStateEvents),
              Tab(text: context.l10n.accountData),
            ],
          ),
        ),
        body: TabBarView(
          children: [_buildStateList(room), _buildAccountList()],
        ),
      ),
    );
  }
}

class _StateEntry {
  const _StateEntry({
    required this.type,
    required this.stateKey,
    required this.json,
  });

  final String type;
  final String stateKey;
  final Map<String, Object?> json;
}

class _AccountEntry {
  const _AccountEntry({
    required this.scope,
    required this.type,
    required this.json,
  });

  final String scope;
  final String type;
  final Map<String, Object?> json;
}
