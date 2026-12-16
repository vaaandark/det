part of 'chat_page.dart';

extension _ChatPageActions on _ChatPageState {
  void _toggleSelectEvent(Event event) {
    if (_selectedEvents.isEmpty) {
      _focus.unfocus();
    }
    _updateState(() {
      if (!_selectedEvents.remove(event.eventId)) {
        _selectedEvents.add(event.eventId);
      }
    });
  }

  void _clearSelection() {
    if (_selectedEvents.isEmpty) return;
    _updateState(() => _selectedEvents.clear());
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
        await MessageOutbox.instance.redactEvent(widget.room, event.eventId);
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
    _updateState(() => _pendingAttachments.addAll(items));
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
      if (mounted) _updateState(() => _packs = packs);
    } on Object catch (e, s) {
      DetErrorLog.warn('chat_page:607', e, s);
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
      _updateState(() => _showInlineEmoji = false);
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
      _updateState(() => _showInlineEmoji = false);
      _focus.requestFocus();
      return;
    }
    _focus.unfocus();
    _updateState(() => _showInlineEmoji = true);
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
        if (mounted) _updateState(() => _packs = packs);
      },
      onDismiss: close,
    );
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
      _updateState(() {});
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
                                      if (mounted) _updateState(() {});
                                    } on Object catch (e, s) {
                                      DetErrorLog.warn('chat_page:1383', e, s);
                                    }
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
    _updateState(() {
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
          await MessageOutbox.instance.sendText(
            widget.room,
            body,
            editEventId: editing.eventId,
            parseCommands: false,
          );
        } else {
          await MessageOutbox.instance.sendText(
            widget.room,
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
      _updateState(() {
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
        _updateState(() => _sending = false);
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
        final focus = await discoverLiveKitFocus(_client);
        if (focus != null) {
          try {
            final creds = await requestLiveKitSfuCredentials(
              _client,
              roomId: widget.room.id,
              focus: focus,
            );
            if (!mounted) return;
            await Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => LiveKitGroupCallPage(
                  room: widget.room,
                  focus: focus,
                  credentials: creds,
                  audioOnly: audioOnly,
                ),
              ),
            );
            return;
          } on Object catch (e, s) {
            DetErrorLog.warn('chat_page_actions.livekit_fallback', e, s);
            // Fall back cleanly to P2P mesh group call when SFU JWT fails.
          }
        }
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
      if (mounted) _updateState(() {});
    } catch (error) {
      if (!mounted) return;
      DetToast.show(context, context.l10n.actionFailed('$error'));
    }
  }

  Future<void> _startVoiceRecording({bool locked = true}) async {
    if (_sending || _recordingVoice || _pendingVoice != null) return;
    if (_showInlineEmoji) {
      _updateState(() => _showInlineEmoji = false);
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
      _updateState(() {
        _recordingVoice = true;
        _voiceLocked = locked;
        _voiceDragIntent = VoiceDragIntent.none;
        _voiceElapsedSec = 0;
      });
      _voiceTimer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) _updateState(() => _voiceElapsedSec++);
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
      _updateState(() {
        _voiceLocked = true;
        _voiceDragIntent = VoiceDragIntent.none;
      });
      return;
    }
    if (intent != _voiceDragIntent) {
      if (intent == VoiceDragIntent.cancel) {
        HapticFeedback.selectionClick();
      }
      _updateState(() => _voiceDragIntent = intent);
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
    _updateState(() {
      _recordingVoice = false;
      _voiceLocked = true;
      _voiceDragIntent = VoiceDragIntent.none;
      _voiceElapsedSec = 0;
    });
    try {
      final voice = await _voiceRecorder.stop();
      if (!mounted) return;
      if (voice != null) {
        _updateState(() => _pendingVoice = voice);
      }
    } catch (error) {
      if (!mounted) return;
      DetToast.show(context, context.l10n.voiceRecordingFailed('$error'));
    }
  }

  void _discardPendingVoice() {
    ActiveMediaCoordinator.pauseActive();
    _updateState(() => _pendingVoice = null);
  }

  Future<void> _sendPendingVoice() async {
    final voice = _pendingVoice;
    if (voice == null || _sending) return;
    ActiveMediaCoordinator.pauseActive();
    _updateState(() {
      _pendingVoice = null;
      _sending = true;
    });
    try {
      await sendVoiceMessage(widget.room, voice);
      if (mounted) _scrollToBottom();
    } catch (error) {
      if (!mounted) return;
      _updateState(() => _pendingVoice = voice);
      DetToast.show(context, context.l10n.voiceRecordingFailed('$error'));
    } finally {
      if (mounted) _updateState(() => _sending = false);
    }
  }

  Future<void> _cancelVoiceRecording() async {
    _voiceTimer?.cancel();
    _voiceTimer = null;
    if (mounted) {
      _updateState(() {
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
    _updateState(() {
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
      if (mounted) _updateState(() => _sending = false);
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
        _updateState(() => _showInlineEmoji = false);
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
        _updateState(() => _showFormatToolbar = !_showFormatToolbar);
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
        await MessageOutbox.instance.sendLocation(
          widget.room,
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
    _updateState(() {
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
    _updateState(() {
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
    _updateState(() {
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
      await MessageOutbox.instance.redactEvent(widget.room, event.eventId);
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
      _updateState(() => _showInlineEmoji = false);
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
    _updateState(() {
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
        _updateState(() => _replyTo ??= replyTo);
        DetToast.show(context, context.l10n.uploadFailed('$error'));
      }
    } finally {
      if (mounted) _updateState(() => _sending = false);
    }
  }

  Future<void> _pickAttachment() async {
    if (_sending) return;
    if (_showInlineEmoji) {
      _updateState(() => _showInlineEmoji = false);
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
    _updateState(() {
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
        _updateState(() => _replyTo ??= replyTo);
        DetToast.show(context, context.l10n.uploadFailed('$error'));
      }
    } finally {
      if (mounted) _updateState(() => _sending = false);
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
      final isReplySticker =
          displayReply.type == EventTypes.Sticker ||
          displayReply.messageType == MessageTypes.Sticker;
      final replyBody = isReplySticker
          ? context.l10n.sticker
          : switch (displayReply.messageType) {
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
            (displayReply.messageType == MessageTypes.Image ||
                    isReplySticker) &&
                !displayReply.isUnableToDecrypt
            ? ReplyImageThumb(event: displayReply, size: 32)
            : null,
        onClose: _cancelReply,
      );
    }
    return null;
  }
}
