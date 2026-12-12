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
      if (mounted) setState(() {});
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
      if (mounted) setState(() {});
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
      if (mounted) setState(() {});
    } catch (error) {
      if (!mounted) return;
      DetToast.show(context, context.l10n.actionFailed('$error'));
    }
  }

  Future<void> _setRoomPushRule(Room room, PushRuleState state) async {
    try {
      await room.setPushRuleState(state);
      await SlidingSyncController.syncOnce(widget.client);
      if (mounted) setState(() {});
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

  Future<void> _toggleNotifications() async {
    if (_togglingNotifications) return;
    _togglingNotifications = true;
    try {
      if (DetNotifications.isEnabled) {
        await DetNotifications.setEnabled(false);
        if (!mounted) return;
        DetToast.show(context, context.l10n.notificationsOff);
      } else {
        final ok = await DetNotifications.setEnabled(true);
        if (!mounted) return;
        if (ok) {
          DetToast.show(context, context.l10n.notificationsOn);
        } else {
          DetToast.show(
            context,
            context.l10n.notificationsDenied,
            isError: true,
            actionLabel: DetNotifications.canOpenSystemNotificationSettings
                ? context.l10n.openSystemSettings
                : null,
            onAction: DetNotifications.canOpenSystemNotificationSettings
                ? () => unawaited(
                    DetNotifications.openSystemNotificationSettings(),
                  )
                : null,
          );
        }
      }
      if (mounted) setState(() {});
    } finally {
      _togglingNotifications = false;
    }
  }

  String _themeName(BuildContext context, DetThemeId id) => switch (id) {
    DetThemeId.lime => context.l10n.themeLime,
    DetThemeId.graphite => context.l10n.themeGraphite,
    DetThemeId.violet => context.l10n.themeViolet,
    DetThemeId.sunset => context.l10n.themeSunset,
  };

  Future<void> _showAppearance() async {
    final settings = widget.settings;
    final desktop = isDesktopUi(context);
    Widget buildBody(BuildContext sheetContext) {
      return ListenableBuilder(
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
          // rebuild the sheet/dialog with the live theme as the user picks one.
          return Theme(
            data: theme,
            child: Builder(
              builder: (inner) {
                final palette = inner.det;
                final textTheme = Theme.of(inner).textTheme;
                return Container(
                  decoration: BoxDecoration(
                    color: palette.surface,
                    borderRadius: desktop
                        ? BorderRadius.circular(16)
                        : const BorderRadius.vertical(top: Radius.circular(28)),
                    border: desktop
                        ? Border.all(color: palette.line)
                        : Border(top: BorderSide(color: palette.line)),
                  ),
                  child: SafeArea(
                    child: SingleChildScrollView(
                      padding: EdgeInsets.fromLTRB(
                        20,
                        desktop ? 18 : 12,
                        20,
                        22,
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (!desktop) ...[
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
                          ] else ...[
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    inner.l10n.appearance,
                                    style: textTheme.titleLarge,
                                  ),
                                ),
                                IconButton(
                                  tooltip: inner.l10n.close,
                                  onPressed: () => Navigator.pop(sheetContext),
                                  icon: const Icon(Icons.close, size: 18),
                                  visualDensity: VisualDensity.compact,
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),
                          ],
                          Text(
                            inner.l10n.brightness,
                            style: textTheme.titleMedium,
                          ),
                          const SizedBox(height: 10),
                          SizedBox(
                            width: double.infinity,
                            child: SegmentedButton<ThemeMode>(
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
                          ),
                          const SizedBox(height: 20),
                          Text(
                            inner.l10n.chatLayout,
                            style: textTheme.titleMedium,
                          ),
                          const SizedBox(height: 10),
                          SizedBox(
                            width: double.infinity,
                            child: SegmentedButton<ChatLayout>(
                              showSelectedIcon: false,
                              segments: [
                                ButtonSegment(
                                  value: ChatLayout.bubble,
                                  icon: const Icon(
                                    Icons.chat_bubble_outline,
                                    size: 16,
                                  ),
                                  label: Text(inner.l10n.chatLayoutBubble),
                                ),
                                ButtonSegment(
                                  value: ChatLayout.stream,
                                  icon: const Icon(
                                    Icons.view_agenda_outlined,
                                    size: 16,
                                  ),
                                  label: Text(inner.l10n.chatLayoutStream),
                                ),
                              ],
                              selected: {settings.chatLayout},
                              onSelectionChanged: (value) {
                                settings.setChatLayout(value.first);
                              },
                            ),
                          ),
                          const SizedBox(height: 20),
                          Text(
                            inner.l10n.fontSize,
                            style: textTheme.titleMedium,
                          ),
                          const SizedBox(height: 10),
                          SizedBox(
                            width: double.infinity,
                            child: SegmentedButton<double>(
                              showSelectedIcon: false,
                              segments: [
                                ButtonSegment(
                                  value: 0.88,
                                  label: Text(inner.l10n.fontSizeSmall),
                                ),
                                ButtonSegment(
                                  value: 1.0,
                                  label: Text(inner.l10n.fontSizeNormal),
                                ),
                                ButtonSegment(
                                  value: 1.12,
                                  label: Text(inner.l10n.fontSizeLarge),
                                ),
                                ButtonSegment(
                                  value: 1.26,
                                  label: Text(inner.l10n.fontSizeExtraLarge),
                                ),
                              ],
                              selected: {
                                [0.88, 1.0, 1.12, 1.26].reduce(
                                  (a, b) =>
                                      (settings.fontScale - a).abs() <=
                                          (settings.fontScale - b).abs()
                                      ? a
                                      : b,
                                ),
                              },
                              onSelectionChanged: (value) {
                                settings.setFontScale(value.first);
                              },
                            ),
                          ),
                          const SizedBox(height: 20),
                          Text(
                            inner.l10n.colorTheme,
                            style: textTheme.titleMedium,
                          ),
                          const SizedBox(height: 12),
                          Row(
                            children: [
                              for (
                                var i = 0;
                                i < DetThemeId.values.length;
                                i++
                              ) ...[
                                if (i > 0) const SizedBox(width: 10),
                                Expanded(
                                  child: _ThemeSwatchCard(
                                    label: _themeName(
                                      inner,
                                      DetThemeId.values[i],
                                    ),
                                    preview: DetTheme.palette(
                                      DetThemeId.values[i],
                                      brightness,
                                    ),
                                    selected:
                                        settings.themeId ==
                                        DetThemeId.values[i],
                                    onTap: () =>
                                        settings.setTheme(DetThemeId.values[i]),
                                  ),
                                ),
                              ],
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
      );
    }

    if (desktop) {
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => Dialog(
          backgroundColor: Colors.transparent,
          elevation: 0,
          insetPadding: const EdgeInsets.symmetric(
            horizontal: 24,
            vertical: 28,
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: buildBody(dialogContext),
          ),
        ),
      );
      return;
    }

    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      showDragHandle: false,
      builder: buildBody,
    );
  }

  Future<void> _showLanguage() async {
    final settings = widget.settings;
    final desktop = isDesktopUi(context);
    await showAdaptiveSheet<void>(
      context: context,
      desktopMaxWidth: 360,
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
                  padding: EdgeInsets.fromLTRB(20, desktop ? 16 : 0, 12, 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          context.l10n.language,
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                      ),
                      if (desktop)
                        IconButton(
                          tooltip: context.l10n.close,
                          onPressed: () => Navigator.pop(sheetContext),
                          icon: const Icon(Icons.close, size: 18),
                          visualDensity: VisualDensity.compact,
                        ),
                    ],
                  ),
                ),
                item(null, context.l10n.languageSystem),
                item(const Locale('zh'), context.l10n.chinese),
                item(const Locale('en'), context.l10n.english),
                const SizedBox(height: 12),
              ],
            ),
          );
        },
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
            onTap: () => setState(() => _selectedSpaceId = null),
          ),
          for (final space in spaces)
            _SpacePill(
              label: roomName(space),
              space: space,
              selected: _selectedSpace?.id == space.id,
              hasUnread: _spaceHasUnread(space),
              onTap: () => setState(() => _selectedSpaceId = space.id),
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
            onTap: () => setState(() => _selectedSpaceId = null),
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
                      onTap: () => setState(() {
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
      setState(() => _selectedSpaceId = id);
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
        setState(() => _selectedSpaceId = room.id);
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
      setState(() {});
      DetToast.show(context, context.l10n.spaceChildAdded);
    } catch (error) {
      await SlidingSyncController.syncOnce(widget.client);
      if (!mounted) return;
      setState(() {});
      DetToast.show(context, context.l10n.spaceManageFailed('$error'));
    }
  }

  Future<void> _removeFromSpace(Room space, Room child) async {
    try {
      await space.removeSpaceChild(child.id);
      await SlidingSyncController.syncOnce(widget.client);
      if (!mounted) return;
      setState(() {});
      DetToast.show(context, context.l10n.spaceChildRemoved);
    } catch (error) {
      if (!mounted) return;
      DetToast.show(context, context.l10n.spaceManageFailed('$error'));
    }
  }

  Future<void> _showAccounts() async {
    await showAdaptiveSheet<void>(
      context: context,
      desktopMaxWidth: 400,
      builder: (sheetContext) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: EdgeInsets.fromLTRB(
            0,
            isDesktopUi(sheetContext) ? 8 : 0,
            0,
            12,
          ),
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
                leading: account.id == widget.activeAccountId
                    ? UserAvatar(
                        client: widget.client,
                        userId: account.userId,
                        displayName: account.userId.replaceFirst('@', ''),
                        avatarUrl: _ownAvatarUrl(),
                        size: 38,
                        radius: 12,
                      )
                    : InitialAvatar(
                        id: account.userId,
                        label: account.userId.replaceFirst('@', ''),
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
      await LiveLocationController.instance.stopAll();
      await widget.client.logout();
    } catch (error) {
      if (!mounted) return;
      DetToast.show(context, context.l10n.logoutFailed('$error'));
    }
  }

  Future<void> _maybeCheckStartupUpdate() async {
    if (_startupUpdateChecked || !widget.client.isLogged()) return;
    _startupUpdateChecked = true;
    await Future<void>.delayed(const Duration(seconds: 2));
    if (!mounted) return;
    try {
      final info = await AppUpdater.checkForUpdate(widget.client);
      if (!mounted) return;
      if (info.hasUpdate) {
        setState(() => _availableUpdate = info);
        if (widget.settings.skippedUpdateTag != info.latestTag) {
          await AppUpdateDialog.show(
            context,
            info: info,
            settings: widget.settings,
          );
        }
      }
    } on Object catch (e, s) {
      DetErrorLog.warn('room_list_page:2420', e, s);
      // Silent startup check: never bother user on transient offline failures.
    }
  }

  Future<void> _checkUpdatesManually() async {
    if (_checkingUpdates) return;
    setState(() => _checkingUpdates = true);
    DetToast.show(
      context,
      context.l10n.checkingUpdates,
      duration: const Duration(seconds: 2),
    );
    try {
      final info = await AppUpdater.checkForUpdate(widget.client);
      if (!mounted) return;
      DetToast.dismiss();
      if (info.hasUpdate) {
        setState(() => _availableUpdate = info);
        await AppUpdateDialog.show(
          context,
          info: info,
          settings: widget.settings,
        );
      } else {
        DetToast.show(context, context.l10n.upToDate(detVersion));
      }
    } catch (error) {
      if (!mounted) return;
      DetToast.show(
        context,
        context.l10n.updateCheckFailed('$error'),
        isError: true,
      );
    } finally {
      if (mounted) setState(() => _checkingUpdates = false);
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
            onPressed: () {
              Navigator.pop(context);
              _checkUpdatesManually();
            },
            child: Text(context.l10n.checkForUpdates),
          ),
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
      DetToast.show(context, context.l10n.actionFailed('$error'));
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

  Future<void> _showMainMenu({required bool wide}) async {
    Widget buildContent(BuildContext sheetContext, {required bool isDialog}) {
      final palette = sheetContext.det;
      final textTheme = Theme.of(sheetContext).textTheme;
      final userId = widget.client.userID ?? '';
      final displayName = userId.isNotEmpty
          ? (widget.client.userID?.localpart ?? userId)
          : 'det';

      void runAfterClose(VoidCallback action) {
        Navigator.pop(sheetContext);
        action();
      }

      Widget iconBadge(IconData icon, {bool danger = false}) {
        final boxSize = isDialog ? 28.0 : 32.0;
        return Container(
          width: boxSize,
          height: boxSize,
          decoration: BoxDecoration(
            color: danger
                ? palette.danger.withValues(alpha: 0.12)
                : palette.inkSoft,
            borderRadius: BorderRadius.circular(isDialog ? 8 : 9),
            border: Border.all(
              color: danger
                  ? palette.danger.withValues(alpha: 0.25)
                  : palette.line,
            ),
          ),
          child: Icon(
            icon,
            size: isDialog ? 15.5 : 17,
            color: danger ? palette.danger : palette.accent,
          ),
        );
      }

      Widget menuRow({
        required IconData icon,
        required String title,
        VoidCallback? onTap,
        Widget? trailing,
        bool danger = false,
      }) {
        return InkWell(
          onTap: onTap,
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: 14,
              vertical: isDialog ? 6 : 9,
            ),
            child: Row(
              children: [
                iconBadge(icon, danger: danger),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.bodyMedium?.copyWith(
                      color: danger ? palette.danger : palette.text,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
                trailing ??
                    Icon(Icons.chevron_right, size: 18, color: palette.textDim),
              ],
            ),
          ),
        );
      }

      Widget groupCard(List<Widget> rows) {
        return Material(
          color: palette.surface,
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: palette.line),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var i = 0; i < rows.length; i++) ...[
                if (i > 0) Divider(height: 1, indent: 58, color: palette.line),
                rows[i],
              ],
            ],
          ),
        );
      }

      return StatefulBuilder(
        builder: (context, setSheetState) {
          return ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: isDialog ? 460 : double.infinity,
              maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.94,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (isDialog)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(18, 10, 10, 0),
                    child: Row(
                      children: [
                        const DetWordmark(size: 19),
                        const Spacer(),
                        IconButton(
                          tooltip: sheetContext.l10n.close,
                          onPressed: () => Navigator.pop(sheetContext),
                          icon: Icon(
                            Icons.close,
                            size: 19,
                            color: palette.textDim,
                          ),
                          visualDensity: VisualDensity.compact,
                        ),
                      ],
                    ),
                  ),
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    padding: EdgeInsets.fromLTRB(
                      16,
                      isDialog ? 4 : 2,
                      16,
                      isDialog ? 12 : 24,
                    ),
                    children: [
                      // Account card: Profile + Switch account.
                      Container(
                        padding: EdgeInsets.all(isDialog ? 10 : 12),
                        decoration: BoxDecoration(
                          color: palette.surface,
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: palette.line),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: InkWell(
                                borderRadius: BorderRadius.circular(10),
                                onTap: () => runAfterClose(
                                  () => Navigator.of(this.context).push(
                                    MaterialPageRoute<void>(
                                      builder: (_) =>
                                          ProfilePage(client: widget.client),
                                    ),
                                  ),
                                ),
                                child: Row(
                                  children: [
                                    UserAvatar(
                                      client: widget.client,
                                      userId: userId,
                                      displayName: displayName,
                                      avatarUrl: _ownAvatarUrl(),
                                      size: 40,
                                      radius: 12,
                                    ),
                                    const SizedBox(width: 11),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            displayName,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: textTheme.titleSmall,
                                          ),
                                          if (userId.isNotEmpty)
                                            Text(
                                              userId,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: textTheme.labelSmall,
                                            ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            OutlinedButton(
                              onPressed: () => runAfterClose(_showAccounts),
                              style: OutlinedButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                                minimumSize: const Size(0, 34),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 11,
                                ),
                              ),
                              child: Text(sheetContext.l10n.switchAccount),
                            ),
                          ],
                        ),
                      ),
                      SizedBox(height: isDialog ? 8 : 12),
                      groupCard([
                        menuRow(
                          icon: Icons.palette_outlined,
                          title: sheetContext.l10n.appearance,
                          onTap: () => runAfterClose(_showAppearance),
                        ),
                        menuRow(
                          icon: Icons.translate,
                          title: sheetContext.l10n.language,
                          onTap: () => runAfterClose(_showLanguage),
                        ),
                        if (DetProxy.isSupported)
                          menuRow(
                            icon: Icons.lan_outlined,
                            title: sheetContext.l10n.proxySettings,
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (widget.settings.proxyMode !=
                                    ProxyMode.system)
                                  Container(
                                    margin: const EdgeInsets.only(right: 6),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 7,
                                      vertical: 2,
                                    ),
                                    decoration: BoxDecoration(
                                      color: palette.accent.withValues(
                                        alpha: 0.14,
                                      ),
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: Text(
                                      widget.settings.proxyMode ==
                                              ProxyMode.custom
                                          ? sheetContext.l10n.proxyModeCustom
                                          : sheetContext.l10n.proxyModeDirect,
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w600,
                                        color: palette.accent,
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
                            onTap: () => runAfterClose(
                              () => showProxySettingsDialog(
                                context: this.context,
                                settings: widget.settings,
                                probeUri: widget.client.homeserver,
                              ),
                            ),
                          ),
                      ]),
                      SizedBox(height: isDialog ? 8 : 12),
                      groupCard([
                        ValueListenableBuilder<bool>(
                          valueListenable: DetNotifications.enabledNotifier,
                          builder: (context, liveNotificationsOn, _) {
                            return menuRow(
                              icon: liveNotificationsOn
                                  ? Icons.notifications_active_outlined
                                  : Icons.notifications_off_outlined,
                              title: liveNotificationsOn
                                  ? sheetContext.l10n.turnOffNotifications
                                  : sheetContext.l10n.turnOnNotifications,
                              onTap: () async {
                                HapticFeedback.selectionClick();
                                await _toggleNotifications();
                                setSheetState(() {});
                              },
                              trailing: DetSwitch(
                                value: liveNotificationsOn,
                                interactive: false,
                              ),
                            );
                          },
                        ),
                        menuRow(
                          icon: Icons.alternate_email,
                          title: sheetContext.l10n.keywordNotifications,
                          onTap: () => runAfterClose(
                            () => Navigator.of(this.context).push(
                              MaterialPageRoute<void>(
                                builder: (_) =>
                                    KeywordRulesPage(client: widget.client),
                              ),
                            ),
                          ),
                        ),
                        if (PushService.supported)
                          menuRow(
                            icon: Icons.bolt_outlined,
                            title: sheetContext.l10n.unifiedPush,
                            onTap: () => runAfterClose(
                              () => Navigator.of(this.context).push(
                                MaterialPageRoute<void>(
                                  builder: (_) => const UnifiedPushPage(),
                                ),
                              ),
                            ),
                          ),
                      ]),
                      SizedBox(height: isDialog ? 8 : 12),
                      groupCard([
                        menuRow(
                          icon: Icons.shield_outlined,
                          title: sheetContext.l10n.securityTitle,
                          onTap: () => runAfterClose(
                            () => Navigator.of(this.context).push(
                              MaterialPageRoute<void>(
                                builder: (_) =>
                                    SecurityPage(client: widget.client),
                              ),
                            ),
                          ),
                        ),
                        menuRow(
                          icon: Icons.person_off_outlined,
                          title: sheetContext.l10n.ignoredUsers,
                          onTap: () => runAfterClose(
                            () => Navigator.of(this.context).push(
                              MaterialPageRoute<void>(
                                builder: (_) =>
                                    IgnoredUsersPage(client: widget.client),
                              ),
                            ),
                          ),
                        ),
                      ]),
                      SizedBox(height: isDialog ? 8 : 12),
                      groupCard([
                        menuRow(
                          icon: Icons.code,
                          title: sheetContext.l10n.devTools,
                          onTap: () => runAfterClose(
                            () => Navigator.of(this.context).push(
                              MaterialPageRoute<void>(
                                builder: (_) =>
                                    DevToolsPage(client: widget.client),
                              ),
                            ),
                          ),
                        ),
                        menuRow(
                          icon: Icons.system_update_alt_rounded,
                          title: sheetContext.l10n.checkForUpdates,
                          trailing: _availableUpdate != null
                              ? Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 2,
                                  ),
                                  decoration: BoxDecoration(
                                    color: palette.accent.withValues(
                                      alpha: 0.16,
                                    ),
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: Text(
                                    _availableUpdate!.latestTag,
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w600,
                                      color: palette.accent,
                                    ),
                                  ),
                                )
                              : null,
                          onTap: () => runAfterClose(_checkUpdatesManually),
                        ),
                        menuRow(
                          icon: Icons.info_outline,
                          title: sheetContext.l10n.aboutDet,
                          onTap: () => runAfterClose(_showAbout),
                        ),
                      ]),
                      SizedBox(height: isDialog ? 8 : 10),
                      Material(
                        color: palette.surface,
                        clipBehavior: Clip.antiAlias,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                          side: BorderSide(
                            color: palette.danger.withValues(alpha: 0.3),
                          ),
                        ),
                        child: menuRow(
                          icon: Icons.logout,
                          title: sheetContext.l10n.logout,
                          danger: true,
                          trailing: const SizedBox.shrink(),
                          onTap: () => runAfterClose(_logout),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          );
        },
      );
    }

    if (wide || isDesktopUi(context)) {
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => Dialog(
          backgroundColor: dialogContext.det.ink,
          surfaceTintColor: Colors.transparent,
          insetPadding: const EdgeInsets.symmetric(
            horizontal: 24,
            vertical: 16,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
            side: BorderSide(color: dialogContext.det.line),
          ),
          child: buildContent(dialogContext, isDialog: true),
        ),
      );
      return;
    }

    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: context.det.ink,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheetContext) =>
          SafeArea(child: buildContent(sheetContext, isDialog: false)),
    );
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

class _ThemeSwatchCard extends StatelessWidget {
  const _ThemeSwatchCard({
    required this.label,
    required this.preview,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final DetPalette preview;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.det;
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: selected ? palette.selected : palette.inkSoft,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected ? palette.accent : palette.line,
            width: selected ? 1.5 : 1,
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              height: 30,
              decoration: BoxDecoration(
                color: preview.ink,
                borderRadius: BorderRadius.circular(7),
                border: Border.all(color: preview.line),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: Row(
                children: [
                  Container(
                    width: 14,
                    height: 14,
                    decoration: BoxDecoration(
                      color: preview.accent,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 5),
                  Expanded(
                    child: Container(
                      height: 8,
                      decoration: BoxDecoration(
                        color: preview.bubbleOwn,
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 6),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.labelSmall
                  ?.copyWith(color: selected ? palette.accent : palette.text),
            ),
          ],
        ),
      ),
    );
  }
}

class _RailItem extends StatelessWidget {
  const _RailItem({
    required this.tooltip,
    required this.selected,
    required this.onTap,
    required this.child,
    this.hasUnread = false,
  });

  final String tooltip;
  final bool selected;
  final VoidCallback onTap;
  final Widget child;
  final bool hasUnread;

  @override
  Widget build(BuildContext context) {
    final palette = context.det;
    return Tooltip(
      message: tooltip,
      waitDuration: const Duration(milliseconds: 350),
      child: SizedBox(
        height: 46,
        child: Stack(
          alignment: Alignment.center,
          children: [
            Positioned(
              left: 0,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 150),
                width: 3,
                height: selected ? 24 : (hasUnread ? 8 : 0),
                decoration: BoxDecoration(
                  color: palette.accent,
                  borderRadius: const BorderRadius.horizontal(
                    right: Radius.circular(3),
                  ),
                ),
              ),
            ),
            InkWell(
              onTap: onTap,
              borderRadius: BorderRadius.circular(13),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 150),
                width: 44,
                height: 44,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: selected ? palette.selected : palette.surface,
                  borderRadius: BorderRadius.circular(selected ? 12 : 14),
                  border: Border.all(
                    color: selected
                        ? palette.accent.withValues(alpha: 0.6)
                        : palette.line,
                  ),
                ),
                child: child,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _RailIconButton extends StatelessWidget {
  const _RailIconButton({
    required this.tooltip,
    required this.icon,
    required this.onTap,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: IconButton(
        onPressed: onTap,
        icon: Icon(icon, size: 19),
        color: context.det.textDim,
        style: IconButton.styleFrom(
          minimumSize: const Size(40, 40),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(11),
          ),
        ),
      ),
    );
  }
}

class _SpacePill extends StatelessWidget {
  const _SpacePill({
    required this.label,
    required this.selected,
    required this.onTap,
    this.space,
    this.icon,
    this.compact = false,
    this.hasUnread = false,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final Room? space;
  final IconData? icon;
  final bool compact;
  final bool hasUnread;

  @override
  Widget build(BuildContext context) {
    final palette = context.det;
    final pill = InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        padding: EdgeInsets.symmetric(
          horizontal: compact ? 10 : 10,
          vertical: 6,
        ),
        decoration: BoxDecoration(
          color: selected ? palette.selected : palette.surface,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected
                ? palette.accent.withValues(alpha: 0.6)
                : palette.line,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (space != null)
              RoomAvatar(room: space!, size: 22, radius: 6)
            else if (icon != null)
              Icon(
                icon,
                size: 16,
                color: selected ? palette.accent : palette.textDim,
              ),
            if (!compact) ...[
              const SizedBox(width: 7),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 110),
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: selected ? palette.accent : palette.text,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  ),
                ),
              ),
              if (hasUnread && !selected) ...[
                const SizedBox(width: 6),
                Container(
                  width: 7,
                  height: 7,
                  decoration: BoxDecoration(
                    color: palette.accent,
                    shape: BoxShape.circle,
                  ),
                ),
              ],
            ],
          ],
        ),
      ),
    );
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: compact ? Tooltip(message: label, child: pill) : pill,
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

class _RoomTile extends StatelessWidget {
  const _RoomTile({
    required this.room,
    required this.selected,
    required this.onTap,
    required this.onShowMenu,
    this.onRemoveFromSpace,
  });

  final Room room;
  final bool selected;
  final VoidCallback onTap;
  final void Function(Offset? globalPosition) onShowMenu;
  final VoidCallback? onRemoveFromSpace;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final palette = context.det;
    final name = roomName(room);
    final invite = room.membership == Membership.invite;
    final unread = room.notificationCount;
    final highlight = room.highlightCount;
    final muted = room.pushRuleState == PushRuleState.dontNotify;
    final time = room.latestEventReceivedTime;
    final draft = invite
        ? null
        : RoomDrafts.instance.get(room.id, userId: room.client.userID);

    return Material(
      color: selected ? palette.selected : Colors.transparent,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: onTap,
        onLongPress: () {
          if (!isDesktopUi(context)) {
            HapticFeedback.selectionClick();
          }
          onShowMenu(null);
        },
        onSecondaryTapUp: (details) => onShowMenu(details.globalPosition),
        hoverColor: selected ? palette.selected : palette.hover,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: selected
                ? Border.all(color: palette.accent.withValues(alpha: 0.28))
                : null,
          ),
          child: Row(
            children: [
              invite
                  ? InitialAvatar(
                      id: room.id,
                      label: name,
                      size: 42,
                      radius: 12,
                      icon: Icons.mail_outline,
                    )
                  : RoomAvatar(room: room, size: 42, radius: 12),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        if (room.encrypted) ...[
                          Icon(
                            Icons.lock_outline,
                            size: 12.5,
                            color: selected ? palette.accent : palette.textDim,
                          ),
                          const SizedBox(width: 4),
                        ],
                        Expanded(
                          child: Text(
                            name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: textTheme.titleSmall?.copyWith(
                              fontWeight: unread > 0 || selected
                                  ? FontWeight.w600
                                  : FontWeight.w500,
                              color: selected ? palette.text : null,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          formatStamp(
                            time,
                            Localizations.localeOf(context).toString(),
                          ),
                          style: textTheme.labelSmall?.copyWith(
                            fontSize: 11,
                            color: unread > 0
                                ? palette.accent
                                : palette.textDim,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            draft != null
                                ? context.l10n.draftPrefix(
                                    draft.replaceAll('\n', ' ').trim(),
                                  )
                                : invite
                                ? context.l10n.invitePreview
                                : previewFor(room, context.l10n),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: textTheme.bodySmall?.copyWith(
                              color: draft != null
                                  ? palette.accent
                                  : unread > 0
                                  ? palette.text.withValues(alpha: 0.85)
                                  : palette.textDim,
                            ),
                          ),
                        ),
                        if (muted) ...[
                          const SizedBox(width: 5),
                          Icon(
                            Icons.notifications_off_outlined,
                            size: 13.5,
                            color: palette.textDim,
                          ),
                        ],
                        if (unread > 0) ...[
                          const SizedBox(width: 6),
                          _Badge(count: unread, highlight: highlight > 0),
                        ] else if (room.isUnread) ...[
                          const SizedBox(width: 6),
                          Container(
                            width: 7,
                            height: 7,
                            decoration: BoxDecoration(
                              color: palette.accent,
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
                            color: palette.textDim,
                            padding: EdgeInsets.zero,
                            visualDensity: VisualDensity.compact,
                            constraints: const BoxConstraints(
                              minWidth: 22,
                              minHeight: 22,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge({required this.count, this.highlight = false});

  final int count;
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    final palette = context.det;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: highlight ? palette.danger : palette.accent,
        borderRadius: BorderRadius.circular(9),
      ),
      child: Text(
        count > 99 ? '99+' : '$count',
        style: TextStyle(
          color: highlight ? Colors.white : palette.accentInk,
          fontSize: 11,
          fontWeight: FontWeight.w700,
          height: 1.3,
        ),
      ),
    );
  }
}

enum _RoomFilter { unread, favorites, people, rooms }

class _EmptyState extends StatelessWidget {
  const _EmptyState({
    required this.hasQuery,
    this.hasFilter = false,
    this.spaceSelected = false,
    this.onClearFilter,
  });

  final bool hasQuery;
  final bool hasFilter;
  final bool spaceSelected;
  final VoidCallback? onClearFilter;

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
            hasQuery || hasFilter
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
                : hasFilter
                ? context.l10n.noRoomsInFilter
                : spaceSelected
                ? context.l10n.spaceNoRoomsHint
                : context.l10n.emptyRoomsHint,
            style: textTheme.bodySmall,
          ),
          if (onClearFilter != null) ...[
            const SizedBox(height: 12),
            OutlinedButton(
              onPressed: onClearFilter,
              child: Text(context.l10n.clearFilter),
            ),
          ],
        ],
      ),
    );
  }
}
