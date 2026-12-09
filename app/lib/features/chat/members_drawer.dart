import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import '../../core/notifications.dart';
import '../../l10n/l10n.dart';
import '../../ui/room_avatar.dart';
import '../../ui/theme.dart';

/// Right-hand members sidebar (Cinny / Discord style) grouped by role with
/// instant filtering and quick DM / ignore actions.
class MembersDrawer extends StatefulWidget {
  const MembersDrawer({super.key, required this.room, this.onClose});

  final Room room;
  final VoidCallback? onClose;

  @override
  State<MembersDrawer> createState() => _MembersDrawerState();
}

class _MembersDrawerState extends State<MembersDrawer> {
  final _search = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _startDm(User member) async {
    try {
      final dmId = await widget.room.client.startDirectChat(member.id);
      await widget.room.client.oneShotSync();
      DetNotifications.onOpenRoom?.call(dmId.toString());
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.actionFailed('$error'))),
      );
    }
  }

  Future<void> _toggleIgnore(User member) async {
    final client = widget.room.client;
    final ignored = client.ignoredUsers.contains(member.id);
    try {
      if (ignored) {
        await client.unignoreUser(member.id);
      } else {
        await client.ignoreUser(member.id);
      }
      await client.oneShotSync();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            ignored ? context.l10n.userUnignored : context.l10n.userIgnored,
          ),
        ),
      );
      setState(() {});
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.actionFailed('$error'))),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.det;
    final textTheme = Theme.of(context).textTheme;
    final q = _query.trim().toLowerCase();
    final participants =
        widget.room.getParticipants().where((user) {
          if (q.isEmpty) return true;
          return user.calcDisplayname().toLowerCase().contains(q) ||
              user.id.toLowerCase().contains(q);
        }).toList()..sort(
          (a, b) => a.calcDisplayname().toLowerCase().compareTo(
            b.calcDisplayname().toLowerCase(),
          ),
        );

    final admins = participants
        .where((u) => u.powerLevel >= PowerLevel.admin)
        .toList();
    final mods = participants
        .where(
          (u) =>
              u.powerLevel >= PowerLevel.moderator &&
              u.powerLevel < PowerLevel.admin,
        )
        .toList();
    final regular = participants
        .where((u) => u.powerLevel < PowerLevel.moderator)
        .toList();

    Widget section(String label, List<User> group) {
      if (group.isEmpty) return const SizedBox.shrink();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
            child: Text(
              '$label · ${group.length}',
              style: textTheme.labelSmall?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          for (final member in group) _memberRow(context, member),
        ],
      );
    }

    return ColoredBox(
      color: palette.sidebar,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            height: 52,
            padding: const EdgeInsets.fromLTRB(14, 0, 6, 0),
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: palette.line)),
            ),
            child: Row(
              children: [
                Text(
                  '${context.l10n.members} · ${participants.length}',
                  style: textTheme.titleSmall,
                ),
                const Spacer(),
                if (widget.onClose != null)
                  IconButton(
                    onPressed: widget.onClose,
                    icon: const Icon(Icons.close, size: 18),
                    color: palette.textDim,
                    visualDensity: VisualDensity.compact,
                  ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 10, 10, 4),
            child: TextField(
              controller: _search,
              onChanged: (value) => setState(() => _query = value),
              style: textTheme.bodySmall?.copyWith(color: palette.text),
              decoration: InputDecoration(
                isDense: true,
                hintText: context.l10n.searchMembers,
                prefixIcon: Icon(
                  Icons.search,
                  size: 16,
                  color: palette.textDim,
                ),
                suffixIcon: _query.isNotEmpty
                    ? IconButton(
                        onPressed: () {
                          _search.clear();
                          setState(() => _query = '');
                        },
                        icon: Icon(
                          Icons.close,
                          size: 15,
                          color: palette.textDim,
                        ),
                        visualDensity: VisualDensity.compact,
                      )
                    : null,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 9,
                ),
              ),
            ),
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.only(bottom: 16),
              children: [
                section(context.l10n.roleAdmin, admins),
                section(context.l10n.roleModerator, mods),
                section(context.l10n.roleMember, regular),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _memberRow(BuildContext context, User member) {
    final palette = context.det;
    final textTheme = Theme.of(context).textTheme;
    final client = widget.room.client;
    final isSelf = member.id == client.userID;
    final ignored = client.ignoredUsers.contains(member.id);
    final name = member.calcDisplayname();

    return InkWell(
      onTap: isSelf
          ? null
          : () => showModalBottomSheet<void>(
              context: context,
              backgroundColor: palette.surface,
              showDragHandle: true,
              builder: (sheet) => SafeArea(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ListTile(
                      leading: UserAvatar(
                        client: client,
                        userId: member.id,
                        displayName: name,
                        avatarUrl: member.avatarUrl,
                        size: 38,
                        radius: 10,
                      ),
                      title: Text(name),
                      subtitle: Text(member.id),
                    ),
                    Divider(height: 1, color: sheet.det.line),
                    ListTile(
                      leading: Icon(
                        Icons.chat_bubble_outline,
                        color: sheet.det.accent,
                      ),
                      title: Text(sheet.l10n.startDirectChat),
                      onTap: () {
                        Navigator.pop(sheet);
                        _startDm(member);
                      },
                    ),
                    ListTile(
                      leading: Icon(
                        Icons.person_off_outlined,
                        color: sheet.det.danger,
                      ),
                      title: Text(
                        ignored
                            ? sheet.l10n.unignoreUser
                            : sheet.l10n.ignoreUser,
                      ),
                      onTap: () {
                        Navigator.pop(sheet);
                        _toggleIgnore(member);
                      },
                    ),
                    const SizedBox(height: 8),
                  ],
                ),
              ),
            ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        child: Row(
          children: [
            UserAvatar(
              client: client,
              userId: member.id,
              displayName: name,
              avatarUrl: member.avatarUrl,
              size: 30,
              radius: 9,
            ),
            const SizedBox(width: 9),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.bodySmall?.copyWith(
                      color: ignored ? palette.textDim : palette.text,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  Text(
                    member.id,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.labelSmall?.copyWith(fontSize: 10.5),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
