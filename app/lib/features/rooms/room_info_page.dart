import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import '../../core/notifications.dart';
import '../../l10n/l10n.dart';
import '../../ui/format.dart';
import '../../ui/room_avatar.dart';
import '../../ui/controllers.dart';
import '../../ui/theme.dart';
import 'permissions_page.dart';

class RoomInfoPage extends StatefulWidget {
  const RoomInfoPage({super.key, required this.room});

  final Room room;

  @override
  State<RoomInfoPage> createState() => _RoomInfoPageState();
}

class _RoomInfoPageState extends State<RoomInfoPage> {
  Room get room => widget.room;
  Client get _client => room.client;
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

  Future<void> _changeAvatar() async {
    final XFile? picked;
    try {
      picked = await openFile();
    } catch (_) {
      return;
    }
    if (picked == null) return;
    final bytes = await picked.readAsBytes();
    final file = await MatrixImageFile.create(
      bytes: bytes,
      name: picked.name,
      mimeType: picked.mimeType,
    );
    await _save(() async {
      await room.setAvatar(file);
    });
    await _client.oneShotSync();
    if (mounted) setState(() {});
  }

  Future<void> _invite() async {
    final controller = TextEditingController();
    final value = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.l10n.invite),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: InputDecoration(hintText: context.l10n.inviteUserHint),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(context.l10n.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text.trim()),
            child: Text(context.l10n.invite),
          ),
        ],
      ),
    );
    disposeControllerLater(controller);
    var target = value ?? '';
    if (target.isEmpty) return;
    if (!target.startsWith('@')) {
      final domain = _client.userID?.domain ?? '';
      target = '@$target:$domain';
    }
    setState(() => _busy = true);
    try {
      await room.invite(UserId(target));
      await _client.oneShotSync();
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(context.l10n.inviteSent)));
      await _refreshMembers();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.inviteFailed('$error'))),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _setRole(User member, int level) async {
    await _save(() async {
      await room.setPower(member.id, level);
    });
    await _refreshMembers();
  }

  Future<void> _kick(User member) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.l10n.removeMemberTitle(member.calcDisplayname())),
        content: Text(context.l10n.removeMemberBody),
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
            child: Text(context.l10n.removeFromRoom),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    setState(() => _busy = true);
    try {
      await room.kick(member.id);
      await _client.oneShotSync();
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(context.l10n.saved)));
      await _refreshMembers();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.saveFailed('$error'))),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _ban(User member) async {
    final controller = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.l10n.banMemberTitle(member.calcDisplayname())),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(context.l10n.banMemberBody),
            const SizedBox(height: 12),
            TextField(
              controller: controller,
              autofocus: true,
              decoration: InputDecoration(hintText: context.l10n.banReasonHint),
            ),
          ],
        ),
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
            child: Text(context.l10n.banConfirm),
          ),
        ],
      ),
    );
    final reason = controller.text.trim();
    disposeControllerLater(controller);
    if (confirmed != true) return;
    setState(() => _busy = true);
    try {
      await _client.ban(
        room.id,
        member.id,
        reason: reason.isEmpty ? null : reason,
      );
      await _client.oneShotSync();
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(context.l10n.saved)));
      await _refreshMembers();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(context.l10n.banFailed('$error'))));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _unban(User member) async {
    setState(() => _busy = true);
    try {
      await room.unban(member.id);
      await _client.oneShotSync();
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(context.l10n.saved)));
      await _refreshMembers();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.unbanFailed('$error'))),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _upgradeRoom() async {
    setState(() => _busy = true);
    var currentVersion = room.roomVersion ?? '10';
    var defaultVersion = currentVersion;
    var versions = <String>[];
    try {
      final capabilities = await _client.getCapabilities();
      final roomVersions = capabilities.mRoomVersions;
      if (roomVersions != null) {
        versions = roomVersions.available.keys.toList()..sort();
        defaultVersion = roomVersions.default$;
      }
    } catch (_) {
      // Fall back to the current version if capabilities are unavailable.
    }
    if (!mounted) return;
    setState(() => _busy = false);
    if (!versions.contains(defaultVersion)) versions.add(defaultVersion);
    if (!versions.contains(currentVersion)) versions.add(currentVersion);
    var selected = defaultVersion;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: Text(dialogContext.l10n.roomUpgrade),
          content: SizedBox(
            width: 360,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(dialogContext.l10n.roomUpgradeBody),
                const SizedBox(height: 14),
                Text(
                  dialogContext.l10n.roomUpgradeCurrent(currentVersion),
                  style: Theme.of(dialogContext).textTheme.labelSmall,
                ),
                const SizedBox(height: 10),
                InputDecorator(
                  decoration: InputDecoration(
                    labelText: dialogContext.l10n.roomUpgradeVersion,
                  ),
                  child: DropdownButtonHideUnderline(
                    child: DropdownButton<String>(
                      isExpanded: true,
                      value: selected,
                      items: [
                        for (final version in versions)
                          DropdownMenuItem(
                            value: version,
                            child: Text(version),
                          ),
                      ],
                      onChanged: (value) {
                        if (value != null) {
                          setDialogState(() => selected = value);
                        }
                      },
                    ),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: Text(dialogContext.l10n.cancel),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: Text(dialogContext.l10n.roomUpgradeConfirm),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _busy = true);
    try {
      final newRoomId = await _client.upgradeRoom(room.id, selected);
      await _client.oneShotSync();
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(context.l10n.roomUpgradeSuccess)));
      Navigator.of(context).pop();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        DetNotifications.onOpenRoom?.call(newRoomId);
      });
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.saveFailed('$error'))),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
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
    final banned = room.getParticipants([Membership.ban])
      ..sort(
        (a, b) => a.calcDisplayname().toLowerCase().compareTo(
          b.calcDisplayname().toLowerCase(),
        ),
      );
    final canEditPermissions = room.canChangeStateEvent(
      EventTypes.RoomPowerLevels,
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
              Stack(
                children: [
                  RoomAvatar(room: room, size: 64, radius: 20),
                  if (room.canChangeStateEvent(EventTypes.RoomAvatar))
                    Positioned(
                      right: 0,
                      bottom: 0,
                      child: IconButton.filled(
                        onPressed: _busy ? null : _changeAvatar,
                        tooltip: context.l10n.changeRoomAvatar,
                        style: IconButton.styleFrom(
                          backgroundColor: context.det.accent,
                          foregroundColor: context.det.accentInk,
                          minimumSize: const Size(30, 30),
                        ),
                        icon: const Icon(Icons.photo_camera_outlined, size: 16),
                      ),
                    ),
                ],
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
              if (room.canInvite)
                OutlinedButton.icon(
                  onPressed: _busy ? null : _invite,
                  icon: const Icon(Icons.person_add_alt_1_outlined, size: 16),
                  label: Text(context.l10n.invite),
                ),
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
              if (canEditPermissions)
                OutlinedButton.icon(
                  onPressed: _busy
                      ? null
                      : () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => PermissionsPage(room: room),
                          ),
                        ),
                  icon: const Icon(
                    Icons.admin_panel_settings_outlined,
                    size: 16,
                  ),
                  label: Text(context.l10n.permissions),
                ),
              if (room.canChangeStateEvent(EventTypes.RoomTombstone))
                OutlinedButton.icon(
                  onPressed: _busy ? null : _upgradeRoom,
                  icon: const Icon(Icons.upgrade, size: 16),
                  label: Text(context.l10n.roomUpgrade),
                ),
            ],
          ),
          const SizedBox(height: 24),
          Text(context.l10n.members, style: textTheme.titleMedium),
          const SizedBox(height: 8),
          for (final member in members)
            _MemberTile(
              room: room,
              member: member,
              busy: _busy,
              onSetRole: (level) => _setRole(member, level),
              onKick: () => _kick(member),
              onBan: () => _ban(member),
            ),
          if (banned.isNotEmpty) ...[
            const SizedBox(height: 24),
            Text(context.l10n.bannedMembers, style: textTheme.titleMedium),
            const SizedBox(height: 8),
            for (final member in banned)
              _BannedMemberTile(
                member: member,
                busy: _busy,
                onUnban: () => _unban(member),
              ),
          ],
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

class _MemberTile extends StatelessWidget {
  const _MemberTile({
    required this.room,
    required this.member,
    required this.busy,
    required this.onSetRole,
    required this.onKick,
    required this.onBan,
  });

  final Room room;
  final User member;
  final bool busy;
  final void Function(int level) onSetRole;
  final VoidCallback onKick;
  final VoidCallback onBan;

  @override
  Widget build(BuildContext context) {
    final own = room.ownPowerLevel;
    final canManage =
        member.id != room.client.userID &&
        own >= PowerLevel.admin &&
        member.powerLevel < own;

    return ListTile(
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
      subtitle: Text(member.id, maxLines: 1, overflow: TextOverflow.ellipsis),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _RoleChip(role: member.powerLevel.role),
          if (canManage)
            PopupMenuButton<int>(
              enabled: !busy,
              icon: Icon(Icons.more_vert, size: 18, color: context.det.textDim),
              onSelected: (level) {
                if (level == -1) {
                  onKick();
                } else if (level == -2) {
                  onBan();
                } else {
                  onSetRole(level);
                }
              },
              itemBuilder: (context) => [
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
            ),
        ],
      ),
    );
  }
}

class _BannedMemberTile extends StatelessWidget {
  const _BannedMemberTile({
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

class _RoleChip extends StatelessWidget {
  const _RoleChip({required this.role});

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
