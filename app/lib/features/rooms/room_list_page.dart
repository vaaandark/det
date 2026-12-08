import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:matrix/encryption/utils/key_verification.dart';
import 'package:matrix/matrix.dart';

import '../../app.dart';
import '../../ui/det_mark.dart';
import '../../ui/format.dart';
import '../../ui/theme.dart';
import '../chat/chat_page.dart';
import '../settings/security_page.dart';
import '../settings/verification_page.dart';

enum _MenuAction { security, about, logout }

class RoomListPage extends StatefulWidget {
  const RoomListPage({super.key, required this.client});

  final Client client;

  @override
  State<RoomListPage> createState() => _RoomListPageState();
}

class _RoomListPageState extends State<RoomListPage> {
  StreamSubscription<SyncUpdate>? _syncSub;
  StreamSubscription<KeyVerification>? _verificationSub;
  String _query = '';

  @override
  void initState() {
    super.initState();
    _syncSub = widget.client.onSync.stream.listen((_) {
      if (mounted) setState(() {});
    });
    _verificationSub = widget.client.onKeyVerificationRequest.stream.listen((
      request,
    ) {
      if (!mounted) return;
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => VerificationPage(request: request),
        ),
      );
    });
  }

  @override
  void dispose() {
    _syncSub?.cancel();
    _verificationSub?.cancel();
    super.dispose();
  }

  List<Room> _visibleRooms() {
    final query = _query.trim().toLowerCase();
    final rooms = widget.client.rooms.where((room) {
      if (query.isEmpty) return true;
      return roomName(room).toLowerCase().contains(query) ||
          room.id.toLowerCase().contains(query);
    }).toList();

    rooms.sort((a, b) {
      final aInvite = a.membership == Membership.invite ? 1 : 0;
      final bInvite = b.membership == Membership.invite ? 1 : 0;
      if (aInvite != bInvite) return bInvite - aInvite;
      return b.latestEventReceivedTime.compareTo(a.latestEventReceivedTime);
    });
    return rooms;
  }

  Future<void> _logout() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: DetColors.surface,
        title: const Text('退出登录？'),
        content: const Text('本地缓存会被清除，需要重新输入密码。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('退出'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await widget.client.logout();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('退出失败：$error')));
    }
  }

  void _showAbout() {
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: DetColors.surface,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const DetMark(size: 48),
            const SizedBox(height: 14),
            const DetWordmark(size: 26),
            const SizedBox(height: 6),
            Text(
              'v$detVersion',
              style: const TextStyle(color: DetColors.textDim, fontSize: 12),
            ),
            const SizedBox(height: 16),
            const Text(
              '一个轻量的 Matrix 客户端。\n名字来自行列式：det(A) ≠ 0 才可逆。',
              textAlign: TextAlign.center,
              style: TextStyle(color: DetColors.textDim, height: 1.5),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('好'),
          ),
        ],
      ),
    );
  }

  Future<void> _openInvite(Room room) async {
    final accept = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: DetColors.surface,
        title: Text(roomName(room)),
        content: const Text('你被邀请加入这个房间。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('拒绝'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('接受'),
          ),
        ],
      ),
    );
    try {
      if (accept == true) {
        await room.join();
      } else if (accept == false) {
        await room.leave();
      }
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('操作失败：$error')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final rooms = _visibleRooms();
    final textTheme = Theme.of(context).textTheme;

    return Scaffold(
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 18, 12, 10),
              child: Row(
                children: [
                  const DetMark(size: 30),
                  const SizedBox(width: 10),
                  const DetWordmark(size: 24),
                  const Spacer(),
                  const _SyncDot(),
                  PopupMenuButton<_MenuAction>(
                    color: DetColors.surfaceHigh,
                    icon: const Icon(
                      Icons.more_horiz,
                      color: DetColors.textDim,
                    ),
                    onSelected: (action) {
                      switch (action) {
                        case _MenuAction.security:
                          Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) =>
                                  SecurityPage(client: widget.client),
                            ),
                          );
                        case _MenuAction.about:
                          _showAbout();
                        case _MenuAction.logout:
                          _logout();
                      }
                    },
                    itemBuilder: (context) => const [
                      PopupMenuItem(
                        value: _MenuAction.security,
                        child: Text('安全与加密'),
                      ),
                      PopupMenuItem(
                        value: _MenuAction.about,
                        child: Text('关于 det'),
                      ),
                      PopupMenuItem(
                        value: _MenuAction.logout,
                        child: Text('退出登录'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            if (widget.client.rooms.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 10),
                child: TextField(
                  onChanged: (value) => setState(() => _query = value),
                  decoration: const InputDecoration(
                    isDense: true,
                    hintText: '搜索房间',
                    prefixIcon: Icon(Icons.search, size: 20),
                    contentPadding: EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 12,
                    ),
                  ),
                ),
              ),
            Expanded(
              child: rooms.isEmpty
                  ? _EmptyState(hasQuery: _query.trim().isNotEmpty)
                  : ListView.separated(
                      padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
                      itemCount: rooms.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 2),
                      itemBuilder: (context, index) {
                        final room = rooms[index];
                        return _RoomTile(
                          room: room,
                          onTap: () {
                            if (room.membership == Membership.invite) {
                              _openInvite(room);
                              return;
                            }
                            Navigator.of(context).push(
                              MaterialPageRoute<void>(
                                builder: (_) => ChatPage(room: room),
                              ),
                            );
                          },
                        );
                      },
                    ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 6, 20, 14),
              child: Text(
                widget.client.userID == null
                    ? ''
                    : '${widget.client.userID} · ${rooms.length} 个房间',
                style: textTheme.labelSmall,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SyncDot extends StatelessWidget {
  const _SyncDot();

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: '同步中',
      child: Container(
        width: 8,
        height: 8,
        margin: const EdgeInsets.only(right: 6),
        decoration: const BoxDecoration(
          color: DetColors.accent,
          shape: BoxShape.circle,
        ),
      ),
    );
  }
}

class _RoomTile extends StatelessWidget {
  const _RoomTile({required this.room, required this.onTap});

  final Room room;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final name = roomName(room);
    final invite = room.membership == Membership.invite;
    final unread = room.notificationCount;
    final time = room.latestEventReceivedTime;

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 9),
        child: Row(
          children: [
            InitialAvatar(
              id: room.id,
              label: name,
              icon: invite ? Icons.mail_outline : null,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      if (room.encrypted) ...[
                        const Icon(
                          Icons.lock_outline,
                          size: 13,
                          color: DetColors.textDim,
                        ),
                        const SizedBox(width: 4),
                      ],
                      Expanded(
                        child: Text(
                          name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.titleMedium?.copyWith(
                            fontWeight: unread > 0
                                ? FontWeight.w600
                                : FontWeight.w500,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        formatStamp(time),
                        style: textTheme.labelSmall?.copyWith(
                          color: unread > 0
                              ? DetColors.accent
                              : DetColors.textDim,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          invite ? '邀请你加入这个房间' : previewFor(room),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.bodySmall,
                        ),
                      ),
                      if (unread > 0) ...[
                        const SizedBox(width: 8),
                        _Badge(count: unread),
                      ] else if (room.isUnread) ...[
                        const SizedBox(width: 8),
                        Container(
                          width: 7,
                          height: 7,
                          decoration: const BoxDecoration(
                            color: DetColors.accent,
                            shape: BoxShape.circle,
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge({required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: DetColors.accent,
        borderRadius: BorderRadius.circular(9),
      ),
      child: Text(
        count > 99 ? '99+' : '$count',
        style: const TextStyle(
          color: DetColors.accentInk,
          fontSize: 11,
          fontWeight: FontWeight.w700,
          height: 1.3,
        ),
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.hasQuery});

  final bool hasQuery;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          DetMark(size: 44, color: DetColors.line),
          const SizedBox(height: 18),
          Text(hasQuery ? '没有匹配的房间' : '还没有房间', style: textTheme.titleMedium),
          const SizedBox(height: 6),
          Text(
            hasQuery ? '换个关键词试试。' : '接受一个邀请，或者让别人拉你进来。',
            style: textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}
