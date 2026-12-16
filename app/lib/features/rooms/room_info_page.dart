import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart' hide Visibility;
import 'package:matrix/matrix.dart';

import '../../core/notifications.dart';
import '../../core/sliding_sync.dart';
import '../../l10n/l10n.dart';
import '../../ui/controllers.dart';
import '../../ui/format.dart';
import '../../ui/qr_code.dart';
import '../../ui/room_avatar.dart';
import '../../ui/theme.dart';
import '../../ui/toast.dart';
import '../chat/photo_picker.dart';
import '../settings/dev_tools_page.dart';
import 'permissions_page.dart';
import 'room_info_controller.dart';
import 'room_info_widgets.dart';
import 'room_media_page.dart';

import '../../core/error_log.dart';

class RoomInfoPage extends StatefulWidget {
  const RoomInfoPage({super.key, required this.room});

  final Room room;

  @override
  State<RoomInfoPage> createState() => _RoomInfoPageState();
}

class _RoomInfoPageState extends State<RoomInfoPage> {
  late final RoomInfoController _controller = RoomInfoController(widget.room);

  Room get room => widget.room;
  Client get _client => room.client;
  bool get _busy => _controller.busy;
  List<String> get _aliases => _controller.aliases;
  Visibility? get _directoryVisibility => _controller.directoryVisibility;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onControllerChanged);
    room
        .requestParticipants()
        .then((_) {
          if (mounted) setState(() {});
        })
        .catchError((_) {});
    _controller.loadMeta();
  }

  @override
  void dispose() {
    _controller.removeListener(_onControllerChanged);
    _controller.dispose();
    super.dispose();
  }

  void _onControllerChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _toggleFavourite() async {
    HapticFeedback.selectionClick();
    await _save(_controller.toggleFavourite);
  }

  Future<void> _toggleMute() async {
    HapticFeedback.selectionClick();
    await _save(_controller.toggleMute);
  }

  String _roomMatrixToUrl() => _controller.buildMatrixToUrl();

  Future<void> _copyRoomLink() async {
    HapticFeedback.selectionClick();
    await Clipboard.setData(ClipboardData(text: _roomMatrixToUrl()));
    if (!mounted) return;
    DetToast.show(context, context.l10n.roomLinkCopied);
  }

  void _showRoomQr() {
    showQrCodeSheet(
      context: context,
      title: roomName(room),
      subtitle: context.l10n.roomQrSubtitle,
      link: _roomMatrixToUrl(),
      copiedMessage: context.l10n.roomLinkCopied,
    );
  }

  Future<void> _loadRoomMeta() => _controller.loadMeta();

  Future<void> _addAlias() async {
    final domain = _client.userID?.domain ?? '';
    final controller = TextEditingController();
    final raw = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.l10n.addAlias),
        content: TextField(
          controller: controller,
          autofocus: true,
          autocorrect: false,
          decoration: InputDecoration(
            prefixText: '#',
            suffixText: domain.isEmpty ? null : ':$domain',
            hintText: context.l10n.aliasHint,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(context.l10n.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text.trim()),
            child: Text(context.l10n.addAlias),
          ),
        ],
      ),
    );
    disposeControllerLater(controller);
    if (raw == null || raw.isEmpty) return;
    try {
      await _controller.addAlias(raw);
      if (!mounted) return;
      DetToast.show(context, context.l10n.aliasAdded);
    } catch (error) {
      if (!mounted) return;
      DetToast.show(context, context.l10n.saveFailed('$error'));
    }
  }

  Future<void> _deleteAlias(String alias) async {
    try {
      await _controller.deleteAlias(alias);
      if (!mounted) return;
      DetToast.show(context, context.l10n.aliasRemoved);
    } catch (error) {
      if (!mounted) return;
      DetToast.show(context, context.l10n.saveFailed('$error'));
    }
  }

  Future<void> _setCanonicalAlias(String alias) =>
      _save(() => _controller.setCanonicalAlias(alias));

  Future<void> _setDirectoryVisibility(bool published) =>
      _save(() => _controller.setDirectoryVisibility(published));

  Future<void> _save(Future<void> Function() action) async {
    try {
      await _controller.runBusy(action);
      if (!mounted) return;
      DetToast.show(context, context.l10n.saved);
    } catch (error) {
      if (!mounted) return;
      DetToast.show(context, context.l10n.saveFailed('$error'));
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
    try {
      await _controller.runBusy(() => room.leave());
      if (!mounted) return;
      DetToast.show(context, context.l10n.roomLeftToast);
      Navigator.of(context).popUntil((route) => route.isFirst);
    } catch (error) {
      if (!mounted) return;
      DetToast.show(context, context.l10n.saveFailed('$error'));
    }
  }

  Future<void> _changeAvatar() async {
    final PickedPhoto? picked;
    try {
      picked = await pickSinglePhoto();
    } on Object catch (e, s) {
      DetErrorLog.warn('room_info_page:324', e, s);
      return;
    }
    if (picked == null) return;
    final file = MatrixImageFile(
      bytes: picked.bytes,
      name: picked.name,
      mimeType: picked.mimeType,
    );
    await _save(() async {
      await room.setAvatar(file);
    });
    await SlidingSyncController.syncOnce(_client);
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
      target = target.contains(':') ? '@$target' : '@$target:$domain';
    }
    try {
      await _controller.runBusy(() async {
        await room.invite(UserId(target));
        await SlidingSyncController.syncOnce(_client);
      });
      if (!mounted) return;
      DetToast.show(context, context.l10n.inviteSent);
      await _refreshMembers();
    } catch (error) {
      if (!mounted) return;
      DetToast.show(context, context.l10n.inviteFailed('$error'));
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
    try {
      await _controller.runBusy(() async {
        await room.kick(member.id);
        await SlidingSyncController.syncOnce(_client);
      });
      if (!mounted) return;
      DetToast.show(context, context.l10n.saved);
      await _refreshMembers();
    } catch (error) {
      if (!mounted) return;
      DetToast.show(context, context.l10n.saveFailed('$error'));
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
    try {
      await _controller.runBusy(() async {
        await _client.ban(
          room.id,
          member.id,
          reason: reason.isEmpty ? null : reason,
        );
        await SlidingSyncController.syncOnce(_client);
      });
      if (!mounted) return;
      DetToast.show(context, context.l10n.saved);
      await _refreshMembers();
    } catch (error) {
      if (!mounted) return;
      DetToast.show(context, context.l10n.banFailed('$error'));
    }
  }

  Future<void> _unban(User member) async {
    try {
      await _controller.runBusy(() async {
        await room.unban(member.id);
        await SlidingSyncController.syncOnce(_client);
      });
      if (!mounted) return;
      DetToast.show(context, context.l10n.saved);
      await _refreshMembers();
    } catch (error) {
      if (!mounted) return;
      DetToast.show(context, context.l10n.unbanFailed('$error'));
    }
  }

  Future<void> _upgradeRoom() async {
    var currentVersion = room.roomVersion ?? '10';
    var defaultVersion = currentVersion;
    var versions = <String>[];
    await _controller.runBusy(() async {
      try {
        final capabilities = await _client.getCapabilities();
        final roomVersions = capabilities.mRoomVersions;
        if (roomVersions != null) {
          versions = roomVersions.available.keys.toList()..sort();
          defaultVersion = roomVersions.default$;
        }
      } on Object catch (e, s) {
        DetErrorLog.warn('room_info_page:515', e, s);
        // Fall back to the current version if capabilities are unavailable.
      }
    });
    if (!mounted) return;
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

    try {
      final newRoomId = await _controller.upgradeRoom(selected);
      if (!mounted) return;
      DetToast.show(context, context.l10n.roomUpgradeSuccess);
      Navigator.of(context).pop();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        DetNotifications.onOpenRoom?.call(newRoomId);
      });
    } catch (error) {
      if (!mounted) return;
      DetToast.show(context, context.l10n.saveFailed('$error'));
    }
  }

  Future<void> _setPushRule(PushRuleState state) =>
      _save(() => _controller.setPushRule(state));

  Future<void> _setJoinRule(JoinRules rule) =>
      _save(() => _controller.setJoinRule(rule));

  Future<void> _setHistoryVisibility(HistoryVisibility visibility) =>
      _save(() => _controller.setHistoryVisibility(visibility));

  Future<void> _enableEncryption() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.l10n.enableEncryptionTitle),
        content: Text(context.l10n.enableEncryptionBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(context.l10n.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(context.l10n.enableEncryption),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await _controller.enableEncryption();
      if (!mounted) return;
      DetToast.show(context, context.l10n.encryptionEnabledToast);
      setState(() {});
    } catch (error) {
      if (!mounted) return;
      DetToast.show(context, context.l10n.saveFailed('$error'));
    }
  }

  Future<void> _toggleIgnore(User member) async {
    try {
      final nowIgnored = await _controller.toggleIgnoreUser(member.id);
      if (!mounted) return;
      DetToast.show(
        context,
        nowIgnored ? context.l10n.userIgnored : context.l10n.userUnignored,
      );
      setState(() {});
    } catch (error) {
      if (!mounted) return;
      DetToast.show(context, context.l10n.actionFailed('$error'));
    }
  }

  Future<void> _messageUser(User member) async {
    try {
      final dmId = await _controller.startDirectChat(member.id);
      if (!mounted) return;
      Navigator.of(context).pop();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        DetNotifications.onOpenRoom?.call(dmId);
      });
    } catch (error) {
      if (!mounted) return;
      DetToast.show(context, context.l10n.actionFailed('$error'));
    }
  }

  String _joinRuleLabel(BuildContext context, JoinRules rule) => switch (rule) {
    JoinRules.public => context.l10n.joinRulePublic,
    JoinRules.invite => context.l10n.joinRuleInvite,
    JoinRules.knock => context.l10n.joinRuleKnock,
    JoinRules.restricted => context.l10n.joinRuleRestricted,
    _ => rule.name,
  };

  String _historyLabel(BuildContext context, HistoryVisibility vis) =>
      switch (vis) {
        HistoryVisibility.worldReadable => context.l10n.historyWorldReadable,
        HistoryVisibility.shared => context.l10n.historyShared,
        HistoryVisibility.invited => context.l10n.historyInvited,
        HistoryVisibility.joined => context.l10n.historyJoined,
      };

  Future<void> _refreshMembers() => _controller.refreshMembers();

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

    final palette = context.det;
    return Scaffold(
      appBar: AppBar(
        title: Text(context.l10n.roomInfo),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(1),
          child: Divider(height: 1, color: palette.line),
        ),
        actions: [
          IconButton(
            onPressed: _busy ? null : _refreshMembers,
            tooltip: context.l10n.refresh,
            icon: const Icon(Icons.refresh, size: 20),
          ),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: RefreshIndicator(
            onRefresh: () async {
              await Future.wait([_refreshMembers(), _loadRoomMeta()]);
            },
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(18, 16, 18, 32),
              children: [
                Container(
                  padding: const EdgeInsets.all(18),
                  decoration: BoxDecoration(
                    color: palette.surface,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: palette.line),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Stack(
                            clipBehavior: Clip.none,
                            children: [
                              RoomAvatar(room: room, size: 64, radius: 18),
                              if (room.canChangeStateEvent(
                                EventTypes.RoomAvatar,
                              ))
                                Positioned(
                                  right: -3,
                                  bottom: -3,
                                  child: Tooltip(
                                    message: context.l10n.changeRoomAvatar,
                                    child: Material(
                                      color: palette.accent,
                                      shape: CircleBorder(
                                        side: BorderSide(
                                          color: palette.surface,
                                          width: 2,
                                        ),
                                      ),
                                      clipBehavior: Clip.antiAlias,
                                      child: InkWell(
                                        onTap: _busy ? null : _changeAvatar,
                                        child: SizedBox(
                                          width: 26,
                                          height: 26,
                                          child: Icon(
                                            Icons.photo_camera_outlined,
                                            size: 13.5,
                                            color: palette.accentInk,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  roomName(room),
                                  style: textTheme.titleLarge,
                                ),
                                const SizedBox(height: 3),
                                InkWell(
                                  borderRadius: BorderRadius.circular(6),
                                  onTap: () async {
                                    final idText = room.canonicalAlias.isValid
                                        ? room.canonicalAlias.toString()
                                        : room.id;
                                    HapticFeedback.selectionClick();
                                    await Clipboard.setData(
                                      ClipboardData(text: idText),
                                    );
                                    if (!context.mounted) return;
                                    DetToast.show(context, context.l10n.copied);
                                  },
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 2,
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Flexible(
                                          child: Text(
                                            room.canonicalAlias.isValid
                                                ? room.canonicalAlias.toString()
                                                : room.id,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: textTheme.labelSmall,
                                          ),
                                        ),
                                        const SizedBox(width: 4),
                                        Icon(
                                          Icons.copy_rounded,
                                          size: 12,
                                          color: palette.textDim,
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 6),
                                Row(
                                  children: [
                                    if (room.encrypted) ...[
                                      Icon(
                                        Icons.lock_outline,
                                        size: 13,
                                        color: palette.accent,
                                      ),
                                      const SizedBox(width: 4),
                                      Text(
                                        context.l10n.encrypted,
                                        style: textTheme.labelSmall?.copyWith(
                                          color: palette.accent,
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                    ],
                                    Text(
                                      '${members.length} ${context.l10n.members}',
                                      style: textTheme.labelSmall,
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      Text(
                        room.topic.isEmpty ? context.l10n.noTopic : room.topic,
                        style: textTheme.bodyMedium?.copyWith(
                          color: room.topic.isEmpty
                              ? palette.textDim
                              : palette.text,
                        ),
                      ),
                      const SizedBox(height: 14),
                      Row(
                        children: [
                          Expanded(
                            child: RoomQuickActionTile(
                              icon: room.isFavourite
                                  ? Icons.star
                                  : Icons.star_border,
                              label: context.l10n.favoriteShort,
                              active: room.isFavourite,
                              onTap: _busy ? null : _toggleFavourite,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: RoomQuickActionTile(
                              icon:
                                  room.pushRuleState == PushRuleState.dontNotify
                                  ? Icons.notifications_off
                                  : Icons.notifications_none,
                              label:
                                  room.pushRuleState == PushRuleState.dontNotify
                                  ? context.l10n.unmuteRoom
                                  : context.l10n.muteRoom,
                              active:
                                  room.pushRuleState ==
                                  PushRuleState.dontNotify,
                              onTap: _busy ? null : _toggleMute,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: RoomQuickActionTile(
                              icon: Icons.share_outlined,
                              label: context.l10n.shareRoomLink,
                              active: false,
                              onTap: _copyRoomLink,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: RoomQuickActionTile(
                              icon: Icons.qr_code_2,
                              label: context.l10n.qrCode,
                              active: false,
                              onTap: _showRoomQr,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          if (room.canInvite)
                            OutlinedButton.icon(
                              onPressed: _busy ? null : _invite,
                              icon: const Icon(
                                Icons.person_add_alt_1_outlined,
                                size: 16,
                              ),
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
                                        builder: (_) =>
                                            PermissionsPage(room: room),
                                      ),
                                    ),
                              icon: const Icon(
                                Icons.admin_panel_settings_outlined,
                                size: 16,
                              ),
                              label: Text(context.l10n.permissions),
                            ),
                          OutlinedButton.icon(
                            onPressed: _busy
                                ? null
                                : () => Navigator.of(context).push(
                                    MaterialPageRoute<void>(
                                      builder: (_) => RoomMediaPage(room: room),
                                    ),
                                  ),
                            icon: const Icon(
                              Icons.perm_media_outlined,
                              size: 16,
                            ),
                            label: Text(context.l10n.mediaGallery),
                          ),
                          OutlinedButton.icon(
                            onPressed: _busy
                                ? null
                                : () => Navigator.of(context).push(
                                    MaterialPageRoute<void>(
                                      builder: (_) => DevToolsPage(
                                        client: _client,
                                        room: room,
                                      ),
                                    ),
                                  ),
                            icon: const Icon(Icons.code, size: 16),
                            label: Text(context.l10n.devTools),
                          ),
                          if (room.canChangeStateEvent(
                            EventTypes.RoomTombstone,
                          ))
                            OutlinedButton.icon(
                              onPressed: _busy ? null : _upgradeRoom,
                              icon: const Icon(Icons.upgrade, size: 16),
                              label: Text(context.l10n.roomUpgrade),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 18),
                Padding(
                  padding: const EdgeInsets.only(left: 4, bottom: 8),
                  child: Text(
                    context.l10n.roomSettings,
                    style: textTheme.titleSmall,
                  ),
                ),
                Material(
                  color: palette.surface,
                  clipBehavior: Clip.antiAlias,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                    side: BorderSide(color: palette.line),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          context.l10n.roomNotifications,
                          style: textTheme.labelSmall,
                        ),
                        const SizedBox(height: 8),
                        SegmentedButton<PushRuleState>(
                          showSelectedIcon: false,
                          style: ButtonStyle(
                            padding: const WidgetStatePropertyAll(
                              EdgeInsets.symmetric(horizontal: 6),
                            ),
                            textStyle: WidgetStatePropertyAll(
                              textTheme.labelMedium?.copyWith(fontSize: 12.5),
                            ),
                          ),
                          segments: [
                            ButtonSegment(
                              value: PushRuleState.notify,
                              label: Text(
                                context.l10n.notifyAll,
                                maxLines: 1,
                                softWrap: false,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            ButtonSegment(
                              value: PushRuleState.mentionsOnly,
                              label: Text(
                                context.l10n.notifyMentions,
                                maxLines: 1,
                                softWrap: false,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            ButtonSegment(
                              value: PushRuleState.dontNotify,
                              label: Text(
                                context.l10n.notifyMute,
                                maxLines: 1,
                                softWrap: false,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                          selected: {room.pushRuleState},
                          onSelectionChanged: _busy
                              ? null
                              : (values) => _setPushRule(values.first),
                        ),
                        const SizedBox(height: 12),
                        Divider(height: 1, color: palette.line),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                context.l10n.joinRuleLabel,
                                style: textTheme.bodyMedium,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Flexible(
                              child: DropdownButtonHideUnderline(
                                child: DropdownButton<JoinRules>(
                                  isExpanded: true,
                                  alignment: AlignmentDirectional.centerEnd,
                                  value:
                                      const [
                                        JoinRules.public,
                                        JoinRules.invite,
                                        JoinRules.knock,
                                        JoinRules.restricted,
                                      ].contains(room.joinRules)
                                      ? room.joinRules
                                      : JoinRules.invite,
                                  isDense: true,
                                  dropdownColor: palette.surface,
                                  borderRadius: BorderRadius.circular(10),
                                  onChanged: _busy || !room.canChangeJoinRules
                                      ? null
                                      : (value) {
                                          if (value != null &&
                                              value != room.joinRules) {
                                            _setJoinRule(value);
                                          }
                                        },
                                  items: [
                                    for (final rule in const [
                                      JoinRules.public,
                                      JoinRules.invite,
                                      JoinRules.knock,
                                      JoinRules.restricted,
                                    ])
                                      DropdownMenuItem(
                                        value: rule,
                                        alignment:
                                            AlignmentDirectional.centerEnd,
                                        child: Text(
                                          _joinRuleLabel(context, rule),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: textTheme.bodySmall?.copyWith(
                                            color: room.canChangeJoinRules
                                                ? palette.text
                                                : palette.textDim,
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Divider(height: 1, color: palette.line),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                context.l10n.historyVisibilityLabel,
                                style: textTheme.bodyMedium,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Flexible(
                              child: DropdownButtonHideUnderline(
                                child: DropdownButton<HistoryVisibility>(
                                  isExpanded: true,
                                  alignment: AlignmentDirectional.centerEnd,
                                  value:
                                      room.historyVisibility ??
                                      HistoryVisibility.shared,
                                  isDense: true,
                                  dropdownColor: palette.surface,
                                  borderRadius: BorderRadius.circular(10),
                                  onChanged:
                                      _busy || !room.canChangeHistoryVisibility
                                      ? null
                                      : (value) {
                                          if (value != null &&
                                              value != room.historyVisibility) {
                                            _setHistoryVisibility(value);
                                          }
                                        },
                                  items: [
                                    for (final vis in HistoryVisibility.values)
                                      DropdownMenuItem(
                                        value: vis,
                                        alignment:
                                            AlignmentDirectional.centerEnd,
                                        child: Text(
                                          _historyLabel(context, vis),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: textTheme.bodySmall?.copyWith(
                                            color:
                                                room.canChangeHistoryVisibility
                                                ? palette.text
                                                : palette.textDim,
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                        if (!room.encrypted &&
                            room.canChangeStateEvent(
                              EventTypes.Encryption,
                            )) ...[
                          const SizedBox(height: 12),
                          Divider(height: 1, color: palette.line),
                          const SizedBox(height: 10),
                          OutlinedButton.icon(
                            onPressed: _busy ? null : _enableEncryption,
                            icon: Icon(
                              Icons.enhanced_encryption_outlined,
                              size: 16,
                              color: palette.accent,
                            ),
                            label: Text(context.l10n.enableEncryption),
                          ),
                        ],
                        if (room.canChangeStateEvent(
                              EventTypes.RoomCanonicalAlias,
                            ) ||
                            _aliases.isNotEmpty) ...[
                          const SizedBox(height: 12),
                          Divider(height: 1, color: palette.line),
                          const SizedBox(height: 10),
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  context.l10n.roomAliases,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: textTheme.labelSmall,
                                ),
                              ),
                              if (room.canChangeStateEvent(
                                EventTypes.RoomCanonicalAlias,
                              ))
                                TextButton.icon(
                                  onPressed: _busy ? null : _addAlias,
                                  icon: const Icon(Icons.add, size: 15),
                                  label: Text(context.l10n.addAlias),
                                ),
                            ],
                          ),
                          for (final alias in _aliases)
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 3),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      alias,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: textTheme.bodySmall?.copyWith(
                                        color: palette.text,
                                        fontFamily: 'monospace',
                                      ),
                                    ),
                                  ),
                                  if (room.canonicalAlias.toString() == alias)
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 6,
                                        vertical: 2,
                                      ),
                                      decoration: BoxDecoration(
                                        color: palette.selected,
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: Text(
                                        context.l10n.primaryAlias,
                                        style: textTheme.labelSmall?.copyWith(
                                          color: palette.accent,
                                          fontSize: 10.5,
                                        ),
                                      ),
                                    )
                                  else if (room.canChangeStateEvent(
                                    EventTypes.RoomCanonicalAlias,
                                  ))
                                    TextButton(
                                      onPressed: _busy
                                          ? null
                                          : () => _setCanonicalAlias(alias),
                                      child: Text(
                                        context.l10n.setCanonicalAlias,
                                      ),
                                    ),
                                  if (room.canChangeStateEvent(
                                    EventTypes.RoomCanonicalAlias,
                                  ))
                                    IconButton(
                                      onPressed: _busy
                                          ? null
                                          : () => _deleteAlias(alias),
                                      icon: Icon(
                                        Icons.delete_outline,
                                        size: 17,
                                        color: palette.danger,
                                      ),
                                      visualDensity: VisualDensity.compact,
                                    ),
                                ],
                              ),
                            ),
                          if (room.canChangeStateEvent(
                            EventTypes.RoomCanonicalAlias,
                          ))
                            SwitchListTile(
                              contentPadding: EdgeInsets.zero,
                              title: Text(
                                context.l10n.publishToDirectory,
                                style: textTheme.bodySmall?.copyWith(
                                  color: palette.text,
                                ),
                              ),
                              value: _directoryVisibility == Visibility.public,
                              onChanged: _busy ? null : _setDirectoryVisibility,
                            ),
                        ],
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 18),
                Padding(
                  padding: const EdgeInsets.only(left: 4, bottom: 8),
                  child: Text(
                    '${context.l10n.members} · ${members.length}',
                    style: textTheme.titleSmall,
                  ),
                ),
                Material(
                  color: palette.surface,
                  clipBehavior: Clip.antiAlias,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                    side: BorderSide(color: palette.line),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 4,
                    ),
                    child: Column(
                      children: [
                        for (var i = 0; i < members.length; i++) ...[
                          if (i > 0) Divider(height: 1, color: palette.line),
                          RoomMemberTile(
                            room: room,
                            member: members[i],
                            busy: _busy,
                            ignored: _client.ignoredUsers.contains(
                              members[i].id,
                            ),
                            onMessage: () => _messageUser(members[i]),
                            onToggleIgnore: () => _toggleIgnore(members[i]),
                            onSetRole: (level) => _setRole(members[i], level),
                            onKick: () => _kick(members[i]),
                            onBan: () => _ban(members[i]),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                if (banned.isNotEmpty) ...[
                  const SizedBox(height: 18),
                  Padding(
                    padding: const EdgeInsets.only(left: 4, bottom: 8),
                    child: Text(
                      '${context.l10n.bannedMembers} · ${banned.length}',
                      style: textTheme.titleSmall,
                    ),
                  ),
                  Material(
                    color: palette.surface,
                    clipBehavior: Clip.antiAlias,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                      side: BorderSide(color: palette.line),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 4,
                      ),
                      child: Column(
                        children: [
                          for (var i = 0; i < banned.length; i++) ...[
                            if (i > 0) Divider(height: 1, color: palette.line),
                            RoomBannedMemberTile(
                              member: banned[i],
                              busy: _busy,
                              onUnban: () => _unban(banned[i]),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 22),
                OutlinedButton.icon(
                  onPressed: _busy ? null : _leave,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: palette.danger,
                    side: BorderSide(
                      color: palette.danger.withValues(alpha: 0.5),
                    ),
                  ),
                  icon: const Icon(Icons.logout, size: 16),
                  label: Text(context.l10n.leaveRoom),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
