import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import '../../l10n/l10n.dart';
import '../../ui/format.dart';
import '../../ui/room_avatar.dart';
import '../../ui/theme.dart';

enum CommandPaletteAction {
  startDm,
  createRoom,
  joinRoom,
  exploreRooms,
  appearance,
  accounts,
}

sealed class CommandPaletteResult {
  const CommandPaletteResult();
}

class CommandPaletteRoomResult extends CommandPaletteResult {
  const CommandPaletteRoomResult(this.room);

  final Room room;
}

class CommandPaletteActionResult extends CommandPaletteResult {
  const CommandPaletteActionResult(this.action);

  final CommandPaletteAction action;
}

/// Quick switcher in the spirit of Cinny's Ctrl/Cmd+K palette.
Future<CommandPaletteResult?> showCommandPalette({
  required BuildContext context,
  required Client client,
  required List<Room> rooms,
}) {
  return showDialog<CommandPaletteResult>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: 0.45),
    builder: (_) => _CommandPalette(client: client, rooms: rooms),
  );
}

class _CommandPalette extends StatefulWidget {
  const _CommandPalette({required this.client, required this.rooms});

  final Client client;
  final List<Room> rooms;

  @override
  State<_CommandPalette> createState() => _CommandPaletteState();
}

class _CommandPaletteState extends State<_CommandPalette> {
  final _controller = TextEditingController();
  int _selection = 0;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  List<_PaletteEntry> _entries(BuildContext context) {
    final query = _controller.text.trim().toLowerCase();
    bool matches(String text) =>
        query.isEmpty || text.toLowerCase().contains(query);

    final rooms = <_PaletteEntry>[];
    for (final room in widget.rooms) {
      final name = roomName(room);
      final alias = room.canonicalAlias.isValid
          ? room.canonicalAlias.toString()
          : '';
      final dmPeer = room.directChatMatrixID ?? '';
      if (!matches(name) &&
          !matches(room.id) &&
          !matches(alias) &&
          !matches(dmPeer)) {
        continue;
      }
      rooms.add(_PaletteEntry.room(room, name));
      if (rooms.length >= 12) break;
    }

    final actions = <_PaletteEntry>[];
    for (final action in CommandPaletteAction.values) {
      final label = _actionLabel(context, action);
      if (!matches(label)) continue;
      actions.add(_PaletteEntry.action(action, label));
    }
    return [...rooms, ...actions];
  }

  String _actionLabel(BuildContext context, CommandPaletteAction action) {
    return switch (action) {
      CommandPaletteAction.startDm => context.l10n.startDirectChat,
      CommandPaletteAction.createRoom => context.l10n.createRoom,
      CommandPaletteAction.joinRoom => context.l10n.joinRoom,
      CommandPaletteAction.exploreRooms => context.l10n.exploreRooms,
      CommandPaletteAction.appearance => context.l10n.appearance,
      CommandPaletteAction.accounts => context.l10n.switchAccount,
    };
  }

  IconData _actionIcon(CommandPaletteAction action) {
    return switch (action) {
      CommandPaletteAction.startDm => Icons.person_add_alt_1_outlined,
      CommandPaletteAction.createRoom => Icons.add_box_outlined,
      CommandPaletteAction.joinRoom => Icons.login,
      CommandPaletteAction.exploreRooms => Icons.explore_outlined,
      CommandPaletteAction.appearance => Icons.palette_outlined,
      CommandPaletteAction.accounts => Icons.people_outline,
    };
  }

  void _activate(_PaletteEntry entry) {
    final room = entry.room;
    final action = entry.action;
    Navigator.pop(
      context,
      room != null
          ? CommandPaletteRoomResult(room)
          : CommandPaletteActionResult(action!),
    );
  }

  void _move(int delta, List<_PaletteEntry> entries) {
    if (entries.isEmpty) return;
    setState(() {
      _selection = (_selection + delta) % entries.length;
      if (_selection < 0) _selection += entries.length;
    });
  }

  @override
  Widget build(BuildContext context) {
    final entries = _entries(context);
    if (_selection >= entries.length) _selection = 0;
    final rooms = entries.where((entry) => entry.room != null).toList();
    final actions = entries.where((entry) => entry.action != null).toList();
    var index = 0;

    Widget tile(_PaletteEntry entry) {
      final selected = index == _selection;
      final tileIndex = index;
      index++;
      final room = entry.room;
      return Material(
        color: selected
            ? context.det.accent.withValues(alpha: 0.14)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          onTap: () => _activate(entry),
          onHover: (hovering) {
            if (hovering) setState(() => _selection = tileIndex);
          },
          borderRadius: BorderRadius.circular(10),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            child: Row(
              children: [
                if (room != null)
                  RoomAvatar(room: room, size: 30, radius: 9)
                else
                  Container(
                    width: 30,
                    height: 30,
                    decoration: BoxDecoration(
                      color: context.det.surfaceHigh,
                      borderRadius: BorderRadius.circular(9),
                    ),
                    child: Icon(
                      _actionIcon(entry.action!),
                      size: 17,
                      color: context.det.accent,
                    ),
                  ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        entry.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                      if (room != null)
                        Text(
                          room.canonicalAlias.isValid
                              ? room.canonicalAlias.toString()
                              : _controller.text.trim().startsWith('!')
                              ? room.id
                              : room.isDirectChat
                              ? context.l10n.directChat
                              : room.encrypted
                              ? context.l10n.encrypted
                              : context.l10n.groupChat,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.labelSmall,
                        ),
                    ],
                  ),
                ),
                if (room != null && room.notificationCount > 0)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: context.det.accent,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      '${room.notificationCount}',
                      style: TextStyle(
                        fontSize: 10,
                        color: context.det.accentInk,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
    }

    return Dialog(
      alignment: Alignment.topCenter,
      insetPadding: const EdgeInsets.fromLTRB(20, 72, 20, 24),
      backgroundColor: Colors.transparent,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560, maxHeight: 480),
        child: CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.arrowDown): () =>
                _move(1, entries),
            const SingleActivator(LogicalKeyboardKey.arrowUp): () =>
                _move(-1, entries),
            const SingleActivator(LogicalKeyboardKey.escape): () =>
                Navigator.pop(context),
          },
          child: Container(
            decoration: BoxDecoration(
              color: context.det.surface,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: context.det.line),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.25),
                  blurRadius: 30,
                  offset: const Offset(0, 12),
                ),
              ],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
                  child: Row(
                    children: [
                      Icon(Icons.search, size: 20, color: context.det.textDim),
                      const SizedBox(width: 10),
                      Expanded(
                        child: TextField(
                          controller: _controller,
                          autofocus: true,
                          onChanged: (_) => setState(() => _selection = 0),
                          onSubmitted: (_) {
                            if (entries.isNotEmpty) {
                              _activate(entries[_selection]);
                            }
                          },
                          decoration: InputDecoration(
                            isDense: true,
                            filled: false,
                            hintText: context.l10n.commandPaletteHint,
                            border: InputBorder.none,
                            enabledBorder: InputBorder.none,
                            focusedBorder: InputBorder.none,
                            contentPadding: EdgeInsets.zero,
                          ),
                        ),
                      ),
                      Text(
                        'Esc',
                        style: Theme.of(context).textTheme.labelSmall,
                      ),
                    ],
                  ),
                ),
                Divider(height: 1, color: context.det.line),
                Flexible(
                  child: entries.isEmpty
                      ? Padding(
                          padding: const EdgeInsets.all(24),
                          child: Text(
                            context.l10n.commandNoResults,
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        )
                      : ListView(
                          padding: const EdgeInsets.fromLTRB(6, 6, 6, 10),
                          shrinkWrap: true,
                          children: [
                            if (rooms.isNotEmpty) ...[
                              _section(context.l10n.commandRooms, rooms.length),
                              for (final entry in rooms) tile(entry),
                            ],
                            if (actions.isNotEmpty) ...[
                              _section(
                                context.l10n.commandActions,
                                actions.length,
                              ),
                              for (final entry in actions) tile(entry),
                            ],
                          ],
                        ),
                ),
                Divider(height: 1, color: context.det.line),
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 8,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          context.l10n.commandShortcuts,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.labelSmall,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _section(String label, int count) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 4),
      child: Text(
        '$label · $count',
        style: Theme.of(context).textTheme.labelSmall
            ?.copyWith(color: context.det.textDim),
      ),
    );
  }
}

class _PaletteEntry {
  const _PaletteEntry.room(this.room, this.label) : action = null;
  const _PaletteEntry.action(this.action, this.label) : room = null;

  final Room? room;
  final CommandPaletteAction? action;
  final String label;
}
