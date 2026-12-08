import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import '../../ui/format.dart';
import '../../ui/theme.dart';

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
    required this.own,
    required this.showSender,
    required this.maxWidth,
  });

  final Event event;
  final Room room;
  final bool own;
  final bool showSender;
  final double maxWidth;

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
    final body = event.body;
    final emote = event.messageType == MessageTypes.Emote;
    final stamp = formatStamp(event.originServerTs);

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
              Container(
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
                  emote ? '${eventSenderName(event)} $body' : body,
                  style: textTheme.bodyMedium?.copyWith(
                    color: own ? DetColors.accentInk : DetColors.text,
                    fontStyle: emote ? FontStyle.italic : FontStyle.normal,
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(top: 3, left: 6, right: 6),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(stamp, style: textTheme.labelSmall),
                    if (own) ...[
                      const SizedBox(width: 6),
                      _StatusIcon(event: event),
                    ],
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
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final bool enabled;
  final VoidCallback onSend;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 14),
      decoration: const BoxDecoration(
        color: DetColors.ink,
        border: Border(top: BorderSide(color: DetColors.line)),
      ),
      child: SafeArea(
        top: false,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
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
