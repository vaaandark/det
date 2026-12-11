import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import '../../core/network_monitor.dart';
import '../../core/sliding_sync.dart';
import '../../l10n/l10n.dart';
import '../../ui/room_avatar.dart';
import '../../ui/theme.dart';
import '../../ui/toast.dart';

/// Public room directory browser (`/_matrix/client/v3/publicRooms`), matching
/// Cinny's Explore view.
class ExploreRoomsPage extends StatefulWidget {
  const ExploreRoomsPage({
    super.key,
    required this.client,
    required this.onOpenRoom,
  });

  final Client client;
  final void Function(Room room) onOpenRoom;

  @override
  State<ExploreRoomsPage> createState() => _ExploreRoomsPageState();
}

class _ExploreRoomsPageState extends State<ExploreRoomsPage> {
  final _queryController = TextEditingController();
  final _serverController = TextEditingController();

  final List<PublishedRoomsChunk> _rooms = [];
  String? _nextBatch;
  bool _loading = true;
  bool _loadingMore = false;
  String? _joiningRoomId;
  Object? _error;

  @override
  void initState() {
    super.initState();
    DetNetworkController.instance.reconnectEpoch.addListener(_onReconnected);
    _fetch(reset: true);
  }

  @override
  void dispose() {
    DetNetworkController.instance.reconnectEpoch.removeListener(_onReconnected);
    _queryController.dispose();
    _serverController.dispose();
    super.dispose();
  }

  void _onReconnected() {
    if (!mounted || _loading || _error == null) return;
    _fetch(reset: true);
  }

  Future<void> _fetch({required bool reset}) async {
    if (!reset && (_nextBatch == null || _loadingMore)) return;
    setState(() {
      if (reset) {
        _loading = true;
        _error = null;
        _rooms.clear();
        _nextBatch = null;
      } else {
        _loadingMore = true;
      }
    });
    final term = _queryController.text.trim();
    final server = _serverController.text.trim();
    try {
      final response = await widget.client.queryPublicRooms(
        server: server.isEmpty ? null : server,
        filter: term.isEmpty
            ? null
            : PublicRoomQueryFilter(genericSearchTerm: term),
        limit: 25,
        since: reset ? null : _nextBatch,
      );
      if (!mounted) return;
      setState(() {
        _rooms.addAll(response.chunk);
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

  Future<void> _joinOrOpen(PublishedRoomsChunk chunk) async {
    final existing = widget.client.getRoomById(RoomId(chunk.roomId));
    if (existing != null && existing.membership == Membership.join) {
      Navigator.pop(context);
      widget.onOpenRoom(existing);
      return;
    }
    if (_joiningRoomId != null) return;
    setState(() => _joiningRoomId = chunk.roomId);
    try {
      final target = chunk.canonicalAlias?.isNotEmpty == true
          ? chunk.canonicalAlias!
          : chunk.roomId;
      final server = _serverController.text.trim();
      final roomId = await widget.client.joinRoom(
        target,
        via: server.isEmpty ? null : [server],
      );
      await SlidingSyncController.syncOnce(widget.client);
      if (!mounted) return;
      final joined = widget.client.getRoomById(RoomId(roomId));
      Navigator.pop(context);
      if (joined != null) widget.onOpenRoom(joined);
    } catch (error) {
      if (!mounted) return;
      DetToast.show(context, context.l10n.joinFailed('$error'));
    } finally {
      if (mounted) setState(() => _joiningRoomId = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.det;
    final textTheme = Theme.of(context).textTheme;

    final compact = MediaQuery.sizeOf(context).width < 560;
    final queryField = TextField(
      controller: _queryController,
      textInputAction: TextInputAction.search,
      onSubmitted: (_) => _fetch(reset: true),
      decoration: InputDecoration(
        isDense: true,
        hintText: context.l10n.exploreSearchHint,
        prefixIcon: const Icon(Icons.search, size: 19),
      ),
    );
    final serverField = TextField(
      controller: _serverController,
      autocorrect: false,
      textInputAction: TextInputAction.search,
      onSubmitted: (_) => _fetch(reset: true),
      decoration: InputDecoration(
        isDense: true,
        hintText:
            widget.client.userID?.domain ??
            widget.client.homeserver?.host ??
            context.l10n.exploreServerHint,
        prefixIcon: const Icon(Icons.dns_outlined, size: 18),
      ),
    );
    final searchButton = FilledButton(
      onPressed: _loading ? null : () => _fetch(reset: true),
      style: FilledButton.styleFrom(
        minimumSize: const Size(0, 44),
        padding: const EdgeInsets.symmetric(horizontal: 16),
      ),
      child: Text(context.l10n.search),
    );

    return Scaffold(
      appBar: AppBar(
        title: Text(context.l10n.exploreRooms),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(1),
          child: Divider(height: 1, color: palette.line),
        ),
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
                child: compact
                    ? Column(
                        children: [
                          queryField,
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              Expanded(child: serverField),
                              const SizedBox(width: 8),
                              searchButton,
                            ],
                          ),
                        ],
                      )
                    : Row(
                        children: [
                          Expanded(flex: 3, child: queryField),
                          const SizedBox(width: 8),
                          Expanded(flex: 2, child: serverField),
                          const SizedBox(width: 8),
                          searchButton,
                        ],
                      ),
              ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: palette.danger.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: palette.danger.withValues(alpha: 0.3),
                      ),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            context.l10n.searchFailed('$_error'),
                            style: textTheme.bodySmall?.copyWith(
                              color: palette.danger,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        TextButton(
                          onPressed: _loading
                              ? null
                              : () => _fetch(reset: true),
                          child: Text(context.l10n.retry),
                        ),
                      ],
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
                    : _rooms.isEmpty
                    ? RefreshIndicator(
                        onRefresh: () => _fetch(reset: true),
                        child: CustomScrollView(
                          physics: const AlwaysScrollableScrollPhysics(),
                          slivers: [
                            SliverFillRemaining(
                              hasScrollBody: false,
                              child: Center(
                                child: Text(
                                  context.l10n.noPublicRooms,
                                  style: textTheme.bodySmall,
                                ),
                              ),
                            ),
                          ],
                        ),
                      )
                    : RefreshIndicator(
                        onRefresh: () => _fetch(reset: true),
                        child: ListView.separated(
                          physics: const AlwaysScrollableScrollPhysics(),
                          keyboardDismissBehavior:
                              ScrollViewKeyboardDismissBehavior.onDrag,
                          padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                          itemCount:
                              _rooms.length + (_nextBatch == null ? 0 : 1),
                          separatorBuilder: (_, _) => const SizedBox(height: 8),
                          itemBuilder: (context, index) {
                            if (index == _rooms.length) {
                              return Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 10,
                                ),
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
                                          onPressed: () => _fetch(reset: false),
                                          child: Text(context.l10n.loadMore),
                                        ),
                                ),
                              );
                            }
                            final chunk = _rooms[index];
                            final joined =
                                widget.client
                                    .getRoomById(RoomId(chunk.roomId))
                                    ?.membership ==
                                Membership.join;
                            final joining = _joiningRoomId == chunk.roomId;
                            return _PublicRoomCard(
                              client: widget.client,
                              chunk: chunk,
                              joined: joined,
                              joining: joining,
                              onAction: () => _joinOrOpen(chunk),
                            );
                          },
                        ),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PublicRoomCard extends StatelessWidget {
  const _PublicRoomCard({
    required this.client,
    required this.chunk,
    required this.joined,
    required this.joining,
    required this.onAction,
  });

  final Client client;
  final PublishedRoomsChunk chunk;
  final bool joined;
  final bool joining;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) {
    final palette = context.det;
    final textTheme = Theme.of(context).textTheme;
    final title = chunk.name?.trim().isNotEmpty == true
        ? chunk.name!.trim()
        : chunk.canonicalAlias ?? chunk.roomId;
    final topic = chunk.topic?.trim() ?? '';

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: palette.line),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          MatrixAvatar(
            client: client,
            mxc: chunk.avatarUrl,
            id: chunk.roomId,
            label: title,
            size: 46,
            radius: 13,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.titleSmall,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Icon(
                      Icons.people_outline,
                      size: 13,
                      color: palette.textDim,
                    ),
                    const SizedBox(width: 3),
                    Text(
                      '${chunk.numJoinedMembers}',
                      style: textTheme.labelSmall,
                    ),
                  ],
                ),
                if (chunk.canonicalAlias != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    chunk.canonicalAlias!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.labelSmall,
                  ),
                ],
                if (topic.isNotEmpty) ...[
                  const SizedBox(height: 5),
                  Text(
                    topic,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.bodySmall,
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 10),
          joined
              ? OutlinedButton(
                  onPressed: onAction,
                  child: Text(context.l10n.spaceChildJoined),
                )
              : FilledButton(
                  onPressed: joining ? null : onAction,
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(72, 38),
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                  ),
                  child: joining
                      ? SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: palette.accentInk,
                          ),
                        )
                      : Text(context.l10n.joinRoom),
                ),
        ],
      ),
    );
  }
}
