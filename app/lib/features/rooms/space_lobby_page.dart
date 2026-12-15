import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import '../../core/network_monitor.dart';
import '../../core/sliding_sync.dart';
import '../../l10n/l10n.dart';
import '../../ui/format.dart';
import '../../ui/room_avatar.dart';
import '../../ui/theme.dart';
import '../../ui/toast.dart';
import '../chat/chat_page.dart';
import 'room_info_page.dart';

/// Cinny-style Space Lobby showing the Space header, nested sub-spaces, and
/// both joined and unjoined child rooms with real metadata fetched via
/// `GET /_matrix/client/v1/rooms/{roomId}/hierarchy`.
class SpaceLobbyPage extends StatefulWidget {
  const SpaceLobbyPage({
    super.key,
    required this.client,
    required this.spaceId,
    this.initialName,
    this.embedded = false,
    this.onOpenRoom,
    this.onAddRooms,
  });

  final Client client;
  final String spaceId;
  final String? initialName;
  final bool embedded;
  final void Function(Room room)? onOpenRoom;
  final VoidCallback? onAddRooms;

  @override
  State<SpaceLobbyPage> createState() => _SpaceLobbyPageState();
}

class _SpaceLobbyPageState extends State<SpaceLobbyPage> {
  final List<SpaceRoomsChunk$2> _chunks = [];
  final Set<String> _joining = {};
  String? _nextBatch;
  bool _loading = true;
  bool _loadingMore = false;
  Object? _error;

  @override
  void initState() {
    super.initState();
    DetNetworkController.instance.reconnectEpoch.addListener(_onReconnected);
    _load();
  }

  @override
  void dispose() {
    DetNetworkController.instance.reconnectEpoch.removeListener(_onReconnected);
    super.dispose();
  }

  void _onReconnected() {
    if (!mounted || _loading || _error == null) return;
    _load();
  }

  @override
  void didUpdateWidget(covariant SpaceLobbyPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.spaceId != widget.spaceId) {
      _chunks.clear();
      _nextBatch = null;
      _error = null;
      _load();
    }
  }

  Future<void> _load({bool more = false}) async {
    if (more && (_nextBatch == null || _loadingMore)) return;
    setState(() {
      if (more) {
        _loadingMore = true;
      } else {
        _loading = true;
        _error = null;
      }
    });
    try {
      final response = await widget.client.getSpaceHierarchy(
        widget.spaceId,
        maxDepth: 2,
        limit: 50,
        from: more ? _nextBatch : null,
      );
      if (!mounted) return;
      setState(() {
        if (!more) _chunks.clear();
        final seen = _chunks.map((c) => c.roomId).toSet();
        for (final room in response.rooms) {
          if (seen.add(room.roomId)) {
            _chunks.add(room);
          }
        }
        _nextBatch = response.nextBatch;
        _loading = false;
        _loadingMore = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error;
        _loading = false;
        _loadingMore = false;
      });
    }
  }

  SpaceRoomsChunk$2? get _rootChunk {
    for (final chunk in _chunks) {
      if (chunk.roomId == widget.spaceId) return chunk;
    }
    return null;
  }

  Map<String, _ChildMeta> _childMetaMap() {
    final map = <String, _ChildMeta>{};
    for (final chunk in _chunks) {
      for (final state in chunk.childrenState) {
        if (state.type != EventTypes.SpaceChild) continue;
        final childId = state.stateKey;
        if (childId == null || childId.isEmpty) continue;
        final rawOrder = state.content['order'];
        final order = rawOrder is String ? rawOrder : null;
        final suggested = state.content['suggested'] == true;
        final rawVia = state.content['via'];
        final via = rawVia is List
            ? rawVia.whereType<String>().toList()
            : <String>[];
        map.putIfAbsent(
          childId,
          () => _ChildMeta(
            parentId: chunk.roomId,
            order: order,
            suggested: suggested,
            via: via,
          ),
        );
      }
    }
    return map;
  }

  Future<void> _joinRoom(SpaceRoomsChunk$2 chunk, List<String> via) async {
    if (_joining.contains(chunk.roomId)) return;
    setState(() => _joining.add(chunk.roomId));
    try {
      final joinedId = await widget.client.joinRoom(
        chunk.roomId,
        via: via.isEmpty ? null : via,
      );
      await SlidingSyncController.syncOnce(widget.client);
      if (!mounted) return;
      setState(() => _joining.remove(chunk.roomId));
      final room = widget.client.getRoomById(RoomId(joinedId));
      if (room != null && chunk.roomType != 'm.space') {
        _openJoinedRoom(room);
      }
    } catch (error) {
      if (!mounted) return;
      setState(() => _joining.remove(chunk.roomId));
      DetToast.show(context, context.l10n.joinFailed('$error'));
    }
  }

  void _openJoinedRoom(Room room) {
    if (widget.onOpenRoom != null) {
      widget.onOpenRoom!(room);
      return;
    }
    Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => ChatPage(room: room)));
  }

  void _openSubSpace(SpaceRoomsChunk$2 subSpace) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SpaceLobbyPage(
          client: widget.client,
          spaceId: subSpace.roomId,
          initialName: _chunkDisplayName(subSpace),
          onOpenRoom: widget.onOpenRoom,
        ),
      ),
    );
  }

  String _chunkDisplayName(SpaceRoomsChunk$2 chunk) {
    final name = chunk.name?.trim();
    if (name != null && name.isNotEmpty) return name;
    final alias = chunk.canonicalAlias?.trim();
    if (alias != null && alias.isNotEmpty) return alias;
    return chunk.roomId;
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.det;
    final textTheme = Theme.of(context).textTheme;
    final joinedSpace = widget.client.getRoomById(RoomId(widget.spaceId));
    final root = _rootChunk;
    final title = root != null
        ? _chunkDisplayName(root)
        : (joinedSpace != null
              ? roomName(joinedSpace)
              : (widget.initialName ?? widget.spaceId));
    final topic = root?.topic?.trim().isNotEmpty == true
        ? root!.topic!.trim()
        : (joinedSpace?.topic.trim() ?? '');
    final avatarMxc = root?.avatarUrl ?? joinedSpace?.avatar;
    final memberCount =
        root?.numJoinedMembers ??
        (joinedSpace?.summary.mJoinedMemberCount ?? 0);

    final meta = _childMetaMap();
    final children = _chunks.where((c) => c.roomId != widget.spaceId).toList();
    int compareChunks(SpaceRoomsChunk$2 a, SpaceRoomsChunk$2 b) {
      final ma = meta[a.roomId];
      final mb = meta[b.roomId];
      final oa = ma?.order;
      final ob = mb?.order;
      if (oa != null && ob != null && oa != ob) return oa.compareTo(ob);
      if (oa != null && ob == null) return -1;
      if (oa == null && ob != null) return 1;
      final sa = ma?.suggested ?? false;
      final sb = mb?.suggested ?? false;
      if (sa != sb) return sa ? -1 : 1;
      return b.numJoinedMembers.compareTo(a.numJoinedMembers);
    }

    final subSpaces = children.where((c) => c.roomType == 'm.space').toList()
      ..sort(compareChunks);
    final rooms = children.where((c) => c.roomType != 'm.space').toList()
      ..sort(compareChunks);

    return Scaffold(
      backgroundColor: palette.ink,
      appBar: AppBar(
        toolbarHeight: 57,
        backgroundColor: palette.ink,
        surfaceTintColor: Colors.transparent,
        automaticallyImplyLeading: !widget.embedded,
        title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(1),
          child: Divider(height: 1, color: palette.line),
        ),
        actions: [
          if (widget.onAddRooms != null)
            IconButton(
              tooltip: context.l10n.addRoomsToSpace,
              onPressed: widget.onAddRooms,
              icon: const Icon(Icons.playlist_add, size: 20),
              color: palette.textDim,
            ),
          IconButton(
            tooltip: context.l10n.retry,
            onPressed: _loading ? null : () => _load(),
            icon: const Icon(Icons.refresh, size: 19),
            color: palette.textDim,
          ),
          if (joinedSpace != null)
            IconButton(
              tooltip: context.l10n.roomInfo,
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => RoomInfoPage(room: joinedSpace),
                ),
              ),
              icon: const Icon(Icons.info_outline, size: 19),
              color: palette.textDim,
            ),
          const SizedBox(width: 4),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: RefreshIndicator(
            onRefresh: () => _load(),
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 32),
              children: [
                Container(
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    color: palette.surface,
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: palette.line),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      MatrixAvatar(
                        client: widget.client,
                        id: widget.spaceId,
                        label: title,
                        mxc: avatarMxc,
                        size: 62,
                        radius: 16,
                      ),
                      const SizedBox(width: 16),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(title, style: textTheme.titleLarge),
                            if (root?.canonicalAlias != null) ...[
                              const SizedBox(height: 3),
                              Text(
                                root!.canonicalAlias!,
                                style: textTheme.labelSmall?.copyWith(
                                  fontFamily: 'monospace',
                                ),
                              ),
                            ],
                            if (topic.isNotEmpty) ...[
                              const SizedBox(height: 8),
                              Text(
                                topic,
                                style: textTheme.bodySmall?.copyWith(
                                  color: palette.text,
                                  height: 1.45,
                                ),
                              ),
                            ],
                            const SizedBox(height: 10),
                            Wrap(
                              spacing: 10,
                              runSpacing: 6,
                              children: [
                                if (memberCount > 0)
                                  _StatPill(
                                    icon: Icons.people_outline,
                                    label:
                                        '$memberCount ${context.l10n.members}',
                                  ),
                                _StatPill(
                                  icon: Icons.tag,
                                  label: '${rooms.length}',
                                ),
                                if (subSpaces.isNotEmpty)
                                  _StatPill(
                                    icon: Icons.workspaces_outlined,
                                    label: '${subSpaces.length}',
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 18),
                if (_loading)
                  const Padding(
                    padding: EdgeInsets.all(32),
                    child: Center(
                      child: SizedBox(
                        width: 24,
                        height: 24,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    ),
                  )
                else if (_error != null) ...[
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: palette.danger.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: palette.danger.withValues(alpha: 0.3),
                      ),
                    ),
                    child: Text(
                      '$_error',
                      style: TextStyle(color: palette.danger, fontSize: 13),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: OutlinedButton.icon(
                      onPressed: () => _load(),
                      icon: const Icon(Icons.refresh, size: 17),
                      label: Text(context.l10n.retry),
                    ),
                  ),
                ] else if (subSpaces.isEmpty && rooms.isEmpty)
                  Container(
                    padding: const EdgeInsets.all(28),
                    decoration: BoxDecoration(
                      color: palette.surface,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: palette.line),
                    ),
                    child: Center(
                      child: Text(
                        context.l10n.emptySpaceLobby,
                        style: textTheme.bodySmall,
                      ),
                    ),
                  )
                else ...[
                  if (subSpaces.isNotEmpty) ...[
                    Padding(
                      padding: const EdgeInsets.only(left: 4, bottom: 8),
                      child: Text(
                        '${context.l10n.subSpaces} · ${subSpaces.length}',
                        style: textTheme.titleSmall,
                      ),
                    ),
                    for (final sub in subSpaces) ...[
                      _SpaceItemCard(
                        client: widget.client,
                        chunk: sub,
                        meta: meta[sub.roomId],
                        isSubSpace: true,
                        joining: _joining.contains(sub.roomId),
                        onOpen: () => _openSubSpace(sub),
                        onJoin: () =>
                            _joinRoom(sub, meta[sub.roomId]?.via ?? []),
                      ),
                      const SizedBox(height: 8),
                    ],
                    const SizedBox(height: 12),
                  ],
                  if (rooms.isNotEmpty) ...[
                    Padding(
                      padding: const EdgeInsets.only(left: 4, bottom: 8),
                      child: Text(
                        '${context.l10n.spaceRooms} · ${rooms.length}',
                        style: textTheme.titleSmall,
                      ),
                    ),
                    for (final item in rooms) ...[
                      _SpaceItemCard(
                        client: widget.client,
                        chunk: item,
                        meta: meta[item.roomId],
                        isSubSpace: false,
                        joining: _joining.contains(item.roomId),
                        onOpen: () {
                          final local = widget.client.getRoomById(
                            RoomId(item.roomId),
                          );
                          if (local != null) _openJoinedRoom(local);
                        },
                        onJoin: () =>
                            _joinRoom(item, meta[item.roomId]?.via ?? []),
                      ),
                      const SizedBox(height: 8),
                    ],
                  ],
                  if (_nextBatch != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: Center(
                        child: _loadingMore
                            ? const SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : OutlinedButton(
                                onPressed: () => _load(more: true),
                                child: Text(context.l10n.loadMore),
                              ),
                      ),
                    ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ChildMeta {
  const _ChildMeta({
    required this.parentId,
    required this.order,
    required this.suggested,
    required this.via,
  });

  final String parentId;
  final String? order;
  final bool suggested;
  final List<String> via;
}

class _StatPill extends StatelessWidget {
  const _StatPill({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final palette = context.det;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: palette.inkSoft,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: palette.line),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: palette.textDim),
          const SizedBox(width: 5),
          Text(label, style: Theme.of(context).textTheme.labelSmall),
        ],
      ),
    );
  }
}

class _SpaceItemCard extends StatelessWidget {
  const _SpaceItemCard({
    required this.client,
    required this.chunk,
    required this.meta,
    required this.isSubSpace,
    required this.joining,
    required this.onOpen,
    required this.onJoin,
  });

  final Client client;
  final SpaceRoomsChunk$2 chunk;
  final _ChildMeta? meta;
  final bool isSubSpace;
  final bool joining;
  final VoidCallback onOpen;
  final VoidCallback onJoin;

  @override
  Widget build(BuildContext context) {
    final palette = context.det;
    final textTheme = Theme.of(context).textTheme;
    final localRoom = client.getRoomById(RoomId(chunk.roomId));
    final joined = localRoom != null && localRoom.membership == Membership.join;
    final name = chunk.name?.trim().isNotEmpty == true
        ? chunk.name!.trim()
        : (chunk.canonicalAlias?.trim().isNotEmpty == true
              ? chunk.canonicalAlias!.trim()
              : chunk.roomId);
    final topic = chunk.topic?.trim() ?? '';

    return Material(
      color: palette.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: palette.line),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: isSubSpace
            ? onOpen
            : (joined ? onOpen : (joining ? null : onJoin)),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
          child: Row(
            children: [
              MatrixAvatar(
                client: client,
                id: chunk.roomId,
                label: name,
                mxc: chunk.avatarUrl,
                size: 42,
                radius: isSubSpace ? 13 : 11,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        if (isSubSpace) ...[
                          Icon(
                            Icons.workspaces_outlined,
                            size: 14,
                            color: palette.accent,
                          ),
                          const SizedBox(width: 5),
                        ],
                        Expanded(
                          child: Text(
                            name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: textTheme.titleSmall,
                          ),
                        ),
                        if (meta?.suggested == true) ...[
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: palette.accent.withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              context.l10n.suggestedRoom,
                              style: textTheme.labelSmall?.copyWith(
                                fontSize: 10.5,
                                color: palette.accent,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    if (topic.isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Text(
                        topic,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.bodySmall,
                      ),
                    ],
                    const SizedBox(height: 4),
                    Text(
                      '${chunk.numJoinedMembers} ${context.l10n.members}',
                      style: textTheme.labelSmall,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              if (isSubSpace)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (!joined)
                      OutlinedButton(
                        onPressed: joining ? null : onJoin,
                        child: joining
                            ? const SizedBox(
                                width: 14,
                                height: 14,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : Text(context.l10n.joinSpace),
                      ),
                    const SizedBox(width: 4),
                    Icon(Icons.chevron_right, color: palette.textDim),
                  ],
                )
              else if (joined)
                OutlinedButton(
                  onPressed: onOpen,
                  child: Text(context.l10n.openRoom),
                )
              else
                FilledButton(
                  onPressed: joining ? null : onJoin,
                  child: joining
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : Text(context.l10n.joinRoom),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
