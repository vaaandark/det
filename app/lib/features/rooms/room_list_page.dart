import 'dart:async';

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart' hide Visibility;
import 'package:matrix/encryption/utils/key_verification.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../app.dart';
import '../../core/accounts.dart';
import '../../core/app_updater.dart';
import '../../core/conversation_shortcuts.dart';
import '../../core/drafts.dart';
import '../../core/message_outbox.dart';
import '../../core/network_monitor.dart';
import '../../core/notifications.dart';
import '../../core/proxy_config.dart';
import '../../core/push_service.dart';
import '../../core/qr_scanner.dart';
import '../../core/settings.dart';
import '../../core/share_receiver.dart';
import '../../core/sliding_sync.dart';
import '../../core/voip_manager.dart';
import '../../core/web_title.dart';
import '../../l10n/l10n.dart';
import '../../ui/adaptive_overlay.dart';
import '../../ui/connection_banner.dart';
import '../../ui/det_mark.dart';
import '../../ui/det_switch.dart';
import '../../ui/format.dart';
import '../../ui/room_avatar.dart';
import '../../ui/controllers.dart';
import '../../ui/theme.dart';
import '../../ui/toast.dart';
import '../chat/call_page.dart';
import '../chat/chat_page.dart';
import '../chat/emoji_picker.dart';
import '../chat/forward_sheet.dart';
import '../chat/group_call_page.dart';
import '../chat/live_location_service.dart';
import '../search/search_page.dart';
import 'command_palette.dart';
import 'explore_page.dart';
import 'room_info_page.dart';
import 'space_lobby_page.dart';
import 'start_dm_dialog.dart';
import '../settings/dev_tools_page.dart';
import '../settings/ignored_users_page.dart';
import '../settings/keyword_rules_page.dart';
import '../settings/profile_page.dart';
import '../settings/proxy_dialog.dart';
import '../settings/security_page.dart';
import '../settings/unified_push_page.dart';
import '../settings/update_dialog.dart';
import '../settings/verification_page.dart';

import '../../core/error_log.dart';

part 'room_list_actions.dart';
part 'room_list_menus.dart';
part 'room_list_spaces.dart';
part 'room_list_widgets.dart';

enum _AddRoomAction { startDm, create, join, explore, scanQr }

enum _AddSpaceAction { create, join }

/// Returns `true` when [update] contains any room or account-data change that
/// could affect the room list, unread badges, or launcher shortcuts.
bool syncUpdateHasRoomListChanges(SyncUpdate update) {
  final rooms = update.rooms;
  if (rooms != null) {
    if ((rooms.join?.isNotEmpty ?? false) ||
        (rooms.invite?.isNotEmpty ?? false) ||
        (rooms.leave?.isNotEmpty ?? false) ||
        (rooms.knock?.isNotEmpty ?? false)) {
      return true;
    }
  }
  if (update.accountData?.isNotEmpty ?? false) return true;
  return false;
}

/// Returns `true` when an unread count update during a sync tick should fire a
/// system notification.
///
/// Rooms appearing for the first time after the initial seed (for example,
/// when the MSC4186 Sliding Sync window expands from 0–29 to 0–99+) only notify
/// when their latest event arrived within [freshnessWindow], preventing a
/// notification storm for old historical unread rooms.
bool shouldFireSyncRoomNotification({
  required int? previousCount,
  required int currentCount,
  DateTime? lastEventTs,
  DateTime? now,
  Duration freshnessWindow = const Duration(minutes: 2),
}) {
  if (currentCount <= 0) return false;
  if (previousCount != null) {
    return currentCount > previousCount;
  }
  if (lastEventTs == null) return false;
  final currentNow = now ?? DateTime.now();
  return currentNow.difference(lastEventTs) <= freshnessWindow;
}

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
  Timer? _shortcutsSyncTimer;
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();
  String _query = '';
  bool _togglingNotifications = false;
  _RoomFilter? _filter;
  final Map<String, int> _lastCounts = {};
  bool _seeded = false;
  bool _paletteOpen = false;
  bool _restoredLastRoom = false;
  bool _lowPriorityExpanded = false;
  String? _deferredOpenRoomId;
  AppUpdateInfo? _availableUpdate;
  bool _checkingUpdates = false;
  static bool _startupUpdateChecked = false;
  static const _lastRoomPref = 'ui.lastRoom';

  @override
  void initState() {
    super.initState();
    DetNotifications.onOpenRoom = _openRoomById;
    DetNotifications.onMarkRoomRead = _markRoomReadById;
    DetNotifications.onReplyRoom = _replyToRoomFromNotification;
    DetNotifications.onOpenIncomingCall = _openActiveCallFromNotification;
    DetNotifications.onDeclineIncomingCall =
        DetVoip.instance.hangupOrRejectActive;
    PushService.attachClient(widget.client);
    RecentEmojis.instance.attachClient(widget.client);
    DetVoip.instance.attachClient(widget.client);
    DetVoip.instance.onOpenCall = _openCallPage;
    DetVoip.instance.onOpenGroupCall = _openGroupCallPage;
    RoomDrafts.instance.ensureLoaded();
    RoomDrafts.instance.addListener(_onDraftsChanged);
    ShareReceiver.instance.ensureInitialized();
    ShareReceiver.instance.addListener(_handleIncomingShare);
    ConversationShortcuts.instance.ensureInitialized();
    ConversationShortcuts.instance.onOpenRoom = _openRoomById;
    HardwareKeyboard.instance.addHandler(_handleGlobalKey);
    _syncSub = widget.client.onSync.stream.listen((update) {
      if (!mounted) return;
      _handleSync(update);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _restoreLastRoom();
      _maybeCheckStartupUpdate();
      _handleIncomingShare();
      _updateBrowserTabTitle();
    });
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
    final pending =
        DetNotifications.takePendingRoom() ??
        ConversationShortcuts.instance.takePendingRoom();
    if (pending != null) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _openRoomById(pending),
      );
    }
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_handleGlobalKey);
    RoomDrafts.instance.removeListener(_onDraftsChanged);
    ShareReceiver.instance.removeListener(_handleIncomingShare);
    if (ConversationShortcuts.instance.onOpenRoom == _openRoomById) {
      ConversationShortcuts.instance.onOpenRoom = null;
    }
    PushService.detachClient(widget.client);
    RecentEmojis.instance.detachClient(widget.client);
    if (DetVoip.instance.onOpenCall == _openCallPage) {
      DetVoip.instance.onOpenCall = null;
    }
    if (DetVoip.instance.onOpenGroupCall == _openGroupCallPage) {
      DetVoip.instance.onOpenGroupCall = null;
    }
    DetVoip.instance.detachClient(widget.client);
    if (DetNotifications.onOpenRoom == _openRoomById) {
      DetNotifications.onOpenRoom = null;
      DetNotifications.activeRoomId.value = null;
    }
    if (DetNotifications.onMarkRoomRead == _markRoomReadById) {
      DetNotifications.onMarkRoomRead = null;
    }
    if (DetNotifications.onReplyRoom == _replyToRoomFromNotification) {
      DetNotifications.onReplyRoom = null;
    }
    if (DetNotifications.onOpenIncomingCall ==
        _openActiveCallFromNotification) {
      DetNotifications.onOpenIncomingCall = null;
    }
    if (DetNotifications.onDeclineIncomingCall ==
        DetVoip.instance.hangupOrRejectActive) {
      DetNotifications.onDeclineIncomingCall = null;
    }
    unawaited(LiveLocationController.instance.stopAll(sendStopEvents: false));
    setBrowserTabTitle('det');
    _syncSub?.cancel();
    _verificationSub?.cancel();
    _shortcutsSyncTimer?.cancel();
    _searchController.dispose();
    _searchFocusNode.dispose();
    super.dispose();
  }

  void _onDraftsChanged() {
    if (mounted) setState(() {});
  }

  void _handleIncomingShare() {
    if (!mounted) return;
    final share = ShareReceiver.instance.takePending();
    if (share == null || share.isEmpty) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      showShareTargetSheet(
        context: context,
        client: widget.client,
        share: share,
        onOpenRoom: _openRoom,
      );
    });
  }

  void _openCallPage(CallSession session) {
    if (!mounted || DetVoip.instance.isCallUiOpen) return;
    Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (_) => CallPage(session: session)));
  }

  void _openGroupCallPage(GroupCallSession session) {
    if (!mounted || DetVoip.instance.isGroupCallUiOpen) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => GroupCallPage(session: session)),
    );
  }

  void _updateState(VoidCallback fn) {
    if (mounted) setState(fn);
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
    } on Object catch (e, s) {
      DetErrorLog.warn('room_list_page:653', e, s);
      // Remembering the last room is best effort.
    }
  }

  void _updateBrowserTabTitle() {
    var totalUnread = 0;
    var hasHighlight = false;
    for (final room in widget.client.rooms) {
      if (room.isSpace || room.membership != Membership.join) continue;
      if (room.pushRuleState == PushRuleState.dontNotify) continue;
      final count = room.notificationCount;
      if (count > 0) {
        totalUnread += count;
      } else if (room.markedUnread) {
        totalUnread += 1;
      }
      if (room.highlightCount > 0) hasHighlight = true;
    }
    final active = _selectedRoom;
    setBrowserTabTitle(
      formatBrowserTabTitle(
        totalUnread: totalUnread,
        hasHighlight: hasHighlight,
        activeRoomName: active != null ? roomName(active) : null,
      ),
    );
  }

  void _scheduleShortcutsSync() {
    _shortcutsSyncTimer?.cancel();
    _shortcutsSyncTimer = Timer(const Duration(seconds: 2), () {
      if (!mounted) return;
      unawaited(ConversationShortcuts.instance.syncFromClient(widget.client));
    });
  }

  void _handleSync(SyncUpdate update) {
    final rooms = widget.client.rooms;
    if (!_seeded) {
      // First sync is history, not news.
      for (final room in rooms) {
        _lastCounts[room.id] = room.notificationCount;
      }
      _seeded = true;
      setState(() {});
      _tryOpenDeferredRoom();
      _restoreLastRoom();
      _updateBrowserTabTitle();
      unawaited(RecentEmojis.instance.syncFromClient());
      unawaited(ConversationShortcuts.instance.syncFromClient(widget.client));
      return;
    }

    if (!syncUpdateHasRoomListChanges(update)) {
      return;
    }

    for (final room in rooms) {
      final previous = _lastCounts[room.id];
      final current = room.notificationCount;
      if (shouldFireSyncRoomNotification(
            previousCount: previous,
            currentCount: current,
            lastEventTs: room.lastEvent?.originServerTs,
          ) &&
          room.pushRuleState != PushRuleState.dontNotify &&
          DetNotifications.shouldNotifyRoom(room.id)) {
        unawaited(_notifyRoomMessage(room));
      }
      _lastCounts[room.id] = current;
    }
    if (_selectedRoom != null) {
      final live = widget.client.getRoomById(RoomId(_selectedRoom!.id));
      if (live == null || live.membership != Membership.join) {
        _selectedRoom = null;
      }
    }
    setState(() {});
    _tryOpenDeferredRoom();
    _restoreLastRoom();
    _updateBrowserTabTitle();
    _scheduleShortcutsSync();
  }

  Future<void> _notifyRoomMessage(Room room) async {
    if (!mounted) return;
    final l10n = context.l10n;
    final title = roomName(room);
    final body = notificationBodyFor(room, l10n);
    final senderName = notificationSenderFor(room);
    final isGroup = !room.isDirectChat;
    final isMention = room.highlightCount > 0;
    final last = room.lastEvent;
    final timestamp = last?.originServerTs;

    final avatarBytes = await ConversationShortcuts.instance
        .ensureConversationShortcut(room);

    Uint8List? imagePreviewBytes;
    if (last != null &&
        last.type == EventTypes.Message &&
        last.messageType == MessageTypes.Image &&
        !last.isUnableToDecrypt) {
      try {
        final downloaded = await last
            .downloadAndDecryptAttachment(getThumbnail: true)
            .timeout(const Duration(seconds: 3));
        if (downloaded.bytes.isNotEmpty) {
          imagePreviewBytes = downloaded.bytes;
        }
      } on Object catch (e, s) {
        DetErrorLog.warn('room_list_page:764', e, s);
        // Best effort image preview; fall back cleanly to MessagingStyle.
      }
    }

    await DetNotifications.show(
      roomId: room.id,
      title: title,
      body: body,
      senderName: senderName,
      isGroup: isGroup,
      isMention: isMention,
      timestamp: timestamp,
      shortcutId: room.id,
      avatarBytes: avatarBytes,
      imagePreviewBytes: imagePreviewBytes,
      replyLabel: l10n.reply,
      replyHint: l10n.messageHint,
      markReadLabel: l10n.markAsRead,
    );
  }

  bool _handleGlobalKey(KeyEvent event) {
    if (event is! KeyDownEvent || !mounted) return false;
    if (ModalRoute.of(context)?.isCurrent != true) return false;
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
          case CommandPaletteAction.startDm:
            await _startDm();
          case CommandPaletteAction.createRoom:
            await _createRoom();
          case CommandPaletteAction.joinRoom:
            await _joinRoom();
          case CommandPaletteAction.exploreRooms:
            _openExplore();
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
    if (room == null) {
      // Cold-start notification tap may fire before initial sync populates the
      // room list; keep it pending until _handleSync() sees the room.
      _deferredOpenRoomId = roomId;
      return;
    }
    _deferredOpenRoomId = null;
    _openRoom(room);
  }

  void _tryOpenDeferredRoom() {
    final pendingId = _deferredOpenRoomId;
    if (pendingId == null || !mounted) return;
    final room = widget.client.getRoomById(RoomId(pendingId));
    if (room == null) return;
    _deferredOpenRoomId = null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _openRoom(room);
    });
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

  bool _spaceHasUnread(Room space) {
    for (final room in widget.client.rooms) {
      if (room.isSpace) continue;
      if (room.pushRuleState == PushRuleState.dontNotify) continue;
      if (room.notificationCount <= 0 && !room.markedUnread) continue;
      if (_roomInSpace(room, space.id, <String>{})) return true;
    }
    return false;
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

  bool _matchesFilter(Room room) {
    return switch (_filter) {
      null => true,
      _RoomFilter.unread =>
        room.isUnread ||
            room.notificationCount > 0 ||
            room.membership == Membership.invite,
      _RoomFilter.favorites => room.isFavourite,
      _RoomFilter.people => room.isDirectChat,
      _RoomFilter.rooms => !room.isDirectChat,
    };
  }

  int _unreadRoomCount(Room? space) {
    var count = 0;
    for (final room in widget.client.rooms) {
      if (room.isSpace) continue;
      if (space != null && !_roomInSpace(room, space.id, <String>{})) continue;
      if (room.isUnread ||
          room.notificationCount > 0 ||
          room.membership == Membership.invite) {
        count++;
      }
    }
    return count;
  }

  Widget _filterBar(BuildContext context, Room? space) {
    final palette = context.det;
    final unreadRooms = _unreadRoomCount(space);
    final items = <(_RoomFilter, String, int?)>[
      (
        _RoomFilter.unread,
        context.l10n.filterUnread,
        unreadRooms > 0 ? unreadRooms : null,
      ),
      (_RoomFilter.favorites, context.l10n.filterFavorites, null),
      (_RoomFilter.people, context.l10n.filterPeople, null),
      (_RoomFilter.rooms, context.l10n.filterRooms, null),
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 0, 10, 8),
      child: SizedBox(
        height: 30,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          itemCount: items.length,
          separatorBuilder: (_, _) => const SizedBox(width: 4),
          itemBuilder: (context, index) {
            final (value, label, badge) = items[index];
            final active = _filter == value;
            return Material(
              color: active
                  ? palette.accent.withValues(alpha: 0.16)
                  : palette.surface,
              borderRadius: BorderRadius.circular(15),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: () => setState(() {
                  _filter = active ? null : value;
                }),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7.5),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(15),
                    border: Border.all(
                      color: active
                          ? palette.accent.withValues(alpha: 0.55)
                          : palette.line,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        label,
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          fontSize: 11.5,
                          fontWeight: active
                              ? FontWeight.w600
                              : FontWeight.w500,
                          color: active ? palette.accent : palette.textDim,
                        ),
                      ),
                      if (badge != null) ...[
                        const SizedBox(width: 4),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 5,
                            vertical: 1,
                          ),
                          decoration: BoxDecoration(
                            color: active
                                ? palette.accent
                                : palette.surfaceHigh,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            badge > 99 ? '99+' : '$badge',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                              color: active
                                  ? palette.accentInk
                                  : palette.textDim,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  List<Room> _visibleRooms() {
    final query = _query.trim().toLowerCase();
    final space = _selectedSpace;
    final rooms = widget.client.rooms.where((room) {
      if (room.isSpace) return false;
      if (space != null && !_roomInSpace(room, space.id, <String>{})) {
        return false;
      }
      if (!_matchesFilter(room)) return false;
      if (query.isEmpty) return true;
      final dmPeer = room.directChatMatrixID;
      return roomName(room).toLowerCase().contains(query) ||
          room.id.toLowerCase().contains(query) ||
          (room.canonicalAlias.isValid &&
              room.canonicalAlias.toString().toLowerCase().contains(query)) ||
          (dmPeer != null && dmPeer.toLowerCase().contains(query));
    }).toList();

    if (rooms.length > 1) {
      final sortKeys = <String, (int, int)>{
        for (final r in rooms)
          r.id: (
            r.membership == Membership.invite ? 1 : 0,
            r.latestEventReceivedTime.millisecondsSinceEpoch,
          ),
      };
      rooms.sort((a, b) {
        final ka = sortKeys[a.id]!;
        final kb = sortKeys[b.id]!;
        if (ka.$1 != kb.$1) return kb.$1 - ka.$1;
        return kb.$2.compareTo(ka.$2);
      });
    }
    return rooms;
  }

  /// Builds lightweight item descriptors (section header widget, [Room], or
  /// unjoined child record) so `ListView.builder` lazily instantiates
  /// `_RoomTile` widgets only for visible viewport rows instead of eagerly
  /// constructing every tile on each rebuild.
  List<Object> _roomListItems(
    BuildContext context,
    List<Room> rooms,
    List<({String roomId, List<String> via})> unjoined,
  ) {
    final textTheme = Theme.of(context).textTheme;
    final favorites = <Room>[];
    final lowPriority = <Room>[];
    final directMessages = <Room>[];
    final groupRooms = <Room>[];
    for (final room in rooms) {
      if (room.isFavourite) {
        favorites.add(room);
      } else if (room.isLowPriority) {
        lowPriority.add(room);
      } else if (room.isDirectChat) {
        directMessages.add(room);
      } else {
        groupRooms.add(room);
      }
    }
    final items = <Object>[];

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

    if (favorites.isNotEmpty) {
      items.add(
        header(
          context.l10n.favorites,
          icon: Icons.star,
          color: context.det.accent,
        ),
      );
      items.addAll(favorites);
    }
    if (directMessages.isNotEmpty) {
      items.add(
        header(
          context.l10n.directMessages,
          icon: Icons.chat_bubble_outline,
          trailing: Tooltip(
            message: context.l10n.startDirectChat,
            child: InkWell(
              onTap: _startDm,
              borderRadius: BorderRadius.circular(6),
              child: Padding(
                padding: const EdgeInsets.all(2),
                child: Icon(Icons.add, size: 15, color: context.det.textDim),
              ),
            ),
          ),
        ),
      );
      items.addAll(directMessages);
    }
    if (groupRooms.isNotEmpty) {
      if (favorites.isNotEmpty ||
          directMessages.isNotEmpty ||
          lowPriority.isNotEmpty) {
        items.add(header(context.l10n.roomsSection, icon: Icons.tag));
      }
      items.addAll(groupRooms);
    }
    if (lowPriority.isNotEmpty) {
      final unread = lowPriority.fold<int>(
        0,
        (sum, room) => sum + room.notificationCount,
      );
      items.add(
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
        items.addAll(lowPriority);
      }
    }
    if (unjoined.isNotEmpty) {
      items.add(header(context.l10n.spaceUnjoined));
      items.addAll(unjoined);
    }
    return items;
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
      _updateBrowserTabTitle();
      SharedPreferences.getInstance()
          .then((prefs) => prefs.setString(_lastRoomPref, room.id))
          .catchError((_) => false);
      return;
    }
    Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => ChatPage(room: room)))
        .then((_) {
          if (mounted) setState(() {});
        });
  }

  Uri? _ownAvatarUrl() {
    final userId = widget.client.userID;
    if (userId == null) return null;
    for (final room in widget.client.rooms) {
      final avatar = room.unsafeGetUserFromMemoryOrFallback(userId).avatarUrl;
      if (avatar != null) return avatar;
    }
    return null;
  }

  Widget _listPane(BuildContext context, {required bool wide}) {
    final rooms = _visibleRooms();
    final unjoined = _unjoinedChildren();
    final textTheme = Theme.of(context).textTheme;
    final palette = context.det;
    final space = _selectedSpace;

    return ColoredBox(
      color: wide ? palette.sidebar : palette.ink,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            height: 58,
            padding: const EdgeInsets.fromLTRB(16, 0, 8, 0),
            decoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(
                  color: wide ? palette.line : Colors.transparent,
                ),
              ),
            ),
            child: Row(
              children: [
                if (!wide) ...[
                  const DetMark(size: 28),
                  const SizedBox(width: 9),
                ],
                Expanded(
                  child: space != null
                      ? Text(
                          roomName(space),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.titleLarge,
                        )
                      : const DetWordmark(size: 22),
                ),
                if (space != null)
                  IconButton(
                    onPressed: () {
                      if (wide) {
                        setState(() => _selectedRoom = null);
                      } else {
                        Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => SpaceLobbyPage(
                              client: widget.client,
                              spaceId: space.id,
                              initialName: roomName(space),
                              onAddRooms:
                                  space.canChangeStateEvent(
                                    EventTypes.SpaceChild,
                                  )
                                  ? () => _addRoomsToSpace(space)
                                  : null,
                            ),
                          ),
                        );
                      }
                    },
                    tooltip: context.l10n.spaceLobby,
                    icon: const Icon(Icons.grid_view_outlined, size: 18),
                    color: palette.textDim,
                    visualDensity: VisualDensity.compact,
                  ),
                if (space != null &&
                    space.canChangeStateEvent(EventTypes.SpaceChild))
                  IconButton(
                    onPressed: () => _addRoomsToSpace(space),
                    tooltip: context.l10n.addRoomsToSpace,
                    icon: const Icon(Icons.playlist_add, size: 19),
                    color: palette.textDim,
                    visualDensity: VisualDensity.compact,
                  ),
                if (space != null)
                  IconButton(
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => RoomInfoPage(room: space),
                      ),
                    ),
                    tooltip: context.l10n.roomInfo,
                    icon: const Icon(Icons.info_outline, size: 18),
                    color: palette.textDim,
                    visualDensity: VisualDensity.compact,
                  ),
                IconButton(
                  tooltip: context.l10n.searchMessages,
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => SearchPage(client: widget.client),
                    ),
                  ),
                  icon: const Icon(Icons.manage_search_rounded, size: 21),
                  color: palette.textDim,
                  visualDensity: VisualDensity.compact,
                ),
                IconButton(
                  tooltip: context.l10n.createRoom,
                  onPressed: () => _showAddRoom(wide: wide),
                  icon: const Icon(Icons.add, size: 20),
                  color: palette.textDim,
                  visualDensity: VisualDensity.compact,
                ),
                IconButton(
                  tooltip: context.l10n.settingsMenu,
                  onPressed: () => _showMainMenu(wide: wide),
                  icon: const Icon(Icons.tune_rounded, size: 19),
                  color: palette.textDim,
                  visualDensity: VisualDensity.compact,
                ),
              ],
            ),
          ),
          ConnectionStatusBanner(client: widget.client),
          if (!wide) _spaceBar(context),
          if (widget.client.rooms.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
              child: CallbackShortcuts(
                bindings: {
                  const SingleActivator(LogicalKeyboardKey.escape): () {
                    if (_query.isNotEmpty) {
                      _searchController.clear();
                      setState(() => _query = '');
                    }
                    _searchFocusNode.unfocus();
                  },
                },
                child: TextField(
                  controller: _searchController,
                  focusNode: _searchFocusNode,
                  textInputAction: TextInputAction.search,
                  onChanged: (value) => setState(() => _query = value),
                  onSubmitted: (_) {
                    if (rooms.isNotEmpty) {
                      _openRoom(rooms.first);
                      _searchFocusNode.unfocus();
                    }
                  },
                  style: textTheme.bodySmall?.copyWith(color: palette.text),
                  decoration: InputDecoration(
                    isDense: true,
                    hintText: context.l10n.searchRooms,
                    prefixIcon: Icon(
                      Icons.search,
                      size: 18,
                      color: palette.textDim,
                    ),
                    suffixIcon: _query.isNotEmpty
                        ? IconButton(
                            tooltip: context.l10n.close,
                            onPressed: () {
                              _searchController.clear();
                              setState(() => _query = '');
                            },
                            icon: Icon(
                              Icons.close,
                              size: 16,
                              color: palette.textDim,
                            ),
                            visualDensity: VisualDensity.compact,
                          )
                        : wide
                        ? Padding(
                            padding: const EdgeInsets.only(right: 6),
                            child: InkWell(
                              onTap: _openCommandPalette,
                              borderRadius: BorderRadius.circular(7),
                              child: Center(
                                widthFactor: 1,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                    vertical: 3,
                                  ),
                                  decoration: BoxDecoration(
                                    color: palette.surfaceHigh,
                                    borderRadius: BorderRadius.circular(6),
                                    border: Border.all(color: palette.line),
                                  ),
                                  child: Text(
                                    'Ctrl+K',
                                    style: textTheme.labelSmall?.copyWith(
                                      fontSize: 10,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          )
                        : null,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                  ),
                ),
              ),
            ),
          _filterBar(context, space),
          Expanded(
            child: RefreshIndicator(
              onRefresh: () =>
                  DetNetworkController.instance.reconnectNow(widget.client),
              child: rooms.isEmpty && unjoined.isEmpty
                  ? ListView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      keyboardDismissBehavior:
                          ScrollViewKeyboardDismissBehavior.onDrag,
                      children: [
                        SizedBox(
                          height: MediaQuery.sizeOf(context).height * 0.55,
                          child: _EmptyState(
                            hasQuery: _query.trim().isNotEmpty,
                            hasFilter: _filter != null,
                            spaceSelected: space != null,
                            onClearFilter: _filter != null
                                ? () => setState(() => _filter = null)
                                : null,
                          ),
                        ),
                      ],
                    )
                  : NotificationListener<ScrollNotification>(
                      onNotification: (notification) {
                        if (notification.metrics.extentAfter < 300) {
                          SlidingSyncController.instance.ensureRoomWindow(
                            rooms.length + 25,
                          );
                        }
                        return false;
                      },
                      child: Builder(
                        builder: (context) {
                          final items = _roomListItems(
                            context,
                            rooms,
                            unjoined,
                          );
                          final space = _selectedSpace;
                          final canManageSpace =
                              space != null &&
                              space.canChangeStateEvent(EventTypes.SpaceChild);
                          final directChildIds = canManageSpace
                              ? {
                                  for (final child in space.spaceChildren)
                                    if (child.roomId != null) child.roomId!,
                                }
                              : const <String>{};
                          final selectedRoomId = wide
                              ? _selectedRoom?.id
                              : null;
                          return ListView.builder(
                            physics: const AlwaysScrollableScrollPhysics(),
                            keyboardDismissBehavior:
                                ScrollViewKeyboardDismissBehavior.onDrag,
                            padding: const EdgeInsets.fromLTRB(8, 2, 8, 20),
                            itemCount: items.length,
                            itemBuilder: (_, index) {
                              final item = items[index];
                              if (item is Widget) return item;
                              if (item is Room) {
                                final canRemove =
                                    canManageSpace &&
                                    directChildIds.contains(item.id);
                                return Padding(
                                  padding: const EdgeInsets.only(bottom: 2),
                                  child: _RoomTile(
                                    room: item,
                                    selected: selectedRoomId == item.id,
                                    onTap: () => _openRoom(item),
                                    onShowMenu: (pos) => _showRoomMenu(
                                      context,
                                      item,
                                      globalPosition: pos,
                                    ),
                                    onRemoveFromSpace: canRemove
                                        ? () => _removeFromSpace(space, item)
                                        : null,
                                  ),
                                );
                              }
                              final child =
                                  item as ({String roomId, List<String> via});
                              return _UnjoinedTile(
                                child: child,
                                onJoin: () => _joinChild(child),
                              );
                            },
                          );
                        },
                      ),
                    ),
            ),
          ),
          Container(
            height: wide ? 61 : null,
            alignment: Alignment.centerLeft,
            padding: wide
                ? const EdgeInsets.symmetric(horizontal: 14)
                : const EdgeInsets.fromLTRB(14, 9, 14, 10),
            decoration: BoxDecoration(
              border: Border(top: BorderSide(color: palette.line)),
            ),
            child: Row(
              children: [
                SyncStatusDot(client: widget.client),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(
                    widget.client.userID == null
                        ? ''
                        : context.l10n.roomsCount(
                            widget.client.userID ?? '',
                            rooms.length,
                          ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.labelSmall,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _detailPane(BuildContext context) {
    final room = _selectedRoom;
    final space = _selectedSpace;
    if (room == null && space != null) {
      return SpaceLobbyPage(
        key: ValueKey('lobby:${space.id}'),
        client: widget.client,
        spaceId: space.id,
        initialName: roomName(space),
        embedded: true,
        onOpenRoom: _openRoom,
        onAddRooms: space.canChangeStateEvent(EventTypes.SpaceChild)
            ? () => _addRoomsToSpace(space)
            : null,
      );
    }
    if (room == null) {
      final palette = context.det;
      final textTheme = Theme.of(context).textTheme;
      return ColoredBox(
        color: palette.ink,
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DetMark(size: 52, color: palette.line),
              const SizedBox(height: 16),
              Text(context.l10n.selectRoom, style: textTheme.titleMedium),
              const SizedBox(height: 8),
              InkWell(
                onTap: _openCommandPalette,
                borderRadius: BorderRadius.circular(10),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 7,
                  ),
                  decoration: BoxDecoration(
                    color: palette.surface,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: palette.line),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.search, size: 14, color: palette.textDim),
                      const SizedBox(width: 6),
                      Text('Ctrl+K · Alt+↑/↓', style: textTheme.labelSmall),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }
    return ChatPage(key: ValueKey(room.id), room: room, embedded: true);
  }

  @override
  Widget build(BuildContext context) {
    if (!_isWide(context)) {
      final canResetMobileState =
          _query.isNotEmpty || _filter != null || _selectedSpaceId != null;
      return PopScope(
        canPop: !canResetMobileState,
        onPopInvokedWithResult: (didPop, _) {
          if (didPop) return;
          if (_query.isNotEmpty) {
            _searchController.clear();
            setState(() => _query = '');
          } else if (_filter != null) {
            setState(() => _filter = null);
          } else if (_selectedSpaceId != null) {
            setState(() => _selectedSpaceId = null);
          }
        },
        child: Scaffold(body: SafeArea(child: _listPane(context, wide: false))),
      );
    }
    return Scaffold(
      body: SafeArea(
        child: Row(
          children: [
            _spaceRail(context),
            SizedBox(width: 312, child: _listPane(context, wide: true)),
            VerticalDivider(width: 1, color: context.det.line),
            Expanded(child: _detailPane(context)),
          ],
        ),
      ),
    );
  }
}
