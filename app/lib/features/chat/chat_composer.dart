part of 'chat_page.dart';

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
