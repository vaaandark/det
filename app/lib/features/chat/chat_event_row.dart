part of 'chat_page.dart';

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
    required this.reactionIndex,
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
  final TimelineReactionIndex reactionIndex;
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
  static final RegExp _replyFallbackUserRe = RegExp(r'^<([^>]+)>\s*(.*)$');
  static final RegExp _replySpoilerRe = RegExp(r'\|\|[^|\n]+\|\|');

  bool _hovered = false;
  final Set<String> _pendingReactions = <String>{};

  Event get event => widget.event;
  Room get room => widget.room;
  Timeline get timeline => widget.timeline;

  bool get _isSticker =>
      event.type == EventTypes.Sticker ||
      event.messageType == MessageTypes.Sticker;

  bool get _isMedia =>
      _isSticker ||
      (event.type == EventTypes.Message &&
          const {
            MessageTypes.Image,
            MessageTypes.File,
            MessageTypes.Audio,
            MessageTypes.Video,
          }.contains(event.messageType));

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
          await MessageOutbox.instance.redactEvent(room, id);
        }
      } else {
        await MessageOutbox.instance.sendReaction(room, event.eventId, key);
      }
    } on Exception catch (e, s) {
      Logs().w('ChatPage: reaction toggle failed for ${event.eventId}', e, s);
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
    final Widget innerContent = widget.selectionMode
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
        : bodyWidget;
    final Widget rowContent =
        (widget.selected || widget.highlighted || widget.selectionMode)
        ? AnimatedContainer(
            duration: const Duration(milliseconds: 220),
            decoration: BoxDecoration(
              color: widget.selected
                  ? palette.accent.withValues(alpha: 0.12)
                  : widget.highlighted
                  ? palette.accent.withValues(alpha: 0.14)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(12),
            ),
            child: innerContent,
          )
        : innerContent;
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
    final threadCount = _threadCount();
    return [
      if (threadCount > 0)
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
                    context.l10n.threadReplies(threadCount),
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
    if (_isSticker) {
      return AttachmentImage(
        event: event,
        maxWidth: 180,
        maxHeight: 180,
        isSticker: true,
      );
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
      } else if (parentDisplay.type == EventTypes.Sticker ||
          parentDisplay.messageType == MessageTypes.Image ||
          parentDisplay.messageType == MessageTypes.Sticker) {
        thumbEvent = parentDisplay;
        mediaIcon = Icons.image_outlined;
        final isParentSticker =
            parentDisplay.type == EventTypes.Sticker ||
            parentDisplay.messageType == MessageTypes.Sticker;
        snippet = isParentSticker ? l10n.sticker : l10n.image;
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
      final userMatch = _replyFallbackUserRe.firstMatch(fallbackLines);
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
                              snippet.replaceAll(_replySpoilerRe, '•••'),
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

  Future<void> _saveStickerToPack(BuildContext context) async {
    final l10n = context.l10n;
    try {
      final result = await ImagePacks.saveStickerToUserPack(
        room.client,
        event.getDisplayEvent(timeline),
      );
      if (!context.mounted) return;
      DetToast.show(
        context,
        result == SaveStickerResult.alreadyExists
            ? l10n.stickerAlreadySaved
            : l10n.savedToStickers,
      );
    } catch (error) {
      if (!context.mounted) return;
      DetToast.show(context, l10n.actionFailed('$error'), isError: true);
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
            if (_isSticker)
              row(
                'save_sticker',
                Icons.add_photo_alternate_outlined,
                l10n.saveToStickers,
              ),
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
        case 'save_sticker':
          await _saveStickerToPack(context);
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
                if (_isSticker)
                  ListTile(
                    leading: Icon(
                      Icons.add_photo_alternate_outlined,
                      color: sheet.det.accent,
                    ),
                    title: Text(sheet.l10n.saveToStickers),
                    onTap: () {
                      Navigator.pop(sheet);
                      _saveStickerToPack(context);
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
      reactionIndex: widget.reactionIndex,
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
