import 'dart:async';

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart' hide Visibility;
import 'package:matrix/encryption/utils/key_verification.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../app.dart';
import '../../core/accounts.dart';
import '../../core/notifications.dart';
import '../../core/push_service.dart';
import '../../core/settings.dart';
import '../../l10n/l10n.dart';
import '../../ui/det_mark.dart';
import '../../ui/format.dart';
import '../../ui/room_avatar.dart';
import '../../ui/controllers.dart';
import '../../ui/theme.dart';
import '../chat/chat_page.dart';
import '../search/search_page.dart';
import 'command_palette.dart';
import 'room_info_page.dart';
import '../settings/profile_page.dart';
import '../settings/security_page.dart';
import '../settings/unified_push_page.dart';
import '../settings/verification_page.dart';

enum _MenuAction {
  accounts,
  search,
  appearance,
  language,
  notifications,
  unifiedPush,
  security,
  about,
  logout,
}

enum _AddRoomAction { create, join }

enum _AddSpaceAction { create, join }

class RoomListPage extends StatefulWidget {
  const RoomListPage({
    super.key,
    required this.client,
    required this.accounts,
    required this.activeAccountId,
    required this.onSwitchAccount,
    required this.onAddAccount,
    required this.settings,
  });

  final Client client;
  final AppSettings settings;
  final List<Account> accounts;
  final String? activeAccountId;
  final void Function(Account) onSwitchAccount;
  final VoidCallback onAddAccount;

  @override
  State<RoomListPage> createState() => _RoomListPageState();
}

class _RoomListPageState extends State<RoomListPage> {
  StreamSubscription<SyncUpdate>? _syncSub;
  StreamSubscription<KeyVerification>? _verificationSub;
  String _query = '';
  final Map<String, int> _lastCounts = {};
  bool _seeded = false;
  bool _paletteOpen = false;
  bool _restoredLastRoom = false;
  bool _lowPriorityExpanded = false;
  static const _lastRoomPref = 'ui.lastRoom';

  @override
  void initState() {
    super.initState();
    DetNotifications.onOpenRoom = _openRoomById;
    PushService.attachClient(widget.client);
    HardwareKeyboard.instance.addHandler(_handleGlobalKey);
    _syncSub = widget.client.onSync.stream.listen((_) {
      if (!mounted) return;
      _handleSync();
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _restoreLastRoom());
    _verificationSub = widget.client.onKeyVerificationRequest.stream.listen((
      request,
    ) {
      if (!mounted) return;
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => VerificationPage(request: request),
        ),
      );
    });
    final pending = DetNotifications.takePendingRoom();
    if (pending != null) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _openRoomById(pending),
      );
    }
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_handleGlobalKey);
    PushService.attachClient(null);
    DetNotifications.onOpenRoom = null;
    DetNotifications.activeRoomId.value = null;
    _syncSub?.cancel();
    _verificationSub?.cancel();
    super.dispose();
  }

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
      await widget.client.oneShotSync();
      if (mounted) setState(() {});
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.actionFailed('$error'))),
      );
    }
  }

  void _showRoomMenu(BuildContext context, Room room) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: context.det.surface,
      showDragHandle: true,
      builder: (sheet) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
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

  Future<void> _restoreLastRoom() async {
    if (_restoredLastRoom || !mounted || !_isWide(context)) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final id = prefs.getString(_lastRoomPref);
      if (id == null) {
        _restoredLastRoom = true;
        return;
      }
      final room = widget.client.getRoomById(RoomId(id));
      if (room == null || room.isSpace) return;
      if (!_visibleRooms().any((candidate) => candidate.id == room.id)) return;
      _restoredLastRoom = true;
      setState(() => _selectedRoom = room);
    } catch (_) {
      // Remembering the last room is best effort.
    }
  }

  void _handleSync() {
    final rooms = widget.client.rooms;
    if (!_seeded) {
      // First sync is history, not news.
      for (final room in rooms) {
        _lastCounts[room.id] = room.notificationCount;
      }
      _seeded = true;
      setState(() {});
      _restoreLastRoom();
      return;
    }

    for (final room in rooms) {
      final previous = _lastCounts[room.id] ?? 0;
      final current = room.notificationCount;
      if (current > previous &&
          DetNotifications.activeRoomId.value != room.id) {
        DetNotifications.show(
          roomId: room.id,
          title: roomName(room),
          body: previewFor(room, context.l10n),
        );
      }
      _lastCounts[room.id] = current;
    }
    setState(() {});
    _restoreLastRoom();
  }

  bool _handleGlobalKey(KeyEvent event) {
    if (event is! KeyDownEvent) return false;
    final keyboard = HardwareKeyboard.instance;
    final command = keyboard.isControlPressed || keyboard.isMetaPressed;
    if (command && event.logicalKey == LogicalKeyboardKey.keyK) {
      _openCommandPalette();
      return true;
    }
    if (keyboard.isAltPressed) {
      if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
        _cycleRoom(1);
        return true;
      }
      if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
        _cycleRoom(-1);
        return true;
      }
    }
    return false;
  }

  Future<void> _openCommandPalette() async {
    if (_paletteOpen || !mounted) return;
    _paletteOpen = true;
    final result = await showCommandPalette(
      context: context,
      client: widget.client,
      rooms: _visibleRooms(),
    );
    _paletteOpen = false;
    if (!mounted || result == null) return;
    switch (result) {
      case CommandPaletteRoomResult(:final room):
        _openRoom(room);
      case CommandPaletteActionResult(:final action):
        switch (action) {
          case CommandPaletteAction.createRoom:
            await _createRoom();
          case CommandPaletteAction.joinRoom:
            await _joinRoom();
          case CommandPaletteAction.appearance:
            await _showAppearance();
          case CommandPaletteAction.accounts:
            await _showAccounts();
        }
    }
  }

  void _cycleRoom(int delta) {
    final rooms = _visibleRooms();
    if (rooms.isEmpty) return;
    final current = rooms.indexWhere((room) => room.id == _selectedRoom?.id);
    final next = current < 0
        ? (delta > 0 ? 0 : rooms.length - 1)
        : (current + delta) % rooms.length;
    _openRoom(rooms[next]);
  }

  void _openRoomById(String roomId) {
    if (!mounted) return;
    final room = widget.client.getRoomById(RoomId(roomId));
    if (room == null) return;
    _openRoom(room);
  }

  Future<void> _toggleNotifications() async {
    if (DetNotifications.isEnabled) {
      await DetNotifications.setEnabled(false);
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(context.l10n.notificationsOff)));
    } else {
      final ok = await DetNotifications.setEnabled(true);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            ok
                ? context.l10n.notificationsOn
                : context.l10n.notificationsDenied,
          ),
        ),
      );
    }
    setState(() {});
  }

  String _themeName(BuildContext context, DetThemeId id) => switch (id) {
    DetThemeId.lime => context.l10n.themeLime,
    DetThemeId.graphite => context.l10n.themeGraphite,
    DetThemeId.violet => context.l10n.themeViolet,
    DetThemeId.sunset => context.l10n.themeSunset,
  };

  Future<void> _showAppearance() async {
    final settings = widget.settings;
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      showDragHandle: false,
      builder: (sheetContext) => ListenableBuilder(
        listenable: settings,
        builder: (context, _) {
          final brightness = switch (settings.themeMode) {
            ThemeMode.light => Brightness.light,
            ThemeMode.dark => Brightness.dark,
            ThemeMode.system => MediaQuery.platformBrightnessOf(sheetContext),
          };
          final theme = DetTheme.build(
            settings.themeId,
            brightness,
            platform: defaultTargetPlatform,
          );
          // The route captures the theme that was active when it opened, so
          // rebuild the sheet with the live theme as the user picks one.
          return Theme(
            data: theme,
            child: Builder(
              builder: (inner) {
                final palette = inner.det;
                final textTheme = Theme.of(inner).textTheme;
                return Container(
                  decoration: BoxDecoration(
                    color: palette.surface,
                    borderRadius: const BorderRadius.vertical(
                      top: Radius.circular(28),
                    ),
                    border: Border(top: BorderSide(color: palette.line)),
                  ),
                  child: SafeArea(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Center(
                            child: Container(
                              width: 36,
                              height: 4,
                              decoration: BoxDecoration(
                                color: palette.line,
                                borderRadius: BorderRadius.circular(2),
                              ),
                            ),
                          ),
                          const SizedBox(height: 16),
                          Text(
                            inner.l10n.brightness,
                            style: textTheme.titleMedium,
                          ),
                          const SizedBox(height: 10),
                          SegmentedButton<ThemeMode>(
                            showSelectedIcon: false,
                            segments: [
                              ButtonSegment(
                                value: ThemeMode.system,
                                label: Text(inner.l10n.systemBrightness),
                              ),
                              ButtonSegment(
                                value: ThemeMode.light,
                                label: Text(inner.l10n.lightTheme),
                              ),
                              ButtonSegment(
                                value: ThemeMode.dark,
                                label: Text(inner.l10n.darkTheme),
                              ),
                            ],
                            selected: {settings.themeMode},
                            onSelectionChanged: (value) {
                              settings.setThemeMode(value.first);
                            },
                          ),
                          const SizedBox(height: 24),
                          Text(
                            inner.l10n.appearance,
                            style: textTheme.titleMedium,
                          ),
                          const SizedBox(height: 12),
                          Wrap(
                            spacing: 16,
                            runSpacing: 12,
                            children: [
                              for (final id in DetThemeId.values)
                                InkWell(
                                  borderRadius: BorderRadius.circular(12),
                                  onTap: () => settings.setTheme(id),
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Container(
                                        width: 46,
                                        height: 46,
                                        decoration: BoxDecoration(
                                          color: DetTheme.palette(
                                            id,
                                            brightness,
                                          ).accent,
                                          shape: BoxShape.circle,
                                          border: Border.all(
                                            color: settings.themeId == id
                                                ? palette.text
                                                : palette.line,
                                            width: settings.themeId == id
                                                ? 2.5
                                                : 1,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(height: 6),
                                      Text(
                                        _themeName(inner, id),
                                        style: textTheme.labelSmall,
                                      ),
                                    ],
                                  ),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          );
        },
      ),
    );
  }

  Future<void> _showLanguage() async {
    final settings = widget.settings;
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: context.det.surface,
      showDragHandle: true,
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, setSheetState) {
          Widget item(Locale? locale, String label) => ListTile(
            title: Text(label),
            trailing: settings.locale?.languageCode == locale?.languageCode
                ? Icon(Icons.check, color: context.det.accent, size: 20)
                : null,
            onTap: () {
              settings.setLocale(locale);
              setSheetState(() {});
            },
          );
          return SafeArea(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                  child: Text(
                    context.l10n.language,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                item(null, context.l10n.languageSystem),
                item(const Locale('zh'), context.l10n.chinese),
                item(const Locale('en'), context.l10n.english),
                const SizedBox(height: 16),
              ],
            ),
          );
        },
      ),
    );
  }

  Future<void> _showAddRoom() async {
    final action = await showModalBottomSheet<_AddRoomAction>(
      context: context,
      backgroundColor: context.det.surface,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: Icon(Icons.add_box_outlined, color: context.det.accent),
              title: Text(context.l10n.createRoom),
              onTap: () => Navigator.pop(context, _AddRoomAction.create),
            ),
            ListTile(
              leading: Icon(Icons.login, color: context.det.accent),
              title: Text(context.l10n.joinRoom),
              onTap: () => Navigator.pop(context, _AddRoomAction.join),
            ),
            const SizedBox(height: 12),
          ],
        ),
      ),
    );
    switch (action) {
      case _AddRoomAction.create:
        await _createRoom();
      case _AddRoomAction.join:
        await _joinRoom();
      case null:
        break;
    }
  }

  Future<void> _createRoom() async {
    final controller = TextEditingController();
    var isPublic = false;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text(context.l10n.createRoom),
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
                title: Text(context.l10n.publicRoom),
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
      final roomId = await widget.client.createGroupChat(
        groupName: name,
        preset: isPublic
            ? CreateRoomPreset.publicChat
            : CreateRoomPreset.privateChat,
        visibility: isPublic ? Visibility.public : Visibility.private,
        enableEncryption: !isPublic,
      );
      await widget.client.oneShotSync();
      if (!mounted) return;
      final room = widget.client.getRoomById(RoomId(roomId));
      if (room != null) {
        // Let the create dialog finish its route transition first.
        await Future<void>.delayed(Duration.zero);
        if (mounted) _openRoom(room);
      }
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.createFailed('$error'))),
      );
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
      await widget.client.oneShotSync();
      if (!mounted) return;
      final room = widget.client.getRoomById(RoomId(roomId));
      if (room != null) {
        // Let the create dialog finish its route transition first.
        await Future<void>.delayed(Duration.zero);
        if (mounted) _openRoom(room);
      }
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.joinFailed('$error'))),
      );
    }
  }

  Future<void> _joinChild(({String roomId, List<String> via}) child) async {
    try {
      await widget.client.joinRoom(child.roomId, via: child.via);
      await widget.client.oneShotSync();
      if (!mounted) return;
      final room = widget.client.getRoomById(RoomId(child.roomId));
      if (room != null) _openRoom(room);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.joinFailed('$error'))),
      );
    }
  }

  Widget _spaceBar(BuildContext context) {
    final spaces = _spaces;
    return SizedBox(
      height: 58,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(14, 6, 14, 6),
        children: [
          _SpaceButton(
            tooltip: context.l10n.home,
            selected: _selectedSpace == null,
            icon: Icons.home_outlined,
            onTap: () => setState(() => _selectedSpaceId = null),
          ),
          for (final space in spaces)
            _SpaceButton(
              tooltip: roomName(space),
              selected: _selectedSpace?.id == space.id,
              id: space.id,
              label: roomName(space),
              onTap: () => setState(() => _selectedSpaceId = space.id),
            ),
          _SpaceButton(
            tooltip: context.l10n.createSpace,
            icon: Icons.add,
            onTap: _showSpaceSheet,
          ),
        ],
      ),
    );
  }

  Future<void> _showSpaceSheet() async {
    final action = await showModalBottomSheet<_AddSpaceAction>(
      context: context,
      backgroundColor: context.det.surface,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: Icon(Icons.add_box_outlined, color: context.det.accent),
              title: Text(context.l10n.createSpace),
              onTap: () => Navigator.pop(context, _AddSpaceAction.create),
            ),
            ListTile(
              leading: Icon(Icons.login, color: context.det.accent),
              title: Text(context.l10n.joinSpace),
              onTap: () => Navigator.pop(context, _AddSpaceAction.join),
            ),
            const SizedBox(height: 12),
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
      setState(() => _selectedSpaceId = id);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.createFailed('$error'))),
      );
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
      await widget.client.oneShotSync();
      if (!mounted) return;
      final room = widget.client.getRoomById(RoomId(roomId));
      if (room == null) return;
      if (room.isSpace) {
        setState(() => _selectedSpaceId = room.id);
      } else {
        _openRoom(room);
      }
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.joinFailed('$error'))),
      );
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
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(context.l10n.noRoomsToAdd)));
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
      await widget.client.oneShotSync();
      if (!mounted) return;
      setState(() {});
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(context.l10n.spaceChildAdded)));
    } catch (error) {
      await widget.client.oneShotSync();
      if (!mounted) return;
      setState(() {});
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.spaceManageFailed('$error'))),
      );
    }
  }

  Future<void> _removeFromSpace(Room space, Room child) async {
    try {
      await space.removeSpaceChild(child.id);
      await widget.client.oneShotSync();
      if (!mounted) return;
      setState(() {});
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(context.l10n.spaceChildRemoved)));
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.spaceManageFailed('$error'))),
      );
    }
  }

  Future<void> _showAccounts() async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: context.det.surface,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.only(bottom: 12),
          children: [
            ListTile(
              leading: Icon(Icons.person_outline, color: context.det.accent),
              title: Text(context.l10n.profile),
              onTap: () {
                Navigator.pop(sheetContext);
                Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => ProfilePage(client: widget.client),
                  ),
                );
              },
            ),
            const Divider(),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text(
                context.l10n.accounts,
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            for (final account in widget.accounts)
              ListTile(
                leading: InitialAvatar(
                  id: account.userId,
                  label: account.userId,
                  size: 38,
                  radius: 12,
                ),
                title: Text(
                  account.userId,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  account.homeserver,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: account.id == widget.activeAccountId
                    ? Icon(Icons.check, color: context.det.accent, size: 20)
                    : null,
                onTap: () {
                  Navigator.pop(sheetContext);
                  if (account.id != widget.activeAccountId) {
                    widget.onSwitchAccount(account);
                  }
                },
              ),
            const Divider(),
            ListTile(
              leading: Icon(
                Icons.add_circle_outline,
                color: context.det.accent,
              ),
              title: Text(context.l10n.addAccount),
              onTap: () {
                Navigator.pop(sheetContext);
                widget.onAddAccount();
              },
            ),
          ],
        ),
      ),
    );
  }

  List<Room> get _spaces {
    final spaces =
        widget.client.rooms
            .where((room) => room.isSpace && room.membership == Membership.join)
            .toList()
          ..sort(
            (a, b) =>
                roomName(a).toLowerCase().compareTo(roomName(b).toLowerCase()),
          );
    return spaces;
  }

  Room? get _selectedSpace {
    final id = _selectedSpaceId;
    if (id == null) return null;
    final room = widget.client.getRoomById(RoomId(id));
    if (room == null || !room.isSpace || room.membership != Membership.join) {
      return null;
    }
    return room;
  }

  bool _roomInSpace(Room room, String spaceId, Set<String> seen) {
    if (!seen.add(spaceId)) return false;
    final space = widget.client.getRoomById(RoomId(spaceId));
    if (space == null || !space.isSpace) return false;
    for (final child in space.spaceChildren) {
      final id = child.roomId;
      if (id == null) continue;
      if (id == room.id) return true;
      final childRoom = widget.client.getRoomById(RoomId(id));
      if (childRoom != null && childRoom.isSpace) {
        if (_roomInSpace(room, id, seen)) return true;
      }
    }
    return false;
  }

  List<({String roomId, List<String> via})> _unjoinedChildren() {
    final space = _selectedSpace;
    if (space == null) return const [];
    final result = <({String roomId, List<String> via})>[];
    for (final child in space.spaceChildren) {
      final id = child.roomId;
      if (id == null) continue;
      if (widget.client.getRoomById(RoomId(id)) != null) continue;
      result.add((roomId: id, via: child.via));
    }
    return result;
  }

  List<Room> _visibleRooms() {
    final query = _query.trim().toLowerCase();
    final space = _selectedSpace;
    final rooms = widget.client.rooms.where((room) {
      if (room.isSpace) return false;
      if (space != null && !_roomInSpace(room, space.id, <String>{})) {
        return false;
      }
      if (query.isEmpty) return true;
      return roomName(room).toLowerCase().contains(query) ||
          room.id.toLowerCase().contains(query);
    }).toList();

    rooms.sort((a, b) {
      final aInvite = a.membership == Membership.invite ? 1 : 0;
      final bInvite = b.membership == Membership.invite ? 1 : 0;
      if (aInvite != bInvite) return bInvite - aInvite;
      return b.latestEventReceivedTime.compareTo(a.latestEventReceivedTime);
    });
    return rooms;
  }

  List<Widget> _roomListEntries(
    BuildContext context,
    List<Room> rooms,
    List<({String roomId, List<String> via})> unjoined,
  ) {
    final textTheme = Theme.of(context).textTheme;
    final space = _selectedSpace;
    final favorites = rooms.where((room) => room.isFavourite).toList();
    final lowPriority = rooms
        .where((room) => !room.isFavourite && room.isLowPriority)
        .toList();
    final normal = rooms
        .where((room) => !room.isFavourite && !room.isLowPriority)
        .toList();
    final entries = <Widget>[];

    Widget header(
      String label, {
      IconData? icon,
      Widget? trailing,
      Color? color,
      VoidCallback? onTap,
    }) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(8, 12, 8, 2),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(8),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
            child: Row(
              children: [
                if (icon != null) ...[
                  Icon(icon, size: 14, color: color ?? context.det.textDim),
                  const SizedBox(width: 6),
                ],
                Text(
                  label,
                  style: textTheme.labelSmall?.copyWith(
                    color: color ?? context.det.textDim,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const Spacer(),
                ?trailing,
              ],
            ),
          ),
        ),
      );
    }

    void addRoom(Room room) {
      final canManage =
          space != null && space.canChangeStateEvent(EventTypes.SpaceChild);
      final directChild =
          space != null &&
          space.spaceChildren.any((child) => child.roomId == room.id);
      entries.add(
        Padding(
          padding: const EdgeInsets.only(bottom: 2),
          child: _RoomTile(
            room: room,
            onTap: () => _openRoom(room),
            onShowMenu: () => _showRoomMenu(context, room),
            onRemoveFromSpace: canManage && directChild
                ? () => _removeFromSpace(space, room)
                : null,
          ),
        ),
      );
    }

    if (favorites.isNotEmpty) {
      entries.add(
        header(
          context.l10n.favorites,
          icon: Icons.star,
          color: context.det.accent,
        ),
      );
      for (final room in favorites) {
        addRoom(room);
      }
    }
    if (normal.isNotEmpty) {
      if (favorites.isNotEmpty || lowPriority.isNotEmpty) {
        entries.add(header(context.l10n.roomsSection));
      }
      for (final room in normal) {
        addRoom(room);
      }
    }
    if (lowPriority.isNotEmpty) {
      final unread = lowPriority.fold<int>(
        0,
        (sum, room) => sum + room.notificationCount,
      );
      entries.add(
        header(
          context.l10n.lowPriority,
          icon: _lowPriorityExpanded ? Icons.expand_less : Icons.expand_more,
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [if (unread > 0) _Badge(count: unread)],
          ),
          onTap: () =>
              setState(() => _lowPriorityExpanded = !_lowPriorityExpanded),
        ),
      );
      if (_lowPriorityExpanded) {
        for (final room in lowPriority) {
          addRoom(room);
        }
      }
    }
    if (unjoined.isNotEmpty) {
      entries.add(header(context.l10n.spaceUnjoined));
      for (final child in unjoined) {
        entries.add(
          _UnjoinedTile(child: child, onJoin: () => _joinChild(child)),
        );
      }
    }
    return entries;
  }

  Future<void> _logout() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: context.det.surface,
        title: Text(context.l10n.logoutConfirmTitle),
        content: Text(context.l10n.logoutConfirmBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(context.l10n.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(context.l10n.logout),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await widget.client.logout();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.logoutFailed('$error'))),
      );
    }
  }

  void _showAbout() {
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: context.det.surface,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const DetMark(size: 48),
            const SizedBox(height: 14),
            const DetWordmark(size: 26),
            const SizedBox(height: 6),
            Text(
              'v$detVersion',
              style: TextStyle(color: context.det.textDim, fontSize: 12),
            ),
            const SizedBox(height: 16),
            Text(
              context.l10n.aboutBody,
              textAlign: TextAlign.center,
              style: TextStyle(color: context.det.textDim, height: 1.5),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(context.l10n.ok),
          ),
        ],
      ),
    );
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
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.actionFailed('$error'))),
      );
    }
  }

  Room? _selectedRoom;
  String? _selectedSpaceId;

  bool _isWide(BuildContext context) => MediaQuery.sizeOf(context).width >= 900;

  void _openRoom(Room room) {
    if (room.membership == Membership.invite) {
      _openInvite(room);
      return;
    }
    if (_isWide(context)) {
      setState(() => _selectedRoom = room);
      SharedPreferences.getInstance()
          .then((prefs) => prefs.setString(_lastRoomPref, room.id))
          .catchError((_) => false);
      return;
    }
    Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => ChatPage(room: room)));
  }

  Widget _listPane(BuildContext context) {
    final rooms = _visibleRooms();
    final unjoined = _unjoinedChildren();
    final textTheme = Theme.of(context).textTheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 12, 10),
          child: Row(
            children: [
              const DetMark(size: 30),
              const SizedBox(width: 10),
              const DetWordmark(size: 24),
              const Spacer(),
              const _SyncDot(),
              IconButton(
                tooltip: context.l10n.commandPalette,
                onPressed: _openCommandPalette,
                icon: const Icon(Icons.keyboard_command_key),
                color: context.det.textDim,
              ),
              IconButton(
                tooltip: context.l10n.searchMessages,
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => SearchPage(client: widget.client),
                  ),
                ),
                icon: const Icon(Icons.search),
                color: context.det.textDim,
              ),
              IconButton(
                tooltip: context.l10n.createRoom,
                onPressed: _showAddRoom,
                icon: const Icon(Icons.add),
                color: context.det.textDim,
              ),
              PopupMenuButton<_MenuAction>(
                color: context.det.surfaceHigh,
                icon: Icon(Icons.more_horiz, color: context.det.textDim),
                onSelected: (action) {
                  switch (action) {
                    case _MenuAction.accounts:
                      _showAccounts();
                    case _MenuAction.search:
                      Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => SearchPage(client: widget.client),
                        ),
                      );
                    case _MenuAction.appearance:
                      _showAppearance();
                    case _MenuAction.language:
                      _showLanguage();
                    case _MenuAction.notifications:
                      _toggleNotifications();
                    case _MenuAction.unifiedPush:
                      Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => const UnifiedPushPage(),
                        ),
                      );
                    case _MenuAction.security:
                      Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => SecurityPage(client: widget.client),
                        ),
                      );
                    case _MenuAction.about:
                      _showAbout();
                    case _MenuAction.logout:
                      _logout();
                  }
                },
                itemBuilder: (context) => [
                  PopupMenuItem(
                    value: _MenuAction.accounts,
                    child: Text(context.l10n.switchAccount),
                  ),
                  PopupMenuItem(
                    value: _MenuAction.appearance,
                    child: Text(context.l10n.appearance),
                  ),
                  PopupMenuItem(
                    value: _MenuAction.language,
                    child: Text(context.l10n.language),
                  ),
                  PopupMenuItem(
                    value: _MenuAction.notifications,
                    child: Text(
                      DetNotifications.isEnabled
                          ? context.l10n.turnOffNotifications
                          : context.l10n.turnOnNotifications,
                    ),
                  ),
                  PopupMenuItem(
                    value: _MenuAction.unifiedPush,
                    child: Text(context.l10n.unifiedPush),
                  ),
                  PopupMenuItem(
                    value: _MenuAction.security,
                    child: Text(context.l10n.securityTitle),
                  ),
                  PopupMenuItem(
                    value: _MenuAction.about,
                    child: Text(context.l10n.aboutDet),
                  ),
                  PopupMenuItem(
                    value: _MenuAction.logout,
                    child: Text(context.l10n.logout),
                  ),
                ],
              ),
            ],
          ),
        ),
        _spaceBar(context),
        if (_selectedSpace != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 2, 8, 0),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    roomName(_selectedSpace!),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.titleMedium,
                  ),
                ),
                if (_selectedSpace!.canChangeStateEvent(EventTypes.SpaceChild))
                  IconButton(
                    onPressed: () => _addRoomsToSpace(_selectedSpace!),
                    tooltip: context.l10n.addRoomsToSpace,
                    icon: Icon(
                      Icons.playlist_add,
                      size: 18,
                      color: context.det.textDim,
                    ),
                  ),
                IconButton(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => RoomInfoPage(room: _selectedSpace!),
                    ),
                  ),
                  tooltip: context.l10n.roomInfo,
                  icon: Icon(
                    Icons.info_outline,
                    size: 18,
                    color: context.det.textDim,
                  ),
                ),
              ],
            ),
          ),
        if (widget.client.rooms.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 10),
            child: TextField(
              onChanged: (value) => setState(() => _query = value),
              decoration: InputDecoration(
                isDense: true,
                hintText: context.l10n.searchRooms,
                prefixIcon: Icon(Icons.search, size: 20),
                contentPadding: EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 12,
                ),
              ),
            ),
          ),
        Expanded(
          child: rooms.isEmpty && unjoined.isEmpty
              ? _EmptyState(
                  hasQuery: _query.trim().isNotEmpty,
                  spaceSelected: _selectedSpace != null,
                )
              : ListView(
                  padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
                  children: _roomListEntries(context, rooms, unjoined),
                ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 6, 20, 14),
          child: Text(
            widget.client.userID == null
                ? ''
                : context.l10n.roomsCount(
                    widget.client.userID ?? '',
                    rooms.length,
                  ),
            style: textTheme.labelSmall,
          ),
        ),
      ],
    );
  }

  Widget _detailPane(BuildContext context) {
    final room = _selectedRoom;
    if (room == null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            DetMark(size: 48, color: context.det.line),
            const SizedBox(height: 16),
            Text(
              context.l10n.selectRoom,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      );
    }
    return ChatPage(key: ValueKey(room.id), room: room, embedded: true);
  }

  @override
  Widget build(BuildContext context) {
    if (!_isWide(context)) {
      return Scaffold(body: SafeArea(child: _listPane(context)));
    }
    return Scaffold(
      body: SafeArea(
        child: Row(
          children: [
            SizedBox(width: 340, child: _listPane(context)),
            VerticalDivider(width: 1, color: context.det.line),
            Expanded(child: _detailPane(context)),
          ],
        ),
      ),
    );
  }
}

class _SpaceButton extends StatelessWidget {
  const _SpaceButton({
    required this.tooltip,
    required this.onTap,
    this.selected = false,
    this.icon,
    this.label,
    this.id,
  });

  final String tooltip;
  final VoidCallback onTap;
  final bool selected;
  final IconData? icon;
  final String? label;
  final String? id;

  @override
  Widget build(BuildContext context) {
    const size = 42.0;
    return Tooltip(
      message: tooltip,
      child: Padding(
        padding: const EdgeInsets.only(right: 8),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(14),
          child: Container(
            padding: const EdgeInsets.all(2),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: selected ? context.det.accent : Colors.transparent,
                width: 2,
              ),
            ),
            child: icon != null
                ? Container(
                    width: size,
                    height: size,
                    decoration: BoxDecoration(
                      color: context.det.surfaceHigh,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: context.det.line),
                    ),
                    child: Icon(icon, size: 20, color: context.det.textDim),
                  )
                : InitialAvatar(
                    id: id ?? label ?? '',
                    label: label ?? '',
                    size: size,
                    radius: 10,
                  ),
          ),
        ),
      ),
    );
  }
}

class _UnjoinedTile extends StatelessWidget {
  const _UnjoinedTile({required this.child, required this.onJoin});

  final ({String roomId, List<String> via}) child;
  final VoidCallback onJoin;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 8),
      leading: Container(
        width: 40,
        height: 40,
        decoration: BoxDecoration(
          color: context.det.surfaceHigh,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: context.det.line),
        ),
        child: Icon(Icons.link, size: 20, color: context.det.textDim),
      ),
      title: Text(
        child.roomId,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: Theme.of(context).textTheme.bodySmall,
      ),
      subtitle: Text(
        context.l10n.spaceUnjoined,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: Theme.of(context).textTheme.labelSmall,
      ),
      trailing: TextButton(
        onPressed: onJoin,
        child: Text(context.l10n.joinRoom),
      ),
      onTap: onJoin,
    );
  }
}

class _SyncDot extends StatelessWidget {
  const _SyncDot();

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: context.l10n.syncInProgress,
      child: Container(
        width: 8,
        height: 8,
        margin: const EdgeInsets.only(right: 6),
        decoration: BoxDecoration(
          color: context.det.accent,
          shape: BoxShape.circle,
        ),
      ),
    );
  }
}

class _RoomTile extends StatelessWidget {
  const _RoomTile({
    required this.room,
    required this.onTap,
    required this.onShowMenu,
    this.onRemoveFromSpace,
  });

  final Room room;
  final VoidCallback onTap;
  final VoidCallback onShowMenu;
  final VoidCallback? onRemoveFromSpace;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final name = roomName(room);
    final invite = room.membership == Membership.invite;
    final unread = room.notificationCount;
    final time = room.latestEventReceivedTime;

    return InkWell(
      onTap: onTap,
      onLongPress: onShowMenu,
      onSecondaryTap: onShowMenu,
      borderRadius: BorderRadius.circular(16),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 9),
        child: Row(
          children: [
            invite
                ? InitialAvatar(
                    id: room.id,
                    label: name,
                    icon: Icons.mail_outline,
                  )
                : RoomAvatar(room: room),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      if (room.encrypted) ...[
                        Icon(
                          Icons.lock_outline,
                          size: 13,
                          color: context.det.textDim,
                        ),
                        const SizedBox(width: 4),
                      ],
                      Expanded(
                        child: Text(
                          name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.titleMedium?.copyWith(
                            fontWeight: unread > 0
                                ? FontWeight.w600
                                : FontWeight.w500,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        formatStamp(
                          time,
                          Localizations.localeOf(context).toString(),
                        ),
                        style: textTheme.labelSmall?.copyWith(
                          color: unread > 0
                              ? context.det.accent
                              : context.det.textDim,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          invite
                              ? context.l10n.invitePreview
                              : previewFor(room, context.l10n),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.bodySmall,
                        ),
                      ),
                      if (unread > 0) ...[
                        const SizedBox(width: 8),
                        _Badge(count: unread),
                      ] else if (room.isUnread) ...[
                        const SizedBox(width: 8),
                        Container(
                          width: 7,
                          height: 7,
                          decoration: BoxDecoration(
                            color: context.det.accent,
                            shape: BoxShape.circle,
                          ),
                        ),
                      ],
                      if (onRemoveFromSpace != null) ...[
                        const SizedBox(width: 2),
                        IconButton(
                          onPressed: onRemoveFromSpace,
                          tooltip: context.l10n.removeFromSpace,
                          icon: const Icon(
                            Icons.remove_circle_outline,
                            size: 15,
                          ),
                          color: context.det.textDim,
                          padding: EdgeInsets.zero,
                          visualDensity: VisualDensity.compact,
                          constraints: const BoxConstraints(
                            minWidth: 22,
                            minHeight: 22,
                          ),
                        ),
                      ],
                      const SizedBox(width: 2),
                      IconButton(
                        onPressed: onShowMenu,
                        tooltip: context.l10n.roomInfo,
                        icon: const Icon(Icons.more_horiz, size: 16),
                        color: context.det.textDim,
                        padding: EdgeInsets.zero,
                        visualDensity: VisualDensity.compact,
                        constraints: const BoxConstraints(
                          minWidth: 24,
                          minHeight: 24,
                        ),
                      ),
                    ],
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

class _Badge extends StatelessWidget {
  const _Badge({required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: context.det.accent,
        borderRadius: BorderRadius.circular(9),
      ),
      child: Text(
        count > 99 ? '99+' : '$count',
        style: TextStyle(
          color: context.det.accentInk,
          fontSize: 11,
          fontWeight: FontWeight.w700,
          height: 1.3,
        ),
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.hasQuery, this.spaceSelected = false});

  final bool hasQuery;
  final bool spaceSelected;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          DetMark(size: 44, color: context.det.line),
          const SizedBox(height: 18),
          Text(
            hasQuery
                ? context.l10n.noMatchingRooms
                : spaceSelected
                ? context.l10n.spaceNoRooms
                : context.l10n.noRooms,
            style: textTheme.titleMedium,
          ),
          const SizedBox(height: 6),
          Text(
            hasQuery
                ? context.l10n.tryDifferentKeyword
                : spaceSelected
                ? context.l10n.spaceNoRoomsHint
                : context.l10n.emptyRoomsHint,
            style: textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}
