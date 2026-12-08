import 'dart:math' as math;

import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import '../../ui/format.dart';
import '../../ui/theme.dart';
import 'attachments.dart';

class ChatPage extends StatefulWidget {
  const ChatPage({super.key, required this.room});

  final Room room;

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

  Client get _client => widget.room.client;

  @override
  void initState() {
    super.initState();
    _loadTimeline();
  }

  @override
  void dispose() {
    _input.dispose();
    _focus.dispose();
    super.dispose();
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
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = error);
    }
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  Future<void> _loadHistory() async {
    final timeline = _timeline;
    if (timeline == null || _loadingHistory) return;
    setState(() => _loadingHistory = true);
    try {
      await timeline.requestHistory();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('加载历史失败：$error')));
      }
    } finally {
      if (mounted) setState(() => _loadingHistory = false);
    }
  }

  Future<void> _send() async {
    final text = _input.text.trim();
    if (text.isEmpty || _sending) return;

    _input.clear();
    setState(() => _sending = true);
    try {
      await widget.room.sendTextEvent(text);
    } catch (error) {
      if (!mounted) return;
      _input.text = text;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('发送失败：$error')));
    } finally {
      if (mounted) {
        setState(() => _sending = false);
        _focus.requestFocus();
      }
    }
  }

  Future<void> _pickAttachment() async {
    if (_sending) return;
    final picked = await openFile();
    if (picked == null || !mounted) return;

    final name = picked.name;
    setState(() => _sending = true);
    try {
      final bytes = await picked.readAsBytes();
      final file = MatrixFile.fromMimeType(
        bytes: bytes,
        name: name,
        mimeType: picked.mimeType,
      );
      await widget.room.sendFileEvent(file);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('上传失败：$error')));
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final room = widget.room;
    final textTheme = Theme.of(context).textTheme;
    final subtitle = room.encrypted
        ? '端到端加密'
        : room.isDirectChat
        ? '私聊'
        : '群聊';

    return Scaffold(
      appBar: AppBar(
        backgroundColor: DetColors.ink,
        surfaceTintColor: Colors.transparent,
        titleSpacing: 4,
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
                  const Icon(
                    Icons.lock_outline,
                    size: 11,
                    color: DetColors.textDim,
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
          Expanded(child: _buildTimeline()),
          _Composer(
            controller: _input,
            focusNode: _focus,
            enabled: !_sending,
            onSend: _send,
            onAttach: _pickAttachment,
          ),
        ],
      ),
    );
  }

  Widget _buildTimeline() {
    if (_error != null) {
      return _CenteredMessage(
        title: '加载消息失败',
        detail: '$_error',
        action: TextButton(onPressed: _loadTimeline, child: const Text('重试')),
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
      return const _CenteredMessage(title: '还没有消息', detail: '说点什么吧。');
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
            : TextButton(onPressed: _loadHistory, child: const Text('加载更早的消息')),
      ),
    );
  }
}

class _EventRow extends StatelessWidget {
  const _EventRow({
    required this.event,
    required this.room,
    required this.timeline,
    required this.own,
    required this.showSender,
    required this.maxWidth,
  });

  final Event event;
  final Room room;
  final Timeline timeline;
  final bool own;
  final bool showSender;
  final double maxWidth;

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
      final mine = summary.mine;
      if (mine != null) {
        await room.redactEvent(mine.eventId);
      } else {
        await room.sendReaction(event.eventId, summary.key);
      }
    } catch (_) {
      // Ignore: the sync stream will correct the UI either way.
    }
  }

  @override
  Widget build(BuildContext context) {
    if (event.type != EventTypes.Message) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Center(
          child: Text(
            systemEventLabel(event),
            style: const TextStyle(
              fontSize: 12,
              color: DetColors.textDim,
              height: 1.4,
            ),
          ),
        ),
      );
    }

    final textTheme = Theme.of(context).textTheme;
    final reactions = _reactions();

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
                      color: DetColors.violet,
                    ),
                  ),
                ),
              GestureDetector(
                onLongPress: () => _showPicker(context),
                child: _content(textTheme),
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
                      formatStamp(event.originServerTs),
                      style: textTheme.labelSmall,
                    ),
                    if (own) ...[
                      const SizedBox(width: 6),
                      _StatusIcon(event: event),
                    ],
                    const SizedBox(width: 6),
                    InkWell(
                      onTap: () => _showPicker(context),
                      borderRadius: BorderRadius.circular(8),
                      child: const Padding(
                        padding: EdgeInsets.all(2),
                        child: Icon(
                          Icons.add_reaction_outlined,
                          size: 13,
                          color: DetColors.textDim,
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

  Widget _content(TextTheme textTheme) {
    if (event.messageType == MessageTypes.Image ||
        event.messageType == MessageTypes.Sticker) {
      return AttachmentImage(event: event);
    }
    if (_isMedia) {
      return AttachmentFileCard(event: event);
    }

    final emote = event.messageType == MessageTypes.Emote;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
      decoration: BoxDecoration(
        color: own ? DetColors.accent : DetColors.surfaceHigh,
        borderRadius: BorderRadius.only(
          topLeft: const Radius.circular(16),
          topRight: const Radius.circular(16),
          bottomLeft: Radius.circular(own ? 16 : 5),
          bottomRight: Radius.circular(own ? 5 : 16),
        ),
      ),
      child: Text(
        emote ? '${eventSenderName(event)} ${event.body}' : event.body,
        style: textTheme.bodyMedium?.copyWith(
          color: own ? DetColors.accentInk : DetColors.text,
          fontStyle: emote ? FontStyle.italic : FontStyle.normal,
        ),
      ),
    );
  }

  List<_ReactionSummary> _reactions() {
    final grouped = <String, _ReactionSummary>{};
    for (final reaction in event.aggregatedEvents(
      timeline,
      RelationshipTypes.reaction,
    )) {
      final key = reaction.content['key'];
      if (key is! String || key.isEmpty) continue;
      final previous = grouped[key];
      final mine = reaction.senderId == room.client.userID;
      grouped[key] = _ReactionSummary(
        key,
        (previous?.count ?? 0) + 1,
        mine ? reaction : previous?.mine,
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
      backgroundColor: DetColors.surface,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
          child: Wrap(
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
                      color: DetColors.surfaceHigh,
                    ),
                    child: Text(emoji, style: const TextStyle(fontSize: 22)),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ReactionSummary {
  const _ReactionSummary(this.key, this.count, this.mine);

  final String key;
  final int count;
  final Event? mine;
}

class _ReactionChip extends StatelessWidget {
  const _ReactionChip({required this.summary, required this.onTap});

  final _ReactionSummary summary;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final mine = summary.mine != null;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: mine
              ? DetColors.accent.withValues(alpha: 0.16)
              : DetColors.surfaceHigh,
          border: Border.all(
            color: mine
                ? DetColors.accent.withValues(alpha: 0.5)
                : DetColors.line,
          ),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Text(
          '${summary.key} ${summary.count}',
          style: TextStyle(
            fontSize: 12,
            height: 1.3,
            color: mine ? DetColors.accent : DetColors.text,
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
      EventStatus.sending => const Icon(
        Icons.schedule,
        size: 12,
        color: DetColors.textDim,
      ),
      EventStatus.error => IconButton(
        onPressed: () => event.sendAgain(),
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints(minWidth: 18, minHeight: 18),
        icon: const Icon(
          Icons.error_outline,
          size: 14,
          color: DetColors.danger,
        ),
        tooltip: '重新发送',
      ),
      _ => const SizedBox.shrink(),
    };
  }
}

class _Composer extends StatelessWidget {
  const _Composer({
    required this.controller,
    required this.focusNode,
    required this.enabled,
    required this.onSend,
    required this.onAttach,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final bool enabled;
  final VoidCallback onSend;
  final VoidCallback onAttach;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(8, 10, 14, 14),
      decoration: const BoxDecoration(
        color: DetColors.ink,
        border: Border(top: BorderSide(color: DetColors.line)),
      ),
      child: SafeArea(
        top: false,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            IconButton(
              onPressed: enabled ? onAttach : null,
              tooltip: '发送附件',
              icon: const Icon(Icons.attach_file),
              color: DetColors.textDim,
            ),
            Expanded(
              child: TextField(
                controller: controller,
                focusNode: focusNode,
                enabled: enabled,
                minLines: 1,
                maxLines: 6,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(
                  isDense: true,
                  hintText: '发送消息',
                  contentPadding: EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 13,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 10),
            IconButton.filled(
              onPressed: enabled ? onSend : null,
              tooltip: '发送',
              icon: const Icon(Icons.arrow_upward),
              style: IconButton.styleFrom(
                backgroundColor: DetColors.accent,
                foregroundColor: DetColors.accentInk,
                disabledBackgroundColor: DetColors.line,
                minimumSize: const Size(48, 48),
              ),
            ),
          ],
        ),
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
