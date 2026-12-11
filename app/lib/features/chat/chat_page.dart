import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/drafts.dart';
import '../../core/network_monitor.dart';
import '../../core/notifications.dart';
import '../../core/settings.dart';
import '../../core/sliding_sync.dart';
import '../../core/voip_manager.dart';
import '../../l10n/l10n.dart';
import '../../ui/adaptive_overlay.dart';
import '../../ui/connection_banner.dart';
import '../../ui/format.dart';
import '../../ui/markdown_text.dart';
import '../../ui/room_avatar.dart';
import '../../ui/theme.dart';
import '../../ui/toast.dart';
import '../rooms/room_info_page.dart';
import '../rooms/room_media_page.dart';
import '../search/search_page.dart';
import '../settings/security_page.dart';
import 'attachments.dart';
import 'call_page.dart';
import 'clipboard_attachments_bar.dart';
import 'clipboard_paste.dart';
import 'composer_autocomplete.dart';
import 'emoji_data.dart';
import 'emoji_picker.dart';
import 'forward_sheet.dart';
import 'group_call_page.dart';
import 'image_packs.dart';
import 'jitsi_call.dart';
import 'live_location_service.dart';
import 'location_card.dart';
import 'media_players.dart';
import 'member_profile_sheet.dart';
import 'members_drawer.dart';
import 'message_sheets.dart';
import 'photo_picker.dart';
import 'poll_card.dart';
import 'reaction_picker.dart';
import 'rich_text_toolbar.dart';
import 'send_queue.dart';
import 'slash_commands.dart';
import 'thread_page.dart';
import 'url_preview.dart';
import 'voice_recorder.dart';

/// Returns `true` when [ChatPage] should automatically request an older page
/// of room history so freshly opened rooms don't get stuck empty or half-filled.
bool shouldAutoLoadHistory({
  required int visibleCount,
  required bool canRequestHistory,
  required bool loading,
  required int pagesFetched,
  int minVisible = 20,
  int maxPages = 4,
}) {
  if (!canRequestHistory || loading) return false;
  if (pagesFetched >= maxPages) return false;
  return visibleCount < minVisible;
}

/// Returns the event ID of the first unread message when opening a room whose
/// `m.fully_read` marker sits at [fullyReadEventId] inside [visibleNewestFirst]
/// (newest event at index `0`). Returns `null` if there are no unread messages
/// from other users.
String? firstUnreadEventId(
  List<Event> visibleNewestFirst,
  String? fullyReadEventId, {
  String? myUserId,
}) {
  if (fullyReadEventId == null || fullyReadEventId.isEmpty) return null;
  final readIdx = visibleNewestFirst.indexWhere(
    (event) => event.eventId == fullyReadEventId,
  );
  if (readIdx <= 0) return null;
  var hasOtherUnread = false;
  for (var i = readIdx - 1; i >= 0; i--) {
    if (myUserId == null || visibleNewestFirst[i].senderId != myUserId) {
      hasOtherUnread = true;
      break;
    }
  }
  if (!hasOtherUnread) return null;
  return visibleNewestFirst[readIdx - 1].eventId;
}

/// Returns `true` when [update] may affect the rendered state of [roomId]
/// (timeline/state/ephemeral/account-data in this room, global account data
/// such as ignored users, or to-device room keys).
bool syncUpdateTouchesRoom(SyncUpdate update, String roomId) {
  final rooms = update.rooms;
  if (rooms != null) {
    if (rooms.join?.containsKey(roomId) == true ||
        rooms.leave?.containsKey(roomId) == true ||
        rooms.invite?.containsKey(roomId) == true ||
        rooms.knock?.containsKey(roomId) == true) {
      return true;
    }
  }
  if (update.toDevice?.isNotEmpty == true) return true;
  if (update.accountData?.isNotEmpty == true) return true;
  return false;
}

/// Returns `true` when [update] contains an MSC2545 user or room emote pack
/// change relevant to [roomId].
bool syncUpdateTouchesEmotePacks(SyncUpdate update, String roomId) {
  final global = update.accountData;
  if (global != null) {
    for (final event in global) {
      if (event.type == kUserEmotesType) return true;
    }
  }
  final joined = update.rooms?.join?[roomId];
  if (joined == null) return false;
  final states = joined.state;
  if (states != null) {
    for (final event in states) {
      if (event.type == kRoomEmotesType) return true;
    }
  }
  final events = joined.timeline?.events;
  if (events != null) {
    for (final event in events) {
      if (event.type == kRoomEmotesType) return true;
    }
  }
  return false;
}

class ChatPage extends StatefulWidget {
  const ChatPage({
    super.key,
    required this.room,
    this.embedded = false,
    this.initialEventId,
  });

  final Room room;

  /// When true the page is rendered inside a split view and gets no back
  /// button; navigation is owned by the surrounding layout.
  final bool embedded;

  /// Optional event ID to scroll to and highlight once the timeline loads.
  final String? initialEventId;

  @override
  State<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends State<ChatPage> {
  final _input = TextEditingController();
  final _focus = FocusNode();
  final _scroll = ScrollController();

  Timeline? _timeline;
  Object? _error;
  Object? _historyError;
  bool _loadingHistory = false;
  bool _autoLoadingHistory = false;
  bool _sending = false;
  bool _showScrollDown = false;
  bool _showMembersDrawer = false;
  bool _markingRead = false;
  Event? _replyTo;
  Event? _editing;
  String? _draftBeforeEdit;
  Timer? _typingTimer;
  bool _typingSent = false;
  StreamSubscription<SyncUpdate>? _syncSub;
  EventId? _lastReceipt;
  DateTime? _lastReceiptAt;
  Timer? _markReadTimer;
  String? _unreadAnchorEventId;
  final Set<String> _threadProbed = {};
  ImagePacks _packs = const ImagePacks();
  bool _loadingPacks = false;
  final List<PastedAttachment> _pendingAttachments = [];
  void Function()? _disposeWebPaste;
  EmojiCatalog? _emojiCatalog;
  AutocompleteTrigger? _autocompleteTrigger;
  int _autocompleteIndex = 0;
  bool _autocompleteDismissed = false;
  String? _highlightedEventId;
  Timer? _highlightTimer;
  final Map<String, GlobalKey> _eventKeys = {};
  final Set<String> _requestedKeySessions = <String>{};
  final VoiceRecorder _voiceRecorder = VoiceRecorder();
  bool _recordingVoice = false;
  bool _voiceLocked = true;
  VoiceDragIntent _voiceDragIntent = VoiceDragIntent.none;
  RecordedVoice? _pendingVoice;
  int _voiceElapsedSec = 0;
  Timer? _voiceTimer;
  bool _missingKeysBannerDismissedLocal = false;
  bool _cryptoConnected = false;
  bool _pasting = false;
  bool _showInlineEmoji = false;
  bool _showFormatToolbar = false;
  bool _retryingSendQueue = false;
  final Set<EventId> _selectedEvents = <EventId>{};

  bool get _selectionMode => _selectedEvents.isNotEmpty;

  Client get _client => widget.room.client;

  Future<void> _refreshCryptoState() async {
    final encryption = _client.encryption;
    if (encryption == null) return;
    try {
      final cached =
          await encryption.crossSigning.isCached() ||
          await encryption.keyManager.isCached();
      if (mounted && cached != _cryptoConnected) {
        setState(() => _cryptoConnected = cached);
      }
    } catch (_) {}
  }

  List<EventId> _activePinnedIds() {
    final raw = widget.room.pinnedEventIds;
    if (raw.isEmpty) return const [];
    final timeline = _timeline;
    if (timeline == null) return raw;
    return raw.where((id) {
      for (final e in timeline.events) {
        if (e.eventId == id) return !e.redacted;
      }
      return true;
    }).toList();
  }

  String get _missingKeysDeviceKey {
    final user = _client.userID ?? '';
    final device = _client.deviceID ?? '';
    return '$user|$device';
  }

  void _dismissMissingKeysBanner() {
    setState(() => _missingKeysBannerDismissedLocal = true);
    AppSettingsScope.maybeOf(context)
        ?.dismissMissingKeysBanner(_missingKeysDeviceKey);
  }

  int _timelineRevision = 0;
  Timeline? _memoTimeline;
  int _memoRevision = -1;
  bool? _memoHideMembership;
  int _memoIgnoredCount = -1;
  List<Event> _memoVisibleEvents = const [];
  List<Event> _memoGalleryImages = const [];

  void _invalidateTimelineMemo() {
    _timelineRevision++;
  }

  ({List<Event> visible, List<Event> gallery}) _resolveVisibleAndGallery(
    Timeline timeline, {
    required bool hideMembership,
  }) {
    final ignoredCount = _client.ignoredUsers.length;
    if (identical(_memoTimeline, timeline) &&
        _memoRevision == _timelineRevision &&
        _memoHideMembership == hideMembership &&
        _memoIgnoredCount == ignoredCount) {
      return (visible: _memoVisibleEvents, gallery: _memoGalleryImages);
    }
    final visible = _computeVisibleEvents(
      timeline,
      hideMembership: hideMembership,
    );
    final gallery = visible.reversed
        .where(
          (e) =>
              e.type == EventTypes.Message &&
              e.messageType == MessageTypes.Image &&
              !e.redacted &&
              !e.isUnableToDecrypt,
        )
        .toList(growable: false);
    _memoTimeline = timeline;
    _memoRevision = _timelineRevision;
    _memoHideMembership = hideMembership;
    _memoIgnoredCount = ignoredCount;
    _memoVisibleEvents = visible;
    _memoGalleryImages = gallery;
    return (visible: visible, gallery: gallery);
  }

  @override
  void initState() {
    super.initState();
    DetNotifications.activeRoomId.value = widget.room.id;
    SlidingSyncController.instance.subscribeRoom(widget.room.id);
    unawaited(DetNotifications.cancelRoom(widget.room.id));
    if (widget.room.notificationCount > 0 || widget.room.markedUnread) {
      final anchor = widget.room.fullyRead;
      if (anchor.isNotEmpty) {
        _unreadAnchorEventId = anchor;
      }
    }
    _scroll.addListener(_onScroll);
    _syncSub = _client.onSync.stream.listen((update) {
      if (!syncUpdateTouchesRoom(update, widget.room.id)) return;
      _invalidateTimelineMemo();
      if (mounted) setState(() {});
      final joined = update.rooms?.join?[widget.room.id];
      if (joined != null &&
          (joined.timeline?.events?.isNotEmpty == true ||
              joined.unreadNotifications != null)) {
        _markRead();
      }
      if (syncUpdateTouchesEmotePacks(update, widget.room.id)) {
        _loadPacks();
      }
    });
    DetNetworkController.instance.reconnectEpoch.addListener(_onReconnected);
    DetNotifications.appInForeground.addListener(_onForegroundChanged);
    _disposeWebPaste = listenWebPaste(_stageAttachments);
    HardwareKeyboard.instance.addHandler(_handlePageKey);
    _input.addListener(_updateAutocomplete);
    _focus.addListener(_onInputFocusChanged);
    final initialDraft = RoomDrafts.instance.get(
      widget.room.id,
      userId: _client.userID,
    );
    if (initialDraft != null) {
      _input.text = initialDraft;
      _input.selection = TextSelection.collapsed(offset: initialDraft.length);
    } else if (!RoomDrafts.instance.isLoaded) {
      RoomDrafts.instance.ensureLoaded().then((_) {
        if (!mounted || _editing != null || _input.text.isNotEmpty) return;
        final loaded = RoomDrafts.instance.get(
          widget.room.id,
          userId: _client.userID,
        );
        if (loaded != null) {
          _input.text = loaded;
          _input.selection = TextSelection.collapsed(offset: loaded.length);
        }
      });
    }
    EmojiCatalog.load().then((catalog) {
      if (mounted) setState(() => _emojiCatalog = catalog);
    });
    widget.room.requestParticipants().catchError((_) => <User>[]);
    _loadTimeline();
    _loadPacks();
    _refreshCryptoState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !isDesktopUi(context)) return;
      if (ModalRoute.of(context)?.isCurrent != true) return;
      final focusedWidget = FocusManager.instance.primaryFocus?.context?.widget;
      if (focusedWidget is! EditableText) {
        _focus.requestFocus();
      }
    });
  }

  @override
  void dispose() {
    _scroll.removeListener(_onScroll);
    _scroll.dispose();
    _input.removeListener(_updateAutocomplete);
    _focus.removeListener(_onInputFocusChanged);
    HardwareKeyboard.instance.removeHandler(_handlePageKey);
    _disposeWebPaste?.call();
    if (DetNotifications.activeRoomId.value == widget.room.id) {
      DetNotifications.activeRoomId.value = null;
    }
    SlidingSyncController.instance.unsubscribeTyping(widget.room.id);
    _typingTimer?.cancel();
    _markReadTimer?.cancel();
    _highlightTimer?.cancel();
    _voiceTimer?.cancel();
    if (_recordingVoice) {
      _voiceRecorder.cancel();
    }
    if (_typingSent && _client.isLogged()) {
      try {
        widget.room.setTyping(false).catchError((_) {});
      } catch (_) {}
    }
    _syncSub?.cancel();
    _timeline?.cancelSubscriptions();
    _timeline = null;
    DetNetworkController.instance.reconnectEpoch.removeListener(_onReconnected);
    DetNotifications.appInForeground.removeListener(_onForegroundChanged);
    if (_editing == null) {
      RoomDrafts.instance.set(
        widget.room.id,
        _input.text,
        userId: _client.userID,
      );
    }
    _input.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _toggleSelectEvent(Event event) {
    if (_selectedEvents.isEmpty) {
      _focus.unfocus();
    }
    setState(() {
      if (!_selectedEvents.remove(event.eventId)) {
        _selectedEvents.add(event.eventId);
      }
    });
  }

  void _clearSelection() {
    if (_selectedEvents.isEmpty) return;
    setState(() => _selectedEvents.clear());
  }

  List<Event> _selectedChronologicalEvents() {
    final timeline = _timeline;
    if (timeline == null || _selectedEvents.isEmpty) return const <Event>[];
    final events = timeline.events
        .where((e) => _selectedEvents.contains(e.eventId) && !e.redacted)
        .toList();
    events.sort((a, b) => a.originServerTs.compareTo(b.originServerTs));
    return events;
  }

  bool _canDeleteEvent(Event event) {
    final own = event.senderId == _client.userID;
    return !event.redacted && (own || widget.room.canRedact);
  }

  Future<void> _copySelectedEvents() async {
    final timeline = _timeline;
    final selected = _selectedChronologicalEvents();
    if (timeline == null || selected.isEmpty) return;
    final lines = <String>[];
    for (final event in selected) {
      if (event.isUnableToDecrypt) continue;
      final display = event.getDisplayEvent(timeline);
      final raw = display.inReplyToEventId() != null
          ? stripReplyFallback(display.body)
          : display.body;
      final trimmed = raw.trim();
      if (trimmed.isNotEmpty) lines.add(trimmed);
    }
    if (lines.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: lines.join('\n')));
    if (!mounted) return;
    final count = lines.length;
    _clearSelection();
    DetToast.show(context, context.l10n.copiedCountToast(count));
  }

  Future<void> _forwardSelectedEvents() async {
    final timeline = _timeline;
    final selected = _selectedChronologicalEvents()
        .where((e) => !e.isUnableToDecrypt)
        .map((e) => timeline != null ? e.getDisplayEvent(timeline) : e)
        .toList();
    if (selected.isEmpty) return;
    _clearSelection();
    await showForwardMessagesSheet(
      context: context,
      client: _client,
      events: selected,
    );
  }

  Future<void> _deleteSelectedEvents() async {
    final targets = _selectedChronologicalEvents()
        .where(_canDeleteEvent)
        .toList();
    if (targets.isEmpty) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(dialog.l10n.deleteSelectedTitle(targets.length)),
        content: Text(dialog.l10n.deleteSelectedBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: Text(dialog.l10n.cancel),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: dialog.det.danger,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(dialog.l10n.deleteMessage),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    _clearSelection();
    try {
      for (final event in targets) {
        await widget.room.redactEvent(event.eventId);
      }
    } catch (error) {
      if (!mounted) return;
      DetToast.show(context, context.l10n.actionFailed('$error'));
    }
  }

  Future<void> _openRoomSearch() async {
    _focus.unfocus();
    final targetId = await Navigator.of(context).push<String>(
      MaterialPageRoute<String>(
        builder: (_) => SearchPage(client: _client, room: widget.room),
      ),
    );
    if (targetId != null && targetId.isNotEmpty && mounted) {
      await _jumpToEvent(targetId);
    }
  }

  /// Handles page-level desktop shortcuts:
  /// - Ctrl/Cmd+F opens in-room search
  /// - Ctrl/Cmd+V (when no text field is focused) pastes clipboard images/files
  bool _handlePageKey(KeyEvent event) {
    if (event is! KeyDownEvent || !mounted) return false;
    if (ModalRoute.of(context)?.isCurrent != true) return false;
    if (event.logicalKey == LogicalKeyboardKey.escape) {
      if (_selectionMode) {
        _clearSelection();
        return true;
      }
      if (_replyTo != null || _editing != null) {
        _cancelReply();
        return true;
      }
    }
    final keyboard = HardwareKeyboard.instance;
    final modifier = keyboard.isControlPressed || keyboard.isMetaPressed;
    if (!modifier || keyboard.isAltPressed) return false;

    if (event.logicalKey == LogicalKeyboardKey.keyF &&
        !keyboard.isShiftPressed) {
      _openRoomSearch();
      return true;
    }

    if (kIsWeb ||
        _focus.hasFocus ||
        event.logicalKey != LogicalKeyboardKey.keyV) {
      return false;
    }
    // Never steal Ctrl/Cmd+V from another focused text field (such as the
    // room search input or members drawer filter).
    final focusedWidget = FocusManager.instance.primaryFocus?.context?.widget;
    if (focusedWidget is EditableText) return false;
    _pasteFromClipboard(fallbackToText: false);
    return true;
  }

  void _stageAttachments(List<PastedAttachment> items) {
    if (!mounted || items.isEmpty) return;
    setState(() => _pendingAttachments.addAll(items));
    _focus.requestFocus();
  }

  Future<void> _pasteFromClipboard({required bool fallbackToText}) async {
    if (_pasting) return;
    _pasting = true;
    try {
      final attachments = await readClipboardAttachments();
      if (!mounted) return;
      if (attachments.isNotEmpty) {
        _stageAttachments(attachments);
        return;
      }
      if (!fallbackToText) return;
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      if (!mounted) return;
      final text = data?.text;
      if (text != null && text.isNotEmpty) {
        _insertText(text);
        _onInputChanged(_input.text);
      }
    } finally {
      _pasting = false;
    }
  }

  Future<void> _loadPacks() async {
    if (_loadingPacks) return;
    _loadingPacks = true;
    try {
      final packs = await ImagePacks.load(_client, widget.room);
      if (mounted) setState(() => _packs = packs);
    } catch (_) {
      // Packs are a nice-to-have; the composer keeps working without them.
    } finally {
      _loadingPacks = false;
    }
  }

  void _insertText(String value) {
    final text = _input.text;
    final selection = _input.selection;
    final rawStart = selection.start >= 0 ? selection.start : text.length;
    final rawEnd = selection.end >= 0 ? selection.end : text.length;
    final start = rawStart.clamp(0, text.length);
    final end = rawEnd.clamp(start, text.length);
    final next = text.replaceRange(start, end, value);
    _input.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: start + value.length),
    );
    if (_editing == null) {
      RoomDrafts.instance.set(widget.room.id, next, userId: _client.userID);
    }
  }

  Future<void> _sendSticker(EmoteImage sticker) async {
    try {
      await ImagePacks.sendSticker(widget.room, sticker);
    } catch (error) {
      if (!mounted) return;
      DetToast.show(context, context.l10n.sendFailed('$error'));
    }
  }

  void _onInputFocusChanged() {
    if (_focus.hasFocus && _showInlineEmoji && mounted) {
      setState(() => _showInlineEmoji = false);
    }
  }

  void _backspaceInput() {
    final next = deleteLastGraphemeAtSelection(_input.value);
    if (next == _input.value) return;
    _input.value = next;
    _onInputChanged(next.text);
  }

  void _openEmojiPicker() {
    if (_showInlineEmoji) {
      setState(() => _showInlineEmoji = false);
      _focus.requestFocus();
      return;
    }
    _focus.unfocus();
    setState(() => _showInlineEmoji = true);
    if (!kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.android ||
            defaultTargetPlatform == TargetPlatform.iOS)) {
      HapticFeedback.selectionClick();
    }
  }

  Widget _emojiBoard(VoidCallback close) {
    return EmojiBoard(
      room: widget.room,
      onText: (text) {
        _insertText(text);
        close();
      },
      onSticker: (sticker) async {
        close();
        await _sendSticker(sticker);
      },
      onPacksChanged: (packs) {
        if (mounted) setState(() => _packs = packs);
      },
      onDismiss: close,
    );
  }

  Future<void> _loadTimeline() async {
    if (mounted && (_error != null || _historyError != null)) {
      setState(() {
        _error = null;
        _historyError = null;
      });
    }
    try {
      final timeline = await widget.room.getTimeline(
        onUpdate: _refresh,
        onChange: (_) => _refresh(),
        onNewEvent: _refresh,
        onInsert: (_) => _refresh(),
        onRemove: (_) => _refresh(),
      );
      if (!mounted) {
        timeline.cancelSubscriptions();
        return;
      }
      final previousTimeline = _timeline;
      if (previousTimeline != null && !identical(previousTimeline, timeline)) {
        previousTimeline.cancelSubscriptions();
      }
      _invalidateTimelineMemo();
      setState(() {
        _timeline = timeline;
        _error = null;
      });
      _markRead();
      _probeThreads(timeline);
      _requestMissingSessionKeys(timeline);
      unawaited(_ensureInitialHistory());
      final target = widget.initialEventId;
      if (target != null && target.isNotEmpty) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _jumpToEvent(target);
        });
      }
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = error);
    }
  }

  void _onReconnected() {
    if (!mounted) return;
    _requestedKeySessions.clear();
    final timeline = _timeline;
    if (timeline == null) {
      _loadTimeline();
      return;
    }
    _requestMissingSessionKeys(timeline);
    final queue = summarizeSendQueue(timeline.events);
    if (queue.failed.isNotEmpty) {
      unawaited(_retryFailedQueue(queue.failed));
    }
    final hideMembership =
        AppSettingsScope.maybeOf(context)?.hideMembershipEvents ?? false;
    final visible = _computeVisibleEvents(
      timeline,
      hideMembership: hideMembership,
    );
    if (_historyError != null ||
        shouldAutoLoadHistory(
          visibleCount: visible.length,
          canRequestHistory: timeline.canRequestHistory,
          loading: _loadingHistory || _autoLoadingHistory,
          pagesFetched: 0,
        )) {
      unawaited(_ensureInitialHistory());
    }
  }

  Future<void> _retryFailedQueue(List<Event> failed) async {
    if (_retryingSendQueue || failed.isEmpty) return;
    setState(() => _retryingSendQueue = true);
    try {
      for (final event in failed) {
        if (!mounted) return;
        try {
          await event.sendAgain();
        } catch (_) {
          // Keep retrying remaining queued messages.
        }
      }
    } finally {
      if (mounted) setState(() => _retryingSendQueue = false);
    }
  }

  Future<void> _discardFailedQueue(List<Event> failed) async {
    if (_retryingSendQueue || failed.isEmpty) return;
    setState(() => _retryingSendQueue = true);
    try {
      for (final event in failed) {
        try {
          await event.cancelSend();
        } catch (_) {}
      }
    } finally {
      if (mounted) setState(() => _retryingSendQueue = false);
    }
  }

  /// Automatically paginates local SQLite & server `/messages` when opening a
  /// room whose cached sync tail has 0 or too few visible messages to fill the
  /// viewport (common on Android after fresh login, reconnect, or low-traffic
  /// rooms).
  Future<void> _ensureInitialHistory() async {
    final timeline = _timeline;
    if (timeline == null || _autoLoadingHistory || !mounted) return;
    final hideMembership =
        AppSettingsScope.maybeOf(context)?.hideMembershipEvents ?? false;
    var pages = 0;
    _autoLoadingHistory = true;
    try {
      while (mounted) {
        final visible = _computeVisibleEvents(
          timeline,
          hideMembership: hideMembership,
        );
        if (!shouldAutoLoadHistory(
          visibleCount: visible.length,
          canRequestHistory: timeline.canRequestHistory,
          loading: false,
          pagesFetched: pages,
        )) {
          break;
        }
        final beforeCount = timeline.events.length;
        final beforePrevBatch = widget.room.prev_batch;
        if (mounted) {
          setState(() {
            _loadingHistory = true;
            _historyError = null;
          });
        }
        try {
          await timeline.requestHistory(historyCount: 30);
        } catch (error) {
          if (mounted) {
            setState(() => _historyError = error);
          }
          break;
        } finally {
          if (mounted) setState(() => _loadingHistory = false);
        }
        pages++;
        if (!mounted) break;
        _probeThreads(timeline);
        _requestMissingSessionKeys(timeline);
        final grew = timeline.events.length > beforeCount;
        final batchMoved = widget.room.prev_batch != beforePrevBatch;
        // Stop cleanly if the server returned an empty page with no cursor move.
        if (!grew && !batchMoved) break;
      }
    } finally {
      _autoLoadingHistory = false;
    }
  }

  void _refresh() {
    if (!mounted) return;
    _invalidateTimelineMemo();
    setState(() {});
    _markRead();
    final timeline = _timeline;
    if (timeline != null) {
      _probeThreads(timeline);
      _requestMissingSessionKeys(timeline);
    }
  }

  /// Proactively requests missing Megolm room keys from both online backup and
  /// our own verified peer devices (`onlineKeyBackupOnly: false`) when an
  /// encrypted room contains undecryptable messages.
  void _requestMissingSessionKeys(Timeline timeline) {
    if (!widget.room.encrypted) return;
    final keyManager = _client.encryption?.keyManager;
    if (keyManager == null) return;
    for (final event in timeline.events) {
      if (!event.isUnableToDecrypt || !event.canRequestSessionKey) continue;
      final sessionId = event.content.tryGet<String>('session_id');
      if (sessionId == null || sessionId.isEmpty) continue;
      if (!_requestedKeySessions.add(sessionId)) continue;
      final senderKey = event.content.tryGet<String>('sender_key');
      unawaited(
        Future.value(
          keyManager.maybeAutoRequest(
            widget.room,
            sessionId,
            senderKey,
            tryOnlineBackup: true,
            onlineKeyBackupOnly: false,
          ),
        ).catchError((_) {}),
      );
    }
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    final pos = _scroll.position;
    final farUp = pos.pixels > 360;
    if (farUp != _showScrollDown && mounted) {
      setState(() => _showScrollDown = farUp);
      if (!farUp) _markRead();
    }
    if (pos.maxScrollExtent - pos.pixels < 260 &&
        !_loadingHistory &&
        (_timeline?.canRequestHistory ?? false)) {
      _loadHistory();
    }
  }

  void _scrollToBottom() {
    if (!_scroll.hasClients) return;
    _scroll.animateTo(
      0,
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOut,
    );
    if (_showScrollDown && mounted) {
      setState(() => _showScrollDown = false);
    }
    _markRead(force: true);
  }

  List<Event> _computeVisibleEvents(
    Timeline timeline, {
    required bool hideMembership,
  }) {
    final ignored = _client.ignoredUsers.toSet();
    final filtered = timeline.events
        .where(
          (event) =>
              !_isHiddenEvent(event) &&
              !ignored.contains(event.senderId) &&
              (!hideMembership || event.type != EventTypes.RoomMember),
        )
        .toList();
    return collapseLiveBeacons(filtered);
  }

  Future<void> _jumpToEvent(String targetId) async {
    final timeline = _timeline;
    if (timeline == null || !mounted) return;
    final hideMembership =
        AppSettingsScope.maybeOf(context)?.hideMembershipEvents ?? false;

    int findIndex() {
      final list = _computeVisibleEvents(
        timeline,
        hideMembership: hideMembership,
      );
      return list.indexWhere((e) => e.eventId == targetId);
    }

    var index = findIndex();
    var attempts = 0;
    while (index < 0 && timeline.canRequestHistory && attempts < 6) {
      attempts++;
      try {
        await timeline.requestHistory(historyCount: 50);
      } catch (_) {
        break;
      }
      if (!mounted) return;
      index = findIndex();
    }

    if (index < 0) {
      if (mounted) {
        DetToast.show(context, context.l10n.messageNotFound);
      }
      return;
    }

    _highlightTimer?.cancel();
    setState(() => _highlightedEventId = targetId);
    _highlightTimer = Timer(const Duration(milliseconds: 2400), () {
      if (mounted && _highlightedEventId == targetId) {
        setState(() => _highlightedEventId = null);
      }
    });

    Future<bool> revealIfMounted() async {
      final ctx = _eventKeys[targetId]?.currentContext;
      if (ctx == null || !ctx.mounted) return false;
      await Scrollable.ensureVisible(
        ctx,
        alignment: 0.45,
        duration: const Duration(milliseconds: 260),
        curve: Curves.easeOut,
      );
      return true;
    }

    if (await revealIfMounted()) return;
    if (!_scroll.hasClients) return;

    final estimated = (index * 76.0).clamp(
      0.0,
      _scroll.position.maxScrollExtent,
    );
    _scroll.jumpTo(estimated);
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted) return;
    await revealIfMounted();
  }

  void _editLatestOwnMessage() {
    final timeline = _timeline;
    if (timeline == null) return;
    for (final event in timeline.events) {
      if (event.senderId == _client.userID &&
          event.type == EventTypes.Message &&
          event.messageType == MessageTypes.Text &&
          !event.redacted &&
          event.relationshipType == null) {
        _startEdit(event);
        return;
      }
    }
  }

  void _onForegroundChanged() {
    if (!mounted || !DetNotifications.appInForeground.value) return;
    unawaited(DetNotifications.cancelRoom(widget.room.id));
    _markRead();
  }

  void _markRead({bool force = false}) {
    if (force) {
      _markReadTimer?.cancel();
      _markReadTimer = null;
      unawaited(_markReadNow(force: true));
      return;
    }
    if (_markReadTimer?.isActive == true) return;
    _markReadTimer = Timer(const Duration(milliseconds: 350), () {
      _markReadTimer = null;
      if (mounted) unawaited(_markReadNow(force: false));
    });
  }

  Future<void> _markReadNow({required bool force}) async {
    if (_markingRead) return;
    // Never silently mark messages read while the window / browser tab / mobile
    // app is backgrounded or while the user is scrolled up reading old history.
    if (!force &&
        (_showScrollDown || !DetNotifications.appInForeground.value)) {
      return;
    }
    final timeline = _timeline;
    Event? latest;
    if (timeline != null) {
      for (final event in timeline.events) {
        if (event.status.isSent && !event.eventId.startsWith('~')) {
          latest = event;
          break;
        }
      }
    }
    latest ??= widget.room.lastEvent;
    if (latest == null ||
        !latest.status.isSent ||
        latest.eventId.startsWith('~')) {
      return;
    }

    final needsClear =
        widget.room.notificationCount > 0 || widget.room.markedUnread;
    if (_lastReceipt == latest.eventId) {
      if (!needsClear) return;
      final lastAt = _lastReceiptAt;
      if (!force &&
          lastAt != null &&
          DateTime.now().difference(lastAt) < const Duration(seconds: 3)) {
        return;
      }
    }

    _markingRead = true;
    final targetId = latest.eventId;
    final sendPublic = mounted
        ? (AppSettingsScope.maybeOf(context)?.sendPublicReceipts ?? true)
        : true;
    try {
      // Pass mRead as well as mFullyRead so the homeserver clears
      // unread_notifications.notification_count (m.fully_read alone does not).
      // When sendPublic is false, matrix SDK still sends m.read.private!
      await widget.room.setReadMarker(
        targetId,
        mRead: targetId,
        public: sendPublic,
      );
      if (widget.room.markedUnread) {
        await widget.room.markUnread(false);
      }
      _lastReceipt = targetId;
      _lastReceiptAt = DateTime.now();
      if (needsClear) {
        // Pull the cleared unread count immediately instead of waiting for the
        // next long-poll sync window.
        SlidingSyncController.syncOnce(widget.room.client).catchError((_) {});
      }
    } catch (_) {
      // Retry on the next sync tick if the request failed.
    } finally {
      _markingRead = false;
    }
  }

  static bool _hasThreadSummary(Event event) {
    final unsigned = event.unsigned;
    if (unsigned == null) return false;
    final relations = unsigned['m.relations'];
    if (relations is! Map) return false;
    final thread = relations['m.thread'];
    return thread is Map && thread.isNotEmpty;
  }

  Future<void> _probeThreads(Timeline timeline) async {
    final events = timeline.events
        .where(
          (event) =>
              event.type == EventTypes.Message &&
              event.relationshipType == null &&
              event.status.isSent &&
              event.eventId.startsWith(r'$') &&
              !_threadProbed.contains(event.eventId) &&
              _hasThreadSummary(event),
        )
        .take(15)
        .toList();
    if (events.isEmpty) return;
    for (final event in events) {
      _threadProbed.add(event.eventId);
    }
    for (var index = 0; index < events.length; index += 5) {
      final batch = events.skip(index).take(5);
      await Future.wait(
        batch.map(
          (event) => timeline
              .fetchAggregatedEvents(event.eventId, RelationshipTypes.thread)
              .catchError((_) {}),
        ),
      );
    }
    if (mounted) setState(() {});
  }

  void _onInputChanged(String text) {
    if (_editing == null) {
      RoomDrafts.instance.set(widget.room.id, text, userId: _client.userID);
    }
    final allowTyping =
        AppSettingsScope.maybeOf(context)?.sendTypingIndicators ?? true;
    if (!allowTyping || text.trim().isEmpty || !_client.isLogged()) {
      _stopTyping();
      return;
    }
    if (!_typingSent) {
      _typingSent = true;
      try {
        widget.room.setTyping(true, timeout: 15000).catchError((_) {});
      } catch (_) {}
    }
    _typingTimer?.cancel();
    _typingTimer = Timer(const Duration(seconds: 6), _stopTyping);
  }

  void _stopTyping() {
    _typingTimer?.cancel();
    _typingTimer = null;
    if (!_typingSent) return;
    _typingSent = false;
    if (!_client.isLogged()) return;
    try {
      widget.room.setTyping(false).catchError((_) {});
    } catch (_) {}
  }

  String? _typingText(BuildContext context) {
    final users = widget.room.typingUsers
        .where((user) => user.id != _client.userID)
        .toList();
    if (users.isEmpty) return null;
    if (users.length == 1) {
      return context.l10n.typingOne(users.first.calcDisplayname());
    }
    return context.l10n.typingMany(users.length);
  }

  Future<void> _loadHistory() async {
    final timeline = _timeline;
    if (timeline == null || _loadingHistory) return;
    setState(() {
      _loadingHistory = true;
      _historyError = null;
    });
    try {
      await timeline.requestHistory(historyCount: 30);
      if (mounted) {
        _probeThreads(timeline);
        _requestMissingSessionKeys(timeline);
      }
    } catch (error) {
      if (mounted) {
        setState(() => _historyError = error);
        DetToast.show(context, context.l10n.historyLoadFailed('$error'));
      }
    } finally {
      if (mounted) setState(() => _loadingHistory = false);
    }
  }

  void _updateAutocomplete() {
    final selection = _input.selection;
    final cursor = selection.isCollapsed ? selection.baseOffset : -1;
    final next = detectAutocompleteTrigger(_input.text, cursor);
    final changed =
        next?.kind != _autocompleteTrigger?.kind ||
        next?.query != _autocompleteTrigger?.query ||
        next?.start != _autocompleteTrigger?.start;
    if (!changed) return;
    setState(() {
      _autocompleteTrigger = next;
      _autocompleteIndex = 0;
      _autocompleteDismissed = false;
    });
  }

  void _applyAutocompleteItem(AutocompleteItem item) {
    final trigger = _autocompleteTrigger;
    if (trigger == null) return;
    _input.value = applyAutocomplete(_input.value, trigger, item.insertText);
    setState(() {
      _autocompleteTrigger = null;
      _autocompleteIndex = 0;
    });
    _focus.requestFocus();
  }

  Future<void> _togglePin(Event event) async {
    final current = List<EventId>.from(widget.room.pinnedEventIds);
    final wasPinned = current.contains(event.eventId);
    if (wasPinned) {
      current.remove(event.eventId);
    } else {
      current.add(event.eventId);
    }
    try {
      await widget.room.setPinnedEvents(current);
      if (!mounted) return;
      DetToast.show(
        context,
        wasPinned ? context.l10n.messageUnpinned : context.l10n.messagePinned,
      );
      setState(() {});
    } catch (error) {
      if (!mounted) return;
      DetToast.show(context, context.l10n.actionFailed('$error'));
    }
  }

  void _showPinnedMessagesSheet() {
    final pinnedIds = _activePinnedIds().reversed.toList();
    if (pinnedIds.isEmpty) return;
    final canPin = widget.room.canChangeStateEvent(EventTypes.RoomPinnedEvents);
    final timeline = _timeline;
    showAdaptiveSheet<void>(
      context: context,
      desktopMaxWidth: 480,
      builder: (sheet) {
        final palette = sheet.det;
        final textTheme = Theme.of(sheet).textTheme;
        final desktop = isDesktopUi(sheet);
        return SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(sheet).height * 0.65,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: EdgeInsets.fromLTRB(18, desktop ? 16 : 0, 18, 10),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          '${sheet.l10n.pinnedMessages} · ${pinnedIds.length}',
                          style: textTheme.titleMedium,
                        ),
                      ),
                      if (desktop)
                        IconButton(
                          tooltip: sheet.l10n.close,
                          onPressed: () => Navigator.pop(sheet),
                          icon: const Icon(Icons.close, size: 18),
                          visualDensity: VisualDensity.compact,
                        ),
                    ],
                  ),
                ),
                Divider(height: 1, color: palette.line),
                Flexible(
                  child: ListView.separated(
                    shrinkWrap: true,
                    padding: const EdgeInsets.fromLTRB(16, 10, 16, 20),
                    itemCount: pinnedIds.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (context, index) {
                      final eventId = pinnedIds[index];
                      Event? matched;
                      if (timeline != null) {
                        for (final candidate in timeline.events) {
                          if (candidate.eventId == eventId) {
                            matched = candidate;
                            break;
                          }
                        }
                      }
                      final sender = matched != null
                          ? eventSenderName(matched)
                          : eventId;
                      final body = matched != null
                          ? (matched.inReplyToEventId() != null
                                ? stripReplyFallback(
                                    matched.getDisplayEvent(timeline!).body,
                                  )
                                : matched.getDisplayEvent(timeline!).body)
                          : eventId;
                      return InkWell(
                        borderRadius: BorderRadius.circular(12),
                        onTap: () {
                          Navigator.pop(sheet);
                          _jumpToEvent(eventId);
                        },
                        child: Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: palette.inkSoft,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: palette.line),
                          ),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Icon(
                                Icons.push_pin_outlined,
                                size: 16,
                                color: palette.accent,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      sender,
                                      style: textTheme.labelSmall?.copyWith(
                                        color: palette.accent,
                                      ),
                                    ),
                                    const SizedBox(height: 3),
                                    Text(
                                      body,
                                      maxLines: 4,
                                      overflow: TextOverflow.ellipsis,
                                      style: textTheme.bodySmall?.copyWith(
                                        color: palette.text,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              if (canPin)
                                IconButton(
                                  tooltip: sheet.l10n.unpinMessage,
                                  icon: Icon(
                                    Icons.close,
                                    size: 17,
                                    color: palette.textDim,
                                  ),
                                  onPressed: () async {
                                    Navigator.pop(sheet);
                                    final next = List<EventId>.from(
                                      widget.room.pinnedEventIds,
                                    )..remove(eventId);
                                    try {
                                      await widget.room.setPinnedEvents(next);
                                      if (mounted) setState(() {});
                                    } catch (_) {}
                                  },
                                ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _send() async {
    final text = _input.text.trim();
    final attachments = List<PastedAttachment>.from(_pendingAttachments);
    if ((text.isEmpty && attachments.isEmpty) || _sending) return;

    final replyTo = _replyTo;
    final editing = _editing;
    final slash = editing == null && attachments.isEmpty
        ? parseSlashCommand(text)
        : null;
    _input.clear();
    _draftBeforeEdit = null;
    if (editing == null) {
      RoomDrafts.instance.clear(widget.room.id, userId: _client.userID);
    }
    setState(() {
      _sending = true;
      _replyTo = null;
      _editing = null;
      _unreadAnchorEventId = null;
      _pendingAttachments.clear();
      _autocompleteTrigger = null;
    });
    final failedAttachments = <PastedAttachment>[];
    var textSent = text.isEmpty;
    try {
      if (slash != null) {
        final outcome = await executeSlashCommand(
          room: widget.room,
          command: slash,
          l10n: context.l10n,
          replyTo: replyTo,
        );
        textSent = true;
        if (!mounted) return;
        if (outcome.message != null) {
          DetToast.show(context, outcome.message!);
        }
        if (outcome.leftRoom && !widget.embedded) {
          Navigator.of(context).pop();
        }
        return;
      }
      for (var i = 0; i < attachments.length; i++) {
        try {
          await sendPastedAttachment(
            widget.room,
            attachments[i],
            inReplyTo: (i == 0 && text.isEmpty) ? replyTo : null,
          );
        } catch (error) {
          failedAttachments.addAll(attachments.sublist(i));
          rethrow;
        }
      }
      if (text.isNotEmpty) {
        final body = unescapeSlash(text);
        if (editing != null) {
          await widget.room.sendTextEvent(
            body,
            editEventId: editing.eventId,
            parseCommands: false,
          );
        } else {
          await widget.room.sendTextEvent(
            body,
            inReplyTo: replyTo,
            parseCommands: false,
          );
        }
        textSent = true;
      }
      if (editing == null && mounted) {
        _scrollToBottom();
      }
    } catch (error) {
      if (!mounted) return;
      if (!textSent) _input.text = text;
      setState(() {
        if (!textSent) {
          _replyTo = replyTo;
          _editing = editing;
        }
        if (failedAttachments.isNotEmpty) {
          _pendingAttachments.insertAll(0, failedAttachments);
        }
      });
      final message = '$error'.replaceFirst('Exception: ', '');
      DetToast.show(context, context.l10n.sendFailed(message));
    } finally {
      _stopTyping();
      if (mounted) {
        setState(() => _sending = false);
        if (!_showInlineEmoji) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && !_showInlineEmoji) _focus.requestFocus();
          });
        }
      }
    }
  }

  Future<void> _createPoll() {
    return showCreatePollDialog(context: context, room: widget.room);
  }

  String _ownDisplayName() {
    final uid = _client.userID;
    if (uid == null) return '';
    return widget.room.unsafeGetUserFromMemoryOrFallback(uid).calcDisplayname();
  }

  Future<void> _startOrJoinCall({required bool audioOnly}) async {
    final existingGroup = DetVoip.instance.activeGroupCall;
    if (existingGroup != null && existingGroup.room.id == widget.room.id) {
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => GroupCallPage(session: existingGroup),
        ),
      );
      return;
    }
    final existing = DetVoip.instance.activeCall;
    if (existing != null && existing.room.id == widget.room.id) {
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => CallPage(session: existing)),
      );
      return;
    }
    ActiveMediaCoordinator.pauseActive();
    try {
      if (!widget.room.isDirectChat) {
        final groupCall = await DetVoip.instance.joinOrStartGroupCall(
          widget.room,
          video: !audioOnly,
        );
        if (!mounted) return;
        if (!DetVoip.instance.isGroupCallUiOpen) {
          await Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => GroupCallPage(session: groupCall),
            ),
          );
        }
        return;
      }
      final session = await DetVoip.instance.startCall(
        widget.room,
        video: !audioOnly,
      );
      if (!mounted) return;
      if (!DetVoip.instance.isCallUiOpen) {
        await Navigator.of(context).push(
          MaterialPageRoute<void>(builder: (_) => CallPage(session: session)),
        );
      }
    } on CallPermissionDeniedException {
      if (!mounted) return;
      DetToast.show(context, context.l10n.callPermissionDenied);
    } on CallAlreadyActiveException {
      if (!mounted) return;
      DetToast.show(context, context.l10n.callAlreadyActive);
    } catch (error) {
      if (!mounted) return;
      DetToast.show(context, context.l10n.callFailed('$error'));
    }
  }

  Future<void> _joinActiveCall(JitsiCallInfo call, {bool? audioOnly}) async {
    final url = buildJitsiConferenceUrl(
      call,
      displayName: _ownDisplayName(),
      audioOnly: audioOnly,
    );
    await launchUrl(url, mode: LaunchMode.externalApplication);
  }

  Future<void> _endActiveCall(JitsiCallInfo call) async {
    try {
      await endJitsiCall(widget.room, call);
      if (mounted) setState(() {});
    } catch (error) {
      if (!mounted) return;
      DetToast.show(context, context.l10n.actionFailed('$error'));
    }
  }

  Future<void> _startVoiceRecording({bool locked = true}) async {
    if (_sending || _recordingVoice || _pendingVoice != null) return;
    if (_showInlineEmoji) {
      setState(() => _showInlineEmoji = false);
    }
    ActiveMediaCoordinator.pauseActive();
    try {
      await _voiceRecorder.start();
      if (!mounted) return;
      if (!kIsWeb &&
          (defaultTargetPlatform == TargetPlatform.android ||
              defaultTargetPlatform == TargetPlatform.iOS)) {
        HapticFeedback.lightImpact();
      }
      _voiceTimer?.cancel();
      setState(() {
        _recordingVoice = true;
        _voiceLocked = locked;
        _voiceDragIntent = VoiceDragIntent.none;
        _voiceElapsedSec = 0;
      });
      _voiceTimer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() => _voiceElapsedSec++);
      });
    } on MicPermissionDeniedException {
      if (!mounted) return;
      DetToast.show(context, context.l10n.micPermissionDenied);
    } on VoiceRecorderUnavailableException {
      if (!mounted) return;
      DetToast.show(context, context.l10n.voiceRecorderUnavailable);
    } catch (error) {
      if (!mounted) return;
      DetToast.show(context, context.l10n.voiceRecordingFailed('$error'));
    }
  }

  void _updateVoiceDrag(Offset delta) {
    if (!_recordingVoice || _voiceLocked) return;
    final intent = classifyVoiceDrag(delta);
    if (intent == VoiceDragIntent.lock) {
      HapticFeedback.mediumImpact();
      setState(() {
        _voiceLocked = true;
        _voiceDragIntent = VoiceDragIntent.none;
      });
      return;
    }
    if (intent != _voiceDragIntent) {
      if (intent == VoiceDragIntent.cancel) {
        HapticFeedback.selectionClick();
      }
      setState(() => _voiceDragIntent = intent);
    }
  }

  void _endVoiceHold() {
    if (!_recordingVoice || _voiceLocked) return;
    if (_voiceDragIntent == VoiceDragIntent.cancel) {
      unawaited(_cancelVoiceRecording());
    } else {
      unawaited(_sendVoiceRecording());
    }
  }

  Future<void> _stopVoiceToPreview() async {
    if (!_recordingVoice) return;
    _voiceTimer?.cancel();
    _voiceTimer = null;
    setState(() {
      _recordingVoice = false;
      _voiceLocked = true;
      _voiceDragIntent = VoiceDragIntent.none;
      _voiceElapsedSec = 0;
    });
    try {
      final voice = await _voiceRecorder.stop();
      if (!mounted) return;
      if (voice != null) {
        setState(() => _pendingVoice = voice);
      }
    } catch (error) {
      if (!mounted) return;
      DetToast.show(context, context.l10n.voiceRecordingFailed('$error'));
    }
  }

  void _discardPendingVoice() {
    ActiveMediaCoordinator.pauseActive();
    setState(() => _pendingVoice = null);
  }

  Future<void> _sendPendingVoice() async {
    final voice = _pendingVoice;
    if (voice == null || _sending) return;
    ActiveMediaCoordinator.pauseActive();
    setState(() {
      _pendingVoice = null;
      _sending = true;
    });
    try {
      await sendVoiceMessage(widget.room, voice);
      if (mounted) _scrollToBottom();
    } catch (error) {
      if (!mounted) return;
      setState(() => _pendingVoice = voice);
      DetToast.show(context, context.l10n.voiceRecordingFailed('$error'));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _cancelVoiceRecording() async {
    _voiceTimer?.cancel();
    _voiceTimer = null;
    if (mounted) {
      setState(() {
        _recordingVoice = false;
        _voiceLocked = true;
        _voiceDragIntent = VoiceDragIntent.none;
        _voiceElapsedSec = 0;
      });
    }
    await _voiceRecorder.cancel();
  }

  Future<void> _sendVoiceRecording() async {
    if (!_recordingVoice) return;
    _voiceTimer?.cancel();
    _voiceTimer = null;
    setState(() {
      _recordingVoice = false;
      _voiceLocked = true;
      _voiceDragIntent = VoiceDragIntent.none;
      _voiceElapsedSec = 0;
      _sending = true;
    });
    try {
      final voice = await _voiceRecorder.stop();
      if (voice != null) {
        await sendVoiceMessage(widget.room, voice);
        if (mounted) _scrollToBottom();
      }
    } catch (error) {
      if (!mounted) return;
      DetToast.show(context, context.l10n.voiceRecordingFailed('$error'));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  void _applyMarkdownFormat(MarkdownFormatAction action) {
    final next = applyMarkdownFormat(_input.value, action);
    _input.value = next;
    _onInputChanged(next.text);
    _focus.requestFocus();
  }

  Future<void> _showComposeMenu([BuildContext? anchorContext]) async {
    final String? action;
    if (isDesktopUi(context)) {
      final palette = context.det;
      final l10n = context.l10n;
      PopupMenuItem<String> item(String value, IconData icon, String label) {
        return PopupMenuItem<String>(
          value: value,
          height: 36,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 17, color: palette.accent),
              const SizedBox(width: 10),
              Text(label),
            ],
          ),
        );
      }

      action = await showMenu<String>(
        context: context,
        position: menuPositionFromContext(anchorContext ?? context),
        popUpAnimationStyle: const AnimationStyle(
          duration: Duration(milliseconds: 100),
          reverseDuration: Duration(milliseconds: 75),
        ),
        items: [
          item('photos', Icons.photo_library_outlined, l10n.sendPhotos),
          item('attach', Icons.attach_file, l10n.sendFile),
          item('format', Icons.text_fields_rounded, l10n.formatToolbar),
          item('poll', Icons.poll_outlined, l10n.createPoll),
          item('location', Icons.location_on_outlined, l10n.shareLocation),
          const PopupMenuDivider(height: 8),
          item('voice_call', Icons.call_outlined, l10n.startVoiceCall),
          item('video_call', Icons.videocam_outlined, l10n.startVideoCall),
        ],
      );
    } else {
      _focus.unfocus();
      if (_showInlineEmoji) {
        setState(() => _showInlineEmoji = false);
      }
      action = await showModalBottomSheet<String>(
        context: context,
        backgroundColor: context.det.surface,
        showDragHandle: true,
        builder: (sheet) => SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: Icon(
                  Icons.photo_library_outlined,
                  color: context.det.accent,
                ),
                title: Text(sheet.l10n.sendPhotos),
                onTap: () => Navigator.pop(sheet, 'photos'),
              ),
              ListTile(
                leading: Icon(Icons.attach_file, color: context.det.accent),
                title: Text(sheet.l10n.sendFile),
                onTap: () => Navigator.pop(sheet, 'attach'),
              ),
              ListTile(
                leading: Icon(
                  Icons.text_fields_rounded,
                  color: context.det.accent,
                ),
                title: Text(sheet.l10n.formatToolbar),
                onTap: () => Navigator.pop(sheet, 'format'),
              ),
              ListTile(
                leading: Icon(Icons.poll_outlined, color: context.det.accent),
                title: Text(sheet.l10n.createPoll),
                onTap: () => Navigator.pop(sheet, 'poll'),
              ),
              ListTile(
                leading: Icon(
                  Icons.location_on_outlined,
                  color: context.det.accent,
                ),
                title: Text(sheet.l10n.shareLocation),
                onTap: () => Navigator.pop(sheet, 'location'),
              ),
              ListTile(
                leading: Icon(Icons.call_outlined, color: context.det.accent),
                title: Text(sheet.l10n.startVoiceCall),
                onTap: () => Navigator.pop(sheet, 'voice_call'),
              ),
              ListTile(
                leading: Icon(
                  Icons.videocam_outlined,
                  color: context.det.accent,
                ),
                title: Text(sheet.l10n.startVideoCall),
                onTap: () => Navigator.pop(sheet, 'video_call'),
              ),
              const SizedBox(height: 8),
            ],
          ),
        ),
      );
    }
    if (!mounted || action == null) return;
    switch (action) {
      case 'photos':
        await _pickImages();
      case 'attach':
        await _pickAttachment();
      case 'format':
        setState(() => _showFormatToolbar = !_showFormatToolbar);
        if (_showFormatToolbar) _focus.requestFocus();
      case 'poll':
        await _createPoll();
      case 'location':
        await _shareLocation();
      case 'voice_call':
        await _startOrJoinCall(audioOnly: true);
      case 'video_call':
        await _startOrJoinCall(audioOnly: false);
    }
  }

  Future<void> _shareLocation() async {
    final location = await showShareLocationDialog(context);
    if (!mounted || location == null) return;
    final body =
        location.description ??
        '${location.latitude.toStringAsFixed(5)}, '
            '${location.longitude.toStringAsFixed(5)}';
    try {
      if (location.liveDuration != null) {
        await LiveLocationController.instance.startSharing(
          widget.room,
          duration: location.liveDuration!,
          initialLatitude: location.latitude,
          initialLongitude: location.longitude,
          description: location.description,
        );
      } else {
        await widget.room.sendLocation(
          body,
          'geo:${location.latitude},${location.longitude}',
        );
      }
    } catch (error) {
      if (!mounted) return;
      DetToast.show(context, context.l10n.sendFailed('$error'));
    }
  }

  void _openThread(Event root) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) =>
            ThreadPage(room: widget.room, root: root, timeline: _timeline),
      ),
    );
  }

  void _startReply(Event event) {
    if (_editing != null) {
      _input.text = _draftBeforeEdit ?? '';
      _input.selection = TextSelection.collapsed(offset: _input.text.length);
      _draftBeforeEdit = null;
    }
    setState(() {
      _replyTo = event;
      _editing = null;
    });
    _focus.requestFocus();
  }

  void _startEdit(Event event) {
    final timeline = _timeline;
    final raw = timeline == null
        ? event.body
        : event.getDisplayEvent(timeline).body;
    final body = event.inReplyToEventId() != null
        ? stripReplyFallback(raw)
        : raw;
    if (_editing == null) {
      _draftBeforeEdit = _input.text;
    }
    setState(() {
      _editing = event;
      _replyTo = null;
    });
    _input.text = body;
    _input.selection = TextSelection.collapsed(offset: body.length);
    _focus.requestFocus();
  }

  void _cancelReply() {
    if (_editing != null) {
      final restored = _draftBeforeEdit ?? '';
      _draftBeforeEdit = null;
      _input.text = restored;
      _input.selection = TextSelection.collapsed(offset: restored.length);
    }
    setState(() {
      _replyTo = null;
      _editing = null;
    });
  }

  Future<void> _deleteEvent(Event event) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.l10n.deleteMessageTitle),
        content: Text(context.l10n.deleteMessageBody),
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
            child: Text(context.l10n.deleteMessage),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await widget.room.redactEvent(event.eventId);
    } catch (error) {
      if (!mounted) return;
      DetToast.show(context, context.l10n.actionFailed('$error'));
    }
  }

  Future<void> _copyEvent(Event event) async {
    final timeline = _timeline;
    final raw = timeline == null
        ? event.body
        : event.getDisplayEvent(timeline).body;
    final body = event.inReplyToEventId() != null
        ? stripReplyFallback(raw)
        : raw;
    await Clipboard.setData(ClipboardData(text: body));
    HapticFeedback.selectionClick();
    if (!mounted) return;
    DetToast.show(context, context.l10n.copied);
  }

  Future<void> _pickImages() async {
    if (_sending) return;
    if (_showInlineEmoji) {
      setState(() => _showInlineEmoji = false);
    }
    List<PickedPhoto> picked;
    try {
      picked = await pickPhotos();
    } catch (error) {
      if (mounted) {
        DetToast.show(context, context.l10n.uploadFailed('$error'));
      }
      return;
    }
    if (picked.isEmpty || !mounted) return;

    final replyTo = _replyTo;
    setState(() {
      _sending = true;
      _replyTo = null;
    });
    try {
      for (var i = 0; i < picked.length; i++) {
        final photo = picked[i];
        await sendOriginalAttachment(
          widget.room,
          bytes: photo.bytes,
          name: photo.name,
          mimeType: photo.mimeType,
          inReplyTo: i == 0 ? replyTo : null,
        );
      }
      if (mounted) _scrollToBottom();
    } catch (error) {
      if (mounted) {
        setState(() => _replyTo ??= replyTo);
        DetToast.show(context, context.l10n.uploadFailed('$error'));
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _pickAttachment() async {
    if (_sending) return;
    if (_showInlineEmoji) {
      setState(() => _showInlineEmoji = false);
    }
    List<XFile> picked;
    try {
      picked = await openFiles();
    } catch (error) {
      if (mounted) {
        DetToast.show(context, context.l10n.uploadFailed('$error'));
      }
      return;
    }
    if (picked.isEmpty || !mounted) return;

    final replyTo = _replyTo;
    setState(() {
      _sending = true;
      _replyTo = null;
    });
    try {
      var replied = false;
      for (final item in picked) {
        final bytes = await item.readAsBytes();
        if (bytes.isEmpty) continue;
        await sendOriginalAttachment(
          widget.room,
          bytes: bytes,
          name: item.name,
          mimeType: item.mimeType,
          inReplyTo: replied ? null : replyTo,
        );
        replied = true;
      }
      if (replied && mounted) _scrollToBottom();
    } catch (error) {
      if (mounted) {
        setState(() => _replyTo ??= replyTo);
        DetToast.show(context, context.l10n.uploadFailed('$error'));
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Widget? _composerBanner(BuildContext context) {
    final editing = _editing;
    if (editing != null) {
      final timeline = _timeline;
      final raw = timeline == null
          ? editing.body
          : editing.getDisplayEvent(timeline).body;
      final body = editing.inReplyToEventId() != null
          ? stripReplyFallback(raw)
          : raw;
      return _ComposerBanner(
        title: context.l10n.editMessage,
        body: body,
        onClose: _cancelReply,
      );
    }
    final reply = _replyTo;
    if (reply != null) {
      final timeline = _timeline;
      final displayReply = timeline == null
          ? reply
          : reply.getDisplayEvent(timeline);
      final replyBody = switch (displayReply.messageType) {
        MessageTypes.Image => context.l10n.image,
        MessageTypes.Sticker => context.l10n.sticker,
        MessageTypes.Video => context.l10n.video,
        MessageTypes.Audio => context.l10n.audio,
        MessageTypes.File => '${context.l10n.file}: ${displayReply.body}',
        MessageTypes.Location => context.l10n.location,
        _ =>
          (displayReply.inReplyToEventId() != null
                  ? stripReplyFallback(displayReply.body)
                  : displayReply.body)
              .replaceAll(RegExp(r'\|\|[^|\n]+\|\|'), '•••'),
      };
      return _ComposerBanner(
        title: '${context.l10n.reply} ${eventSenderName(reply)}',
        body: replyBody,
        leading:
            displayReply.messageType == MessageTypes.Image &&
                !displayReply.isUnableToDecrypt
            ? ReplyImageThumb(event: displayReply, size: 32)
            : null,
        onClose: _cancelReply,
      );
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final room = widget.room;
    final palette = context.det;
    final textTheme = Theme.of(context).textTheme;
    final settings = AppSettingsScope.maybeOf(context);
    final layout = settings?.chatLayout ?? ChatLayout.bubble;
    final hideMembership = settings?.hideMembershipEvents ?? false;
    final canInlineMembers = MediaQuery.sizeOf(context).width >= 1100;
    final bannerDismissed =
        _missingKeysBannerDismissedLocal ||
        (settings?.isMissingKeysBannerDismissed(_missingKeysDeviceKey) ??
            false);
    final needsKeys =
        !bannerDismissed &&
        !_cryptoConnected &&
        room.encrypted &&
        (_timeline?.events.any((event) => event.isUnableToDecrypt) ?? false);
    final activePinnedIds = _activePinnedIds();
    final topic = room.topic.trim();
    final subtitle = topic.isNotEmpty
        ? topic
        : room.encrypted
        ? context.l10n.encrypted
        : room.isDirectChat
        ? context.l10n.directChat
        : context.l10n.groupChat;

    final screenWidth = MediaQuery.sizeOf(context).width;
    final narrowMobile = screenWidth < 520;
    final actionStyle = narrowMobile
        ? IconButton.styleFrom(
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            minimumSize: const Size(38, 38),
            fixedSize: const Size(38, 38),
            padding: EdgeInsets.zero,
          )
        : null;

    final selectedEvents = _selectionMode
        ? _selectedChronologicalEvents()
        : const <Event>[];
    final canBatchCopy = selectedEvents.any((e) => !e.isUnableToDecrypt);
    final canBatchForward = selectedEvents.any((e) => !e.isUnableToDecrypt);
    final canBatchDelete = selectedEvents.any(_canDeleteEvent);

    return PopScope(
      canPop:
          !_selectionMode &&
          !_recordingVoice &&
          _pendingVoice == null &&
          !_showInlineEmoji,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_recordingVoice) {
          unawaited(_cancelVoiceRecording());
        } else if (_pendingVoice != null) {
          _discardPendingVoice();
        } else if (_showInlineEmoji) {
          setState(() => _showInlineEmoji = false);
        } else if (_selectionMode) {
          _clearSelection();
        }
      },
      child: Scaffold(
        backgroundColor: palette.ink,
        appBar: _selectionMode
            ? AppBar(
                toolbarHeight: 57,
                backgroundColor: palette.surface,
                surfaceTintColor: Colors.transparent,
                leading: IconButton(
                  onPressed: _clearSelection,
                  tooltip: context.l10n.close,
                  icon: const Icon(Icons.close, size: 20),
                ),
                title: Text(
                  context.l10n.selectedCount(_selectedEvents.length),
                  style: textTheme.titleMedium,
                ),
                bottom: PreferredSize(
                  preferredSize: const Size.fromHeight(1),
                  child: Divider(height: 1, color: palette.line),
                ),
                actions: [
                  if (canBatchCopy)
                    IconButton(
                      onPressed: _copySelectedEvents,
                      tooltip: context.l10n.copyMessage,
                      icon: const Icon(Icons.copy, size: 20),
                      color: palette.text,
                    ),
                  if (canBatchForward)
                    IconButton(
                      onPressed: _forwardSelectedEvents,
                      tooltip: context.l10n.forwardMessage,
                      icon: const Icon(Icons.shortcut_rounded, size: 20),
                      color: palette.accent,
                    ),
                  if (canBatchDelete)
                    IconButton(
                      onPressed: _deleteSelectedEvents,
                      tooltip: context.l10n.deleteMessage,
                      icon: const Icon(Icons.delete_outline, size: 20),
                      color: palette.danger,
                    ),
                  const SizedBox(width: 6),
                ],
              )
            : AppBar(
                toolbarHeight: 57,
                backgroundColor: palette.ink,
                surfaceTintColor: Colors.transparent,
                automaticallyImplyLeading: !widget.embedded,
                leadingWidth: !widget.embedded && narrowMobile ? 44 : null,
                titleSpacing: widget.embedded ? 16 : (narrowMobile ? 0 : 4),
                bottom: PreferredSize(
                  preferredSize: const Size.fromHeight(1),
                  child: Divider(height: 1, color: palette.line),
                ),
                actions: [
                  IconButton(
                    onPressed: _openRoomSearch,
                    tooltip: context.l10n.search,
                    style: actionStyle,
                    icon: const Icon(Icons.search, size: 20),
                    color: palette.textDim,
                  ),
                  PopupMenuButton<bool>(
                    tooltip: context.l10n.callMenu,
                    style: actionStyle,
                    padding: narrowMobile
                        ? EdgeInsets.zero
                        : const EdgeInsets.all(8),
                    icon: Icon(
                      Icons.call_outlined,
                      size: 20,
                      color:
                          (DetVoip.instance.activeCall?.room.id == room.id ||
                              findActiveJitsiCall(room) != null)
                          ? palette.accent
                          : palette.textDim,
                    ),
                    onSelected: (audioOnly) =>
                        _startOrJoinCall(audioOnly: audioOnly),
                    itemBuilder: (context) => [
                      PopupMenuItem(
                        value: true,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.call_outlined,
                              size: 17,
                              color: palette.accent,
                            ),
                            const SizedBox(width: 10),
                            Text(context.l10n.startVoiceCall),
                          ],
                        ),
                      ),
                      PopupMenuItem(
                        value: false,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.videocam_outlined,
                              size: 17,
                              color: palette.accent,
                            ),
                            const SizedBox(width: 10),
                            Text(context.l10n.startVideoCall),
                          ],
                        ),
                      ),
                    ],
                  ),
                  if (!narrowMobile)
                    IconButton(
                      onPressed: () {
                        _focus.unfocus();
                        Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => RoomMediaPage(room: room),
                          ),
                        );
                      },
                      tooltip: context.l10n.mediaGallery,
                      icon: const Icon(Icons.perm_media_outlined, size: 19),
                      color: palette.textDim,
                    ),
                  IconButton(
                    onPressed: () {
                      if (canInlineMembers) {
                        setState(
                          () => _showMembersDrawer = !_showMembersDrawer,
                        );
                      } else {
                        _focus.unfocus();
                        showAdaptiveSheet<void>(
                          context: context,
                          backgroundColor: palette.sidebar,
                          desktopMaxWidth: 380,
                          showDragHandle: true,
                          builder: (sheet) => SizedBox(
                            height: MediaQuery.sizeOf(sheet).height * 0.72,
                            child: MembersDrawer(
                              room: room,
                              onClose: () => Navigator.pop(sheet),
                            ),
                          ),
                        );
                      }
                    },
                    tooltip: context.l10n.membersDrawer,
                    style: actionStyle,
                    icon: Icon(
                      canInlineMembers && _showMembersDrawer
                          ? Icons.people
                          : Icons.people_outline,
                      size: 20,
                    ),
                    color: canInlineMembers && _showMembersDrawer
                        ? palette.accent
                        : palette.textDim,
                  ),
                  IconButton(
                    onPressed: () {
                      _focus.unfocus();
                      Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => RoomInfoPage(room: room),
                        ),
                      );
                    },
                    tooltip: context.l10n.roomInfo,
                    style: actionStyle,
                    icon: const Icon(Icons.info_outline, size: 20),
                    color: palette.textDim,
                  ),
                  SizedBox(width: narrowMobile ? 4 : 6),
                ],
                title: InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: () {
                    _focus.unfocus();
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => RoomInfoPage(room: room),
                      ),
                    );
                  },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      vertical: 4,
                      horizontal: 2,
                    ),
                    child: Row(
                      children: [
                        RoomAvatar(room: room, size: 34, radius: 10),
                        const SizedBox(width: 11),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Row(
                                children: [
                                  if (room.encrypted) ...[
                                    Icon(
                                      Icons.lock_outline,
                                      size: 13,
                                      color: palette.accent,
                                    ),
                                    const SizedBox(width: 5),
                                  ],
                                  Expanded(
                                    child: Text(
                                      roomName(room),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: textTheme.titleMedium,
                                    ),
                                  ),
                                ],
                              ),
                              Text(
                                subtitle,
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
              ),
        body: Row(
          children: [
            Expanded(
              child: Column(
                children: [
                  const ActiveNativeCallBar(),
                  ActiveGroupCallBar(
                    onTap: () {
                      final active = DetVoip.instance.activeGroupCall;
                      if (active == null) return;
                      Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => GroupCallPage(session: active),
                        ),
                      );
                    },
                  ),
                  ListenableBuilder(
                    listenable: DetVoip.instance,
                    builder: (context, _) {
                      final count = DetVoip.instance
                          .activeGroupCallParticipantCount(room);
                      final alreadyIn =
                          DetVoip.instance.activeGroupCall?.room.id == room.id;
                      if (count <= 0 || alreadyIn) {
                        return const SizedBox.shrink();
                      }
                      return Container(
                        padding: const EdgeInsets.fromLTRB(16, 8, 10, 8),
                        decoration: BoxDecoration(
                          color: palette.accent.withValues(alpha: 0.10),
                          border: Border(
                            bottom: BorderSide(
                              color: palette.accent.withValues(alpha: 0.3),
                            ),
                          ),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              Icons.groups_rounded,
                              size: 18,
                              color: palette.accent,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                context.l10n.groupCallActiveBanner(count),
                                style: textTheme.bodySmall,
                              ),
                            ),
                            FilledButton(
                              onPressed: () =>
                                  _startOrJoinCall(audioOnly: true),
                              style: FilledButton.styleFrom(
                                minimumSize: const Size(0, 30),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                ),
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ),
                              child: Text(context.l10n.groupCallJoin),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                  ListenableBuilder(
                    listenable: LiveLocationController.instance,
                    builder: (context, _) {
                      if (!LiveLocationController.instance.isSharingIn(
                        room.id,
                      )) {
                        return const SizedBox.shrink();
                      }
                      final mins = LiveLocationController.instance
                          .remainingMinutes(room.id);
                      return Container(
                        padding: const EdgeInsets.fromLTRB(16, 8, 10, 8),
                        decoration: BoxDecoration(
                          color: palette.accent.withValues(alpha: 0.10),
                          border: Border(
                            bottom: BorderSide(
                              color: palette.accent.withValues(alpha: 0.3),
                            ),
                          ),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              Icons.my_location_rounded,
                              size: 16,
                              color: palette.accent,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                context.l10n.liveLocationSharingBanner(mins),
                                style: textTheme.bodySmall,
                              ),
                            ),
                            TextButton(
                              onPressed: () => LiveLocationController.instance
                                  .stopSharing(room),
                              style: TextButton.styleFrom(
                                foregroundColor: palette.danger,
                                minimumSize: const Size(0, 28),
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ),
                              child: Text(context.l10n.liveLocationStop),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                  if (!widget.embedded) ConnectionStatusBanner(client: _client),
                  if (room
                          .getState(EventTypes.RoomTombstone)
                          ?.content['replacement_room']
                      case final String replacement)
                    Container(
                      padding: const EdgeInsets.fromLTRB(16, 8, 10, 8),
                      decoration: BoxDecoration(
                        color: palette.surface,
                        border: Border(bottom: BorderSide(color: palette.line)),
                      ),
                      child: Row(
                        children: [
                          Icon(Icons.upgrade, size: 16, color: palette.accent),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              context.l10n.roomUpgraded,
                              style: textTheme.bodySmall,
                            ),
                          ),
                          TextButton(
                            onPressed: () =>
                                DetNotifications.onOpenRoom?.call(replacement),
                            child: Text(context.l10n.roomUpgradeOpen),
                          ),
                        ],
                      ),
                    ),
                  if (findActiveJitsiCall(room) case final activeCall?)
                    Container(
                      padding: const EdgeInsets.fromLTRB(16, 8, 10, 8),
                      decoration: BoxDecoration(
                        color: palette.accent.withValues(alpha: 0.10),
                        border: Border(
                          bottom: BorderSide(
                            color: palette.accent.withValues(alpha: 0.3),
                          ),
                        ),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            activeCall.audioOnly ? Icons.call : Icons.videocam,
                            size: 16,
                            color: palette.accent,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              context.l10n.activeCallBanner,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: textTheme.labelSmall?.copyWith(
                                color: palette.text,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          FilledButton(
                            onPressed: () => _joinActiveCall(activeCall),
                            style: FilledButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                              ),
                            ),
                            child: Text(context.l10n.joinCall),
                          ),
                          if (room.canChangeStateEvent(kMatrixWidgetEventType))
                            IconButton(
                              tooltip: context.l10n.endCall,
                              onPressed: () => _endActiveCall(activeCall),
                              icon: Icon(
                                Icons.call_end,
                                size: 18,
                                color: palette.danger,
                              ),
                              visualDensity: VisualDensity.compact,
                            ),
                        ],
                      ),
                    ),
                  if (activePinnedIds.isNotEmpty)
                    InkWell(
                      onTap: _showPinnedMessagesSheet,
                      child: Container(
                        padding: const EdgeInsets.fromLTRB(16, 8, 12, 8),
                        decoration: BoxDecoration(
                          color: palette.surface,
                          border: Border(
                            bottom: BorderSide(color: palette.line),
                          ),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              Icons.push_pin_outlined,
                              size: 15,
                              color: palette.accent,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                context.l10n.pinnedCount(
                                  activePinnedIds.length,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: textTheme.labelSmall?.copyWith(
                                  color: palette.text,
                                ),
                              ),
                            ),
                            Icon(
                              Icons.chevron_right,
                              size: 17,
                              color: palette.textDim,
                            ),
                          ],
                        ),
                      ),
                    ),
                  if (needsKeys)
                    Container(
                      padding: EdgeInsets.fromLTRB(
                        narrowMobile ? 14 : 16,
                        narrowMobile ? 8 : 10,
                        narrowMobile ? 8 : 10,
                        8,
                      ),
                      decoration: BoxDecoration(
                        color: palette.danger.withValues(alpha: 0.08),
                        border: Border(
                          bottom: BorderSide(
                            color: palette.danger.withValues(alpha: 0.25),
                          ),
                        ),
                      ),
                      child: MediaQuery.sizeOf(context).width >= 720
                          ? Row(
                              children: [
                                Icon(
                                  Icons.lock_outline,
                                  size: 17,
                                  color: palette.danger,
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        context.l10n.encryptedNoKeysTitle,
                                        style: textTheme.labelLarge,
                                      ),
                                      Text(
                                        context.l10n.encryptedNoKeysBody,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: textTheme.labelSmall,
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 12),
                                OutlinedButton(
                                  onPressed: () async {
                                    await Navigator.of(context).push(
                                      MaterialPageRoute<void>(
                                        builder: (_) =>
                                            SecurityPage(client: _client),
                                      ),
                                    );
                                    await _refreshCryptoState();
                                  },
                                  style: OutlinedButton.styleFrom(
                                    minimumSize: const Size(0, 34),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 6,
                                    ),
                                  ),
                                  child: Text(context.l10n.openSecurity),
                                ),
                                const SizedBox(width: 4),
                                Tooltip(
                                  message: context.l10n.close,
                                  child: InkWell(
                                    key: const ValueKey(
                                      'dismiss_missing_keys_banner',
                                    ),
                                    borderRadius: BorderRadius.circular(14),
                                    onTap: _dismissMissingKeysBanner,
                                    child: Padding(
                                      padding: const EdgeInsets.all(5),
                                      child: Icon(
                                        Icons.close,
                                        size: 16,
                                        color: palette.textDim,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            )
                          : Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Padding(
                                  padding: const EdgeInsets.only(top: 2),
                                  child: Icon(
                                    Icons.lock_outline,
                                    size: 18,
                                    color: palette.danger,
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          Expanded(
                                            child: Text(
                                              context.l10n.encryptedNoKeysTitle,
                                              style: textTheme.labelLarge,
                                            ),
                                          ),
                                          Tooltip(
                                            message: context.l10n.close,
                                            child: InkWell(
                                              key: const ValueKey(
                                                'dismiss_missing_keys_banner',
                                              ),
                                              borderRadius:
                                                  BorderRadius.circular(14),
                                              onTap: _dismissMissingKeysBanner,
                                              child: Padding(
                                                padding: const EdgeInsets.all(
                                                  4,
                                                ),
                                                child: Icon(
                                                  Icons.close,
                                                  size: 16,
                                                  color: palette.textDim,
                                                ),
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        context.l10n.encryptedNoKeysBody,
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: textTheme.labelSmall,
                                      ),
                                      const SizedBox(height: 6),
                                      OutlinedButton(
                                        onPressed: () async {
                                          await Navigator.of(context).push(
                                            MaterialPageRoute<void>(
                                              builder: (_) =>
                                                  SecurityPage(client: _client),
                                            ),
                                          );
                                          await _refreshCryptoState();
                                        },
                                        style: OutlinedButton.styleFrom(
                                          minimumSize: const Size(0, 30),
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 10,
                                          ),
                                          tapTargetSize:
                                              MaterialTapTargetSize.shrinkWrap,
                                        ),
                                        child: Text(context.l10n.openSecurity),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                    ),
                  Expanded(
                    child: Builder(
                      builder: (context) {
                        final trigger = _autocompleteDismissed
                            ? null
                            : _autocompleteTrigger;
                        final suggestions = trigger == null
                            ? const <AutocompleteItem>[]
                            : buildAutocompleteItems(
                                trigger: trigger,
                                room: room,
                                packs: _packs,
                                catalog: _emojiCatalog,
                                palette: palette,
                              );
                        final clampedIndex = suggestions.isEmpty
                            ? 0
                            : _autocompleteIndex.clamp(
                                0,
                                suggestions.length - 1,
                              );
                        final inlineEmojiOpen =
                            _showInlineEmoji &&
                            MediaQuery.sizeOf(context).width < 700;
                        final viewInsetsBottom = MediaQuery.viewInsetsOf(
                          context,
                        ).bottom;
                        final availHeight =
                            MediaQuery.sizeOf(context).height -
                            viewInsetsBottom;
                        final inlineEmojiHeight = viewInsetsBottom > 80
                            ? (availHeight * 0.36).clamp(168.0, 220.0)
                            : (availHeight * 0.40).clamp(240.0, 310.0);
                        return Column(
                          children: [
                            Expanded(
                              child: Stack(
                                children: [
                                  _buildTimeline(
                                    layout,
                                    hideMembership: hideMembership,
                                  ),
                                  if (_showScrollDown)
                                    Positioned(
                                      right: 16,
                                      bottom: 12,
                                      child: Stack(
                                        clipBehavior: Clip.none,
                                        alignment: Alignment.topCenter,
                                        children: [
                                          Tooltip(
                                            message:
                                                context.l10n.scrollToBottom,
                                            child: Material(
                                              color: palette.surface,
                                              elevation: 4,
                                              shape: CircleBorder(
                                                side: BorderSide(
                                                  color: palette.line,
                                                ),
                                              ),
                                              child: InkWell(
                                                onTap: _scrollToBottom,
                                                customBorder:
                                                    const CircleBorder(),
                                                child: SizedBox(
                                                  width: 38,
                                                  height: 38,
                                                  child: Icon(
                                                    Icons.arrow_downward,
                                                    size: 18,
                                                    color: palette.text,
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ),
                                          if (room.notificationCount > 0)
                                            Positioned(
                                              top: -10,
                                              child: IgnorePointer(
                                                child: Container(
                                                  padding:
                                                      const EdgeInsets.symmetric(
                                                        horizontal: 6,
                                                        vertical: 1.5,
                                                      ),
                                                  decoration: BoxDecoration(
                                                    color:
                                                        room.highlightCount > 0
                                                        ? palette.danger
                                                        : palette.accent,
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                          10,
                                                        ),
                                                  ),
                                                  child: Text(
                                                    room.notificationCount > 99
                                                        ? '99+'
                                                        : '${room.notificationCount}',
                                                    style: TextStyle(
                                                      fontSize: 10,
                                                      fontWeight:
                                                          FontWeight.w700,
                                                      color:
                                                          room.highlightCount >
                                                              0
                                                          ? Colors.white
                                                          : palette.accentInk,
                                                    ),
                                                  ),
                                                ),
                                              ),
                                            ),
                                        ],
                                      ),
                                    ),
                                  if (suggestions.isNotEmpty)
                                    Positioned(
                                      left: 12,
                                      right: 12,
                                      bottom: 8,
                                      child: ComposerAutocompleteBar(
                                        items: suggestions,
                                        selectedIndex: clampedIndex,
                                        onSelect: _applyAutocompleteItem,
                                        onHover: (index) {
                                          setState(
                                            () => _autocompleteIndex = index,
                                          );
                                        },
                                      ),
                                    ),
                                ],
                              ),
                            ),
                            if (_timeline != null)
                              Builder(
                                builder: (context) {
                                  final queue = summarizeSendQueue(
                                    _timeline!.events,
                                  );
                                  if (!queue.hasItems) {
                                    return const SizedBox.shrink();
                                  }
                                  return SendQueueBanner(
                                    summary: queue,
                                    retrying: _retryingSendQueue,
                                    onRetryAll: () =>
                                        _retryFailedQueue(queue.failed),
                                    onDiscardAll: () =>
                                        _discardFailedQueue(queue.failed),
                                  );
                                },
                              ),
                            _Composer(
                              controller: _input,
                              focusNode: _focus,
                              enabled: !_sending,
                              editing: _editing != null,
                              emojiOpen: inlineEmojiOpen,
                              formatToolbarOpen: _showFormatToolbar,
                              onToggleFormatToolbar: () {
                                setState(
                                  () =>
                                      _showFormatToolbar = !_showFormatToolbar,
                                );
                                if (_showFormatToolbar) _focus.requestFocus();
                              },
                              onFormatAction: _applyMarkdownFormat,
                              onSend: _send,
                              onEmoji: _openEmojiPicker,
                              onAttach: _pickAttachment,
                              onPhotos: _pickImages,
                              onMore: _showComposeMenu,
                              onPaste: () =>
                                  _pasteFromClipboard(fallbackToText: true),
                              recordingVoice: _recordingVoice,
                              voiceLocked: _voiceLocked,
                              voiceDragIntent: _voiceDragIntent,
                              pendingVoice: _pendingVoice,
                              voiceElapsedSec: _voiceElapsedSec,
                              onStartVoice: () =>
                                  _startVoiceRecording(locked: true),
                              onHoldVoiceStart: () =>
                                  _startVoiceRecording(locked: false),
                              onHoldVoiceMove: _updateVoiceDrag,
                              onHoldVoiceEnd: _endVoiceHold,
                              onStopVoiceToPreview: _stopVoiceToPreview,
                              onDiscardPendingVoice: _discardPendingVoice,
                              onSendPendingVoice: _sendPendingVoice,
                              onCancelVoice: _cancelVoiceRecording,
                              onSendVoice: _sendVoiceRecording,
                              emojiBoard: _emojiBoard,
                              banner: _composerBanner(context),
                              pendingAttachments: _pendingAttachments,
                              onRemoveAttachment: (index) {
                                setState(
                                  () => _pendingAttachments.removeAt(index),
                                );
                              },
                              onClearAttachments: () {
                                setState(() => _pendingAttachments.clear());
                              },
                              autocompleteItems: suggestions,
                              autocompleteIndex: clampedIndex,
                              onAutocompleteMove: (delta) {
                                if (suggestions.isEmpty) return;
                                setState(() {
                                  _autocompleteIndex =
                                      (clampedIndex + delta) %
                                      suggestions.length;
                                  if (_autocompleteIndex < 0) {
                                    _autocompleteIndex += suggestions.length;
                                  }
                                });
                              },
                              onAutocompleteSelect: _applyAutocompleteItem,
                              onAutocompleteDismiss: () {
                                setState(() => _autocompleteDismissed = true);
                              },
                              onCancelBanner:
                                  (_replyTo != null || _editing != null)
                                  ? _cancelReply
                                  : null,
                              onEditLast: _editLatestOwnMessage,
                              typing: _typingText(context),
                              onChanged: _onInputChanged,
                            ),
                            if (inlineEmojiOpen)
                              Container(
                                key: const ValueKey('inline_emoji_panel'),
                                decoration: BoxDecoration(
                                  color: palette.surface,
                                  border: Border(
                                    top: BorderSide(color: palette.line),
                                  ),
                                ),
                                child: SafeArea(
                                  top: false,
                                  child: EmojiBoard(
                                    room: widget.room,
                                    height: inlineEmojiHeight,
                                    closeOnText: false,
                                    onText: (text) {
                                      _insertText(text);
                                      _onInputChanged(_input.text);
                                    },
                                    onBackspace: _backspaceInput,
                                    onSticker: (sticker) async {
                                      if (mounted) {
                                        setState(
                                          () => _showInlineEmoji = false,
                                        );
                                      }
                                      await _sendSticker(sticker);
                                    },
                                    onPacksChanged: (packs) {
                                      if (mounted) {
                                        setState(() => _packs = packs);
                                      }
                                    },
                                    onDismiss: () {
                                      if (mounted) {
                                        setState(
                                          () => _showInlineEmoji = false,
                                        );
                                      }
                                    },
                                  ),
                                ),
                              ),
                          ],
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
            if (canInlineMembers && _showMembersDrawer) ...[
              VerticalDivider(width: 1, color: palette.line),
              SizedBox(
                width: 248,
                child: MembersDrawer(
                  room: room,
                  onClose: () => setState(() => _showMembersDrawer = false),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  static bool _isSameDay(DateTime a, DateTime b) {
    final la = a.toLocal();
    final lb = b.toLocal();
    return la.year == lb.year && la.month == lb.month && la.day == lb.day;
  }

  static bool _isHiddenEvent(Event event) {
    return event.type == EventTypes.Reaction ||
        event.type == EventTypes.Redaction ||
        event.type == EventTypes.RoomPowerLevels ||
        event.type == EventTypes.RoomJoinRules ||
        event.type == EventTypes.HistoryVisibility ||
        event.type == EventTypes.GuestAccess ||
        event.type == EventTypes.RoomCanonicalAlias ||
        event.type == EventTypes.RoomPinnedEvents ||
        event.type == EventTypes.SpaceChild ||
        event.type == EventTypes.SpaceParent ||
        event.type == 'im.ponies.room_emotes' ||
        event.type == 'im.vector.modular.widgets' ||
        event.type == 'm.widget' ||
        event.type == PollEventContent.responseType ||
        event.type == PollEventContent.endType ||
        event.type == EventTypes.CallCandidates ||
        event.type == EventTypes.CallAnswer ||
        event.type == EventTypes.CallSelectAnswer ||
        event.type == EventTypes.CallNegotiate ||
        event.type == EventTypes.CallSDPStreamMetadataChanged ||
        event.type == EventTypes.CallAssertedIdentity ||
        event.type == EventTypes.GroupCallMember ||
        event.type == 'org.matrix.msc3401.call.member' ||
        event.type == 'm.call.member' ||
        event.type == kBeaconInfoEventType ||
        event.type == EventTypes.KeyVerificationReady ||
        event.type == EventTypes.KeyVerificationStart ||
        event.type == EventTypes.KeyVerificationAccept ||
        event.type == 'm.key.verification.key' ||
        event.type == 'm.key.verification.mac' ||
        event.type == EventTypes.KeyVerificationDone ||
        event.type == EventTypes.KeyVerificationCancel ||
        event.relationshipType == RelationshipTypes.edit ||
        event.relationshipType == RelationshipTypes.thread;
  }

  Widget _buildTimeline(ChatLayout layout, {required bool hideMembership}) {
    if (_error != null) {
      return _CenteredMessage(
        title: context.l10n.loadMessagesFailed,
        detail: '$_error',
        action: TextButton(
          onPressed: _loadTimeline,
          child: Text(context.l10n.retry),
        ),
      );
    }

    final timeline = _timeline;
    if (timeline == null) {
      return const Center(
        child: SizedBox(
          width: 20,
          height: 20,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
      );
    }

    final resolved = _resolveVisibleAndGallery(
      timeline,
      hideMembership: hideMembership,
    );
    final visibleEvents = resolved.visible;
    if (visibleEvents.isEmpty) {
      if (_loadingHistory ||
          _autoLoadingHistory ||
          timeline.isRequestingHistory) {
        return Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
              const SizedBox(height: 12),
              Text(
                context.l10n.loadingHistory,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
        );
      }
      if (_historyError != null) {
        return _CenteredMessage(
          title: context.l10n.loadMessagesFailed,
          detail: '$_historyError',
          action: FilledButton.tonal(
            onPressed: _loadHistory,
            child: Text(context.l10n.retry),
          ),
        );
      }
      if (timeline.canRequestHistory) {
        return _CenteredMessage(
          title: context.l10n.noMessages,
          detail: context.l10n.saySomething,
          action: TextButton(
            onPressed: _loadHistory,
            child: Text(context.l10n.loadHistory),
          ),
        );
      }
      return _CenteredMessage(
        title: context.l10n.noMessages,
        detail: context.l10n.saySomething,
      );
    }

    final width = MediaQuery.sizeOf(context).width;
    final maxBubbleWidth = math.min(width * 0.72, 620.0);
    final locale = Localizations.localeOf(context).toString();

    final unreadStartId = firstUnreadEventId(
      visibleEvents,
      _unreadAnchorEventId,
      myUserId: _client.userID,
    );
    final galleryImages = resolved.gallery;

    return NotificationListener<UserScrollNotification>(
      onNotification: (notification) {
        if (_showInlineEmoji &&
            notification.direction != ScrollDirection.idle) {
          setState(() => _showInlineEmoji = false);
        }
        return false;
      },
      child: ListView.builder(
        controller: _scroll,
        reverse: true,
        physics: const AlwaysScrollableScrollPhysics(),
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: EdgeInsets.fromLTRB(
          layout == ChatLayout.stream ? 16 : 14,
          12,
          layout == ChatLayout.stream ? 16 : 14,
          12,
        ),
        itemCount: visibleEvents.length + 1,
        itemBuilder: (context, index) {
          if (index == visibleEvents.length) {
            return _historyLoader(timeline);
          }

          final event = visibleEvents[index];
          final older = index + 1 < visibleEvents.length
              ? visibleEvents[index + 1]
              : null;
          final newer = index > 0 ? visibleEvents[index - 1] : null;
          bool isMessageLike(Event e) =>
              e.type == EventTypes.Message ||
              e.type == EventTypes.Sticker ||
              e.type == EventTypes.Encrypted ||
              e.type == PollEventContent.startType;
          final showDayDivider =
              older == null ||
              !_isSameDay(event.originServerTs, older.originServerTs);
          final closeInTime =
              older != null &&
              event.originServerTs.difference(older.originServerTs).inMinutes <=
                  5;
          final showHeader =
              showDayDivider ||
              older.senderId != event.senderId ||
              isMessageLike(older) != isMessageLike(event) ||
              older.redacted ||
              !closeInTime;
          final showFooterTime =
              newer == null ||
              !isMessageLike(newer) ||
              newer.senderId != event.senderId ||
              newer.redacted ||
              !_isSameDay(event.originServerTs, newer.originServerTs) ||
              newer.originServerTs.hour != event.originServerTs.hour ||
              newer.originServerTs.minute != event.originServerTs.minute;

          final eventKey = _eventKeys.putIfAbsent(event.eventId, GlobalKey.new);
          final row = KeyedSubtree(
            key: eventKey,
            child: _EventRow(
              event: event,
              room: widget.room,
              timeline: timeline,
              layout: layout,
              own: event.senderId == _client.userID,
              showHeader: showHeader,
              showFooterTime: showFooterTime,
              highlighted: _highlightedEventId == event.eventId,
              selectionMode: _selectionMode,
              selected: _selectedEvents.contains(event.eventId),
              maxBubbleWidth: maxBubbleWidth,
              packs: _packs,
              galleryImages: galleryImages,
              onReply: _startReply,
              onEdit: _startEdit,
              onDelete: _deleteEvent,
              onCopy: _copyEvent,
              onOpenThread: _openThread,
              onTogglePin: _togglePin,
              onToggleSelect: _toggleSelectEvent,
              onJumpToEvent: _jumpToEvent,
            ),
          );

          final showUnreadDivider =
              unreadStartId != null && event.eventId == unreadStartId;
          if (!showDayDivider && !showUnreadDivider) return row;
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (showDayDivider)
                _DayDivider(
                  label: formatDayDivider(
                    event.originServerTs,
                    locale,
                    context.l10n,
                  ),
                ),
              if (showUnreadDivider)
                _UnreadDivider(label: context.l10n.unreadMessagesDivider),
              row,
            ],
          );
        },
      ),
    );
  }

  Widget _historyLoader(Timeline timeline) {
    if (!timeline.canRequestHistory) {
      return const SizedBox(height: 12);
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Center(
        child: _loadingHistory
            ? const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : TextButton(
                onPressed: _loadHistory,
                child: Text(context.l10n.loadOlder),
              ),
      ),
    );
  }
}

class _DayDivider extends StatelessWidget {
  const _DayDivider({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final palette = context.det;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 14),
      child: Row(
        children: [
          Expanded(child: Divider(height: 1, color: palette.line)),
          Container(
            margin: const EdgeInsets.symmetric(horizontal: 12),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
            decoration: BoxDecoration(
              color: palette.surface,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: palette.line),
            ),
            child: Text(
              label,
              style: Theme.of(context).textTheme.labelSmall
                  ?.copyWith(fontSize: 11),
            ),
          ),
          Expanded(child: Divider(height: 1, color: palette.line)),
        ],
      ),
    );
  }
}

class _UnreadDivider extends StatelessWidget {
  const _UnreadDivider({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final palette = context.det;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        children: [
          Expanded(
            child: Divider(
              height: 1,
              color: palette.accent.withValues(alpha: 0.45),
            ),
          ),
          Container(
            margin: const EdgeInsets.symmetric(horizontal: 10),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2.5),
            decoration: BoxDecoration(
              color: palette.accent.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: palette.accent.withValues(alpha: 0.35)),
            ),
            child: Text(
              label,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: palette.accent,
              ),
            ),
          ),
          Expanded(
            child: Divider(
              height: 1,
              color: palette.accent.withValues(alpha: 0.45),
            ),
          ),
        ],
      ),
    );
  }
}

String? _reactionKeyOf(dynamic content) {
  if (content is! Map) return null;
  final direct = content['key'];
  if (direct is String && direct.isNotEmpty) return direct;
  final relates = content['m.relates_to'];
  if (relates is Map) {
    final key = relates['key'];
    if (key is String && key.isNotEmpty) return key;
  }
  return null;
}

class _EventRow extends StatefulWidget {
  const _EventRow({
    required this.event,
    required this.room,
    required this.timeline,
    required this.layout,
    required this.own,
    required this.showHeader,
    this.showFooterTime = true,
    required this.highlighted,
    this.selectionMode = false,
    this.selected = false,
    required this.maxBubbleWidth,
    required this.packs,
    this.galleryImages,
    required this.onReply,
    required this.onEdit,
    required this.onDelete,
    required this.onCopy,
    required this.onOpenThread,
    required this.onTogglePin,
    required this.onToggleSelect,
    required this.onJumpToEvent,
  });

  final Event event;
  final Room room;
  final Timeline timeline;
  final ChatLayout layout;
  final bool own;
  final bool showHeader;
  final bool showFooterTime;
  final bool highlighted;
  final bool selectionMode;
  final bool selected;
  final double maxBubbleWidth;
  final ImagePacks packs;
  final List<Event>? galleryImages;
  final void Function(Event event) onReply;
  final void Function(Event event) onEdit;
  final void Function(Event event) onDelete;
  final void Function(Event event) onCopy;
  final void Function(Event event) onOpenThread;
  final void Function(Event event) onTogglePin;
  final void Function(Event event) onToggleSelect;
  final ValueChanged<String> onJumpToEvent;

  @override
  State<_EventRow> createState() => _EventRowState();
}

class _EventRowState extends State<_EventRow> {
  bool _hovered = false;
  final Set<String> _pendingReactions = <String>{};

  Event get event => widget.event;
  Room get room => widget.room;
  Timeline get timeline => widget.timeline;

  bool get _isMedia =>
      event.type == EventTypes.Message &&
      const {
        MessageTypes.Image,
        MessageTypes.Sticker,
        MessageTypes.File,
        MessageTypes.Audio,
        MessageTypes.Video,
      }.contains(event.messageType);

  Future<void> _react(String key) async {
    if (_pendingReactions.contains(key)) return;
    _pendingReactions.add(key);
    try {
      final mineIds = <EventId>{};
      for (final summary in _reactions()) {
        if (summary.key == key) {
          mineIds.addAll(summary.mineEventIds);
        }
      }
      if (mineIds.isNotEmpty) {
        for (final id in mineIds) {
          await room.redactEvent(id);
        }
      } else {
        await room.sendReaction(event.eventId, key);
      }
    } catch (_) {
      // A failed reaction is not worth interrupting the conversation.
    } finally {
      _pendingReactions.remove(key);
    }
  }

  Future<void> _toggleReaction(ReactionSummary summary) async {
    if (_isTouchPlatform) {
      HapticFeedback.selectionClick();
    }
    await _react(summary.key);
  }

  bool get _isEncryptedFallback =>
      event.type == EventTypes.Encrypted || event.isUnableToDecrypt;

  @override
  Widget build(BuildContext context) {
    final isPoll = event.type == PollEventContent.startType;
    final isBeacon = event.type == kBeaconEventType;
    final isEncryptedFallback = _isEncryptedFallback;
    if (!isPoll &&
        !isBeacon &&
        !isEncryptedFallback &&
        event.type != EventTypes.Message &&
        event.type != EventTypes.Sticker) {
      final label = systemEventLabel(event, context.l10n);
      if (label == null) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Center(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
            decoration: BoxDecoration(
              color: context.det.inkSoft,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              label,
              style: TextStyle(
                fontSize: 11.5,
                color: context.det.textDim,
                height: 1.4,
              ),
            ),
          ),
        ),
      );
    }

    if (event.redacted) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 5, horizontal: 6),
        child: Align(
          alignment: widget.layout == ChatLayout.bubble && widget.own
              ? Alignment.centerRight
              : Alignment.centerLeft,
          child: Text(
            context.l10n.messageDeleted,
            style: TextStyle(
              fontSize: 12,
              fontStyle: FontStyle.italic,
              color: context.det.textDim,
            ),
          ),
        ),
      );
    }

    final compact = MediaQuery.sizeOf(context).width < 700;
    final hoverActions = (!compact && _hovered && !isEncryptedFallback)
        ? _HoverActionBar(
            onReact: () => _showPicker(context),
            onReply: () => widget.onReply(event),
            onThread: () => widget.onOpenThread(event),
            onMore: (btnContext) =>
                _showActions(context, anchorContext: btnContext),
          )
        : null;
    final bodyWidget = widget.layout == ChatLayout.stream
        ? _buildStreamRow(context, isPoll: isPoll)
        : _buildBubbleRow(context, isPoll: isPoll, hoverActions: hoverActions);

    final palette = context.det;
    final rowContent = AnimatedContainer(
      duration: const Duration(milliseconds: 220),
      decoration: BoxDecoration(
        color: widget.selected
            ? palette.accent.withValues(alpha: 0.12)
            : widget.highlighted
            ? palette.accent.withValues(alpha: 0.14)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(12),
      ),
      child: widget.selectionMode
          ? GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => widget.onToggleSelect(event),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 140),
                        width: 21,
                        height: 21,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: widget.selected
                              ? palette.accent
                              : Colors.transparent,
                          border: Border.all(
                            color: widget.selected
                                ? palette.accent
                                : palette.textDim.withValues(alpha: 0.6),
                            width: 1.6,
                          ),
                        ),
                        child: widget.selected
                            ? Icon(
                                Icons.check,
                                size: 13.5,
                                color: palette.accentInk,
                              )
                            : null,
                      ),
                    ),
                    Expanded(child: IgnorePointer(child: bodyWidget)),
                  ],
                ),
              ),
            )
          : widget.layout == ChatLayout.stream
          ? Stack(
              clipBehavior: Clip.none,
              children: [
                bodyWidget,
                if (hoverActions != null)
                  Positioned(top: 2, right: 8, child: hoverActions),
              ],
            )
          : bodyWidget,
    );
    return MouseRegion(
      onEnter: (compact || widget.selectionMode)
          ? null
          : (_) => setState(() => _hovered = true),
      onExit: (compact || widget.selectionMode)
          ? null
          : (_) => setState(() => _hovered = false),
      child: rowContent,
    );
  }

  Widget _buildStreamRow(BuildContext context, {required bool isPoll}) {
    final palette = context.det;
    final textTheme = Theme.of(context).textTheme;
    final display = event.getDisplayEvent(timeline);
    final body = event.inReplyToEventId() != null
        ? stripReplyFallback(display.body)
        : display.body;
    final edited = event.hasAggregatedEvents(timeline, RelationshipTypes.edit);
    final reactions = _reactions();
    final readReceipts = visibleReadReceipts(event);
    final quote = _replyQuote(context);
    final sender = event.senderFromMemoryOrFallback;
    final senderName = sender.calcDisplayname();
    final locale = Localizations.localeOf(context).toString();
    final time = formatTimeOnly(event.originServerTs, locale);
    final nameColor = senderAccentColor(
      event.senderId,
      Theme.of(context).brightness,
    );

    return Container(
      decoration: BoxDecoration(
        color: _hovered ? palette.hover : Colors.transparent,
        borderRadius: BorderRadius.circular(10),
      ),
      padding: EdgeInsets.fromLTRB(
        8,
        widget.showHeader ? 8 : 2,
        8,
        widget.showHeader ? 4 : 2,
      ),
      child: _SwipeReply(
        enabled: MediaQuery.sizeOf(context).width < 700,
        onReply: () => widget.onReply(event),
        child: GestureDetector(
          behavior: HitTestBehavior.translucent,
          onLongPress: () => _openActionsFromTouch(context),
          onSecondaryTapUp: (details) =>
              _showActions(context, globalPosition: details.globalPosition),
          onDoubleTap:
              !_isTouchPlatform || _isMedia || isPoll || _isEncryptedFallback
              ? null
              : () => _react('❤️'),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 40,
                child: widget.showHeader
                    ? Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: MouseRegion(
                          cursor: SystemMouseCursors.click,
                          child: GestureDetector(
                            onTap: () => showMemberProfileSheet(
                              context: context,
                              room: room,
                              member: sender,
                            ),
                            child: UserAvatar(
                              client: room.client,
                              userId: event.senderId,
                              displayName: senderName,
                              avatarUrl: sender.avatarUrl,
                              size: 34,
                              radius: 10,
                            ),
                          ),
                        ),
                      )
                    : Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Opacity(
                          opacity: _hovered ? 1 : 0,
                          child: Text(
                            time,
                            style: textTheme.labelSmall?.copyWith(fontSize: 10),
                          ),
                        ),
                      ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (widget.showHeader)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 3),
                        child: Row(
                          children: [
                            Flexible(
                              child: MouseRegion(
                                cursor: SystemMouseCursors.click,
                                child: GestureDetector(
                                  onTap: () => showMemberProfileSheet(
                                    context: context,
                                    room: room,
                                    member: sender,
                                  ),
                                  child: Text(
                                    senderName,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: textTheme.titleSmall?.copyWith(
                                      color: nameColor,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              time,
                              style: textTheme.labelSmall?.copyWith(
                                fontSize: 11,
                              ),
                            ),
                            if (widget.own) ...[
                              const SizedBox(width: 6),
                              _StatusIcon(event: event),
                            ],
                            if (edited) ...[
                              const SizedBox(width: 6),
                              Text(
                                context.l10n.edited,
                                style: textTheme.labelSmall?.copyWith(
                                  fontSize: 10.5,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ?quote,
                    isPoll
                        ? PollCard(event: event, timeline: timeline)
                        : _streamContent(context, textTheme, body),
                    if (!widget.showHeader && (edited || widget.own))
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (widget.own) _StatusIcon(event: event),
                            if (edited) ...[
                              if (widget.own) const SizedBox(width: 4),
                              Text(
                                context.l10n.edited,
                                style: textTheme.labelSmall?.copyWith(
                                  fontSize: 10.5,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ..._footerExtras(context, textTheme, reactions),
                    if (readReceipts.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: ReadReceiptsRow(
                          room: room,
                          receipts: readReceipts,
                          onTap: () => showReadReceiptsSheet(
                            context: context,
                            room: room,
                            receipts: readReceipts,
                          ),
                        ),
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

  Widget _buildBubbleRow(
    BuildContext context, {
    required bool isPoll,
    Widget? hoverActions,
  }) {
    final textTheme = Theme.of(context).textTheme;
    final palette = context.det;
    final display = event.getDisplayEvent(timeline);
    final body = event.inReplyToEventId() != null
        ? stripReplyFallback(display.body)
        : display.body;
    final edited = event.hasAggregatedEvents(timeline, RelationshipTypes.edit);
    final reactions = _reactions();
    final readReceipts = visibleReadReceipts(event);
    final quote = _replyQuote(context);
    final sender = event.senderFromMemoryOrFallback;
    final senderName = sender.calcDisplayname();
    final locale = Localizations.localeOf(context).toString();
    final time = formatTimeOnly(event.originServerTs, locale);
    final nameColor = senderAccentColor(
      event.senderId,
      Theme.of(context).brightness,
    );

    final bubbleColumn = ConstrainedBox(
      constraints: BoxConstraints(maxWidth: widget.maxBubbleWidth),
      child: Column(
        crossAxisAlignment: widget.own
            ? CrossAxisAlignment.end
            : CrossAxisAlignment.start,
        children: [
          if (widget.showHeader && !widget.own)
            Padding(
              padding: const EdgeInsets.only(left: 4, bottom: 4),
              child: MouseRegion(
                cursor: SystemMouseCursors.click,
                child: GestureDetector(
                  onTap: () => showMemberProfileSheet(
                    context: context,
                    room: room,
                    member: sender,
                  ),
                  child: Text(
                    senderName,
                    style: textTheme.labelSmall?.copyWith(
                      color: nameColor,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ),
          ?quote,
          _SwipeReply(
            enabled: MediaQuery.sizeOf(context).width < 700,
            fromRight: widget.own,
            onReply: () => widget.onReply(event),
            child: GestureDetector(
              onLongPress: () => _openActionsFromTouch(context),
              onSecondaryTapUp: (details) =>
                  _showActions(context, globalPosition: details.globalPosition),
              onDoubleTap:
                  !_isTouchPlatform ||
                      _isMedia ||
                      isPoll ||
                      _isEncryptedFallback
                  ? null
                  : () => _react('❤️'),
              child: isPoll
                  ? PollCard(event: event, timeline: timeline)
                  : _bubbleContent(context, textTheme, body),
            ),
          ),
          ..._footerExtras(context, textTheme, reactions),
          if (widget.showFooterTime ||
              edited ||
              readReceipts.isNotEmpty ||
              event.status == EventStatus.sending ||
              event.status == EventStatus.error)
            Padding(
              padding: const EdgeInsets.only(top: 3, left: 4, right: 4),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (widget.showFooterTime ||
                      edited ||
                      event.status == EventStatus.sending ||
                      event.status == EventStatus.error)
                    Text(
                      time,
                      style: textTheme.labelSmall?.copyWith(fontSize: 10.5),
                    ),
                  if (widget.own) ...[
                    const SizedBox(width: 5),
                    _StatusIcon(event: event),
                  ],
                  if (edited) ...[
                    const SizedBox(width: 5),
                    Text(
                      context.l10n.edited,
                      style: textTheme.labelSmall?.copyWith(fontSize: 10.5),
                    ),
                  ],
                  if (readReceipts.isNotEmpty) ...[
                    const SizedBox(width: 5),
                    ReadReceiptsRow(
                      room: room,
                      receipts: readReceipts,
                      onTap: () => showReadReceiptsSheet(
                        context: context,
                        room: room,
                        receipts: readReceipts,
                      ),
                    ),
                  ],
                ],
              ),
            ),
        ],
      ),
    );

    return Padding(
      padding: EdgeInsets.only(top: widget.showHeader ? 8 : 2, bottom: 2),
      child: widget.own
          ? Row(
              mainAxisAlignment: MainAxisAlignment.end,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                if (hoverActions != null) ...[
                  hoverActions,
                  const SizedBox(width: 8),
                ],
                Flexible(child: bubbleColumn),
              ],
            )
          : Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 36,
                  child: widget.showHeader
                      ? Padding(
                          padding: const EdgeInsets.only(top: 18),
                          child: MouseRegion(
                            cursor: SystemMouseCursors.click,
                            child: GestureDetector(
                              onTap: () => showMemberProfileSheet(
                                context: context,
                                room: room,
                                member: sender,
                              ),
                              child: UserAvatar(
                                client: room.client,
                                userId: event.senderId,
                                displayName: senderName,
                                avatarUrl: sender.avatarUrl,
                                size: 30,
                                radius: 9,
                              ),
                            ),
                          ),
                        )
                      : null,
                ),
                const SizedBox(width: 6),
                Flexible(child: bubbleColumn),
                if (hoverActions != null) ...[
                  const SizedBox(width: 8),
                  Padding(
                    padding: EdgeInsets.only(top: widget.showHeader ? 20 : 2),
                    child: hoverActions,
                  ),
                ] else
                  SizedBox(width: palette.line.a > 0 ? 12 : 0),
              ],
            ),
    );
  }

  List<Widget> _footerExtras(
    BuildContext context,
    TextTheme textTheme,
    List<ReactionSummary> reactions,
  ) {
    final palette = context.det;
    return [
      if (_threadCount() > 0)
        Padding(
          padding: const EdgeInsets.only(top: 5),
          child: InkWell(
            onTap: () => widget.onOpenThread(event),
            borderRadius: BorderRadius.circular(9),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
              decoration: BoxDecoration(
                color: palette.surface,
                borderRadius: BorderRadius.circular(9),
                border: Border.all(color: palette.line),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.forum_outlined, size: 13, color: palette.accent),
                  const SizedBox(width: 5),
                  Text(
                    context.l10n.threadReplies(_threadCount()),
                    style: textTheme.labelSmall?.copyWith(
                      color: palette.accent,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      if (reactions.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 5),
          child: Wrap(
            spacing: 5,
            runSpacing: 5,
            children: [
              for (final summary in reactions)
                _ReactionChip(
                  summary: summary,
                  onTap: () => _toggleReaction(summary),
                  onLongPress: summary.senders.isEmpty
                      ? null
                      : () => showReactionDetailsSheet(
                          context: context,
                          room: room,
                          summaries: reactions,
                          initialKey: summary.key,
                          onToggleReaction: _react,
                        ),
                ),
            ],
          ),
        ),
    ];
  }

  Widget _mediaContent() {
    if (event.messageType == MessageTypes.Sticker) {
      return AttachmentImage(event: event, maxWidth: 180, maxHeight: 180);
    }
    if (event.messageType == MessageTypes.Image) {
      return AttachmentImage(event: event, galleryEvents: widget.galleryImages);
    }
    if (event.messageType == MessageTypes.Location ||
        event.type == kBeaconEventType) {
      return LocationCard(event: event);
    }
    if (event.messageType == MessageTypes.Video) {
      return AttachmentVideo(event: event);
    }
    if (event.messageType == MessageTypes.Audio) {
      return AttachmentAudio(event: event);
    }
    return AttachmentFileCard(event: event);
  }

  Widget? _linkPreview(
    BuildContext context,
    String body, {
    required bool own,
    required double maxWidth,
  }) {
    final enabled = AppSettingsScope.maybeOf(context)?.showLinkPreviews ?? true;
    if (!enabled) return null;
    final url = extractPreviewUrl(body);
    if (url == null) return null;
    return UrlPreviewCard(
      client: room.client,
      url: url,
      own: own,
      timestampMs: event.originServerTs.millisecondsSinceEpoch,
      maxWidth: maxWidth,
    );
  }

  bool get _isTouchPlatform =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  Widget _maybeSelectable(Widget child) =>
      _isTouchPlatform ? child : SelectionArea(child: child);

  void _openActionsFromTouch(BuildContext context) {
    if (_isTouchPlatform) {
      HapticFeedback.selectionClick();
    }
    _showActions(context);
  }

  Widget _streamContent(
    BuildContext context,
    TextTheme textTheme,
    String body,
  ) {
    if (_isEncryptedFallback) {
      final palette = context.det;
      final label =
          systemEventLabel(event, context.l10n) ??
          context.l10n.unableToDecryptMessage;
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 1),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.lock_outline, size: 13.5, color: palette.textDim),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                label,
                style: textTheme.bodySmall?.copyWith(
                  color: palette.textDim,
                  fontStyle: FontStyle.italic,
                ),
              ),
            ),
          ],
        ),
      );
    }
    if (event.messageType == MessageTypes.Location ||
        event.type == kBeaconEventType ||
        _isMedia) {
      return Padding(
        padding: const EdgeInsets.only(top: 2),
        child: _mediaContent(),
      );
    }
    final emote = event.messageType == MessageTypes.Emote;
    final palette = context.det;
    final preview = _linkPreview(context, body, own: false, maxWidth: 420);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        _maybeSelectable(
          MarkdownText(
            text: emote ? '${eventSenderName(event)} $body' : body,
            style: textTheme.bodyMedium?.copyWith(
              color: palette.text,
              fontStyle: emote ? FontStyle.italic : FontStyle.normal,
            ),
            linkColor: palette.secondary,
            mentionColor: palette.accent,
            emotes: widget.packs.emoticonMap,
          ),
        ),
        ?preview,
      ],
    );
  }

  Widget _bubbleContent(
    BuildContext context,
    TextTheme textTheme,
    String body,
  ) {
    if (_isEncryptedFallback) {
      final palette = context.det;
      final own = widget.own;
      final label =
          systemEventLabel(event, context.l10n) ??
          context.l10n.unableToDecryptMessage;
      return Container(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
        decoration: BoxDecoration(
          color: palette.inkSoft,
          borderRadius: BorderRadius.only(
            topLeft: Radius.circular(own ? 16 : (widget.showHeader ? 16 : 6)),
            topRight: Radius.circular(own ? (widget.showHeader ? 16 : 6) : 16),
            bottomLeft: Radius.circular(own ? 16 : 5),
            bottomRight: Radius.circular(own ? 5 : 16),
          ),
          border: Border.all(color: palette.line),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.lock_outline, size: 13.5, color: palette.textDim),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                label,
                style: textTheme.bodySmall?.copyWith(
                  color: palette.textDim,
                  fontStyle: FontStyle.italic,
                ),
              ),
            ),
          ],
        ),
      );
    }
    if (event.messageType == MessageTypes.Location ||
        event.type == kBeaconEventType ||
        _isMedia) {
      return _mediaContent();
    }

    final emote = event.messageType == MessageTypes.Emote;
    final palette = context.det;
    final own = widget.own;
    final framelessEmoji =
        !emote && isFramelessJumboEmoji(body, emotes: widget.packs.emoticonMap);
    if (framelessEmoji) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
        child: _maybeSelectable(
          MarkdownText(
            text: body,
            style: textTheme.bodyMedium?.copyWith(color: palette.text),
            linkColor: own ? palette.accent : palette.secondary,
            mentionColor: palette.accent,
            emotes: widget.packs.emoticonMap,
          ),
        ),
      );
    }
    final cardWidth = math.max(
      140.0,
      math.min(widget.maxBubbleWidth - 28, 340.0),
    );
    final preview = _linkPreview(context, body, own: own, maxWidth: cardWidth);
    return Container(
      padding: const EdgeInsets.fromLTRB(13, 9, 13, 9),
      decoration: BoxDecoration(
        color: own ? palette.bubbleOwn : palette.bubbleOther,
        borderRadius: BorderRadius.only(
          topLeft: Radius.circular(own ? 16 : (widget.showHeader ? 16 : 6)),
          topRight: Radius.circular(own ? (widget.showHeader ? 16 : 6) : 16),
          bottomLeft: Radius.circular(own ? 16 : 5),
          bottomRight: Radius.circular(own ? 5 : 16),
        ),
        border: Border.all(
          color: own ? palette.accent.withValues(alpha: 0.22) : palette.line,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          _maybeSelectable(
            MarkdownText(
              text: emote ? '${eventSenderName(event)} $body' : body,
              style: textTheme.bodyMedium?.copyWith(
                color: own ? palette.bubbleOwnText : palette.text,
                fontStyle: emote ? FontStyle.italic : FontStyle.normal,
              ),
              linkColor: own ? palette.accent : palette.secondary,
              mentionColor: palette.accent,
              emotes: widget.packs.emoticonMap,
            ),
          ),
          ?preview,
        ],
      ),
    );
  }

  Widget? _replyQuote(BuildContext context) {
    final parentId = event.inReplyToEventId();
    if (parentId == null) return null;
    Event? parent;
    for (final candidate in timeline.events) {
      if (candidate.eventId == parentId) {
        parent = candidate;
        break;
      }
    }
    final l10n = context.l10n;
    String? senderLabel;
    String snippet;
    IconData? mediaIcon;
    Event? thumbEvent;
    if (parent != null) {
      senderLabel = eventSenderName(parent);
      final parentDisplay = parent.getDisplayEvent(timeline);
      if (parentDisplay.redacted) {
        snippet = l10n.messageDeleted;
      } else if (parentDisplay.messageType == MessageTypes.Image ||
          parentDisplay.messageType == MessageTypes.Sticker) {
        thumbEvent = parentDisplay;
        mediaIcon = Icons.image_outlined;
        snippet = parentDisplay.messageType == MessageTypes.Sticker
            ? l10n.sticker
            : l10n.image;
      } else if (parentDisplay.messageType == MessageTypes.Video) {
        mediaIcon = Icons.videocam_outlined;
        snippet = l10n.video;
      } else if (parentDisplay.messageType == MessageTypes.Audio) {
        mediaIcon = Icons.mic_none_outlined;
        snippet = l10n.audio;
      } else if (parentDisplay.messageType == MessageTypes.File) {
        mediaIcon = Icons.attach_file;
        snippet = parentDisplay.body.trim().isEmpty
            ? l10n.file
            : parentDisplay.body.trim();
      } else if (parentDisplay.messageType == MessageTypes.Location) {
        mediaIcon = Icons.location_on_outlined;
        snippet = l10n.location;
      } else {
        final rawBody = parent.inReplyToEventId() != null
            ? stripReplyFallback(parentDisplay.body)
            : parentDisplay.body;
        final url = extractPreviewUrl(rawBody);
        if (url != null) {
          mediaIcon = Icons.link;
          final cached = UrlPreviewService.peek(url);
          final title = cached?.title?.trim();
          snippet = (title != null && title.isNotEmpty)
              ? title
              : rawBody.replaceAll(RegExp(r'\s+'), ' ').trim();
        } else {
          snippet = rawBody.replaceAll(RegExp(r'\s+'), ' ').trim();
        }
      }
    } else {
      final fallbackLines = event.body
          .split('\n')
          .takeWhile((line) => line.startsWith('>'))
          .map((line) => line.replaceFirst(RegExp(r'^>\s?'), ''))
          .where((line) => line.trim().isNotEmpty)
          .join(' ')
          .trim();
      if (fallbackLines.isEmpty) return null;
      final userMatch = RegExp(r'^<([^>]+)>\s*(.*)$').firstMatch(fallbackLines);
      if (userMatch != null) {
        senderLabel = userMatch.group(1);
        snippet = userMatch.group(2)?.trim() ?? '';
      } else {
        snippet = fallbackLines;
      }
      if (snippet.isEmpty) snippet = fallbackLines;
    }

    final palette = context.det;
    final textTheme = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 5),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: () => widget.onJumpToEvent(parentId),
        child: Container(
          padding: const EdgeInsets.fromLTRB(8, 6, 10, 6),
          decoration: BoxDecoration(
            color: palette.inkSoft,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: palette.line),
          ),
          child: IntrinsicHeight(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(
                  width: 3,
                  decoration: BoxDecoration(
                    color: palette.accent,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                const SizedBox(width: 8),
                if (thumbEvent != null) ...[
                  ReplyImageThumb(event: thumbEvent, size: 36),
                  const SizedBox(width: 8),
                ],
                Flexible(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (senderLabel != null && senderLabel.isNotEmpty)
                        Text(
                          senderLabel,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.labelSmall?.copyWith(
                            color: palette.accent,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (mediaIcon != null && thumbEvent == null) ...[
                            Icon(mediaIcon, size: 13, color: palette.textDim),
                            const SizedBox(width: 4),
                          ],
                          Flexible(
                            child: Text(
                              snippet.replaceAll(
                                RegExp(r'\|\|[^|\n]+\|\|'),
                                '•••',
                              ),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: textTheme.labelSmall?.copyWith(
                                color: palette.textDim,
                              ),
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
        ),
      ),
    );
  }

  void _showSelectTextDialog(BuildContext context) {
    final display = event.getDisplayEvent(timeline);
    final raw = event.inReplyToEventId() != null
        ? stripReplyFallback(display.body)
        : display.body;
    showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: dialogContext.det.surface,
        title: Text(dialogContext.l10n.selectText),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420, maxHeight: 340),
          child: SingleChildScrollView(
            child: SelectableText(
              raw,
              style: Theme.of(dialogContext).textTheme.bodyMedium
                  ?.copyWith(height: 1.5),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () {
              Clipboard.setData(ClipboardData(text: raw));
              Navigator.pop(dialogContext);
              DetToast.show(context, context.l10n.copied);
            },
            child: Text(dialogContext.l10n.copyMessage),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text(dialogContext.l10n.close),
          ),
        ],
      ),
    );
  }

  Future<void> _copyPermalink(BuildContext context) async {
    final target = room.canonicalAlias.isValid
        ? room.canonicalAlias.toString()
        : room.id;
    final link =
        'https://matrix.to/#/${Uri.encodeComponent(target)}/${Uri.encodeComponent(event.eventId)}';
    await Clipboard.setData(ClipboardData(text: link));
    if (context.mounted) {
      DetToast.show(context, context.l10n.copied);
    }
  }

  Future<void> _showActions(
    BuildContext context, {
    Offset? globalPosition,
    BuildContext? anchorContext,
  }) async {
    final isEncryptedFallback = _isEncryptedFallback;
    final canEdit =
        !isEncryptedFallback &&
        widget.own &&
        event.messageType == MessageTypes.Text;
    final canDelete = widget.own || room.canRedact;
    final canPin =
        !isEncryptedFallback &&
        room.canChangeStateEvent(EventTypes.RoomPinnedEvents);
    final pinned = room.pinnedEventIds.contains(event.eventId);
    final isText =
        !isEncryptedFallback && event.messageType == MessageTypes.Text;
    const quickEmojis = ['👍', '❤️', '😂', '😮', '😢', '🙏'];

    if (isDesktopUi(context)) {
      final palette = context.det;
      final l10n = context.l10n;
      final position = globalPosition != null
          ? menuPositionAt(context, globalPosition)
          : menuPositionFromContext(anchorContext ?? context);

      PopupMenuItem<String> row(
        String value,
        IconData icon,
        String label, {
        bool danger = false,
      }) {
        final color = danger ? palette.danger : palette.text;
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
                color: danger ? palette.danger : palette.accent,
              ),
              const SizedBox(width: 10),
              Text(
                label,
                style: TextStyle(
                  fontSize: 13,
                  color: color,
                  fontWeight: danger ? FontWeight.w500 : FontWeight.w400,
                ),
              ),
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
          if (!isEncryptedFallback) ...[
            _QuickReactionMenuEntry(emojis: quickEmojis),
            const PopupMenuDivider(height: 8),
            row('reply', Icons.reply, l10n.reply),
            if (isText) row('copy', Icons.copy, l10n.copyMessage),
            if (canEdit) row('edit', Icons.edit_outlined, l10n.editMessage),
            row('forward', Icons.shortcut_rounded, l10n.forwardMessage),
            row('thread', Icons.forum_outlined, l10n.replyInThread),
            if (canPin)
              row(
                'pin',
                pinned ? Icons.push_pin : Icons.push_pin_outlined,
                pinned ? l10n.unpinMessage : l10n.pinMessage,
              ),
            if (_reactions().any((s) => s.senders.isNotEmpty))
              row(
                'reactions',
                Icons.emoji_emotions_outlined,
                l10n.reactionDetails,
              ),
            if (visibleReadReceipts(event).isNotEmpty)
              row(
                'receipts',
                Icons.done_all,
                l10n.readByCount(visibleReadReceipts(event).length),
              ),
            row('permalink', Icons.link, l10n.copyPermalink),
          ],
          row('select', Icons.check_circle_outline, l10n.selectMessages),
          row('source', Icons.code, l10n.viewSource),
          if (canDelete) ...[
            const PopupMenuDivider(height: 8),
            row('delete', Icons.undo_rounded, l10n.deleteMessage, danger: true),
          ],
        ],
      );
      if (!context.mounted || chosen == null) return;
      if (chosen.startsWith('react:')) {
        await _react(chosen.substring('react:'.length));
        return;
      }
      switch (chosen) {
        case 'more_react':
          _showPicker(context);
        case 'reply':
          widget.onReply(event);
        case 'copy':
          widget.onCopy(event);
        case 'edit':
          widget.onEdit(event);
        case 'forward':
          await showForwardMessageSheet(
            context: context,
            client: room.client,
            event: event.getDisplayEvent(timeline),
          );
        case 'thread':
          widget.onOpenThread(event);
        case 'pin':
          widget.onTogglePin(event);
        case 'reactions':
          final current = _reactions();
          if (current.isNotEmpty) {
            await showReactionDetailsSheet(
              context: context,
              room: room,
              summaries: current,
              onToggleReaction: _react,
            );
          }
        case 'receipts':
          final readers = visibleReadReceipts(event);
          if (readers.isNotEmpty) {
            await showReadReceiptsSheet(
              context: context,
              room: room,
              receipts: readers,
            );
          }
        case 'permalink':
          await _copyPermalink(context);
        case 'select':
          widget.onToggleSelect(event);
        case 'source':
          _showEventSource(context);
        case 'delete':
          widget.onDelete(event);
      }
      return;
    }

    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: context.det.surface,
      showDragHandle: true,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (sheet) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (!isEncryptedFallback) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: sheet.det.inkSoft,
                      borderRadius: BorderRadius.circular(24),
                      border: Border.all(color: sheet.det.line),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                      children: [
                        for (final emoji in quickEmojis)
                          InkWell(
                            borderRadius: BorderRadius.circular(18),
                            onTap: () {
                              Navigator.pop(sheet);
                              _react(emoji);
                            },
                            child: Padding(
                              padding: const EdgeInsets.all(6),
                              child: Text(
                                emoji,
                                style: DetTheme.emojiTextStyle(22),
                              ),
                            ),
                          ),
                        InkWell(
                          borderRadius: BorderRadius.circular(18),
                          onTap: () {
                            Navigator.pop(sheet);
                            _showPicker(context);
                          },
                          child: Padding(
                            padding: const EdgeInsets.all(6),
                            child: Icon(
                              Icons.add_reaction_outlined,
                              size: 21,
                              color: sheet.det.textDim,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                ListTile(
                  leading: Icon(Icons.reply, color: sheet.det.accent),
                  title: Text(sheet.l10n.reply),
                  onTap: () {
                    Navigator.pop(sheet);
                    widget.onReply(event);
                  },
                ),
                if (isText)
                  ListTile(
                    leading: Icon(Icons.copy, color: sheet.det.accent),
                    title: Text(sheet.l10n.copyMessage),
                    onTap: () {
                      Navigator.pop(sheet);
                      widget.onCopy(event);
                    },
                  ),
                if (isText && _isTouchPlatform)
                  ListTile(
                    leading: Icon(Icons.select_all, color: sheet.det.accent),
                    title: Text(sheet.l10n.selectText),
                    onTap: () {
                      Navigator.pop(sheet);
                      _showSelectTextDialog(context);
                    },
                  ),
                if (canEdit)
                  ListTile(
                    leading: Icon(Icons.edit_outlined, color: sheet.det.accent),
                    title: Text(sheet.l10n.editMessage),
                    onTap: () {
                      Navigator.pop(sheet);
                      widget.onEdit(event);
                    },
                  ),
                ListTile(
                  leading: Icon(
                    Icons.shortcut_rounded,
                    color: sheet.det.accent,
                  ),
                  title: Text(sheet.l10n.forwardMessage),
                  onTap: () {
                    Navigator.pop(sheet);
                    showForwardMessageSheet(
                      context: context,
                      client: room.client,
                      event: event.getDisplayEvent(timeline),
                    );
                  },
                ),
                ListTile(
                  leading: Icon(Icons.forum_outlined, color: sheet.det.accent),
                  title: Text(sheet.l10n.replyInThread),
                  onTap: () {
                    Navigator.pop(sheet);
                    widget.onOpenThread(event);
                  },
                ),
                if (canPin)
                  ListTile(
                    leading: Icon(
                      pinned ? Icons.push_pin : Icons.push_pin_outlined,
                      color: sheet.det.accent,
                    ),
                    title: Text(
                      pinned ? sheet.l10n.unpinMessage : sheet.l10n.pinMessage,
                    ),
                    onTap: () {
                      Navigator.pop(sheet);
                      widget.onTogglePin(event);
                    },
                  ),
                if (_reactions().any((s) => s.senders.isNotEmpty))
                  ListTile(
                    leading: Icon(
                      Icons.emoji_emotions_outlined,
                      color: sheet.det.accent,
                    ),
                    title: Text(sheet.l10n.reactionDetails),
                    onTap: () {
                      final current = _reactions();
                      Navigator.pop(sheet);
                      if (current.isNotEmpty) {
                        showReactionDetailsSheet(
                          context: context,
                          room: room,
                          summaries: current,
                          onToggleReaction: _react,
                        );
                      }
                    },
                  ),
                if (visibleReadReceipts(event).isNotEmpty)
                  ListTile(
                    leading: Icon(Icons.done_all, color: sheet.det.accent),
                    title: Text(
                      sheet.l10n.readByCount(visibleReadReceipts(event).length),
                    ),
                    onTap: () {
                      final readers = visibleReadReceipts(event);
                      Navigator.pop(sheet);
                      if (readers.isNotEmpty) {
                        showReadReceiptsSheet(
                          context: context,
                          room: room,
                          receipts: readers,
                        );
                      }
                    },
                  ),
                ListTile(
                  leading: Icon(Icons.link, color: sheet.det.accent),
                  title: Text(sheet.l10n.copyPermalink),
                  onTap: () async {
                    Navigator.pop(sheet);
                    await _copyPermalink(context);
                  },
                ),
              ],
              ListTile(
                leading: Icon(
                  Icons.check_circle_outline,
                  color: sheet.det.accent,
                ),
                title: Text(sheet.l10n.selectMessages),
                onTap: () {
                  Navigator.pop(sheet);
                  widget.onToggleSelect(event);
                },
              ),
              ListTile(
                leading: Icon(Icons.code, color: sheet.det.accent),
                title: Text(sheet.l10n.viewSource),
                onTap: () {
                  Navigator.pop(sheet);
                  _showEventSource(context);
                },
              ),
              if (canDelete)
                ListTile(
                  leading: Icon(Icons.undo_rounded, color: sheet.det.danger),
                  title: Text(
                    sheet.l10n.deleteMessage,
                    style: TextStyle(
                      color: sheet.det.danger,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  onTap: () {
                    Navigator.pop(sheet);
                    widget.onDelete(event);
                  },
                ),
              const SizedBox(height: 8),
            ],
          ),
        ),
      ),
    );
  }

  void _showEventSource(BuildContext context) {
    final pretty = const JsonEncoder.withIndent('  ').convert(event.toJson());
    showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(dialogContext.l10n.eventSource),
        content: SizedBox(
          width: 520,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 420),
            child: SingleChildScrollView(
              child: SelectableText(
                pretty,
                style: const TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 12,
                  height: 1.45,
                ),
              ),
            ),
          ),
        ),
        actions: [
          TextButton.icon(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: pretty));
              if (dialogContext.mounted) {
                DetToast.show(dialogContext, dialogContext.l10n.copied);
              }
            },
            icon: const Icon(Icons.copy, size: 16),
            label: Text(dialogContext.l10n.copy),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text(dialogContext.l10n.close),
          ),
        ],
      ),
    );
  }

  int _threadCount() {
    final live =
        timeline
            .aggregatedEvents[event.eventId]?[RelationshipTypes.thread]
            ?.length ??
        0;
    if (live > 0) return live;
    final relations = event.unsigned?['m.relations'];
    if (relations is Map) {
      final thread = relations['m.thread'];
      if (thread is Map) {
        final count = thread['count'];
        if (count is int) return count;
      }
    }
    return 0;
  }

  List<ReactionSummary> _reactions() {
    return summarizeReactions(
      targetEvent: event,
      timeline: timeline,
      myUserId: room.client.userID,
    );
  }

  void _showPicker(BuildContext context) {
    showReactionPicker(context: context, packs: widget.packs, onSelect: _react);
  }
}

class _QuickReactionMenuEntry extends PopupMenuEntry<String> {
  const _QuickReactionMenuEntry({required this.emojis});

  final List<String> emojis;

  @override
  double get height => 40;

  @override
  bool represents(String? value) => false;

  @override
  State<_QuickReactionMenuEntry> createState() =>
      _QuickReactionMenuEntryState();
}

class _QuickReactionMenuEntryState extends State<_QuickReactionMenuEntry> {
  @override
  Widget build(BuildContext context) {
    final palette = context.det;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final emoji in widget.emojis)
            InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: () => Navigator.pop(context, 'react:$emoji'),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 4),
                child: Text(emoji, style: DetTheme.emojiTextStyle(18)),
              ),
            ),
          Tooltip(
            message: context.l10n.allEmoji,
            child: InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: () => Navigator.pop(context, 'more_react'),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 4),
                child: Icon(
                  Icons.add_reaction_outlined,
                  size: 17,
                  color: palette.textDim,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _HoverActionBar extends StatelessWidget {
  const _HoverActionBar({
    required this.onReact,
    required this.onReply,
    required this.onThread,
    required this.onMore,
  });

  final VoidCallback onReact;
  final VoidCallback onReply;
  final VoidCallback onThread;
  final void Function(BuildContext anchorContext) onMore;

  @override
  Widget build(BuildContext context) {
    final palette = context.det;
    Widget button(IconData icon, String tooltip, VoidCallback onTap) {
      return Tooltip(
        message: tooltip,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(7),
          child: Padding(
            padding: const EdgeInsets.all(5),
            child: Icon(icon, size: 15, color: palette.textDim),
          ),
        ),
      );
    }

    return Material(
      color: palette.surface,
      elevation: 3,
      shadowColor: Colors.black.withValues(alpha: 0.2),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(9),
        side: BorderSide(color: palette.line),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 2),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            button(Icons.add_reaction_outlined, context.l10n.react, onReact),
            button(Icons.reply, context.l10n.reply, onReply),
            button(Icons.forum_outlined, context.l10n.replyInThread, onThread),
            Builder(
              builder: (btnContext) => button(
                Icons.more_horiz,
                context.l10n.moreActions,
                () => onMore(btnContext),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Swipe a message horizontally to reply, like Telegram/WhatsApp.
///
/// Set [fromRight] to `true` for right-aligned own bubbles so swiping left
/// moves toward the center of the screen instead of clipping off the right
/// edge.
class _SwipeReply extends StatefulWidget {
  const _SwipeReply({
    required this.enabled,
    required this.onReply,
    required this.child,
    this.fromRight = false,
  });

  final bool enabled;
  final bool fromRight;
  final VoidCallback onReply;
  final Widget child;

  @override
  State<_SwipeReply> createState() => _SwipeReplyState();
}

class _SwipeReplyState extends State<_SwipeReply> {
  static const double _threshold = 52;
  static const double _max = 84;

  double _dx = 0;
  bool _dragging = false;
  bool _crossedThreshold = false;

  void _start(DragStartDetails details) {
    if (!widget.enabled) return;
    _crossedThreshold = false;
    setState(() => _dragging = true);
  }

  void _update(DragUpdateDetails details) {
    if (!widget.enabled) return;
    final next = widget.fromRight
        ? (_dx + details.delta.dx).clamp(-_max, 0.0)
        : (_dx + details.delta.dx).clamp(0.0, _max);
    final crossed = next.abs() >= _threshold;
    if (crossed && !_crossedThreshold) {
      _crossedThreshold = true;
      HapticFeedback.selectionClick();
    } else if (!crossed && _crossedThreshold) {
      _crossedThreshold = false;
    }
    if (next != _dx) setState(() => _dx = next);
  }

  void _end(DragEndDetails details) {
    if (!widget.enabled) return;
    final trigger = _dx.abs() >= _threshold;
    _crossedThreshold = false;
    setState(() {
      _dx = 0;
      _dragging = false;
    });
    if (trigger) {
      HapticFeedback.lightImpact();
      widget.onReply();
    }
  }

  void _cancel() {
    if (!widget.enabled) return;
    _crossedThreshold = false;
    setState(() {
      _dx = 0;
      _dragging = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final progress = (_dx.abs() / _threshold).clamp(0.0, 1.0);
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned(
          left: widget.fromRight ? null : 4,
          right: widget.fromRight ? 4 : null,
          top: 0,
          bottom: 0,
          child: Center(
            child: Opacity(
              opacity: progress,
              child: Transform.scale(
                scale: 0.7 + progress * 0.3,
                child: Icon(Icons.reply, size: 20, color: context.det.accent),
              ),
            ),
          ),
        ),
        GestureDetector(
          behavior: HitTestBehavior.translucent,
          onHorizontalDragStart: _start,
          onHorizontalDragUpdate: _update,
          onHorizontalDragEnd: _end,
          onHorizontalDragCancel: _cancel,
          child: AnimatedContainer(
            duration: _dragging
                ? Duration.zero
                : const Duration(milliseconds: 160),
            curve: Curves.easeOut,
            transform: Matrix4.translationValues(_dx, 0, 0),
            child: widget.child,
          ),
        ),
      ],
    );
  }
}

/// A single sender who added a reaction key on a message.
class ReactionSender {
  const ReactionSender(this.senderId, {this.time});

  final String senderId;
  final DateTime? time;
}

/// Aggregated reaction chip state for a single emoji/shortcode key.
class ReactionSummary {
  const ReactionSummary(
    this.key,
    this.count,
    this.mine,
    this.mineEventIds, {
    this.senders = const <ReactionSender>[],
  });

  final String key;
  final int count;
  final bool mine;
  final List<EventId> mineEventIds;
  final List<ReactionSender> senders;
}

/// Aggregates reactions on [targetEvent] from live timeline events and server
/// bundled `m.annotation` chunks while skipping redacted reactions and
/// deduplicating per sender so toggling a reaction reliably adds/removes it.
List<ReactionSummary> summarizeReactions({
  required Event targetEvent,
  required Timeline timeline,
  required String? myUserId,
}) {
  final counts = <String, int>{};
  final mineIds = <String, List<EventId>>{};
  final seenEventIds = <String>{};
  final sendersByKey = <String, Set<String>>{};
  final senderEntriesByKey = <String, List<ReactionSender>>{};
  final redactedIds = <String>{};
  final redactedCountsByKey = <String, int>{};

  for (final candidate in timeline.events) {
    if (candidate.type == EventTypes.Redaction) {
      final redacts = candidate.redacts;
      if (redacts != null && redacts.isNotEmpty) {
        redactedIds.add(redacts);
      }
    }
  }

  void inspectEvent(Event reaction) {
    final isRedacted =
        reaction.redacted ||
        reaction.type == EventTypes.Redaction ||
        redactedIds.contains(reaction.eventId);
    final key = _reactionKeyOf(reaction.content);
    if (key == null) return;
    if (!seenEventIds.add(reaction.eventId)) return;
    if (isRedacted) {
      redactedCountsByKey[key] = (redactedCountsByKey[key] ?? 0) + 1;
      return;
    }
    final sender = reaction.senderId;
    if (myUserId != null && sender == myUserId) {
      mineIds.putIfAbsent(key, () => <EventId>[]).add(reaction.eventId);
    }
    if (sender.isNotEmpty) {
      final senders = sendersByKey.putIfAbsent(key, () => <String>{});
      if (senders.add(sender)) {
        counts[key] = (counts[key] ?? 0) + 1;
        senderEntriesByKey
            .putIfAbsent(key, () => <ReactionSender>[])
            .add(ReactionSender(sender, time: reaction.originServerTs));
      }
    } else {
      counts[key] = (counts[key] ?? 0) + 1;
    }
  }

  for (final reaction in targetEvent.aggregatedEvents(
    timeline,
    RelationshipTypes.reaction,
  )) {
    inspectEvent(reaction);
  }

  for (final candidate in timeline.events) {
    if (candidate.type != EventTypes.Reaction) continue;
    if (candidate.relationshipEventId != targetEvent.eventId) continue;
    inspectEvent(candidate);
  }

  final relations = targetEvent.unsigned?['m.relations'];
  if (relations is Map) {
    final annotation = relations['m.annotation'];
    if (annotation is Map) {
      final chunk = annotation['chunk'];
      if (chunk is List) {
        for (final item in chunk) {
          if (item is! Map) continue;
          final key = _reactionKeyOf(item);
          if (key == null) continue;
          final id = item['event_id'];
          final sender = item['sender'];
          final chunkCount = item['count'];
          if (id is String) {
            if (redactedIds.contains(id) || !seenEventIds.add(id)) continue;
            if (myUserId != null && sender == myUserId) {
              mineIds.putIfAbsent(key, () => <EventId>[]).add(EventId(id));
            }
            if (sender is String && sender.isNotEmpty) {
              final senders = sendersByKey.putIfAbsent(key, () => <String>{});
              if (senders.add(sender)) {
                counts[key] = (counts[key] ?? 0) + 1;
                final ts = item['origin_server_ts'];
                senderEntriesByKey
                    .putIfAbsent(key, () => <ReactionSender>[])
                    .add(
                      ReactionSender(
                        sender,
                        time: ts is int
                            ? DateTime.fromMillisecondsSinceEpoch(ts)
                            : null,
                      ),
                    );
              }
            } else {
              counts[key] = (counts[key] ?? 0) + 1;
            }
          } else if (chunkCount is int && chunkCount > 0) {
            final adjusted = chunkCount - (redactedCountsByKey[key] ?? 0);
            final existing = counts[key] ?? 0;
            if (adjusted > existing) {
              counts[key] = adjusted;
            }
          }
        }
      }
    }
  }

  final list = [
    for (final entry in counts.entries)
      if (entry.value > 0)
        ReactionSummary(
          entry.key,
          entry.value,
          mineIds[entry.key]?.isNotEmpty ?? false,
          mineIds[entry.key] ?? const <EventId>[],
          senders: senderEntriesByKey[entry.key] ?? const <ReactionSender>[],
        ),
  ]..sort((a, b) => b.count.compareTo(a.count));
  return list;
}

class _ReactionChip extends StatelessWidget {
  const _ReactionChip({
    required this.summary,
    required this.onTap,
    this.onLongPress,
  });

  final ReactionSummary summary;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final palette = context.det;
    final mine = summary.mine;
    return InkWell(
      onTap: onTap,
      onLongPress: onLongPress,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: mine ? palette.selected : palette.surface,
          border: Border.all(
            color: mine ? palette.accent.withValues(alpha: 0.5) : palette.line,
          ),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Text(
              summary.key,
              style: DetTheme.emojiTextStyle(13.5, height: 1.15),
            ),
            const SizedBox(width: 4),
            Text(
              '${summary.count}',
              style: TextStyle(
                fontSize: 12,
                height: 1.2,
                fontWeight: mine ? FontWeight.w600 : FontWeight.w500,
                color: mine ? palette.accent : palette.text,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _StatusIcon extends StatelessWidget {
  const _StatusIcon({required this.event});

  final Event event;

  @override
  Widget build(BuildContext context) {
    return switch (event.status) {
      EventStatus.sending => Icon(
        Icons.schedule,
        size: 12,
        color: context.det.textDim,
      ),
      EventStatus.error => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Tooltip(
            message: context.l10n.sendFailedTapRetry,
            child: InkWell(
              onTap: () => event.sendAgain(),
              borderRadius: BorderRadius.circular(10),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.error_outline,
                      size: 14,
                      color: context.det.danger,
                    ),
                    const SizedBox(width: 3),
                    Text(
                      context.l10n.resend,
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w600,
                        color: context.det.danger,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          Tooltip(
            message: context.l10n.cancel,
            child: InkWell(
              onTap: () => event.cancelSend(),
              borderRadius: BorderRadius.circular(10),
              child: Padding(
                padding: const EdgeInsets.all(2),
                child: Icon(Icons.close, size: 13, color: context.det.textDim),
              ),
            ),
          ),
        ],
      ),
      _ => const SizedBox.shrink(),
    };
  }
}

class _Composer extends StatefulWidget {
  const _Composer({
    required this.controller,
    required this.focusNode,
    required this.enabled,
    this.editing = false,
    this.emojiOpen = false,
    this.formatToolbarOpen = false,
    required this.onToggleFormatToolbar,
    required this.onFormatAction,
    required this.onSend,
    required this.onEmoji,
    required this.onAttach,
    required this.onPhotos,
    required this.onMore,
    required this.onPaste,
    required this.recordingVoice,
    required this.voiceLocked,
    required this.voiceDragIntent,
    this.pendingVoice,
    required this.voiceElapsedSec,
    required this.onStartVoice,
    required this.onHoldVoiceStart,
    required this.onHoldVoiceMove,
    required this.onHoldVoiceEnd,
    required this.onStopVoiceToPreview,
    required this.onDiscardPendingVoice,
    required this.onSendPendingVoice,
    required this.onCancelVoice,
    required this.onSendVoice,
    required this.emojiBoard,
    required this.pendingAttachments,
    required this.onRemoveAttachment,
    required this.onClearAttachments,
    required this.autocompleteItems,
    required this.autocompleteIndex,
    required this.onAutocompleteMove,
    required this.onAutocompleteSelect,
    required this.onAutocompleteDismiss,
    this.onCancelBanner,
    this.onEditLast,
    this.banner,
    this.typing,
    required this.onChanged,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final bool enabled;
  final bool editing;
  final bool emojiOpen;
  final bool formatToolbarOpen;
  final VoidCallback onToggleFormatToolbar;
  final ValueChanged<MarkdownFormatAction> onFormatAction;
  final VoidCallback onSend;
  final VoidCallback onEmoji;
  final VoidCallback onAttach;
  final VoidCallback onPhotos;
  final void Function([BuildContext? anchorContext]) onMore;
  final VoidCallback onPaste;
  final bool recordingVoice;
  final bool voiceLocked;
  final VoiceDragIntent voiceDragIntent;
  final RecordedVoice? pendingVoice;
  final int voiceElapsedSec;
  final VoidCallback onStartVoice;
  final VoidCallback onHoldVoiceStart;
  final ValueChanged<Offset> onHoldVoiceMove;
  final VoidCallback onHoldVoiceEnd;
  final VoidCallback onStopVoiceToPreview;
  final VoidCallback onDiscardPendingVoice;
  final VoidCallback onSendPendingVoice;
  final VoidCallback onCancelVoice;
  final VoidCallback onSendVoice;
  final Widget Function(VoidCallback close) emojiBoard;
  final List<PastedAttachment> pendingAttachments;
  final void Function(int index) onRemoveAttachment;
  final VoidCallback onClearAttachments;
  final List<AutocompleteItem> autocompleteItems;
  final int autocompleteIndex;
  final ValueChanged<int> onAutocompleteMove;
  final ValueChanged<AutocompleteItem> onAutocompleteSelect;
  final VoidCallback onAutocompleteDismiss;
  final VoidCallback? onCancelBanner;
  final VoidCallback? onEditLast;
  final Widget? banner;
  final String? typing;
  final ValueChanged<String> onChanged;

  @override
  State<_Composer> createState() => _ComposerState();
}

class _ComposerState extends State<_Composer> {
  final LayerLink _emojiLink = LayerLink();
  final OverlayPortalController _emojiPortal = OverlayPortalController();

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_handleEmojiEsc);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_handleEmojiEsc);
    super.dispose();
  }

  bool _handleEmojiEsc(KeyEvent event) {
    if (event is KeyDownEvent &&
        event.logicalKey == LogicalKeyboardKey.escape &&
        _emojiPortal.isShowing) {
      _closeEmoji();
      return true;
    }
    return false;
  }

  void _closeEmoji() {
    if (_emojiPortal.isShowing) _emojiPortal.hide();
    widget.focusNode.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final compact = MediaQuery.sizeOf(context).width < 700;
    final palette = context.det;
    return LayoutBuilder(
      builder: (context, constraints) {
        final boardWidth = math.min(420.0, constraints.maxWidth - 24);
        final hasAutocomplete = widget.autocompleteItems.isNotEmpty;
        bool isComposingIme() {
          final composing = widget.controller.value.composing;
          return composing.isValid && !composing.isCollapsed;
        }

        final field = CallbackShortcuts(
          bindings: {
            if (hasAutocomplete) ...{
              const SingleActivator(LogicalKeyboardKey.arrowDown): () =>
                  widget.onAutocompleteMove(1),
              const SingleActivator(LogicalKeyboardKey.arrowUp): () =>
                  widget.onAutocompleteMove(-1),
              const SingleActivator(LogicalKeyboardKey.tab): () =>
                  widget.onAutocompleteSelect(
                    widget.autocompleteItems[widget.autocompleteIndex],
                  ),
              const SingleActivator(LogicalKeyboardKey.escape):
                  widget.onAutocompleteDismiss,
            } else ...{
              if (widget.onCancelBanner != null)
                const SingleActivator(LogicalKeyboardKey.escape):
                    widget.onCancelBanner!,
              if (widget.onEditLast != null && widget.controller.text.isEmpty)
                const SingleActivator(LogicalKeyboardKey.arrowUp):
                    widget.onEditLast!,
            },
            const SingleActivator(LogicalKeyboardKey.keyB, control: true): () =>
                widget.onFormatAction(MarkdownFormatAction.bold),
            const SingleActivator(LogicalKeyboardKey.keyB, meta: true): () =>
                widget.onFormatAction(MarkdownFormatAction.bold),
            const SingleActivator(LogicalKeyboardKey.keyI, control: true): () =>
                widget.onFormatAction(MarkdownFormatAction.italic),
            const SingleActivator(LogicalKeyboardKey.keyI, meta: true): () =>
                widget.onFormatAction(MarkdownFormatAction.italic),
            const SingleActivator(LogicalKeyboardKey.enter): () {
              if (isComposingIme()) return;
              if (hasAutocomplete) {
                widget.onAutocompleteSelect(
                  widget.autocompleteItems[widget.autocompleteIndex],
                );
              } else if (widget.enabled) {
                widget.onSend();
              }
            },
            const SingleActivator(LogicalKeyboardKey.numpadEnter): () {
              if (isComposingIme()) return;
              if (hasAutocomplete) {
                widget.onAutocompleteSelect(
                  widget.autocompleteItems[widget.autocompleteIndex],
                );
              } else if (widget.enabled) {
                widget.onSend();
              }
            },
          },
          child: TextField(
            controller: widget.controller,
            focusNode: widget.focusNode,
            onChanged: widget.onChanged,
            minLines: 1,
            maxLines: 6,
            textCapitalization: TextCapitalization.sentences,
            textAlignVertical: TextAlignVertical.center,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
              fontSize: 14,
              height: 1.35,
              leadingDistribution: TextLeadingDistribution.even,
            ),
            strutStyle: const StrutStyle(
              fontSize: 14,
              height: 1.35,
              forceStrutHeight: true,
              leadingDistribution: TextLeadingDistribution.even,
            ),
            decoration: InputDecoration(
              isDense: true,
              filled: false,
              hintText: widget.editing
                  ? context.l10n.editMessageHint
                  : context.l10n.messageHint,
              border: InputBorder.none,
              enabledBorder: InputBorder.none,
              focusedBorder: InputBorder.none,
              contentPadding: compact
                  ? const EdgeInsets.fromLTRB(6, 9, 6, 13)
                  : const EdgeInsets.fromLTRB(6, 7.5, 6, 13.5),
            ),
          ),
        );

        final inputWidget = kIsWeb
            ? field
            : Actions(
                actions: <Type, Action<Intent>>{
                  PasteTextIntent: CallbackAction<PasteTextIntent>(
                    onInvoke: (_) {
                      widget.onPaste();
                      return null;
                    },
                  ),
                },
                child: field,
              );

        Widget pillIconButton({
          required IconData icon,
          required double size,
          required String tooltip,
          required VoidCallback? onPressed,
          Color? color,
        }) {
          final btnHeight = compact ? 42.0 : 40.0;
          return SizedBox(
            width: 34,
            height: btnHeight,
            child: IconButton(
              onPressed: onPressed,
              tooltip: tooltip,
              padding: EdgeInsets.zero,
              constraints: BoxConstraints.tightFor(
                width: 34,
                height: btnHeight,
              ),
              icon: Icon(icon, size: size),
              color: color ?? palette.textDim,
            ),
          );
        }

        return CompositedTransformTarget(
          link: _emojiLink,
          child: Container(
            padding: EdgeInsets.fromLTRB(
              12,
              compact ? 8 : 9,
              12,
              compact ? (widget.emojiOpen ? 8 : 12) : 9,
            ),
            decoration: BoxDecoration(
              color: palette.ink,
              border: Border(top: BorderSide(color: palette.line)),
            ),
            child: SafeArea(
              top: false,
              bottom: !widget.emojiOpen,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (widget.typing != null)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(8, 0, 8, 6),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          widget.typing!,
                          style: Theme.of(context).textTheme.labelSmall,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                  ?widget.banner,
                  PendingAttachmentsBar(
                    attachments: widget.pendingAttachments,
                    onRemove: widget.onRemoveAttachment,
                    onClearAll: widget.onClearAttachments,
                  ),
                  if (widget.formatToolbarOpen &&
                      widget.pendingVoice == null &&
                      !widget.recordingVoice)
                    RichTextFormatToolbar(
                      onFormat: widget.onFormatAction,
                      onClose: widget.onToggleFormatToolbar,
                    ),
                  if (widget.pendingVoice != null)
                    VoicePreviewBar(
                      voice: widget.pendingVoice!,
                      sending: !widget.enabled,
                      onDiscard: widget.onDiscardPendingVoice,
                      onSend: widget.onSendPendingVoice,
                    )
                  else
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Expanded(
                          child: widget.recordingVoice
                              ? Container(
                                  height: 44,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                  ),
                                  decoration: BoxDecoration(
                                    color:
                                        widget.voiceDragIntent ==
                                            VoiceDragIntent.cancel
                                        ? palette.danger.withValues(alpha: 0.16)
                                        : palette.danger.withValues(
                                            alpha: 0.08,
                                          ),
                                    borderRadius: BorderRadius.circular(16),
                                    border: Border.all(
                                      color: palette.danger.withValues(
                                        alpha:
                                            widget.voiceDragIntent ==
                                                VoiceDragIntent.cancel
                                            ? 0.7
                                            : 0.35,
                                      ),
                                    ),
                                  ),
                                  child: Row(
                                    children: [
                                      Icon(
                                        Icons.fiber_manual_record,
                                        size: 13,
                                        color: palette.danger,
                                      ),
                                      const SizedBox(width: 8),
                                      Text(
                                        '${(widget.voiceElapsedSec ~/ 60).toString().padLeft(2, '0')}:${(widget.voiceElapsedSec % 60).toString().padLeft(2, '0')}',
                                        style: Theme.of(context)
                                            .textTheme
                                            .labelMedium
                                            ?.copyWith(
                                              fontFamily: 'monospace',
                                              color: palette.danger,
                                            ),
                                      ),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: Text(
                                          !widget.voiceLocked
                                              ? (widget.voiceDragIntent ==
                                                        VoiceDragIntent.cancel
                                                    ? context
                                                          .l10n
                                                          .voiceReleaseToCancel
                                                    : '${context.l10n.voiceSlideToCancel} · ${context.l10n.voiceSlideUpToLock}')
                                              : context.l10n.recordingVoice,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: Theme.of(context)
                                              .textTheme
                                              .bodySmall
                                              ?.copyWith(
                                                color:
                                                    widget.voiceDragIntent ==
                                                        VoiceDragIntent.cancel
                                                    ? palette.danger
                                                    : palette.textDim,
                                              ),
                                        ),
                                      ),
                                      if (widget.voiceLocked) ...[
                                        IconButton(
                                          tooltip:
                                              context.l10n.voiceStopToPreview,
                                          onPressed:
                                              widget.onStopVoiceToPreview,
                                          icon: Icon(
                                            Icons.stop_circle_outlined,
                                            size: 20,
                                            color: palette.accent,
                                          ),
                                          visualDensity: VisualDensity.compact,
                                        ),
                                        IconButton(
                                          tooltip: context.l10n.cancel,
                                          onPressed: widget.onCancelVoice,
                                          icon: Icon(
                                            Icons.delete_outline,
                                            size: 19,
                                            color: palette.textDim,
                                          ),
                                          visualDensity: VisualDensity.compact,
                                        ),
                                      ],
                                    ],
                                  ),
                                )
                              : Container(
                                  constraints: BoxConstraints(
                                    minHeight: compact ? 44 : 42,
                                  ),
                                  decoration: BoxDecoration(
                                    color: palette.inkSoft,
                                    borderRadius: BorderRadius.circular(14),
                                    border: Border.all(color: palette.line),
                                  ),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 4,
                                  ),
                                  child: Row(
                                    crossAxisAlignment: CrossAxisAlignment.end,
                                    children: [
                                      Builder(
                                        builder: (btnContext) => pillIconButton(
                                          onPressed: widget.enabled
                                              ? () => widget.onMore(btnContext)
                                              : null,
                                          tooltip: context.l10n.attach,
                                          icon: Icons.add_circle_outline,
                                          size: 20,
                                        ),
                                      ),
                                      if (!compact)
                                        pillIconButton(
                                          onPressed: widget.enabled
                                              ? widget.onAttach
                                              : null,
                                          tooltip: context.l10n.sendFile,
                                          icon: Icons.attach_file,
                                          size: 19,
                                        ),
                                      pillIconButton(
                                        onPressed: widget.enabled
                                            ? widget.onPhotos
                                            : null,
                                        tooltip: context.l10n.sendPhotos,
                                        icon: Icons.photo_outlined,
                                        size: 20,
                                      ),
                                      Expanded(child: inputWidget),
                                      Builder(
                                        builder: (context) => pillIconButton(
                                          onPressed: !widget.enabled
                                              ? null
                                              : compact
                                              ? widget.onEmoji
                                              : () => _emojiPortal.isShowing
                                                    ? _closeEmoji()
                                                    : _emojiPortal.show(),
                                          tooltip: compact && widget.emojiOpen
                                              ? context.l10n.showKeyboard
                                              : context.l10n.emojiPicker,
                                          icon: compact && widget.emojiOpen
                                              ? Icons.keyboard_outlined
                                              : Icons.emoji_emotions_outlined,
                                          color: compact && widget.emojiOpen
                                              ? palette.accent
                                              : null,
                                          size: 20,
                                        ),
                                      ),
                                      if (!compact)
                                        pillIconButton(
                                          onPressed: widget.enabled
                                              ? widget.onToggleFormatToolbar
                                              : null,
                                          tooltip: context.l10n.formatToolbar,
                                          icon: Icons.text_fields_rounded,
                                          color: widget.formatToolbarOpen
                                              ? palette.accent
                                              : null,
                                          size: 19,
                                        ),
                                      if (!compact && VoiceRecorder.isSupported)
                                        pillIconButton(
                                          onPressed: widget.enabled
                                              ? widget.onStartVoice
                                              : null,
                                          tooltip: context.l10n.recordVoice,
                                          icon: Icons.mic_none_outlined,
                                          size: 19,
                                        ),
                                    ],
                                  ),
                                ),
                        ),
                        const SizedBox(width: 8),
                        ValueListenableBuilder<TextEditingValue>(
                          valueListenable: widget.controller,
                          builder: (context, value, _) {
                            final canSend =
                                value.text.trim().isNotEmpty ||
                                widget.pendingAttachments.isNotEmpty;
                            final desktopSendOnly = !compact;
                            final holdingVoice =
                                widget.recordingVoice && !widget.voiceLocked;
                            final lockedVoice =
                                widget.recordingVoice && widget.voiceLocked;
                            final isVoiceHoldTarget =
                                !lockedVoice &&
                                !canSend &&
                                !desktopSendOnly &&
                                widget.enabled &&
                                VoiceRecorder.isSupported;

                            final button = IconButton.filled(
                              onPressed: !widget.enabled
                                  ? null
                                  : (lockedVoice
                                        ? widget.onSendVoice
                                        : (holdingVoice
                                              ? null
                                              : (canSend
                                                    ? widget.onSend
                                                    : (desktopSendOnly
                                                          ? null
                                                          : widget
                                                                .onStartVoice)))),
                              tooltip:
                                  (lockedVoice || canSend || desktopSendOnly)
                                  ? context.l10n.send
                                  : context.l10n.recordVoice,
                              icon: !widget.enabled
                                  ? SizedBox(
                                      width: 17,
                                      height: 17,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: palette.accent,
                                      ),
                                    )
                                  : Icon(
                                      (lockedVoice ||
                                              canSend ||
                                              desktopSendOnly)
                                          ? Icons.arrow_upward
                                          : (holdingVoice
                                                ? Icons.mic_rounded
                                                : Icons.mic_none_outlined),
                                      size: 19,
                                    ),
                              style: IconButton.styleFrom(
                                backgroundColor: holdingVoice
                                    ? (widget.voiceDragIntent ==
                                              VoiceDragIntent.cancel
                                          ? palette.danger
                                          : palette.accent)
                                    : (lockedVoice || canSend
                                          ? palette.accent
                                          : palette.surfaceHigh),
                                foregroundColor:
                                    (holdingVoice || lockedVoice || canSend)
                                    ? palette.accentInk
                                    : palette.text,
                                disabledBackgroundColor: holdingVoice
                                    ? (widget.voiceDragIntent ==
                                              VoiceDragIntent.cancel
                                          ? palette.danger
                                          : palette.accent)
                                    : palette.surfaceHigh,
                                disabledForegroundColor: holdingVoice
                                    ? palette.accentInk
                                    : palette.textDim.withValues(alpha: 0.45),
                                minimumSize: Size(
                                  compact ? 44 : 42,
                                  compact ? 44 : 42,
                                ),
                                maximumSize: Size(
                                  compact ? 44 : 42,
                                  compact ? 44 : 42,
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(
                                    compact ? 12 : 14,
                                  ),
                                ),
                              ),
                            );
                            if (!isVoiceHoldTarget) {
                              return button;
                            }
                            // Keep the same GestureDetector mounted while
                            // transitioning from idle mic -> unlocked hold
                            // recording so slide-to-cancel & slide-to-lock
                            // events continue firing without interruption.
                            return GestureDetector(
                              key: const ValueKey('voice_hold_gesture'),
                              onLongPressStart: (_) =>
                                  widget.onHoldVoiceStart(),
                              onLongPressMoveUpdate: (details) => widget
                                  .onHoldVoiceMove(details.offsetFromOrigin),
                              onLongPressEnd: (_) => widget.onHoldVoiceEnd(),
                              onLongPressCancel: widget.onCancelVoice,
                              child: button,
                            );
                          },
                        ),
                      ],
                    ),
                  if (!compact)
                    OverlayPortal(
                      controller: _emojiPortal,
                      overlayChildBuilder: (context) => Stack(
                        children: [
                          Positioned.fill(
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: _closeEmoji,
                            ),
                          ),
                          CompositedTransformFollower(
                            link: _emojiLink,
                            showWhenUnlinked: false,
                            targetAnchor: Alignment.topRight,
                            followerAnchor: Alignment.bottomRight,
                            offset: const Offset(-56, -6),
                            child: Material(
                              elevation: 10,
                              color: palette.surface,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                                side: BorderSide(color: palette.line),
                              ),
                              clipBehavior: Clip.antiAlias,
                              child: SizedBox(
                                width: boardWidth,
                                child: widget.emojiBoard(_closeEmoji),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _ComposerBanner extends StatelessWidget {
  const _ComposerBanner({
    required this.title,
    required this.body,
    required this.onClose,
    this.leading,
  });

  final String title;
  final String body;
  final VoidCallback onClose;
  final Widget? leading;

  @override
  Widget build(BuildContext context) {
    final palette = context.det;
    return Container(
      margin: const EdgeInsets.fromLTRB(2, 0, 2, 8),
      padding: const EdgeInsets.fromLTRB(10, 6, 4, 6),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: palette.line),
      ),
      child: Row(
        children: [
          Container(
            width: 3,
            height: 30,
            decoration: BoxDecoration(
              color: palette.accent,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(width: 10),
          if (leading != null) ...[leading!, const SizedBox(width: 8)],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: Theme.of(context).textTheme.labelSmall
                      ?.copyWith(color: palette.accent),
                ),
                Text(
                  body.replaceAll('\n', ' '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelSmall,
                ),
              ],
            ),
          ),
          IconButton(
            onPressed: onClose,
            tooltip: context.l10n.cancel,
            icon: const Icon(Icons.close, size: 17),
            color: palette.textDim,
            visualDensity: VisualDensity.compact,
          ),
        ],
      ),
    );
  }
}

class _CenteredMessage extends StatelessWidget {
  const _CenteredMessage({
    required this.title,
    required this.detail,
    this.action,
  });

  final String title;
  final String detail;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(title, style: textTheme.titleMedium),
            const SizedBox(height: 6),
            Text(
              detail,
              textAlign: TextAlign.center,
              style: textTheme.bodySmall,
            ),
            if (action != null) ...[const SizedBox(height: 10), action!],
          ],
        ),
      ),
    );
  }
}
