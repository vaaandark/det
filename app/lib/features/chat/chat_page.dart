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
import '../../core/matrix_rtc_livekit.dart';
import '../../core/message_outbox.dart';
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

import '../../core/error_log.dart';

part 'chat_composer.dart';
part 'chat_event_row.dart';
part 'chat_page_actions.dart';
part 'chat_reactions.dart';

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
    } on Object catch (e, s) {
      DetErrorLog.warn('chat_page:231', e, s);
    }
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
  TimelineReactionIndex _memoReactionIndex = TimelineReactionIndex.empty;
  SendQueueSummary _memoSendQueue = const SendQueueSummary(
    pending: [],
    failed: [],
  );
  bool _memoHasUnableToDecrypt = false;

  void _invalidateTimelineMemo() {
    _timelineRevision++;
  }

  ({
    List<Event> visible,
    List<Event> gallery,
    TimelineReactionIndex reactionIndex,
    SendQueueSummary sendQueue,
    bool hasUnableToDecrypt,
  })
  _resolveVisibleAndGallery(Timeline timeline, {required bool hideMembership}) {
    final ignoredCount = _client.ignoredUsers.length;
    if (identical(_memoTimeline, timeline) &&
        _memoRevision == _timelineRevision &&
        _memoHideMembership == hideMembership &&
        _memoIgnoredCount == ignoredCount) {
      return (
        visible: _memoVisibleEvents,
        gallery: _memoGalleryImages,
        reactionIndex: _memoReactionIndex,
        sendQueue: _memoSendQueue,
        hasUnableToDecrypt: _memoHasUnableToDecrypt,
      );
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
    final reactionIndex = TimelineReactionIndex.fromTimeline(timeline);
    final sendQueue = summarizeSendQueue(timeline.events);
    var hasUtd = false;
    for (final e in timeline.events) {
      if (e.isUnableToDecrypt) {
        hasUtd = true;
        break;
      }
    }
    if (_eventKeys.length > visible.length + 64) {
      final activeIds = {for (final e in visible) e.eventId};
      _eventKeys.removeWhere((id, _) => !activeIds.contains(id));
    }
    _memoTimeline = timeline;
    _memoRevision = _timelineRevision;
    _memoHideMembership = hideMembership;
    _memoIgnoredCount = ignoredCount;
    _memoVisibleEvents = visible;
    _memoGalleryImages = gallery;
    _memoReactionIndex = reactionIndex;
    _memoSendQueue = sendQueue;
    _memoHasUnableToDecrypt = hasUtd;
    return (
      visible: visible,
      gallery: gallery,
      reactionIndex: reactionIndex,
      sendQueue: sendQueue,
      hasUnableToDecrypt: hasUtd,
    );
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
      } on Object catch (e, s) {
        DetErrorLog.warn('chat_page:396', e, s);
      }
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

  void _updateState(VoidCallback fn) {
    if (mounted) setState(fn);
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
          await MessageOutbox.instance.retryEvent(event);
        } on Exception catch (e, s) {
          Logs().w('ChatPage: retry failed for ${event.eventId}', e, s);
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
        } on Object catch (e, s) {
          DetErrorLog.warn('chat_page:784', e, s);
        }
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
      } on Object catch (e, s) {
        DetErrorLog.warn('chat_page:951', e, s);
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
    } on Object catch (e, s) {
      DetErrorLog.warn('chat_page:1094', e, s);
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
              (event.type == EventTypes.Message ||
                  event.type == EventTypes.Sticker) &&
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
      } on Object catch (e, s) {
        DetErrorLog.warn('chat_page:1154', e, s);
      }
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
    } on Object catch (e, s) {
      DetErrorLog.warn('chat_page:1168', e, s);
    }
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
    final resolvedTimeline = _timeline != null
        ? _resolveVisibleAndGallery(_timeline!, hideMembership: hideMembership)
        : null;
    final activeJitsiCall = findActiveJitsiCall(room);
    final needsKeys =
        !bannerDismissed &&
        !_cryptoConnected &&
        room.encrypted &&
        (resolvedTimeline?.hasUnableToDecrypt ?? false);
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
                              activeJitsiCall != null)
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
                  if (activeJitsiCall case final activeCall?)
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
                            if (resolvedTimeline != null &&
                                resolvedTimeline.sendQueue.hasItems)
                              SendQueueBanner(
                                summary: resolvedTimeline.sendQueue,
                                retrying: _retryingSendQueue,
                                onRetryAll: () => _retryFailedQueue(
                                  resolvedTimeline.sendQueue.failed,
                                ),
                                onDiscardAll: () => _discardFailedQueue(
                                  resolvedTimeline.sendQueue.failed,
                                ),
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
          final row = RepaintBoundary(
            child: KeyedSubtree(
              key: eventKey,
              child: _EventRow(
                event: event,
                room: widget.room,
                timeline: timeline,
                reactionIndex: resolved.reactionIndex,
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
