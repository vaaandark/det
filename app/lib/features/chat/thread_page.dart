import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import '../../l10n/l10n.dart';
import '../../ui/format.dart';
import '../../ui/markdown_text.dart';
import '../../ui/theme.dart';

class ThreadPage extends StatefulWidget {
  const ThreadPage({super.key, required this.room, required this.root});

  final Room room;
  final Event root;

  @override
  State<ThreadPage> createState() => _ThreadPageState();
}

class _ThreadPageState extends State<ThreadPage> {
  final _input = TextEditingController();
  final _focus = FocusNode();
  final _scroll = ScrollController();

  List<MatrixEvent> _replies = [];
  bool _loading = true;
  bool _sending = false;
  Object? _error;

  Room get room => widget.room;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _input.dispose();
    _focus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final response = await room.client.getRelatingEventsWithRelType(
        room.id,
        widget.root.eventId,
        RelationshipTypes.thread,
        limit: 100,
      );
      final replies = response.chunk.toList()
        ..sort((a, b) => a.originServerTs.compareTo(b.originServerTs));
      if (!mounted) return;
      setState(() {
        _replies = replies;
        _loading = false;
      });
      if (replies.isNotEmpty) {
        final lastId = EventId(replies.last.eventId);
        room
            .setReadMarker(lastId, mRead: lastId, public: true)
            .catchError((_) {});
      }
      _scrollToEnd();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error;
        _loading = false;
      });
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
      await room.sendTextEvent(
        text,
        threadRootEventId: widget.root.eventId,
        threadLastEventId: _replies.isEmpty
            ? null
            : EventId(_replies.last.eventId),
      );
      await _load();
    } catch (error) {
      if (!mounted) return;
      _input.text = text;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.sendFailed('$error'))),
      );
    } finally {
      if (mounted) {
        setState(() => _sending = false);
        _focus.requestFocus();
      }
    }
  }

  String _senderOf(String senderId) {
    final member = room.getState(EventTypes.RoomMember, senderId);
    return member?.asUser(room).calcDisplayname() ?? senderId;
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final root = widget.root;

    return Scaffold(
      appBar: AppBar(
        title: Text(context.l10n.thread),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(1),
          child: Divider(height: 1, color: context.det.line),
        ),
        actions: [
          IconButton(
            onPressed: _loading ? null : _load,
            tooltip: context.l10n.retry,
            icon: const Icon(Icons.refresh, size: 20),
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: ListView(
              controller: _scroll,
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
              children: [
                _RootCard(
                  sender: _senderOf(root.senderId),
                  time: formatStamp(
                    root.originServerTs,
                    Localizations.localeOf(context).toString(),
                  ),
                  body: root.body,
                  roomId: room.id,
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
                        child: CircularProgressIndicator(strokeWidth: 2),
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
                      sender: _senderOf(reply.senderId),
                    ),
              ],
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
                          const SingleActivator(LogicalKeyboardKey.enter): () {
                            final composing = _input.value.composing;
                            if (composing.isValid && !composing.isCollapsed) {
                              return;
                            }
                            if (!_sending) _send();
                          },
                          const SingleActivator(
                            LogicalKeyboardKey.numpadEnter,
                          ): () {
                            final composing = _input.value.composing;
                            if (composing.isValid && !composing.isCollapsed) {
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
                          decoration: InputDecoration(
                            isDense: true,
                            filled: false,
                            hintText: context.l10n.messageHint,
                            border: InputBorder.none,
                            enabledBorder: InputBorder.none,
                            focusedBorder: InputBorder.none,
                            contentPadding: const EdgeInsets.symmetric(
                              vertical: 12,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filled(
                    onPressed: _sending ? null : _send,
                    tooltip: context.l10n.send,
                    icon: const Icon(Icons.arrow_upward, size: 20),
                    style: IconButton.styleFrom(
                      backgroundColor: context.det.accent,
                      foregroundColor: context.det.accentInk,
                      disabledBackgroundColor: context.det.line,
                      minimumSize: const Size(44, 44),
                      maximumSize: const Size(44, 44),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _RootCard extends StatelessWidget {
  const _RootCard({
    required this.sender,
    required this.time,
    required this.body,
    required this.roomId,
  });

  final String sender;
  final String time;
  final String body;
  final String roomId;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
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
          InitialAvatar(id: roomId, label: sender, size: 34, radius: 11),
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
                          color: context.det.secondary,
                        ),
                      ),
                    ),
                    Text(time, style: textTheme.labelSmall),
                  ],
                ),
                const SizedBox(height: 4),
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
    required this.sender,
  });

  final Room room;
  final MatrixEvent reply;
  final String sender;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final body = reply.content['body'];
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InitialAvatar(id: reply.senderId, label: sender, size: 30, radius: 9),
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
                          color: context.det.secondary,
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
                MarkdownText(
                  text: body is String && body.isNotEmpty ? body : reply.type,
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
