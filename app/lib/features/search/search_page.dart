import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import '../../l10n/l10n.dart';
import '../../ui/format.dart';
import '../../ui/room_avatar.dart';
import '../../ui/theme.dart';
import '../chat/chat_page.dart';

import '../../core/error_log.dart';

/// Matches decrypted message events in a local [Timeline] against a lowercase
/// [needle]. Exposed for testing so both single-room and global E2EE search
/// share identical filtering and reply-fallback stripping.
List<SearchHit> searchTimelineLocally(Timeline timeline, String needle) {
  final query = needle.trim().toLowerCase();
  if (query.isEmpty) return const [];
  final seen = <String>{};
  final hits = <SearchHit>[];
  for (var i = 0; i < timeline.events.length; i++) {
    final event = timeline.events[i];
    if (event.type != EventTypes.Message ||
        event.redacted ||
        event.isUnableToDecrypt ||
        event.relationshipType == RelationshipTypes.edit) {
      continue;
    }
    final display = event.getDisplayEvent(timeline);
    final body = cleanSearchBody(display.body);
    if (body.isEmpty || !body.toLowerCase().contains(query)) continue;
    if (!seen.add(event.eventId)) continue;
    String? previous;
    if (i + 1 < timeline.events.length) {
      final prev = timeline.events[i + 1];
      if (prev.type == EventTypes.Message &&
          !prev.redacted &&
          !prev.isUnableToDecrypt) {
        final text = cleanSearchBody(prev.getDisplayEvent(timeline).body);
        if (text.isNotEmpty) previous = text;
      }
    }
    hits.add(SearchHit(event: event, body: body, contextBefore: previous));
  }
  return hits;
}

/// Cleans Matrix reply fallbacks and edit `* ` prefixes for search matching.
String cleanSearchBody(Object? raw) {
  if (raw is! String) return '';
  var text = stripReplyFallback(raw);
  text = text.replaceFirst(RegExp(r'^\* '), '');
  return text.trim();
}

/// Merges local decrypted hits and server hits, deduplicating by `eventId` and
/// ordering newest-first.
List<SearchHit> mergeSearchHits(
  Iterable<SearchHit> primary,
  Iterable<SearchHit> secondary,
) {
  final byId = <String, SearchHit>{};
  for (final hit in primary) {
    byId.putIfAbsent(hit.event.eventId, () => hit);
  }
  for (final hit in secondary) {
    byId.putIfAbsent(hit.event.eventId, () => hit);
  }
  final merged = byId.values.toList()
    ..sort((a, b) => b.event.originServerTs.compareTo(a.event.originServerTs));
  return merged;
}

class SearchPage extends StatefulWidget {
  const SearchPage({super.key, required this.client, this.room});

  final Client client;

  /// When set, the search is limited to this room.
  final Room? room;

  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage> {
  final _controller = TextEditingController();
  final _focus = FocusNode();

  final List<SearchHit> _hits = [];
  bool _loading = false;
  bool _loadingMore = false;
  Object? _error;
  String _query = '';
  String? _nextBatch;
  Categories? _categories;
  int _searchSeq = 0;

  bool get _hasEncryptedRooms => widget.client.rooms.any(
    (room) =>
        !room.isSpace && room.membership == Membership.join && room.encrypted,
  );

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _focus.requestFocus());
  }

  @override
  void dispose() {
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _submit() {
    final term = _controller.text.trim();
    if (term.isEmpty) return;
    setState(() {
      _query = term;
      _hits.clear();
      _nextBatch = null;
      _error = null;
      _categories = null;
    });
    _search();
  }

  Categories _buildCategories() {
    return Categories(
      roomEvents: RoomEventsCriteria(
        searchTerm: _query,
        orderBy: SearchOrder.recent,
        eventContext: IncludeEventContext(
          beforeLimit: 1,
          afterLimit: 1,
          includeProfile: true,
        ),
        filter: SearchFilter(
          rooms: widget.room == null ? null : [widget.room!.id],
          limit: 30,
        ),
      ),
    );
  }

  Future<void> _search({bool more = false}) async {
    if (_query.isEmpty) return;
    if (more && (_nextBatch == null || _loadingMore)) return;
    final seq = more ? _searchSeq : ++_searchSeq;
    setState(() {
      if (more) {
        _loadingMore = true;
      } else {
        _loading = true;
      }
    });
    final targetRoom = widget.room;
    if (targetRoom != null && targetRoom.encrypted && !more) {
      Timeline? timeline;
      try {
        timeline = await targetRoom.getTimeline();
        for (var round = 0; round < 3; round++) {
          if (!mounted || seq != _searchSeq) return;
          if (!timeline.canRequestHistory || timeline.events.length >= 250) {
            break;
          }
          await timeline.requestHistory(historyCount: 80).catchError((_) {});
        }
        final localHits = searchTimelineLocally(timeline, _query);
        if (!mounted || seq != _searchSeq) return;
        setState(() {
          _hits.addAll(localHits);
          _nextBatch = null;
          _loading = false;
        });
      } catch (error) {
        if (!mounted || seq != _searchSeq) return;
        setState(() {
          _error = error;
          _loading = false;
        });
      } finally {
        timeline?.cancelSubscriptions();
      }
      return;
    }

    // For global search (widget.room == null), homeservers cannot index E2EE
    // rooms, so also scan cached decrypted timelines of joined encrypted rooms.
    final localEncryptedHits = <SearchHit>[];
    if (targetRoom == null && !more) {
      final encryptedRooms =
          widget.client.rooms
              .where(
                (r) =>
                    !r.isSpace &&
                    r.membership == Membership.join &&
                    r.encrypted,
              )
              .toList()
            ..sort(
              (a, b) => b.latestEventReceivedTime.compareTo(
                a.latestEventReceivedTime,
              ),
            );
      for (final room in encryptedRooms.take(30)) {
        if (!mounted || seq != _searchSeq) return;
        Timeline? timeline;
        try {
          timeline = await room.getTimeline();
          localEncryptedHits.addAll(searchTimelineLocally(timeline, _query));
        } on Object catch (e, s) {
          DetErrorLog.warn('search_page:212', e, s);
          // Skip rooms whose local cache cannot be read yet.
        } finally {
          timeline?.cancelSubscriptions();
        }
      }
    }

    final categories = _categories ??= _buildCategories();
    try {
      final response = await widget.client.search(
        categories,
        nextBatch: more ? _nextBatch : null,
      );
      final roomEvents = response.searchCategories.roomEvents;
      if (!mounted || seq != _searchSeq) return;
      final serverHits = <SearchHit>[];
      for (final result in roomEvents?.results ?? const <Result>[]) {
        final event = result.result;
        if (event == null || _isEdit(event)) continue;
        final body = cleanSearchBody(event.content['body']);
        final before = result.context?.eventsBefore;
        String? previous;
        if (before != null && before.isNotEmpty) {
          final text = cleanSearchBody(before.last.content['body']);
          if (text.isNotEmpty) previous = text;
        }
        serverHits.add(
          SearchHit(event: event, body: body, contextBefore: previous),
        );
      }
      setState(() {
        _nextBatch = roomEvents?.nextBatch;
        if (more) {
          final existingIds = _hits.map((h) => h.event.eventId).toSet();
          for (final hit in serverHits) {
            if (existingIds.add(hit.event.eventId)) {
              _hits.add(hit);
            }
          }
        } else {
          _hits
            ..clear()
            ..addAll(mergeSearchHits(localEncryptedHits, serverHits));
        }
      });
    } catch (error) {
      if (!mounted || seq != _searchSeq) return;
      if (!more && localEncryptedHits.isNotEmpty) {
        setState(() {
          _hits
            ..clear()
            ..addAll(mergeSearchHits(localEncryptedHits, const []));
        });
      } else {
        setState(() => _error = error);
      }
    } finally {
      if (mounted && seq == _searchSeq) {
        setState(() {
          _loading = false;
          _loadingMore = false;
        });
      }
    }
  }

  bool _isEdit(MatrixEvent event) {
    final relates = event.content['m.relates_to'];
    return relates is Map && relates['rel_type'] == 'm.replace';
  }

  String _roomNameOf(MatrixEvent event) {
    final id = event.roomId;
    if (id == null) return '';
    final room = widget.client.getRoomById(RoomId(id));
    return room == null ? id : roomName(room);
  }

  String _senderOf(MatrixEvent event) {
    final id = event.roomId;
    if (id == null) return event.senderId;
    final room = widget.client.getRoomById(RoomId(id));
    if (room == null) return event.senderId;
    final member = room.getState(EventTypes.RoomMember, event.senderId);
    return member?.asUser(room).calcDisplayname() ?? event.senderId;
  }

  void _open(MatrixEvent event) {
    final id = event.roomId;
    if (id == null) return;
    if (widget.room != null && widget.room!.id == id) {
      Navigator.of(context).pop<String>(event.eventId);
      return;
    }
    final room = widget.client.getRoomById(RoomId(id));
    if (room == null) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ChatPage(room: room, initialEventId: event.eventId),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final title = widget.room == null
        ? context.l10n.searchMessages
        : context.l10n.searchInRoom(roomName(widget.room!));

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () {
          Navigator.of(context).maybePop();
        },
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(title),
          bottom: PreferredSize(
            preferredSize: const Size.fromHeight(1),
            child: Divider(height: 1, color: context.det.line),
          ),
        ),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                  child: ValueListenableBuilder<TextEditingValue>(
                    valueListenable: _controller,
                    builder: (context, value, _) => TextField(
                      controller: _controller,
                      focusNode: _focus,
                      textInputAction: TextInputAction.search,
                      onSubmitted: (_) => _submit(),
                      decoration: InputDecoration(
                        hintText: context.l10n.searchHint,
                        prefixIcon: const Icon(Icons.search),
                        suffixIcon: value.text.isNotEmpty
                            ? IconButton(
                                tooltip: context.l10n.clearSearch,
                                onPressed: () {
                                  _controller.clear();
                                  setState(() {
                                    _query = '';
                                    _hits.clear();
                                    _nextBatch = null;
                                    _error = null;
                                  });
                                  _focus.requestFocus();
                                },
                                icon: const Icon(Icons.close, size: 18),
                              )
                            : null,
                      ),
                    ),
                  ),
                ),
                if (widget.room?.encrypted == true ||
                    (widget.room == null && _hasEncryptedRooms))
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 0, 20, 6),
                    child: Row(
                      children: [
                        Icon(
                          Icons.lock_outline,
                          size: 13,
                          color: context.det.textDim,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            context.l10n.encryptedSearchLocalHint,
                            style: textTheme.labelSmall,
                          ),
                        ),
                      ],
                    ),
                  ),
                if (_query.isNotEmpty && !_loading)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 0, 20, 6),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        context.l10n.searchResultCount(_hits.length),
                        style: textTheme.labelSmall,
                      ),
                    ),
                  ),
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: context.det.danger.withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: context.det.danger.withValues(alpha: 0.3),
                        ),
                      ),
                      child: Text(
                        context.l10n.searchFailed('$_error'),
                        style: TextStyle(
                          color: context.det.danger,
                          fontSize: 13,
                        ),
                      ),
                    ),
                  ),
                Expanded(
                  child: _loading
                      ? const Center(
                          child: SizedBox(
                            width: 22,
                            height: 22,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                        )
                      : _hits.isEmpty
                      ? Center(
                          child: Text(
                            _query.isEmpty
                                ? context.l10n.searchHint
                                : context.l10n.noSearchResults,
                            style: textTheme.bodySmall,
                          ),
                        )
                      : ListView.builder(
                          keyboardDismissBehavior:
                              ScrollViewKeyboardDismissBehavior.onDrag,
                          padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
                          itemCount:
                              _hits.length + (_nextBatch == null ? 0 : 1),
                          itemBuilder: (context, index) {
                            if (index == _hits.length) {
                              return Padding(
                                padding: const EdgeInsets.all(12),
                                child: Center(
                                  child: _loadingMore
                                      ? const SizedBox(
                                          width: 20,
                                          height: 20,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                          ),
                                        )
                                      : TextButton(
                                          onPressed: () => _search(more: true),
                                          child: Text(context.l10n.loadMore),
                                        ),
                                ),
                              );
                            }
                            final hit = _hits[index];
                            final hitRoomId = hit.event.roomId;
                            final hitRoom = hitRoomId == null
                                ? null
                                : widget.client.getRoomById(RoomId(hitRoomId));
                            return _HitTile(
                              hit: hit,
                              query: _query,
                              room: hitRoom,
                              roomName: _roomNameOf(hit.event),
                              sender: _senderOf(hit.event),
                              showRoom: widget.room == null,
                              onTap: () => _open(hit.event),
                            );
                          },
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

class SearchHit {
  const SearchHit({
    required this.event,
    required this.body,
    this.contextBefore,
  });

  final MatrixEvent event;
  final String body;
  final String? contextBefore;
}

class _HitTile extends StatelessWidget {
  const _HitTile({
    required this.hit,
    required this.query,
    this.room,
    required this.roomName,
    required this.sender,
    required this.showRoom,
    required this.onTap,
  });

  final SearchHit hit;
  final String query;
  final Room? room;
  final String roomName;
  final String sender;
  final bool showRoom;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final text = hit.body.isNotEmpty ? hit.body : hit.event.type;
    final time = formatStamp(
      hit.event.originServerTs,
      Localizations.localeOf(context).toString(),
    );

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 10, 10, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (showRoom)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Row(
                  children: [
                    if (room != null)
                      RoomAvatar(room: room!, size: 20, radius: 6)
                    else
                      InitialAvatar(
                        id: hit.event.roomId ?? '',
                        label: roomName,
                        size: 20,
                        radius: 6,
                      ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        roomName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.labelSmall?.copyWith(
                          color: context.det.accent,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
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
            if (hit.contextBefore != null)
              Padding(
                padding: const EdgeInsets.only(top: 3),
                child: Text.rich(
                  TextSpan(
                    children: _highlight(
                      hit.contextBefore!,
                      query,
                      textTheme.bodySmall,
                      context.det.accent,
                    ),
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.bodySmall?.copyWith(
                    fontStyle: FontStyle.italic,
                  ),
                ),
              ),
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text.rich(
                TextSpan(
                  children: _highlight(
                    text,
                    query,
                    textTheme.bodyMedium,
                    context.det.accent,
                  ),
                ),
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: textTheme.bodyMedium,
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<InlineSpan> _highlight(
    String text,
    String query,
    TextStyle? base,
    Color color,
  ) {
    if (query.isEmpty) return [TextSpan(text: text)];
    final lower = text.toLowerCase();
    final needle = query.toLowerCase();
    final spans = <InlineSpan>[];
    var start = 0;
    while (true) {
      final index = lower.indexOf(needle, start);
      if (index < 0) break;
      if (index > start) {
        spans.add(TextSpan(text: text.substring(start, index)));
      }
      spans.add(
        TextSpan(
          text: text.substring(index, index + needle.length),
          style: TextStyle(fontWeight: FontWeight.w700, color: color),
        ),
      );
      start = index + needle.length;
    }
    if (start < text.length) {
      spans.add(TextSpan(text: text.substring(start)));
    }
    return spans;
  }
}
