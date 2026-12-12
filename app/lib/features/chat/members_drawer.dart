import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import '../../core/network_monitor.dart';
import '../../l10n/l10n.dart';
import '../../ui/room_avatar.dart';
import '../../ui/theme.dart';
import 'member_profile_sheet.dart';

import '../../core/error_log.dart';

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
  void initState() {
    super.initState();
    DetNetworkController.instance.reconnectEpoch.addListener(_onReconnected);
    _loadParticipants();
  }

  void _onReconnected() {
    if (mounted) _loadParticipants();
  }

  @override
  void didUpdateWidget(covariant MembersDrawer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.room.id != widget.room.id) {
      _loadParticipants();
    }
  }

  Future<void> _loadParticipants() async {
    try {
      await widget.room.requestParticipants();
      if (mounted) setState(() {});
    } on Object catch (e, s) {
      DetErrorLog.warn('members_drawer:49', e, s);
    }
  }

  @override
  void dispose() {
    DetNetworkController.instance.reconnectEpoch.removeListener(_onReconnected);
    _search.dispose();
    super.dispose();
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
            height: 58,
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
                    tooltip: context.l10n.close,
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
            child: RefreshIndicator(
              onRefresh: _loadParticipants,
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                padding: const EdgeInsets.only(bottom: 16),
                children: participants.isEmpty
                    ? [
                        Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 28,
                          ),
                          child: Center(
                            child: Text(
                              context.l10n.noSearchResults,
                              style: textTheme.bodySmall,
                            ),
                          ),
                        ),
                      ]
                    : [
                        section(context.l10n.roleAdmin, admins),
                        section(context.l10n.roleModerator, mods),
                        section(context.l10n.roleMember, regular),
                      ],
              ),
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
    final ignored = client.ignoredUsers.contains(member.id);
    final isVerified =
        client.userDeviceKeys[member.id]?.verified ==
        UserVerifiedStatus.verified;
    final name = member.calcDisplayname();

    return InkWell(
      onTap: () => showMemberProfileSheet(
        context: context,
        room: widget.room,
        member: member,
        onChanged: () {
          if (mounted) setState(() {});
        },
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
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.bodySmall?.copyWith(
                            color: ignored ? palette.textDim : palette.text,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                      if (isVerified) ...[
                        const SizedBox(width: 4),
                        Icon(
                          Icons.verified_user_outlined,
                          size: 13,
                          color: palette.accent,
                        ),
                      ],
                    ],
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
