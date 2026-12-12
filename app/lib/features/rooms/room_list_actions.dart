part of 'room_list_page.dart';

extension _RoomListActions on _RoomListPageState {
  Future<void> _setRoomTag(
    Room room, {
    bool? favourite,
    bool? lowPriority,
  }) async {
    try {
      if (favourite == true) {
        await room.setFavourite(true);
        await room.setLowPriority(false);
      } else if (favourite == false) {
        await room.setFavourite(false);
      }
      if (lowPriority == true) {
        await room.setLowPriority(true);
        await room.setFavourite(false);
      } else if (lowPriority == false) {
        await room.setLowPriority(false);
      }
      await SlidingSyncController.syncOnce(widget.client);
      if (mounted) _updateState(() {});
    } catch (error) {
      if (!mounted) return;
      DetToast.show(context, context.l10n.actionFailed('$error'));
    }
  }

  Future<void> _markRoomRead(Room room) async {
    try {
      final last = room.lastEvent;
      if (last != null && last.status.isSent && !last.eventId.startsWith('~')) {
        await room.setReadMarker(
          last.eventId,
          mRead: last.eventId,
          public: widget.settings.sendPublicReceipts,
        );
      }
      if (room.markedUnread) {
        await room.markUnread(false);
      }
      unawaited(DetNotifications.cancelRoom(room.id));
      if (mounted) _updateState(() {});
    } catch (error) {
      if (!mounted) return;
      DetToast.show(context, context.l10n.actionFailed('$error'));
    }
  }

  Future<void> _markRoomReadById(String roomId) async {
    final room = widget.client.getRoomById(RoomId(roomId));
    if (room == null) return;
    await _markRoomRead(room);
  }

  Future<void> _replyToRoomFromNotification(String roomId, String text) async {
    final room = widget.client.getRoomById(RoomId(roomId));
    if (room == null) return;
    final trimmed = text.trim();
    if (trimmed.isEmpty) return;
    await MessageOutbox.instance.sendText(room, trimmed);
    final last = room.lastEvent;
    if (last != null && last.status.isSent && !last.eventId.startsWith('~')) {
      try {
        await room.setReadMarker(
          last.eventId,
          mRead: last.eventId,
          public: widget.settings.sendPublicReceipts,
        );
      } on Object catch (e, s) {
        DetErrorLog.warn('room_list_page:339', e, s);
      }
    }
    if (room.markedUnread) {
      try {
        await room.markUnread(false);
      } on Object catch (e, s) {
        DetErrorLog.warn('room_list_page:344', e, s);
      }
    }
  }

  Future<void> _openActiveCallFromNotification() async {
    final active = DetVoip.instance.activeCall;
    if (active == null || !mounted) return;
    _openCallPage(active);
  }

  Future<void> _markRoomUnread(Room room) async {
    try {
      await room.markUnread(true);
      if (mounted) _updateState(() {});
    } catch (error) {
      if (!mounted) return;
      DetToast.show(context, context.l10n.actionFailed('$error'));
    }
  }

  Future<void> _setRoomPushRule(Room room, PushRuleState state) async {
    try {
      await room.setPushRuleState(state);
      await SlidingSyncController.syncOnce(widget.client);
      if (mounted) _updateState(() {});
    } catch (error) {
      if (!mounted) return;
      DetToast.show(context, context.l10n.actionFailed('$error'));
    }
  }

  Future<void> _showRoomMenu(
    BuildContext context,
    Room room, {
    Offset? globalPosition,
  }) async {
    final currentRule = room.pushRuleState;
    if (isDesktopUi(context)) {
      final palette = context.det;
      final l10n = context.l10n;
      final position = globalPosition != null
          ? menuPositionAt(context, globalPosition)
          : menuPositionFromContext(context);

      PopupMenuItem<String> row(
        String value,
        IconData icon,
        String label, {
        bool selected = false,
      }) {
        return PopupMenuItem<String>(
          value: value,
          height: 34,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: 16,
                color: selected ? palette.accent : palette.textDim,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                    color: selected ? palette.accent : palette.text,
                  ),
                ),
              ),
              if (selected) Icon(Icons.check, size: 15, color: palette.accent),
            ],
          ),
        );
      }

      final chosen = await showMenu<String>(
        context: context,
        position: position,
        popUpAnimationStyle: const AnimationStyle(
          duration: Duration(milliseconds: 100),
          reverseDuration: Duration(milliseconds: 75),
        ),
        items: <PopupMenuEntry<String>>[
          if (room.isUnread || room.notificationCount > 0)
            row('mark_read', Icons.done_all, l10n.markAsRead)
          else
            row(
              'mark_unread',
              Icons.mark_chat_unread_outlined,
              l10n.markAsUnread,
            ),
          row(
            'favorite',
            room.isFavourite ? Icons.star : Icons.star_border,
            room.isFavourite ? l10n.removeFavorite : l10n.addFavorite,
          ),
          row(
            'low_priority',
            room.isLowPriority ? Icons.arrow_upward : Icons.arrow_downward,
            room.isLowPriority ? l10n.unsetLowPriority : l10n.setLowPriority,
          ),
          const PopupMenuDivider(height: 8),
          row(
            'notify_all',
            Icons.notifications_active_outlined,
            l10n.notifyAll,
            selected: currentRule == PushRuleState.notify,
          ),
          row(
            'notify_mentions',
            Icons.alternate_email,
            l10n.notifyMentions,
            selected: currentRule == PushRuleState.mentionsOnly,
          ),
          row(
            'notify_mute',
            Icons.notifications_off_outlined,
            l10n.notifyMute,
            selected: currentRule == PushRuleState.dontNotify,
          ),
          const PopupMenuDivider(height: 8),
          row('info', Icons.info_outline, l10n.roomInfo),
        ],
      );
      if (!mounted || chosen == null) return;
      switch (chosen) {
        case 'mark_read':
          await _markRoomRead(room);
        case 'mark_unread':
          await _markRoomUnread(room);
        case 'favorite':
          await _setRoomTag(room, favourite: !room.isFavourite);
        case 'low_priority':
          await _setRoomTag(room, lowPriority: !room.isLowPriority);
        case 'notify_all':
          await _setRoomPushRule(room, PushRuleState.notify);
        case 'notify_mentions':
          await _setRoomPushRule(room, PushRuleState.mentionsOnly);
        case 'notify_mute':
          await _setRoomPushRule(room, PushRuleState.dontNotify);
        case 'info':
          if (!context.mounted) return;
          Navigator.of(context).push(
            MaterialPageRoute<void>(builder: (_) => RoomInfoPage(room: room)),
          );
      }
      return;
    }

    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: context.det.surface,
      showDragHandle: true,
      builder: (sheet) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    sheet.l10n.roomNotifications,
                    style: Theme.of(sheet).textTheme.labelSmall,
                  ),
                  const SizedBox(height: 8),
                  SizedBox(
                    width: double.infinity,
                    child: SegmentedButton<PushRuleState>(
                      showSelectedIcon: false,
                      style: ButtonStyle(
                        padding: const WidgetStatePropertyAll(
                          EdgeInsets.symmetric(horizontal: 6),
                        ),
                        textStyle: WidgetStatePropertyAll(
                          Theme.of(sheet).textTheme.labelMedium
                              ?.copyWith(fontSize: 12.5),
                        ),
                      ),
                      segments: [
                        ButtonSegment(
                          value: PushRuleState.notify,
                          label: Text(
                            sheet.l10n.notifyAll,
                            maxLines: 1,
                            softWrap: false,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        ButtonSegment(
                          value: PushRuleState.mentionsOnly,
                          label: Text(
                            sheet.l10n.notifyMentions,
                            maxLines: 1,
                            softWrap: false,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        ButtonSegment(
                          value: PushRuleState.dontNotify,
                          label: Text(
                            sheet.l10n.notifyMute,
                            maxLines: 1,
                            softWrap: false,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                      selected: {currentRule},
                      onSelectionChanged: (values) {
                        Navigator.pop(sheet);
                        _setRoomPushRule(room, values.first);
                      },
                    ),
                  ),
                ],
              ),
            ),
            Divider(height: 1, color: sheet.det.line),
            if (room.isUnread || room.notificationCount > 0)
              ListTile(
                leading: Icon(Icons.done_all, color: context.det.accent),
                title: Text(sheet.l10n.markAsRead),
                onTap: () {
                  Navigator.pop(sheet);
                  _markRoomRead(room);
                },
              )
            else
              ListTile(
                leading: Icon(
                  Icons.mark_chat_unread_outlined,
                  color: context.det.accent,
                ),
                title: Text(sheet.l10n.markAsUnread),
                onTap: () {
                  Navigator.pop(sheet);
                  _markRoomUnread(room);
                },
              ),
            ListTile(
              leading: Icon(
                room.isFavourite ? Icons.star : Icons.star_border,
                color: context.det.accent,
              ),
              title: Text(
                room.isFavourite
                    ? sheet.l10n.removeFavorite
                    : sheet.l10n.addFavorite,
              ),
              onTap: () {
                Navigator.pop(sheet);
                _setRoomTag(room, favourite: !room.isFavourite);
              },
            ),
            ListTile(
              leading: Icon(
                room.isLowPriority ? Icons.arrow_upward : Icons.arrow_downward,
                color: context.det.accent,
              ),
              title: Text(
                room.isLowPriority
                    ? sheet.l10n.unsetLowPriority
                    : sheet.l10n.setLowPriority,
              ),
              onTap: () {
                Navigator.pop(sheet);
                _setRoomTag(room, lowPriority: !room.isLowPriority);
              },
            ),
            ListTile(
              leading: Icon(Icons.info_outline, color: context.det.accent),
              title: Text(sheet.l10n.roomInfo),
              onTap: () {
                Navigator.pop(sheet);
                Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => RoomInfoPage(room: room),
                  ),
                );
              },
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  Future<void> _startDm() async {
    final roomId = await showStartDmDialog(
      context: context,
      client: widget.client,
    );
    if (!mounted || roomId == null) return;
    final room = widget.client.getRoomById(RoomId(roomId));
    if (room != null) {
      await Future<void>.delayed(Duration.zero);
      if (mounted) _openRoom(room);
    }
  }

  void _openExplore() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) =>
            ExploreRoomsPage(client: widget.client, onOpenRoom: _openRoom),
      ),
    );
  }

  Future<void> _showAddRoom({bool wide = false}) async {
    Widget buildSheet(BuildContext sheetContext, {required bool isDialog}) {
      final palette = sheetContext.det;
      final textTheme = Theme.of(sheetContext).textTheme;
      final items = <(IconData, String, _AddRoomAction)>[
        (
          Icons.person_add_alt_1_outlined,
          sheetContext.l10n.startDirectChat,
          _AddRoomAction.startDm,
        ),
        (
          Icons.add_box_outlined,
          sheetContext.l10n.createRoom,
          _AddRoomAction.create,
        ),
        (Icons.login, sheetContext.l10n.joinRoom, _AddRoomAction.join),
        (
          Icons.explore_outlined,
          sheetContext.l10n.exploreRooms,
          _AddRoomAction.explore,
        ),
        if (QrScanner.isSupported)
          (
            Icons.qr_code_scanner_rounded,
            sheetContext.l10n.scanQrCode,
            _AddRoomAction.scanQr,
          ),
      ];
      return ConstrainedBox(
        constraints: BoxConstraints(maxWidth: isDialog ? 380 : double.infinity),
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            16,
            isDialog ? 16 : 2,
            16,
            isDialog ? 18 : 24,
          ),
          child: Container(
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: palette.surface,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: palette.line),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var i = 0; i < items.length; i++) ...[
                  if (i > 0)
                    Divider(height: 1, indent: 58, color: palette.line),
                  InkWell(
                    onTap: () => Navigator.pop(sheetContext, items[i].$3),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 12,
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 32,
                            height: 32,
                            decoration: BoxDecoration(
                              color: palette.inkSoft,
                              borderRadius: BorderRadius.circular(9),
                              border: Border.all(color: palette.line),
                            ),
                            child: Icon(
                              items[i].$1,
                              size: 17,
                              color: palette.accent,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              items[i].$2,
                              style: textTheme.bodyMedium?.copyWith(
                                color: palette.text,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                          Icon(
                            Icons.chevron_right,
                            size: 18,
                            color: palette.textDim,
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      );
    }

    final useDialog = wide || isDesktopUi(context);
    final action = useDialog
        ? await showDialog<_AddRoomAction>(
            context: context,
            builder: (dialogContext) => Dialog(
              backgroundColor: dialogContext.det.ink,
              surfaceTintColor: Colors.transparent,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(20),
                side: BorderSide(color: dialogContext.det.line),
              ),
              child: buildSheet(dialogContext, isDialog: true),
            ),
          )
        : await showModalBottomSheet<_AddRoomAction>(
            context: context,
            backgroundColor: context.det.ink,
            showDragHandle: true,
            shape: const RoundedRectangleBorder(
              borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
            ),
            builder: (sheetContext) =>
                SafeArea(child: buildSheet(sheetContext, isDialog: false)),
          );
    switch (action) {
      case _AddRoomAction.startDm:
        await _startDm();
      case _AddRoomAction.create:
        await _createRoom();
      case _AddRoomAction.join:
        await _joinRoom();
      case _AddRoomAction.explore:
        _openExplore();
      case _AddRoomAction.scanQr:
        await _scanMatrixQr();
      case null:
        break;
    }
  }

  Future<void> _scanMatrixQr() async {
    try {
      final result = await QrScanner.scan();
      if (!mounted || result == null) return;
      final target = parseMatrixToQrTarget(result.text ?? '');
      if (target == null) {
        DetToast.show(context, context.l10n.invalidQrCode);
        return;
      }
      if (target.startsWith('@')) {
        final roomId = await widget.client.startDirectChat(UserId(target));
        if (!mounted) return;
        _openRoomById(roomId);
      } else {
        final roomId = await widget.client.joinRoom(target);
        if (!mounted) return;
        _openRoomById(roomId);
      }
    } catch (error) {
      if (!mounted) return;
      DetToast.show(context, context.l10n.actionFailed('$error'));
    }
  }

  Future<void> _createRoom() async {
    final controller = TextEditingController();
    var isPublic = false;
    var enableEncryption = true;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text(context.l10n.createRoom),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: controller,
                  autofocus: true,
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) => Navigator.pop(context, true),
                  decoration: InputDecoration(
                    labelText: context.l10n.roomNameLabel,
                    hintText: context.l10n.roomNameHint,
                  ),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(context.l10n.publicRoom),
                  subtitle: Text(context.l10n.publicRoomHint),
                  value: isPublic,
                  onChanged: (value) => setDialogState(() {
                    isPublic = value;
                    enableEncryption = !value;
                  }),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(context.l10n.enableEncryptionOnCreate),
                  subtitle: Text(context.l10n.enableEncryptionOnCreateHint),
                  value: enableEncryption,
                  onChanged: (value) =>
                      setDialogState(() => enableEncryption = value),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(context.l10n.cancel),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(context.l10n.create),
            ),
          ],
        ),
      ),
    );
    final name = controller.text.trim();
    disposeControllerLater(controller);
    if (confirmed != true || name.isEmpty) return;

    try {
      final roomId = await widget.client.createGroupChat(
        groupName: name,
        preset: isPublic
            ? CreateRoomPreset.publicChat
            : CreateRoomPreset.privateChat,
        visibility: isPublic ? Visibility.public : Visibility.private,
        enableEncryption: enableEncryption,
      );
      final targetId = RoomId(roomId);
      if (widget.client.getRoomById(targetId) == null) {
        try {
          await widget.client
              .waitForRoomInSync(roomId, join: true)
              .timeout(const Duration(seconds: 6));
        } on Object catch (e, s) {
          DetErrorLog.warn('room_list_page:1488', e, s);
          await SlidingSyncController.syncOnce(widget.client)
              .catchError((_) {});
        }
      }
      if (!mounted) return;
      final room = widget.client.getRoomById(targetId);
      if (room != null) {
        await Future<void>.delayed(Duration.zero);
        if (mounted) _openRoom(room);
      }
    } catch (error) {
      if (!mounted) return;
      DetToast.show(context, context.l10n.createFailed('$error'));
    }
  }

  Future<void> _joinRoom() async {
    final controller = TextEditingController();
    final target = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.l10n.joinRoom),
        content: TextField(
          controller: controller,
          autofocus: true,
          autocorrect: false,
          textInputAction: TextInputAction.done,
          onSubmitted: (value) => Navigator.pop(context, value.trim()),
          decoration: InputDecoration(hintText: context.l10n.joinRoomHint),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(context.l10n.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text.trim()),
            child: Text(context.l10n.joinRoom),
          ),
        ],
      ),
    );
    disposeControllerLater(controller);
    if (target == null || target.isEmpty) return;

    try {
      final roomId = await widget.client.joinRoom(target);
      await SlidingSyncController.syncOnce(widget.client);
      if (!mounted) return;
      final room = widget.client.getRoomById(RoomId(roomId));
      if (room != null) {
        // Let the create dialog finish its route transition first.
        await Future<void>.delayed(Duration.zero);
        if (mounted) _openRoom(room);
      }
    } catch (error) {
      if (!mounted) return;
      DetToast.show(context, context.l10n.joinFailed('$error'));
    }
  }

  Future<void> _joinChild(({String roomId, List<String> via}) child) async {
    try {
      await widget.client.joinRoom(child.roomId, via: child.via);
      await SlidingSyncController.syncOnce(widget.client);
      if (!mounted) return;
      final room = widget.client.getRoomById(RoomId(child.roomId));
      if (room != null) _openRoom(room);
    } catch (error) {
      if (!mounted) return;
      DetToast.show(context, context.l10n.joinFailed('$error'));
    }
  }

  Future<void> _openInvite(Room room) async {
    final accept = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: context.det.surface,
        title: Text(roomName(room)),
        content: Text(context.l10n.inviteJoinBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(context.l10n.decline),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(context.l10n.accept),
          ),
        ],
      ),
    );
    try {
      if (accept == true) {
        await room.join();
      } else if (accept == false) {
        await room.leave();
      }
    } catch (error) {
      if (!mounted) return;
      DetToast.show(context, context.l10n.actionFailed('$error'));
    }
  }
}
