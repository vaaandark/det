part of 'room_list_page.dart';

extension _RoomListSpaces on _RoomListPageState {
  Widget _spaceBar(BuildContext context) {
    final spaces = _spaces;
    return SizedBox(
      height: 54,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(14, 4, 14, 6),
        children: [
          _SpacePill(
            label: context.l10n.home,
            icon: Icons.home_outlined,
            selected: _selectedSpace == null,
            onTap: () => _updateState(() => _selectedSpaceId = null),
          ),
          for (final space in spaces)
            _SpacePill(
              label: roomName(space),
              space: space,
              selected: _selectedSpace?.id == space.id,
              hasUnread: _spaceHasUnread(space),
              onTap: () => _updateState(() => _selectedSpaceId = space.id),
            ),
          _SpacePill(
            label: context.l10n.createSpace,
            icon: Icons.add,
            selected: false,
            compact: true,
            onTap: _showSpaceSheet,
          ),
        ],
      ),
    );
  }

  Widget _spaceRail(BuildContext context) {
    final palette = context.det;
    final spaces = _spaces;
    final userId = widget.client.userID ?? '';

    return Container(
      width: 66,
      decoration: BoxDecoration(
        color: palette.rail,
        border: Border(right: BorderSide(color: palette.line)),
      ),
      child: Column(
        children: [
          const SizedBox(height: 12),
          _RailItem(
            tooltip: context.l10n.home,
            selected: _selectedSpace == null,
            onTap: () => _updateState(() => _selectedSpaceId = null),
            child: DetMark(
              size: 24,
              color: _selectedSpace == null ? palette.accent : palette.textDim,
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Container(width: 26, height: 1, color: palette.line),
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.symmetric(vertical: 2),
              children: [
                for (final space in spaces)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: _RailItem(
                      tooltip: roomName(space),
                      selected: _selectedSpace?.id == space.id,
                      hasUnread: _spaceHasUnread(space),
                      onTap: () => _updateState(() {
                        _selectedSpaceId = space.id;
                        if (_selectedRoom != null &&
                            !_roomInSpace(
                              _selectedRoom!,
                              space.id,
                              <String>{},
                            )) {
                          _selectedRoom = null;
                        }
                      }),
                      child: RoomAvatar(room: space, size: 38, radius: 11),
                    ),
                  ),
                const SizedBox(height: 2),
                _RailItem(
                  tooltip: context.l10n.createSpace,
                  selected: false,
                  onTap: _showSpaceSheet,
                  child: Icon(Icons.add, size: 20, color: palette.textDim),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Container(width: 26, height: 1, color: palette.line),
          ),
          _RailIconButton(
            tooltip: context.l10n.exploreRooms,
            icon: Icons.explore_outlined,
            onTap: _openExplore,
          ),
          _RailIconButton(
            tooltip: context.l10n.appearance,
            icon: Icons.palette_outlined,
            onTap: _showAppearance,
          ),
          _RailIconButton(
            tooltip: context.l10n.securityTitle,
            icon: Icons.shield_outlined,
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => SecurityPage(client: widget.client),
              ),
            ),
          ),
          const SizedBox(height: 6),
          Tooltip(
            message: userId.isEmpty ? context.l10n.switchAccount : userId,
            child: InkWell(
              onTap: _showAccounts,
              borderRadius: BorderRadius.circular(13),
              child: Padding(
                padding: const EdgeInsets.all(4),
                child: UserAvatar(
                  client: widget.client,
                  userId: userId,
                  displayName: userId.isEmpty
                      ? 'U'
                      : userId.replaceFirst('@', ''),
                  avatarUrl: _ownAvatarUrl(),
                  size: 36,
                  radius: 11,
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),
        ],
      ),
    );
  }

  Future<void> _showSpaceSheet() async {
    final action = await showAdaptiveSheet<_AddSpaceAction>(
      context: context,
      desktopMaxWidth: 340,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (isDesktopUi(sheetContext)) const SizedBox(height: 8),
            ListTile(
              leading: Icon(
                Icons.add_box_outlined,
                color: sheetContext.det.accent,
              ),
              title: Text(sheetContext.l10n.createSpace),
              onTap: () => Navigator.pop(sheetContext, _AddSpaceAction.create),
            ),
            ListTile(
              leading: Icon(Icons.login, color: sheetContext.det.accent),
              title: Text(sheetContext.l10n.joinSpace),
              onTap: () => Navigator.pop(sheetContext, _AddSpaceAction.join),
            ),
            const SizedBox(height: 10),
          ],
        ),
      ),
    );
    switch (action) {
      case _AddSpaceAction.create:
        await _createSpace();
      case _AddSpaceAction.join:
        await _joinSpace();
      case null:
        break;
    }
  }

  Future<void> _createSpace() async {
    final controller = TextEditingController();
    var isPublic = false;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text(context.l10n.createSpace),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: controller,
                autofocus: true,
                decoration: InputDecoration(
                  labelText: context.l10n.roomNameLabel,
                  hintText: context.l10n.roomNameHint,
                ),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(context.l10n.publicSpace),
                subtitle: Text(context.l10n.publicRoomHint),
                value: isPublic,
                onChanged: (value) => setDialogState(() => isPublic = value),
              ),
            ],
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
      final id = await widget.client.createSpace(
        name: name,
        visibility: isPublic ? Visibility.public : Visibility.private,
        waitForSync: true,
      );
      if (!mounted) return;
      _updateState(() => _selectedSpaceId = id);
    } catch (error) {
      if (!mounted) return;
      DetToast.show(context, context.l10n.createFailed('$error'));
    }
  }

  Future<void> _joinSpace() async {
    final controller = TextEditingController();
    final target = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.l10n.joinSpace),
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
            child: Text(context.l10n.joinSpace),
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
      if (room == null) return;
      if (room.isSpace) {
        _updateState(() => _selectedSpaceId = room.id);
      } else {
        _openRoom(room);
      }
    } catch (error) {
      if (!mounted) return;
      DetToast.show(context, context.l10n.joinFailed('$error'));
    }
  }

  Future<void> _addRoomsToSpace(Room space) async {
    final children = space.spaceChildren
        .map((child) => child.roomId)
        .whereType<String>()
        .toSet();
    final candidates =
        widget.client.rooms
            .where(
              (room) =>
                  room.membership == Membership.join &&
                  !room.isSpace &&
                  !children.contains(room.id),
            )
            .toList()
          ..sort(
            (a, b) =>
                roomName(a).toLowerCase().compareTo(roomName(b).toLowerCase()),
          );
    if (candidates.isEmpty) {
      DetToast.show(context, context.l10n.noRoomsToAdd);
      return;
    }

    final selected = await showDialog<Room>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.l10n.addRoomsToSpace),
        content: SizedBox(
          width: 380,
          height: candidates.length > 6 ? 380 : candidates.length * 64.0,
          child: ListView.builder(
            itemCount: candidates.length,
            itemBuilder: (context, index) {
              final room = candidates[index];
              return ListTile(
                leading: RoomAvatar(room: room, size: 36, radius: 11),
                title: Text(
                  roomName(room),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                onTap: () => Navigator.pop(context, room),
              );
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(context.l10n.cancel),
          ),
        ],
      ),
    );
    if (selected == null) return;
    await _setSpaceChild(space, selected);
  }

  Future<void> _setSpaceChild(Room space, Room child) async {
    try {
      await space.setSpaceChild(child.id);
      await SlidingSyncController.syncOnce(widget.client);
      if (!mounted) return;
      _updateState(() {});
      DetToast.show(context, context.l10n.spaceChildAdded);
    } catch (error) {
      await SlidingSyncController.syncOnce(widget.client);
      if (!mounted) return;
      _updateState(() {});
      DetToast.show(context, context.l10n.spaceManageFailed('$error'));
    }
  }

  Future<void> _removeFromSpace(Room space, Room child) async {
    try {
      await space.removeSpaceChild(child.id);
      await SlidingSyncController.syncOnce(widget.client);
      if (!mounted) return;
      _updateState(() {});
      DetToast.show(context, context.l10n.spaceChildRemoved);
    } catch (error) {
      if (!mounted) return;
      DetToast.show(context, context.l10n.spaceManageFailed('$error'));
    }
  }
}
