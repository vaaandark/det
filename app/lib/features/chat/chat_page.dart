import 'dart:async';
import 'dart:math' as math;

import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import '../../core/notifications.dart';
import '../../l10n/l10n.dart';
import '../../ui/format.dart';
import '../../ui/markdown_text.dart';
import '../rooms/room_info_page.dart';
import '../settings/security_page.dart';
import '../search/search_page.dart';
import 'thread_page.dart';
import '../../ui/theme.dart';
import 'attachments.dart';
import 'emoji_picker.dart';
import 'image_packs.dart';
import 'location_card.dart';
import 'media_players.dart';
import 'poll_card.dart';

class ChatPage extends StatefulWidget {
  const ChatPage({super.key, required this.room, this.embedded = false});

  final Room room;

  /// When true the page is rendered inside a split view and gets no back
  /// button; navigation is owned by the surrounding layout.
  final bool embedded;

  @override
  State<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends State<ChatPage> {
  final _input = TextEditingController();
  final _focus = FocusNode();

  Timeline? _timeline;
  Object? _error;
  bool _loadingHistory = false;
  bool _sending = false;
  Event? _replyTo;
  Event? _editing;
  Timer? _typingTimer;
  bool _typingSent = false;
  StreamSubscription<SyncUpdate>? _syncSub;
  EventId? _lastReceipt;
  final Set<String> _threadProbed = {};
  ImagePacks _packs = const ImagePacks();
  bool _loadingPacks = false;

  Client get _client => widget.room.client;

  @override
  void initState() {
    super.initState();
    DetNotifications.activeRoomId.value = widget.room.id;
    _syncSub = _client.onSync.stream.listen((_) {
      if (mounted) setState(() {});
      _loadPacks();
    });
    _loadTimeline();
    _loadPacks();
  }

  @override
  void dispose() {
    if (DetNotifications.activeRoomId.value == widget.room.id) {
      DetNotifications.activeRoomId.value = null;
    }
    _typingTimer?.cancel();
    if (_typingSent) {
      widget.room.setTyping(false).catchError((_) {});
    }
    _syncSub?.cancel();
    _input.dispose();
    _focus.dispose();
    super.dispose();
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
    final start = selection.start >= 0 ? selection.start : text.length;
    final end = selection.end >= 0 ? selection.end : text.length;
    final next = text.replaceRange(start, end, value);
    _input.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: start + value.length),
    );
  }

  Future<void> _sendSticker(EmoteImage sticker) async {
    try {
      await ImagePacks.sendSticker(widget.room, sticker);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.sendFailed('$error'))),
      );
    }
  }

  Future<void> _openEmojiPicker() async {
    await showEmojiPicker(
      context: context,
      room: widget.room,
      onText: _insertText,
      onSticker: _sendSticker,
      onPacksChanged: (packs) {
        if (mounted) setState(() => _packs = packs);
      },
    );
    if (mounted) _focus.requestFocus();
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
    try {
      final timeline = await widget.room.getTimeline(
        onUpdate: _refresh,
        onNewEvent: _refresh,
        onInsert: (_) => _refresh(),
        onRemove: (_) => _refresh(),
      );
      if (!mounted) return;
      setState(() => _timeline = timeline);
      _markRead();
      _probeThreads(timeline);
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = error);
    }
  }

  void _refresh() {
    if (!mounted) return;
    setState(() {});
    _markRead();
    final timeline = _timeline;
    if (timeline != null) _probeThreads(timeline);
  }

  void _markRead() {
    final timeline = _timeline;
    if (timeline == null) return;
    final events = timeline.events;
    if (events.isEmpty) return;
    final latest = events.first;
    if (!latest.status.isSent) return;
    if (_lastReceipt == latest.eventId) return;
    _lastReceipt = latest.eventId;
    widget.room.setReadMarker(latest.eventId).catchError((_) {});
  }

  Future<void> _probeThreads(Timeline timeline) async {
    final events = timeline.events
        .where(
          (event) =>
              event.type == EventTypes.Message &&
              event.relationshipType == null &&
              !_threadProbed.contains(event.eventId),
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
    if (text.trim().isEmpty) {
      _stopTyping();
      return;
    }
    if (!_typingSent) {
      _typingSent = true;
      widget.room.setTyping(true, timeout: 15000).catchError((_) {});
    }
    _typingTimer?.cancel();
    _typingTimer = Timer(const Duration(seconds: 6), _stopTyping);
  }

  void _stopTyping() {
    _typingTimer?.cancel();
    _typingTimer = null;
    if (!_typingSent) return;
    _typingSent = false;
    widget.room.setTyping(false).catchError((_) {});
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
    setState(() => _loadingHistory = true);
    try {
      await timeline.requestHistory();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.l10n.historyLoadFailed('$error'))),
        );
      }
    } finally {
      if (mounted) setState(() => _loadingHistory = false);
    }
  }

  Future<void> _send() async {
    final text = _input.text.trim();
    if (text.isEmpty || _sending) return;

    final replyTo = _replyTo;
    final editing = _editing;
    _input.clear();
    setState(() {
      _sending = true;
      _replyTo = null;
      _editing = null;
    });
    try {
      if (editing != null) {
        await widget.room.sendTextEvent(text, editEventId: editing.eventId);
      } else {
        await widget.room.sendTextEvent(text, inReplyTo: replyTo);
      }
    } catch (error) {
      if (!mounted) return;
      _input.text = text;
      setState(() {
        _replyTo = replyTo;
        _editing = editing;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.sendFailed('$error'))),
      );
    } finally {
      _stopTyping();
      if (mounted) {
        setState(() => _sending = false);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _focus.requestFocus();
        });
      }
    }
  }

  Future<void> _createPoll() {
    return showCreatePollDialog(context: context, room: widget.room);
  }

  Future<void> _showComposeMenu() async {
    final action = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: context.det.surface,
      showDragHandle: true,
      builder: (sheet) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: Icon(Icons.image_outlined, color: context.det.accent),
              title: Text(sheet.l10n.attach),
              onTap: () => Navigator.pop(sheet, 'attach'),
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
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (!mounted || action == null) return;
    switch (action) {
      case 'attach':
        await _pickAttachment();
      case 'poll':
        await _createPoll();
      case 'location':
        await _shareLocation();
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
      await widget.room.sendLocation(
        body,
        'geo:${location.latitude},${location.longitude}',
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.sendFailed('$error'))),
      );
    }
  }

  void _openThread(Event root) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ThreadPage(room: widget.room, root: root),
      ),
    );
  }

  void _startReply(Event event) {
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
    setState(() {
      _editing = event;
      _replyTo = null;
    });
    _input.text = body;
    _input.selection = TextSelection.collapsed(offset: body.length);
    _focus.requestFocus();
  }

  void _cancelReply() {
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
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.actionFailed('$error'))),
      );
    }
  }

  Future<void> _copyEvent(Event event) async {
    final timeline = _timeline;
    final body = timeline == null
        ? event.body
        : event.getDisplayEvent(timeline).body;
    await Clipboard.setData(ClipboardData(text: body));
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(context.l10n.copied)));
  }

  Future<void> _pickAttachment() async {
    if (_sending) return;
    XFile? picked;
    try {
      picked = await openFile();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.l10n.uploadFailed('$error'))),
        );
      }
      return;
    }
    if (picked == null || !mounted) return;

    final name = picked.name;
    setState(() => _sending = true);
    try {
      final bytes = await picked.readAsBytes();
      final mime = picked.mimeType ?? '';
      final file = mime.startsWith('image/')
          ? await MatrixImageFile.create(
              bytes: bytes,
              name: name,
              mimeType: mime,
            )
          : MatrixFile.fromMimeType(
              bytes: bytes,
              name: name,
              mimeType: picked.mimeType,
            );
      await widget.room.sendFileEvent(file);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.l10n.uploadFailed('$error'))),
        );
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
      return _ComposerBanner(
        title: '${context.l10n.reply} ${eventSenderName(reply)}',
        body: reply.body,
        onClose: _cancelReply,
      );
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final room = widget.room;
    final textTheme = Theme.of(context).textTheme;
    final needsKeys =
        room.encrypted &&
        (_timeline?.events.any((event) => event.isUnableToDecrypt) ?? false);
    final subtitle = room.encrypted
        ? context.l10n.encrypted
        : room.isDirectChat
        ? context.l10n.directChat
        : context.l10n.groupChat;

    return Scaffold(
      appBar: AppBar(
        backgroundColor: context.det.ink,
        surfaceTintColor: Colors.transparent,
        automaticallyImplyLeading: !widget.embedded,
        titleSpacing: widget.embedded ? 16 : 4,
        actions: [
          IconButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => SearchPage(client: _client, room: room),
              ),
            ),
            tooltip: context.l10n.search,
            icon: const Icon(Icons.search),
          ),
          IconButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => RoomInfoPage(room: room)),
            ),
            tooltip: context.l10n.roomInfo,
            icon: const Icon(Icons.info_outline),
          ),
        ],
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              roomName(room),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: textTheme.titleMedium,
            ),
            Row(
              children: [
                if (room.encrypted) ...[
                  Icon(
                    Icons.lock_outline,
                    size: 11,
                    color: context.det.textDim,
                  ),
                  const SizedBox(width: 3),
                ],
                Text(subtitle, style: textTheme.labelSmall),
              ],
            ),
          ],
        ),
      ),
      body: Column(
        children: [
          if (room
                  .getState(EventTypes.RoomTombstone)
                  ?.content['replacement_room']
              case final String replacement)
            Container(
              padding: const EdgeInsets.fromLTRB(14, 8, 8, 8),
              color: context.det.surfaceHigh,
              child: Row(
                children: [
                  Icon(Icons.upgrade, size: 16, color: context.det.accent),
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
          if (needsKeys)
            Container(
              padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
              color: context.det.surfaceHigh,
              child: Row(
                children: [
                  Icon(Icons.lock_outline, size: 18, color: context.det.danger),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          context.l10n.encryptedNoKeysTitle,
                          style: textTheme.labelLarge,
                        ),
                        Text(
                          context.l10n.encryptedNoKeysBody,
                          style: textTheme.labelSmall,
                        ),
                      ],
                    ),
                  ),
                  TextButton(
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => SecurityPage(client: _client),
                      ),
                    ),
                    child: Text(context.l10n.openSecurity),
                  ),
                ],
              ),
            ),
          Expanded(child: _buildTimeline()),
          _Composer(
            controller: _input,
            focusNode: _focus,
            enabled: !_sending,
            onSend: _send,
            onEmoji: _openEmojiPicker,
            onMore: _showComposeMenu,
            emojiBoard: _emojiBoard,
            banner: _composerBanner(context),
            typing: _typingText(context),
            onChanged: _onInputChanged,
          ),
        ],
      ),
    );
  }

  Widget _buildTimeline() {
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

    final events = timeline.events;
    if (events.isEmpty) {
      return _CenteredMessage(
        title: context.l10n.noMessages,
        detail: context.l10n.saySomething,
      );
    }

    final maxWidth = math.min(MediaQuery.sizeOf(context).width * 0.78, 620.0);

    return ListView.builder(
      reverse: true,
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
      itemCount: events.length + 1,
      itemBuilder: (context, index) {
        if (index == events.length) {
          return _historyLoader(timeline);
        }

        final event = events[index];
        final older = index + 1 < events.length ? events[index + 1] : null;
        final showSender =
            older == null ||
            older.senderId != event.senderId ||
            older.type != event.type;

        return _EventRow(
          event: event,
          room: widget.room,
          timeline: timeline,
          own: event.senderId == _client.userID,
          showSender: showSender,
          maxWidth: maxWidth,
          packs: _packs,
          onReply: _startReply,
          onEdit: _startEdit,
          onDelete: _deleteEvent,
          onCopy: _copyEvent,
          onOpenThread: _openThread,
        );
      },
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

class _EventRow extends StatelessWidget {
  const _EventRow({
    required this.event,
    required this.room,
    required this.timeline,
    required this.own,
    required this.showSender,
    required this.maxWidth,
    required this.packs,
    required this.onReply,
    required this.onEdit,
    required this.onDelete,
    required this.onCopy,
    required this.onOpenThread,
  });

  final Event event;
  final Room room;
  final Timeline timeline;
  final bool own;
  final bool showSender;
  final double maxWidth;
  final ImagePacks packs;
  final void Function(Event event) onReply;
  final void Function(Event event) onEdit;
  final void Function(Event event) onDelete;
  final void Function(Event event) onCopy;
  final void Function(Event event) onOpenThread;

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
    try {
      await room.sendReaction(event.eventId, key);
    } catch (_) {
      // A failed reaction is not worth interrupting the conversation.
    }
  }

  Future<void> _toggleReaction(_ReactionSummary summary) async {
    try {
      final mine = summary.mineEventId;
      if (mine != null) {
        await room.redactEvent(mine);
      } else {
        await room.sendReaction(event.eventId, summary.key);
      }
    } catch (_) {
      // Ignore: the sync stream will correct the UI either way.
    }
  }

  @override
  Widget build(BuildContext context) {
    if (event.type == EventTypes.Reaction ||
        event.type == PollEventContent.responseType ||
        event.type == PollEventContent.endType ||
        event.relationshipType == RelationshipTypes.edit ||
        event.relationshipType == RelationshipTypes.thread) {
      return const SizedBox.shrink();
    }
    final isPoll = event.type == PollEventContent.startType;
    if (!isPoll &&
        event.type != EventTypes.Message &&
        event.type != EventTypes.Sticker) {
      final label = systemEventLabel(event, context.l10n);
      if (label == null) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Center(
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12,
              color: context.det.textDim,
              height: 1.4,
            ),
          ),
        ),
      );
    }

    if (event.redacted) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Text(
          context.l10n.messageDeleted,
          style: TextStyle(
            fontSize: 12,
            fontStyle: FontStyle.italic,
            color: context.det.textDim,
          ),
        ),
      );
    }

    final textTheme = Theme.of(context).textTheme;
    final display = event.getDisplayEvent(timeline);
    final body = event.inReplyToEventId() != null
        ? stripReplyFallback(display.body)
        : display.body;
    final edited = event.hasAggregatedEvents(timeline, RelationshipTypes.edit);
    final reactions = _reactions();
    final quote = _replyQuote(context);

    return Align(
      alignment: own ? Alignment.centerRight : Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Column(
            crossAxisAlignment: own
                ? CrossAxisAlignment.end
                : CrossAxisAlignment.start,
            children: [
              if (showSender && !own)
                Padding(
                  padding: const EdgeInsets.only(left: 6, bottom: 4),
                  child: Text(
                    eventSenderName(event),
                    style: textTheme.labelSmall?.copyWith(
                      color: context.det.secondary,
                    ),
                  ),
                ),
              ?quote,
              _SwipeReply(
                enabled: MediaQuery.sizeOf(context).width < 700,
                onReply: () => onReply(event),
                child: GestureDetector(
                  onLongPress: () => _showActions(context),
                  onDoubleTap: _isMedia || isPoll ? null : () => _react('❤️'),
                  child: isPoll
                      ? PollCard(event: event, timeline: timeline)
                      : _content(context, textTheme, body),
                ),
              ),
              if (_threadCount() > 0)
                Padding(
                  padding: const EdgeInsets.only(top: 5),
                  child: InkWell(
                    onTap: () => onOpenThread(event),
                    borderRadius: BorderRadius.circular(10),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: context.det.surfaceHigh,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: context.det.line),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.forum_outlined,
                            size: 13,
                            color: context.det.accent,
                          ),
                          const SizedBox(width: 5),
                          Text(
                            context.l10n.threadReplies(_threadCount()),
                            style: textTheme.labelSmall?.copyWith(
                              color: context.det.accent,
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
                    spacing: 4,
                    runSpacing: 4,
                    children: [
                      for (final summary in reactions)
                        _ReactionChip(
                          summary: summary,
                          onTap: () => _toggleReaction(summary),
                        ),
                    ],
                  ),
                ),
              Padding(
                padding: const EdgeInsets.only(top: 3, left: 6, right: 6),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      formatStamp(
                        event.originServerTs,
                        Localizations.localeOf(context).toString(),
                      ),
                      style: textTheme.labelSmall,
                    ),
                    if (own) ...[
                      const SizedBox(width: 6),
                      _StatusIcon(event: event),
                    ],
                    if (edited) ...[
                      const SizedBox(width: 6),
                      Text(context.l10n.edited, style: textTheme.labelSmall),
                    ],
                    const SizedBox(width: 6),
                    InkWell(
                      onTap: () => _showPicker(context),
                      borderRadius: BorderRadius.circular(8),
                      child: Padding(
                        padding: EdgeInsets.all(2),
                        child: Icon(
                          Icons.add_reaction_outlined,
                          size: 13,
                          color: context.det.textDim,
                        ),
                      ),
                    ),
                    const SizedBox(width: 2),
                    InkWell(
                      onTap: () => _showActions(context),
                      borderRadius: BorderRadius.circular(8),
                      child: Padding(
                        padding: EdgeInsets.all(2),
                        child: Icon(
                          Icons.more_horiz,
                          size: 14,
                          color: context.det.textDim,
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

  Widget _content(BuildContext context, TextTheme textTheme, String body) {
    if (event.messageType == MessageTypes.Sticker) {
      return AttachmentImage(event: event, maxWidth: 180, maxHeight: 180);
    }
    if (event.messageType == MessageTypes.Image) {
      return AttachmentImage(event: event);
    }
    if (event.messageType == MessageTypes.Location) {
      return LocationCard(event: event);
    }
    if (_isMedia) {
      if (event.messageType == MessageTypes.Video) {
        return AttachmentVideo(event: event);
      }
      if (event.messageType == MessageTypes.Audio) {
        return AttachmentAudio(event: event);
      }
      return AttachmentFileCard(event: event);
    }

    final emote = event.messageType == MessageTypes.Emote;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
      decoration: BoxDecoration(
        color: own ? context.det.accent : context.det.surfaceHigh,
        borderRadius: BorderRadius.only(
          topLeft: const Radius.circular(16),
          topRight: const Radius.circular(16),
          bottomLeft: Radius.circular(own ? 16 : 5),
          bottomRight: Radius.circular(own ? 5 : 16),
        ),
      ),
      child: MarkdownText(
        text: emote ? '${eventSenderName(event)} $body' : body,
        style: textTheme.bodyMedium?.copyWith(
          color: own ? context.det.accentInk : context.det.text,
          fontStyle: emote ? FontStyle.italic : FontStyle.normal,
        ),
        linkColor: own ? context.det.accentInk : context.det.secondary,
        mentionColor: own ? context.det.accentInk : context.det.accent,
        emotes: packs.emoticonMap,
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
    if (parent == null) return null;
    final parentDisplay = parent.getDisplayEvent(timeline);
    final parentBody = parent.inReplyToEventId() != null
        ? stripReplyFallback(parentDisplay.body)
        : parentDisplay.body;
    return Container(
      margin: const EdgeInsets.only(bottom: 4),
      padding: const EdgeInsets.fromLTRB(10, 6, 10, 6),
      decoration: BoxDecoration(
        color: context.det.surfaceHigh,
        borderRadius: BorderRadius.circular(10),
        border: Border(left: BorderSide(color: context.det.accent, width: 3)),
      ),
      child: Text(
        '${eventSenderName(parent)}: $parentBody',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: Theme.of(context).textTheme.labelSmall,
      ),
    );
  }

  void _showActions(BuildContext context) {
    final canEdit = own && event.messageType == MessageTypes.Text;
    final canDelete =
        own || room.canChangeStateEvent(EventTypes.RoomPowerLevels);
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: context.det.surface,
      showDragHandle: true,
      builder: (sheet) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: Icon(Icons.reply, color: sheet.det.accent),
              title: Text(sheet.l10n.reply),
              onTap: () {
                Navigator.pop(sheet);
                onReply(event);
              },
            ),
            ListTile(
              leading: Icon(Icons.copy, color: sheet.det.accent),
              title: Text(sheet.l10n.copyMessage),
              onTap: () {
                Navigator.pop(sheet);
                onCopy(event);
              },
            ),
            ListTile(
              leading: Icon(
                Icons.add_reaction_outlined,
                color: sheet.det.accent,
              ),
              title: Text(sheet.l10n.react),
              onTap: () {
                Navigator.pop(sheet);
                _showPicker(context);
              },
            ),
            if (canEdit)
              ListTile(
                leading: Icon(Icons.edit_outlined, color: sheet.det.accent),
                title: Text(sheet.l10n.editMessage),
                onTap: () {
                  Navigator.pop(sheet);
                  onEdit(event);
                },
              ),
            ListTile(
              leading: Icon(Icons.forum_outlined, color: sheet.det.accent),
              title: Text(sheet.l10n.replyInThread),
              onTap: () {
                Navigator.pop(sheet);
                onOpenThread(event);
              },
            ),
            if (canDelete)
              ListTile(
                leading: Icon(Icons.delete_outline, color: sheet.det.danger),
                title: Text(
                  sheet.l10n.deleteMessage,
                  style: TextStyle(color: sheet.det.danger),
                ),
                onTap: () {
                  Navigator.pop(sheet);
                  onDelete(event);
                },
              ),
            const SizedBox(height: 8),
          ],
        ),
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

  List<_ReactionSummary> _reactions() {
    final grouped = <String, _ReactionSummary>{};
    final seen = <String>{};

    // The server aggregates relations on recent events; use them so reactions
    // from before this timeline was opened still show up.
    final relations = event.unsigned?['m.relations'];
    if (relations is Map) {
      final annotation = relations['m.annotation'];
      if (annotation is Map) {
        final chunk = annotation['chunk'];
        if (chunk is List) {
          for (final item in chunk) {
            if (item is! Map) continue;
            final key = _reactionKeyOf(item);
            final sender = item['sender'];
            final id = item['event_id'];
            if (key == null) continue;
            if (id is String) seen.add(id);
            final mine = sender == room.client.userID;
            final previous = grouped[key];
            grouped[key] = _ReactionSummary(
              key,
              (previous?.count ?? 0) + 1,
              (previous?.mine ?? false) || mine,
              mine && id is String ? EventId(id) : previous?.mineEventId,
            );
          }
        }
      }
    }

    for (final reaction in event.aggregatedEvents(
      timeline,
      RelationshipTypes.reaction,
    )) {
      final key = _reactionKeyOf(reaction.content);
      if (key == null) continue;
      if (seen.contains(reaction.eventId)) continue;
      final mine = reaction.senderId == room.client.userID;
      final previous = grouped[key];
      grouped[key] = _ReactionSummary(
        key,
        (previous?.count ?? 0) + 1,
        (previous?.mine ?? false) || mine,
        mine ? reaction.eventId : previous?.mineEventId,
      );
    }

    final list = grouped.values.toList()
      ..sort((a, b) => b.count.compareTo(a.count));
    return list;
  }

  void _showPicker(BuildContext context) {
    const emojis = ['👍', '❤️', '😂', '🎉', '👀', '🔥', '🤔', '😢', '🙏', '✅'];
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: context.det.surface,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final emoji in emojis)
                    InkWell(
                      onTap: () {
                        Navigator.pop(sheetContext);
                        _react(emoji);
                      },
                      borderRadius: BorderRadius.circular(12),
                      child: Container(
                        width: 48,
                        height: 48,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(12),
                          color: context.det.surfaceHigh,
                        ),
                        child: Text(
                          emoji,
                          style: const TextStyle(fontSize: 22),
                        ),
                      ),
                    ),
                ],
              ),
              if (packs.emoticons.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(
                  context.l10n.customEmojiTab,
                  style: Theme.of(context).textTheme.labelSmall,
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final emote in packs.emoticons)
                      InkWell(
                        onTap: () {
                          Navigator.pop(sheetContext);
                          _react(':${emote.shortcode}:');
                        },
                        borderRadius: BorderRadius.circular(12),
                        child: Container(
                          width: 48,
                          height: 48,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(12),
                            color: context.det.surfaceHigh,
                          ),
                          child: CustomEmojiImage(emoji: emote, size: 30),
                        ),
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Swipe a message to the right to reply, like Telegram/WhatsApp.
class _SwipeReply extends StatefulWidget {
  const _SwipeReply({
    required this.enabled,
    required this.onReply,
    required this.child,
  });

  final bool enabled;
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

  void _start(DragStartDetails details) {
    if (!widget.enabled) return;
    setState(() => _dragging = true);
  }

  void _update(DragUpdateDetails details) {
    if (!widget.enabled) return;
    final next = (_dx + details.delta.dx).clamp(0.0, _max);
    if (next != _dx) setState(() => _dx = next);
  }

  void _end(DragEndDetails details) {
    if (!widget.enabled) return;
    final trigger = _dx >= _threshold;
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
    setState(() {
      _dx = 0;
      _dragging = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final progress = (_dx / _threshold).clamp(0.0, 1.0);
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned(
          left: 4,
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

class _ReactionSummary {
  const _ReactionSummary(this.key, this.count, this.mine, this.mineEventId);

  final String key;
  final int count;
  final bool mine;
  final EventId? mineEventId;
}

class _ReactionChip extends StatelessWidget {
  const _ReactionChip({required this.summary, required this.onTap});

  final _ReactionSummary summary;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final mine = summary.mineEventId != null;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: mine
              ? context.det.accent.withValues(alpha: 0.16)
              : context.det.surfaceHigh,
          border: Border.all(
            color: mine
                ? context.det.accent.withValues(alpha: 0.5)
                : context.det.line,
          ),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Text(
          '${summary.key} ${summary.count}',
          style: TextStyle(
            fontSize: 12,
            height: 1.3,
            color: mine ? context.det.accent : context.det.text,
          ),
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
      EventStatus.error => IconButton(
        onPressed: () => event.sendAgain(),
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints(minWidth: 18, minHeight: 18),
        icon: Icon(Icons.error_outline, size: 14, color: context.det.danger),
        tooltip: context.l10n.resend,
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
    required this.onSend,
    required this.onEmoji,
    required this.onMore,
    required this.emojiBoard,
    this.banner,
    this.typing,
    required this.onChanged,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final bool enabled;
  final VoidCallback onSend;
  final VoidCallback onEmoji;
  final VoidCallback onMore;
  final Widget Function(VoidCallback close) emojiBoard;
  final Widget? banner;
  final String? typing;
  final ValueChanged<String> onChanged;

  @override
  State<_Composer> createState() => _ComposerState();
}

class _ComposerState extends State<_Composer> {
  final LayerLink _emojiLink = LayerLink();
  final OverlayPortalController _emojiPortal = OverlayPortalController();

  void _closeEmoji() {
    if (_emojiPortal.isShowing) _emojiPortal.hide();
    widget.focusNode.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final compact = MediaQuery.sizeOf(context).width < 700;
    return LayoutBuilder(
      builder: (context, constraints) {
        final boardWidth = math.min(420.0, constraints.maxWidth - 24);
        return CompositedTransformTarget(
          link: _emojiLink,
          child: Container(
            padding: const EdgeInsets.fromLTRB(10, 8, 12, 10),
            color: context.det.ink,
            child: SafeArea(
              top: false,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (widget.typing != null)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(14, 0, 14, 6),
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
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Expanded(
                        // Telegram-style pill: emoji and attach live inside
                        // the input, the send button sits outside it.
                        child: Container(
                          decoration: BoxDecoration(
                            color: context.det.surfaceHigh,
                            borderRadius: BorderRadius.circular(24),
                          ),
                          padding: const EdgeInsets.symmetric(horizontal: 2),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              Builder(
                                builder: (context) => IconButton(
                                  onPressed: !widget.enabled
                                      ? null
                                      : compact
                                      ? widget.onEmoji
                                      : () => _emojiPortal.isShowing
                                            ? _closeEmoji()
                                            : _emojiPortal.show(),
                                  tooltip: context.l10n.emojiPicker,
                                  visualDensity: VisualDensity.compact,
                                  icon: const Icon(
                                    Icons.emoji_emotions_outlined,
                                  ),
                                  color: context.det.textDim,
                                ),
                              ),
                              Expanded(
                                child: CallbackShortcuts(
                                  bindings: {
                                    const SingleActivator(
                                      LogicalKeyboardKey.enter,
                                    ): () {
                                      if (widget.enabled) widget.onSend();
                                    },
                                    const SingleActivator(
                                      LogicalKeyboardKey.numpadEnter,
                                    ): () {
                                      if (widget.enabled) widget.onSend();
                                    },
                                  },
                                  child: TextField(
                                    controller: widget.controller,
                                    focusNode: widget.focusNode,
                                    // Keep the field enabled while a send is
                                    // in flight: disabling it drops focus and
                                    // hides the Android keyboard.
                                    minLines: 1,
                                    maxLines: 6,
                                    textCapitalization:
                                        TextCapitalization.sentences,
                                    decoration: InputDecoration(
                                      isDense: true,
                                      filled: false,
                                      hintText: context.l10n.messageHint,
                                      border: InputBorder.none,
                                      enabledBorder: InputBorder.none,
                                      focusedBorder: InputBorder.none,
                                      contentPadding:
                                          const EdgeInsets.symmetric(
                                            horizontal: 2,
                                            vertical: 12,
                                          ),
                                    ),
                                  ),
                                ),
                              ),
                              IconButton(
                                onPressed: widget.enabled
                                    ? widget.onMore
                                    : null,
                                tooltip: context.l10n.attach,
                                visualDensity: VisualDensity.compact,
                                icon: const Icon(Icons.add),
                                color: context.det.textDim,
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      IconButton.filled(
                        onPressed: widget.enabled ? widget.onSend : null,
                        tooltip: context.l10n.send,
                        icon: const Icon(Icons.arrow_upward),
                        style: IconButton.styleFrom(
                          backgroundColor: context.det.accent,
                          foregroundColor: context.det.accentInk,
                          disabledBackgroundColor: context.det.line,
                          minimumSize: const Size(46, 46),
                          maximumSize: const Size(46, 46),
                          shape: const CircleBorder(),
                        ),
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
                            targetAnchor: Alignment.topLeft,
                            followerAnchor: Alignment.bottomLeft,
                            offset: const Offset(8, -4),
                            child: Material(
                              elevation: 10,
                              color: context.det.surface,
                              borderRadius: BorderRadius.circular(14),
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
  });

  final String title;
  final String body;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 8, 8),
      child: Row(
        children: [
          Container(
            width: 3,
            height: 34,
            decoration: BoxDecoration(
              color: context.det.accent,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: Theme.of(context).textTheme.labelSmall
                      ?.copyWith(color: context.det.accent),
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
            icon: const Icon(Icons.close, size: 18),
            color: context.det.textDim,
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
