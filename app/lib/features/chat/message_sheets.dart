import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import '../../l10n/l10n.dart';
import '../../ui/adaptive_overlay.dart';
import '../../ui/format.dart';
import '../../ui/room_avatar.dart';
import '../../ui/theme.dart';
import 'chat_page.dart' show ReactionSummary;
import 'member_profile_sheet.dart';

/// Returns read receipts on [event] from other members (excluding the current
/// user and the message sender), deduplicated by user and sorted most-recent
/// first.
List<Receipt> visibleReadReceipts(Event event) {
  final myId = event.room.client.userID;
  final senderId = event.senderId;
  final byUser = <String, Receipt>{};
  for (final receipt in event.receipts) {
    final uid = receipt.user.id;
    if (uid == myId || uid == senderId) continue;
    final existing = byUser[uid];
    if (existing == null || receipt.time.isAfter(existing.time)) {
      byUser[uid] = receipt;
    }
  }
  final list = byUser.values.toList()
    ..sort((a, b) => b.time.compareTo(a.time));
  return list;
}

/// Compact overlapping member-avatar stack shown next to a message footer when
/// one or more room members have read up to this event (matching Element X).
class ReadReceiptsRow extends StatelessWidget {
  const ReadReceiptsRow({
    super.key,
    required this.room,
    required this.receipts,
    required this.onTap,
  });

  final Room room;
  final List<Receipt> receipts;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    if (receipts.isEmpty) return const SizedBox.shrink();
    final palette = context.det;
    final shown = receipts.take(3).toList();
    final overflow = receipts.length - shown.length;
    const avatarSize = 14.0;
    const step = 10.0;
    final stackWidth = avatarSize + (shown.length - 1) * step;

    return Tooltip(
      message: context.l10n.readByCount(receipts.length),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 1),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: stackWidth,
                height: avatarSize + 2,
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    for (var i = 0; i < shown.length; i++)
                      Positioned(
                        left: i * step,
                        top: 1,
                        child: Container(
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: palette.ink,
                              width: 1.2,
                            ),
                          ),
                          child: ClipOval(
                            child: UserAvatar(
                              client: room.client,
                              userId: shown[i].user.id,
                              displayName: shown[i].user.calcDisplayname(),
                              avatarUrl: shown[i].user.avatarUrl,
                              size: avatarSize - 2.4,
                              radius: avatarSize / 2,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              if (overflow > 0) ...[
                const SizedBox(width: 3),
                Text(
                  '+$overflow',
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    fontSize: 10,
                    color: palette.textDim,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Element X–style "Read by" sheet listing everyone who has read a message.
Future<void> showReadReceiptsSheet({
  required BuildContext context,
  required Room room,
  required List<Receipt> receipts,
}) {
  return showAdaptiveSheet<void>(
    context: context,
    desktopMaxWidth: 400,
    showDragHandle: true,
    builder: (sheet) {
      final palette = sheet.det;
      final textTheme = Theme.of(sheet).textTheme;
      final locale = Localizations.localeOf(sheet).toString();
      return SafeArea(
        top: false,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(sheet).height * 0.62,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(
                  18,
                  isDesktopUi(sheet) ? 16 : 2,
                  18,
                  10,
                ),
                child: Row(
                  children: [
                    Icon(Icons.done_all, size: 18, color: palette.accent),
                    const SizedBox(width: 8),
                    Text(
                      sheet.l10n.readByCount(receipts.length),
                      style: textTheme.titleMedium,
                    ),
                  ],
                ),
              ),
              Divider(height: 1, color: palette.line),
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  itemCount: receipts.length,
                  itemBuilder: (context, index) {
                    final receipt = receipts[index];
                    final user = receipt.user;
                    final name = user.calcDisplayname();
                    final stamp = receipt.time.millisecondsSinceEpoch > 0
                        ? formatStamp(receipt.time, locale)
                        : '';
                    return ListTile(
                      leading: UserAvatar(
                        client: room.client,
                        userId: user.id,
                        displayName: name,
                        avatarUrl: user.avatarUrl,
                        size: 34,
                        radius: 10,
                      ),
                      title: Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(
                        user.id,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.labelSmall,
                      ),
                      trailing: stamp.isNotEmpty
                          ? Text(stamp, style: textTheme.labelSmall)
                          : null,
                      onTap: () {
                        Navigator.pop(sheet);
                        showMemberProfileSheet(
                          context: context,
                          room: room,
                          member: user,
                        );
                      },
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

/// Element X–style Reaction details sheet showing who reacted with each emoji,
/// with one-tap removal for the current user's own reactions.
Future<void> showReactionDetailsSheet({
  required BuildContext context,
  required Room room,
  required List<ReactionSummary> summaries,
  String? initialKey,
  required Future<void> Function(String key) onToggleReaction,
}) {
  return showAdaptiveSheet<void>(
    context: context,
    desktopMaxWidth: 420,
    showDragHandle: true,
    builder: (sheet) => _ReactionDetailsSheet(
      room: room,
      summaries: summaries,
      initialKey: initialKey,
      onToggleReaction: (key) async {
        Navigator.pop(sheet);
        await onToggleReaction(key);
      },
    ),
  );
}

class _ReactionDetailsSheet extends StatefulWidget {
  const _ReactionDetailsSheet({
    required this.room,
    required this.summaries,
    required this.initialKey,
    required this.onToggleReaction,
  });

  final Room room;
  final List<ReactionSummary> summaries;
  final String? initialKey;
  final Future<void> Function(String key) onToggleReaction;

  @override
  State<_ReactionDetailsSheet> createState() => _ReactionDetailsSheetState();
}

class _ReactionDetailsSheetState extends State<_ReactionDetailsSheet> {
  late String _selectedKey;

  @override
  void initState() {
    super.initState();
    _selectedKey =
        widget.initialKey ??
        (widget.summaries.isNotEmpty ? widget.summaries.first.key : '');
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.det;
    final textTheme = Theme.of(context).textTheme;
    final locale = Localizations.localeOf(context).toString();
    final myUserId = widget.room.client.userID;
    final active = widget.summaries.firstWhere(
      (s) => s.key == _selectedKey,
      orElse: () => widget.summaries.first,
    );

    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.65,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(
                18,
                isDesktopUi(context) ? 16 : 2,
                18,
                10,
              ),
              child: Text(
                context.l10n.reactionDetails,
                style: textTheme.titleMedium,
              ),
            ),
            SizedBox(
              height: 38,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                itemCount: widget.summaries.length,
                separatorBuilder: (_, _) => const SizedBox(width: 8),
                itemBuilder: (context, index) {
                  final summary = widget.summaries[index];
                  final selected = summary.key == active.key;
                  return Material(
                    color: selected
                        ? palette.accent.withValues(alpha: 0.16)
                        : palette.surfaceHigh,
                    borderRadius: BorderRadius.circular(18),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: () => setState(() => _selectedKey = summary.key),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(
                            color: selected
                                ? palette.accent.withValues(alpha: 0.55)
                                : palette.line,
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              summary.key,
                              style: DetTheme.emojiTextStyle(16, height: 1.15),
                            ),
                            const SizedBox(width: 5),
                            Text(
                              '${summary.count}',
                              style: textTheme.labelSmall?.copyWith(
                                fontWeight: FontWeight.w600,
                                color: selected ? palette.accent : palette.text,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
            const SizedBox(height: 10),
            Divider(height: 1, color: palette.line),
            Flexible(
              child: ListView.builder(
                shrinkWrap: true,
                padding: const EdgeInsets.symmetric(vertical: 6),
                itemCount: active.senders.length,
                itemBuilder: (context, index) {
                  final entry = active.senders[index];
                  final user = widget.room.unsafeGetUserFromMemoryOrFallback(
                    UserId(entry.senderId),
                  );
                  final name = user.calcDisplayname();
                  final isMine = myUserId != null && entry.senderId == myUserId;
                  final stamp = entry.time != null
                      ? formatStamp(entry.time!, locale)
                      : '';
                  return ListTile(
                    leading: UserAvatar(
                      client: widget.room.client,
                      userId: entry.senderId,
                      displayName: name,
                      avatarUrl: user.avatarUrl,
                      size: 34,
                      radius: 10,
                    ),
                    title: Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(
                      isMine
                          ? context.l10n.tapToRemoveReaction
                          : entry.senderId,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.labelSmall?.copyWith(
                        color: isMine ? palette.accent : palette.textDim,
                      ),
                    ),
                    trailing: stamp.isNotEmpty
                        ? Text(stamp, style: textTheme.labelSmall)
                        : null,
                    onTap: () {
                      if (isMine) {
                        widget.onToggleReaction(active.key);
                      } else {
                        Navigator.pop(context);
                        showMemberProfileSheet(
                          context: context,
                          room: widget.room,
                          member: user,
                        );
                      }
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
