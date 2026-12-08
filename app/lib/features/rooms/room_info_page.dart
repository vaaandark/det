import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import '../../l10n/l10n.dart';
import '../../ui/format.dart';
import '../../ui/controllers.dart';
import '../../ui/theme.dart';

class RoomInfoPage extends StatefulWidget {
  const RoomInfoPage({super.key, required this.room});

  final Room room;

  @override
  State<RoomInfoPage> createState() => _RoomInfoPageState();
}

class _RoomInfoPageState extends State<RoomInfoPage> {
  Room get room => widget.room;
  bool _busy = false;

  Future<void> _save(Future<void> Function() action) async {
    setState(() => _busy = true);
    try {
      await action();
      if (!mounted) return;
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

  Future<void> _editName() async {
    final controller = TextEditingController(text: room.name);
    final value = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.l10n.editRoomName),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: InputDecoration(labelText: context.l10n.roomNameLabel),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(context.l10n.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text),
            child: Text(context.l10n.save),
          ),
        ],
      ),
    );
    disposeControllerLater(controller);
    if (value == null) return;
    final name = value.trim();
    if (name.isEmpty || name == room.name) return;
    await _save(() => room.setName(name));
  }

  Future<void> _editTopic() async {
    final controller = TextEditingController(text: room.topic);
    final value = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.l10n.editRoomTopic),
        content: TextField(
          controller: controller,
          autofocus: true,
          minLines: 2,
          maxLines: 5,
          decoration: InputDecoration(
            labelText: context.l10n.topicLabel,
            hintText: context.l10n.topicHint,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(context.l10n.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text),
            child: Text(context.l10n.save),
          ),
        ],
      ),
    );
    disposeControllerLater(controller);
    if (value == null) return;
    final topic = value.trim();
    if (topic == room.topic) return;
    await _save(() => room.setDescription(topic));
  }

  Future<void> _leave() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.l10n.leaveRoomTitle),
        content: Text(context.l10n.leaveRoomBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(context.l10n.cancel),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: context.det.danger,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(context, true),
            child: Text(context.l10n.leaveRoom),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await _save(room.leave);
    if (mounted) Navigator.pop(context);
  }

  Future<void> _refreshMembers() async {
    setState(() => _busy = true);
    try {
      await room.requestParticipants();
    } catch (_) {
      // Keep the cached list on failure.
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final canEditName = room.canChangeStateEvent(EventTypes.RoomName);
    final canEditTopic = room.canChangeStateEvent(EventTypes.RoomTopic);
    final members = room.getParticipants()
      ..sort(
        (a, b) => a.calcDisplayname().toLowerCase().compareTo(
          b.calcDisplayname().toLowerCase(),
        ),
      );

    return Scaffold(
      appBar: AppBar(
        title: Text(context.l10n.roomInfo),
        actions: [
          IconButton(
            onPressed: _busy ? null : _refreshMembers,
            tooltip: context.l10n.members,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
        children: [
          Row(
            children: [
              InitialAvatar(
                id: room.id,
                label: roomName(room),
                size: 64,
                radius: 20,
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(roomName(room), style: textTheme.titleLarge),
                    const SizedBox(height: 4),
                    Text(
                      room.canonicalAlias.isValid
                          ? room.canonicalAlias.toString()
                          : room.id,
                      style: textTheme.labelSmall,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          Row(
            children: [
              if (room.encrypted) ...[
                Icon(Icons.lock_outline, size: 15, color: context.det.textDim),
                const SizedBox(width: 6),
                Text(context.l10n.encrypted, style: textTheme.labelSmall),
                const SizedBox(width: 12),
              ],
              Text(
                '${members.length} ${context.l10n.members}',
                style: textTheme.labelSmall,
              ),
            ],
          ),
          const SizedBox(height: 14),
          Text(
            room.topic.isEmpty ? context.l10n.noTopic : room.topic,
            style: textTheme.bodyMedium,
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            children: [
              if (canEditName)
                OutlinedButton.icon(
                  onPressed: _busy ? null : _editName,
                  icon: const Icon(Icons.edit_outlined, size: 16),
                  label: Text(context.l10n.editRoomName),
                ),
              if (canEditTopic)
                OutlinedButton.icon(
                  onPressed: _busy ? null : _editTopic,
                  icon: const Icon(Icons.notes_outlined, size: 16),
                  label: Text(context.l10n.editRoomTopic),
                ),
            ],
          ),
          const SizedBox(height: 24),
          Text(context.l10n.members, style: textTheme.titleMedium),
          const SizedBox(height: 8),
          for (final member in members)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: InitialAvatar(
                id: member.id,
                label: member.calcDisplayname(),
                size: 38,
                radius: 12,
              ),
              title: Text(
                member.calcDisplayname(),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(
                member.id,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          const SizedBox(height: 26),
          OutlinedButton.icon(
            onPressed: _busy ? null : _leave,
            style: OutlinedButton.styleFrom(
              foregroundColor: context.det.danger,
              side: BorderSide(
                color: context.det.danger.withValues(alpha: 0.5),
              ),
            ),
            icon: const Icon(Icons.logout, size: 16),
            label: Text(context.l10n.leaveRoom),
          ),
        ],
      ),
    );
  }
}
