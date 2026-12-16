import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import '../../core/message_outbox.dart';
import '../../core/settings.dart';
import '../../l10n/l10n.dart';
import '../../ui/format.dart';
import '../../ui/markdown_text.dart';
import '../../ui/room_avatar.dart';
import '../../ui/theme.dart';
import '../../ui/toast.dart';
import 'attachments.dart';

import '../../core/error_log.dart';

class ThreadPage extends StatefulWidget {
  const ThreadPage({
    super.key,
    required this.room,
    required this.root,
    this.timeline,
  });

  final Room room;
  final Event root;
  final Timeline? timeline;

  @override
  State<ThreadPage> createState() => _ThreadPageState();
}

class _ThreadPageState extends State<ThreadPage> {
  final _input = TextEditingController();
  final _focus = FocusNode();
  final _scroll = ScrollController();

  List<Event> _replies = [];
  bool _loading = true;
  bool _refreshing = false;
  bool _sending = false;
  Object? _error;
  StreamSubscription<SyncUpdate>? _syncSub;
  Timer? _syncDebounce;

  Room get room => widget.room;

  @override
  void initState() {
    super.initState();
    _load();
    _syncSub = room.client.onSync.stream.listen((update) {
      final joined = update.rooms?.join?[room.id];
      final hasNewTimeline =
          joined?.timeline?.events != null &&
          joined!.timeline!.events!.isNotEmpty;
      if (!hasNewTimeline || !mounted) return;
      _syncDebounce?.cancel();
      _syncDebounce = Timer(const Duration(milliseconds: 350), () {
        if (mounted) _load(silent: true);
      });
    });
  }

  @override
  void dispose() {
    _syncDebounce?.cancel();
    _syncSub?.cancel();
    _input.dispose();
    _focus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<Event> _decryptIfNeeded(MatrixEvent raw) async {
    var event = Event.fromMatrixEvent(raw, room);
    if (event.type == EventTypes.Encrypted) {
      final encryption = room.client.encryption;
      if (encryption != null) {
        try {
          event = await encryption.decryptRoomEvent(event);
        } on Object catch (e, s) {
          DetErrorLog.warn('thread_page:81', e, s);
          // Keep undecrypted placeholder event so the user sees why it failed.
        }
      }
    }
    return event;
  }

  Future<void> _load({bool silent = false}) async {
    if (_refreshing) return;
    _refreshing = true;
    final wasNearBottom =
        !_scroll.hasClients ||
        (_scroll.position.maxScrollExtent - _scroll.offset) < 80;
    if (!silent) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final response = await room.client.getRelatingEventsWithRelType(
        room.id,
        widget.root.eventId,
        RelationshipTypes.thread,
        limit: 100,
      );
      final decrypted = await Future.wait(response.chunk.map(_decryptIfNeeded));
      final replies =
          decrypted
              .where(
                (e) =>
                    !e.redacted &&
                    e.relationshipType != RelationshipTypes.edit &&
                    e.type != EventTypes.Reaction &&
                    e.type != EventTypes.Redaction,
              )
              .toList()
            ..sort((a, b) => a.originServerTs.compareTo(b.originServerTs));
      if (!mounted) return;
      final hadCount = _replies.length;
      final sendPublic =
          AppSettingsScope.maybeOf(context)?.sendPublicReceipts ?? true;
      setState(() {
        _replies = replies;
        _loading = false;
        _error = null;
      });
      if (replies.isNotEmpty) {
        final lastId = replies.last.eventId;
        if (!lastId.startsWith('~')) {
          room
              .setReadMarker(lastId, mRead: lastId, public: sendPublic)
              .catchError((_) {});
        }
      }
      if (!silent || (wasNearBottom && replies.length > hadCount)) {
        _scrollToEnd();
      }
    } catch (error) {
      if (!mounted) return;
      if (!silent) {
        setState(() {
          _error = error;
          _loading = false;
        });
      }
    } finally {
      _refreshing = false;
    }
  }

  void _scrollToEnd() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients) return;
      _scroll.animateTo(
        _scroll.position.maxScrollExtent,
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOut,
      );
    });
  }

  Future<void> _send() async {
    final text = _input.text.trim();
    if (text.isEmpty || _sending) return;
    _input.clear();
    setState(() => _sending = true);
    try {
      await MessageOutbox.instance.sendText(
        room,
        text,
        threadRootEventId: widget.root.eventId,
        threadLastEventId: _replies.isEmpty ? null : _replies.last.eventId,
      );
      await _load();
    } catch (error) {
      if (!mounted) return;
      _input.text = text;
      DetToast.show(context, context.l10n.sendFailed('$error'));
    } finally {
      if (mounted) {
        setState(() => _sending = false);
        _focus.requestFocus();
      }
    }
  }

  User _userOf(UserId senderId) =>
      room.unsafeGetUserFromMemoryOrFallback(senderId);

  String _rootBody() {
    final root = widget.root;
    final timeline = widget.timeline;
    final display = timeline != null ? root.getDisplayEvent(timeline) : root;
    final raw = display.body;
    return root.inReplyToEventId() != null ? stripReplyFallback(raw) : raw;
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final root = widget.root;
    final rootUser = _userOf(root.senderId);

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () {
          Navigator.of(context).maybePop();
        },
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(context.l10n.thread),
          bottom: PreferredSize(
            preferredSize: const Size.fromHeight(1),
            child: Divider(height: 1, color: context.det.line),
          ),
          actions: [
            IconButton(
              onPressed: _loading ? null : _load,
              tooltip: context.l10n.refresh,
              icon: const Icon(Icons.refresh, size: 20),
            ),
          ],
        ),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: Column(
              children: [
                Expanded(
                  child: RefreshIndicator(
                    onRefresh: () => _load(silent: true),
                    child: ListView(
                      controller: _scroll,
                      physics: const AlwaysScrollableScrollPhysics(),
                      keyboardDismissBehavior:
                          ScrollViewKeyboardDismissBehavior.onDrag,
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                      children: [
                        _RootCard(
                          room: room,
                          event: widget.timeline != null
                              ? root.getDisplayEvent(widget.timeline!)
                              : root,
                          user: rootUser,
                          time: formatStamp(
                            root.originServerTs,
                            Localizations.localeOf(context).toString(),
                          ),
                          body: _rootBody(),
                        ),
                        const SizedBox(height: 12),
                        Divider(color: context.det.line),
                        const SizedBox(height: 6),
                        if (_loading)
                          const Center(
                            child: Padding(
                              padding: EdgeInsets.all(20),
                              child: SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              ),
                            ),
                          )
                        else if (_error != null)
                          Padding(
                            padding: const EdgeInsets.all(12),
                            child: Text(
                              context.l10n.searchFailed('$_error'),
                              style: TextStyle(color: context.det.danger),
                            ),
                          )
                        else if (_replies.isEmpty)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 24),
                            child: Center(
                              child: Text(
                                context.l10n.noThreadReplies,
                                style: textTheme.bodySmall,
                              ),
                            ),
                          )
                        else
                          for (final reply in _replies)
                            _ReplyTile(
                              room: room,
                              reply: reply,
                              user: _userOf(reply.senderId),
                            ),
                      ],
                    ),
                  ),
                ),
                Container(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
                  decoration: BoxDecoration(
                    color: context.det.ink,
                    border: Border(top: BorderSide(color: context.det.line)),
                  ),
                  child: SafeArea(
                    top: false,
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Expanded(
                          child: Container(
                            decoration: BoxDecoration(
                              color: context.det.inkSoft,
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(color: context.det.line),
                            ),
                            padding: const EdgeInsets.symmetric(horizontal: 14),
                            child: CallbackShortcuts(
                              bindings: {
                                const SingleActivator(
                                  LogicalKeyboardKey.enter,
                                ): () {
                                  final composing = _input.value.composing;
                                  if (composing.isValid &&
                                      !composing.isCollapsed) {
                                    return;
                                  }
                                  if (!_sending) _send();
                                },
                                const SingleActivator(
                                  LogicalKeyboardKey.numpadEnter,
                                ): () {
                                  final composing = _input.value.composing;
                                  if (composing.isValid &&
                                      !composing.isCollapsed) {
                                    return;
                                  }
                                  if (!_sending) _send();
                                },
                              },
                              child: TextField(
                                controller: _input,
                                focusNode: _focus,
                                enabled: !_sending,
                                minLines: 1,
                                maxLines: 5,
                                textAlignVertical: TextAlignVertical.center,
                                style: Theme.of(context).textTheme.bodyMedium
                                    ?.copyWith(
                                      height: 1.32,
                                      leadingDistribution:
                                          TextLeadingDistribution.even,
                                    ),
                                decoration: InputDecoration(
                                  isDense: true,
                                  filled: false,
                                  hintText: context.l10n.messageHint,
                                  hintStyle: Theme.of(context)
                                      .textTheme
                                      .bodyMedium
                                      ?.copyWith(
                                        color: context.det.textDim,
                                        height: 1.32,
                                        leadingDistribution:
                                            TextLeadingDistribution.even,
                                      ),
                                  border: InputBorder.none,
                                  enabledBorder: InputBorder.none,
                                  focusedBorder: InputBorder.none,
                                  contentPadding: const EdgeInsets.fromLTRB(
                                    0,
                                    9.5,
                                    0,
                                    12.5,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        ValueListenableBuilder<TextEditingValue>(
                          valueListenable: _input,
                          builder: (context, value, _) {
                            final canSend =
                                !_sending && value.text.trim().isNotEmpty;
                            final palette = context.det;
                            return IconButton.filled(
                              onPressed: canSend ? _send : null,
                              tooltip: context.l10n.send,
                              icon: const Icon(Icons.arrow_upward, size: 20),
                              style: IconButton.styleFrom(
                                backgroundColor: palette.accent,
                                foregroundColor: palette.accentInk,
                                disabledBackgroundColor: palette.surfaceHigh,
                                disabledForegroundColor: palette.textDim
                                    .withValues(alpha: 0.45),
                                minimumSize: const Size(44, 44),
                                maximumSize: const Size(44, 44),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(14),
                                ),
                              ),
                            );
                          },
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _RootCard extends StatelessWidget {
  const _RootCard({
    required this.room,
    required this.event,
    required this.user,
    required this.time,
    required this.body,
  });

  final Room room;
  final Event event;
  final User user;
  final String time;
  final String body;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final sender = user.calcDisplayname();
    final isSticker =
        event.type == EventTypes.Sticker ||
        event.messageType == MessageTypes.Sticker;
    final isImage =
        event.type == EventTypes.Message &&
        event.messageType == MessageTypes.Image;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: context.det.surfaceHigh,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: context.det.line),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          UserAvatar(
            client: room.client,
            userId: user.id,
            displayName: sender,
            avatarUrl: user.avatarUrl,
            size: 34,
            radius: 11,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        sender,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.labelSmall?.copyWith(
                          color: senderAccentColor(
                            user.id,
                            Theme.of(context).brightness,
                          ),
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    Text(time, style: textTheme.labelSmall),
                  ],
                ),
                const SizedBox(height: 4),
                if (isSticker)
                  AttachmentImage(
                    event: event,
                    maxWidth: 160,
                    maxHeight: 160,
                    isSticker: true,
                  )
                else if (isImage)
                  AttachmentImage(event: event, maxWidth: 240, maxHeight: 240)
                else
                  MarkdownText(
                    text: body,
                    style: textTheme.bodyMedium,
                    mentionColor: context.det.accent,
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ReplyTile extends StatelessWidget {
  const _ReplyTile({
    required this.room,
    required this.reply,
    required this.user,
  });

  final Room room;
  final Event reply;
  final User user;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final sender = user.calcDisplayname();
    final String text;
    final bool isSystem;
    if (reply.type == EventTypes.Encrypted || reply.isUnableToDecrypt) {
      text =
          systemEventLabel(reply, context.l10n) ??
          context.l10n.unableToDecryptMessage;
      isSystem = true;
    } else {
      final raw = reply.body;
      text = reply.inReplyToEventId() != null ? stripReplyFallback(raw) : raw;
      isSystem = false;
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          UserAvatar(
            client: room.client,
            userId: user.id,
            displayName: sender,
            avatarUrl: user.avatarUrl,
            size: 30,
            radius: 9,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        sender,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.labelSmall?.copyWith(
                          color: senderAccentColor(
                            user.id,
                            Theme.of(context).brightness,
                          ),
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    Text(
                      formatStamp(
                        reply.originServerTs,
                        Localizations.localeOf(context).toString(),
                      ),
                      style: textTheme.labelSmall,
                    ),
                  ],
                ),
                const SizedBox(height: 3),
                if (isSystem)
                  Text(
                    text,
                    style: textTheme.bodySmall?.copyWith(
                      fontStyle: FontStyle.italic,
                    ),
                  )
                else if (reply.type == EventTypes.Sticker ||
                    reply.messageType == MessageTypes.Sticker)
                  AttachmentImage(
                    event: reply,
                    maxWidth: 160,
                    maxHeight: 160,
                    isSticker: true,
                  )
                else if (reply.type == EventTypes.Message &&
                    reply.messageType == MessageTypes.Image)
                  AttachmentImage(event: reply, maxWidth: 240, maxHeight: 240)
                else
                  MarkdownText(
                    text: text.isNotEmpty ? text : reply.type,
                    style: textTheme.bodyMedium,
                    mentionColor: context.det.accent,
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
