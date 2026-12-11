import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import '../../l10n/l10n.dart';
import '../../ui/theme.dart';

/// Editor for the room's `m.room.power_levels` event (Cinny's "Permissions"
/// tab): action thresholds plus per-event-type overrides.
class PermissionsPage extends StatefulWidget {
  const PermissionsPage({super.key, required this.room});

  final Room room;

  @override
  State<PermissionsPage> createState() => _PermissionsPageState();
}

class _PermissionsPageState extends State<PermissionsPage> {
  late Map<String, dynamic> _content;
  bool _busy = false;

  Room get room => widget.room;
  bool get _canEdit =>
      room.membership == Membership.join &&
      room.canChangeStateEvent(EventTypes.RoomPowerLevels);

  @override
  void initState() {
    super.initState();
    _reload();
  }

  void _reload() {
    final raw = room.getState(EventTypes.RoomPowerLevels)?.content ?? const {};
    _content = Map<String, dynamic>.from(raw);
  }

  int _actionLevel(String key, {required int fallback}) {
    final value = _content[key];
    return value is int ? value : fallback;
  }

  int _eventLevel(String type) {
    final events = _content['events'];
    if (events is Map && events[type] is int) return events[type] as int;
    return _actionLevel('state_default', fallback: 50);
  }

  int _notifyLevel() {
    final notifications = _content['notifications'];
    if (notifications is Map && notifications['room'] is int) {
      return notifications['room'] as int;
    }
    return 50;
  }

  Future<void> _saveAction(String key, int level) => _save((content) {
    content[key] = level;
  });

  Future<void> _saveEvent(String type, int level) => _save((content) {
    final events = Map<String, dynamic>.from(
      content['events'] is Map ? content['events'] as Map : const {},
    );
    events[type] = level;
    content['events'] = events;
  });

  Future<void> _saveNotify(int level) => _save((content) {
    final notifications = Map<String, dynamic>.from(
      content['notifications'] is Map
          ? content['notifications'] as Map
          : const {},
    );
    notifications['room'] = level;
    content['notifications'] = notifications;
  });

  Future<void> _save(void Function(Map<String, dynamic> content) mutate) async {
    if (!_canEdit || _busy) return;
    final next = Map<String, dynamic>.from(_content);
    mutate(next);
    setState(() => _busy = true);
    try {
      await room.client.setRoomStateWithKey(
        room.id,
        EventTypes.RoomPowerLevels,
        '',
        next,
      );
      if (!mounted) return;
      setState(() => _content = next);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(context.l10n.saved)));
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.saveFailed('$error'))),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _refresh() async {
    await room.client.oneShotSync().catchError((_) {});
    if (!mounted) return;
    setState(_reload);
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: Text(context.l10n.permissions)),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: RefreshIndicator(
            onRefresh: _refresh,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
              children: [
                if (!_canEdit)
                  Container(
                    margin: const EdgeInsets.only(bottom: 14),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: context.det.surfaceHigh,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: context.det.line),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.lock_outline,
                          size: 18,
                          color: context.det.textDim,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            context.l10n.permissionsReadOnly,
                            style: textTheme.bodySmall,
                          ),
                        ),
                      ],
                    ),
                  ),
                _sectionHeader(context, context.l10n.permissionActions),
                _card(context, [
                  _row(
                    context,
                    context.l10n.permissionSendMessages,
                    _actionLevel('events_default', fallback: 0),
                    (level) => _saveAction('events_default', level),
                    hint: context.l10n.permissionDefaultEvent,
                  ),
                  _row(
                    context,
                    context.l10n.permissionRoomSettings,
                    _actionLevel('state_default', fallback: 50),
                    (level) => _saveAction('state_default', level),
                    hint: context.l10n.permissionDefaultState,
                  ),
                  _row(
                    context,
                    context.l10n.permissionInvite,
                    _actionLevel('invite', fallback: 50),
                    (level) => _saveAction('invite', level),
                  ),
                  _row(
                    context,
                    context.l10n.permissionKick,
                    _actionLevel('kick', fallback: 50),
                    (level) => _saveAction('kick', level),
                  ),
                  _row(
                    context,
                    context.l10n.permissionBan,
                    _actionLevel('ban', fallback: 50),
                    (level) => _saveAction('ban', level),
                  ),
                  _row(
                    context,
                    context.l10n.permissionRedact,
                    _actionLevel('redact', fallback: 50),
                    (level) => _saveAction('redact', level),
                  ),
                  _row(
                    context,
                    context.l10n.permissionNotifyEveryone,
                    _notifyLevel(),
                    _saveNotify,
                  ),
                ]),
                _sectionHeader(context, context.l10n.permissionEvents),
                _card(context, [
                  for (final entry in const [
                    (EventTypes.RoomName, 'permissionRoomName'),
                    (EventTypes.RoomTopic, 'permissionRoomTopic'),
                    (EventTypes.RoomAvatar, 'permissionRoomAvatar'),
                    (EventTypes.RoomCanonicalAlias, 'permissionRoomAlias'),
                    (EventTypes.Encryption, 'permissionEncryption'),
                    (EventTypes.RoomTombstone, 'permissionRoomUpgrade'),
                    (EventTypes.SpaceChild, 'permissionSpaceChild'),
                  ])
                    _row(
                      context,
                      _eventLabel(context, entry.$2),
                      _eventLevel(entry.$1),
                      (level) => _saveEvent(entry.$1, level),
                    ),
                ]),
                const SizedBox(height: 12),
                Text(context.l10n.permissionsHint, style: textTheme.labelSmall),
              ],
            ),
          ),
        ),
      ),
    );
  }

  String _eventLabel(BuildContext context, String key) => switch (key) {
    'permissionRoomName' => context.l10n.permissionRoomName,
    'permissionRoomTopic' => context.l10n.permissionRoomTopic,
    'permissionRoomAvatar' => context.l10n.permissionRoomAvatar,
    'permissionRoomAlias' => context.l10n.permissionRoomAlias,
    'permissionEncryption' => context.l10n.permissionEncryption,
    'permissionRoomUpgrade' => context.l10n.permissionRoomUpgrade,
    _ => context.l10n.permissionSpaceChild,
  };

  Widget _sectionHeader(BuildContext context, String label) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 8, 4, 8),
      child: Text(label, style: Theme.of(context).textTheme.titleSmall),
    );
  }

  Widget _card(BuildContext context, List<Widget> rows) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: context.det.surfaceHigh,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: context.det.line),
      ),
      child: Column(
        children: [
          for (var i = 0; i < rows.length; i++) ...[
            if (i > 0)
              Divider(
                height: 1,
                indent: 14,
                endIndent: 14,
                color: context.det.line,
              ),
            rows[i],
          ],
        ],
      ),
    );
  }

  Widget _row(
    BuildContext context,
    String label,
    int level,
    ValueChanged<int> onChanged, {
    String? hint,
  }) {
    final textTheme = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 8, 10, 8),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: textTheme.bodyMedium),
                if (hint != null) Text(hint, style: textTheme.labelSmall),
              ],
            ),
          ),
          _RoleDropdown(
            level: level,
            enabled: _canEdit && !_busy,
            onChanged: onChanged,
          ),
        ],
      ),
    );
  }
}

class _RoleDropdown extends StatelessWidget {
  const _RoleDropdown({
    required this.level,
    required this.enabled,
    required this.onChanged,
  });

  final int level;
  final bool enabled;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final levels = <int>[0, 50, 100];
    if (!levels.contains(level)) levels.add(level);
    levels.sort();
    return DropdownButtonHideUnderline(
      child: DropdownButton<int>(
        value: level,
        isDense: true,
        borderRadius: BorderRadius.circular(10),
        dropdownColor: context.det.surface,
        style: Theme.of(context).textTheme.bodySmall
            ?.copyWith(color: enabled ? context.det.text : context.det.textDim),
        onChanged: enabled
            ? (value) {
                if (value != null && value != level) onChanged(value);
              }
            : null,
        items: [
          for (final value in levels)
            DropdownMenuItem(
              value: value,
              child: Text(switch (value) {
                0 => context.l10n.roleMember,
                50 => context.l10n.roleModerator,
                100 => context.l10n.roleAdmin,
                _ => '${context.l10n.roleMember} +$value',
              }),
            ),
        ],
      ),
    );
  }
}
