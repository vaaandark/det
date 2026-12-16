import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import '../../l10n/l10n.dart';
import '../../ui/room_avatar.dart';
import '../../ui/theme.dart';
import '../chat/member_profile_sheet.dart';

/// Displays an active room member row with power-level role chip and
/// contextual moderation / direct-chat actions.
class RoomMemberTile extends StatelessWidget {
  const RoomMemberTile({
    super.key,
    required this.room,
    required this.member,
    required this.busy,
    required this.ignored,
    required this.onMessage,
    required this.onToggleIgnore,
    required this.onSetRole,
    required this.onKick,
    required this.onBan,
  });

  final Room room;
  final User member;
  final bool busy;
  final bool ignored;
  final VoidCallback onMessage;
  final VoidCallback onToggleIgnore;
  final void Function(int level) onSetRole;
  final VoidCallback onKick;
  final VoidCallback onBan;

  @override
  Widget build(BuildContext context) {
    final own = room.ownPowerLevel;
    final isSelf = member.id == room.client.userID;
    final canManage =
        !isSelf && own >= PowerLevel.admin && member.powerLevel < own;

    return ListTile(
      contentPadding: EdgeInsets.zero,
      onTap: () =>
          showMemberProfileSheet(context: context, room: room, member: member),
      leading: UserAvatar(
        client: room.client,
        userId: member.id,
        displayName: member.calcDisplayname(),
        avatarUrl: member.avatarUrl,
        size: 36,
        radius: 11,
      ),
      title: Text(
        member.calcDisplayname(),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(member.id, maxLines: 1, overflow: TextOverflow.ellipsis),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          RoomRoleChip(role: member.powerLevel.role),
          if (!isSelf)
            PopupMenuButton<int>(
              enabled: !busy,
              icon: Icon(Icons.more_vert, size: 18, color: context.det.textDim),
              onSelected: (level) {
                if (level == -1) {
                  onKick();
                } else if (level == -2) {
                  onBan();
                } else if (level == -3) {
                  onMessage();
                } else if (level == -4) {
                  onToggleIgnore();
                } else {
                  onSetRole(level);
                }
              },
              itemBuilder: (context) => [
                PopupMenuItem(
                  value: -3,
                  child: Text(context.l10n.startDirectChat),
                ),
                PopupMenuItem(
                  value: -4,
                  child: Text(
                    ignored
                        ? context.l10n.unignoreUser
                        : context.l10n.ignoreUser,
                  ),
                ),
                if (canManage) ...[
                  const PopupMenuDivider(),
                  if (own > PowerLevel.admin)
                    PopupMenuItem(
                      value: PowerLevel.defaultAdminLevel,
                      child: Text(context.l10n.roleAdmin),
                    ),
                  if (own > PowerLevel.moderator)
                    PopupMenuItem(
                      value: PowerLevel.defaultModeratorLevel,
                      child: Text(context.l10n.roleModerator),
                    ),
                  PopupMenuItem(
                    value: PowerLevel.defaultUserLevel,
                    child: Text(context.l10n.roleMember),
                  ),
                  if (room.canKick)
                    PopupMenuItem(
                      value: -1,
                      child: Text(
                        context.l10n.removeFromRoom,
                        style: TextStyle(color: context.det.danger),
                      ),
                    ),
                  if (room.canBan)
                    PopupMenuItem(
                      value: -2,
                      child: Text(
                        context.l10n.ban,
                        style: TextStyle(color: context.det.danger),
                      ),
                    ),
                ],
              ],
            ),
        ],
      ),
    );
  }
}

/// Displays a banned member row with a one-tap unban button.
class RoomBannedMemberTile extends StatelessWidget {
  const RoomBannedMemberTile({
    super.key,
    required this.member,
    required this.busy,
    required this.onUnban,
  });

  final User member;
  final bool busy;
  final VoidCallback onUnban;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      contentPadding: EdgeInsets.zero,
      onTap: () => showMemberProfileSheet(
        context: context,
        room: member.room,
        member: member,
      ),
      leading: UserAvatar(
        client: member.room.client,
        userId: member.id,
        displayName: member.calcDisplayname(),
        avatarUrl: member.avatarUrl,
        size: 36,
        radius: 11,
      ),
      title: Text(
        member.calcDisplayname(),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(color: context.det.textDim),
      ),
      subtitle: Text(member.id, maxLines: 1, overflow: TextOverflow.ellipsis),
      trailing: TextButton(
        onPressed: busy ? null : onUnban,
        child: Text(context.l10n.unban),
      ),
    );
  }
}

/// Compact pill badge rendering a Matrix power-level role.
class RoomRoleChip extends StatelessWidget {
  const RoomRoleChip({super.key, required this.role});

  final PowerLevelRole role;

  @override
  Widget build(BuildContext context) {
    final label = switch (role) {
      PowerLevelRole.owner => context.l10n.roleOwner,
      PowerLevelRole.admin => context.l10n.roleAdmin,
      PowerLevelRole.moderator => context.l10n.roleModerator,
      PowerLevelRole.user => context.l10n.roleMember,
    };
    final color = switch (role) {
      PowerLevelRole.owner || PowerLevelRole.admin => context.det.accent,
      PowerLevelRole.moderator => context.det.secondary,
      PowerLevelRole.user => context.det.textDim,
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: color.withValues(alpha: 0.3)),
      ),
      child: Text(
        label,
        style: TextStyle(fontSize: 10.5, color: color, height: 1.3),
      ),
    );
  }
}

/// Quick-action square button shown at the top of `RoomInfoPage`.
class RoomQuickActionTile extends StatelessWidget {
  const RoomQuickActionTile({
    super.key,
    required this.icon,
    required this.label,
    required this.active,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool active;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.det;
    return Material(
      color: active
          ? palette.accent.withValues(alpha: 0.14)
          : palette.surfaceHigh,
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: active
                  ? palette.accent.withValues(alpha: 0.45)
                  : palette.line,
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: 19,
                color: active ? palette.accent : palette.text,
              ),
              const SizedBox(height: 5),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  fontSize: 11.5,
                  fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                  color: active ? palette.accent : palette.text,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
