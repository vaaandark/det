part of 'room_list_page.dart';

class _ThemeSwatchCard extends StatelessWidget {
  const _ThemeSwatchCard({
    required this.label,
    required this.preview,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final DetPalette preview;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.det;
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: selected ? palette.selected : palette.inkSoft,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected ? palette.accent : palette.line,
            width: selected ? 1.5 : 1,
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              height: 30,
              decoration: BoxDecoration(
                color: preview.ink,
                borderRadius: BorderRadius.circular(7),
                border: Border.all(color: preview.line),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: Row(
                children: [
                  Container(
                    width: 14,
                    height: 14,
                    decoration: BoxDecoration(
                      color: preview.accent,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 5),
                  Expanded(
                    child: Container(
                      height: 8,
                      decoration: BoxDecoration(
                        color: preview.bubbleOwn,
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 6),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.labelSmall
                  ?.copyWith(color: selected ? palette.accent : palette.text),
            ),
          ],
        ),
      ),
    );
  }
}

class _RailItem extends StatelessWidget {
  const _RailItem({
    required this.tooltip,
    required this.selected,
    required this.onTap,
    required this.child,
    this.hasUnread = false,
  });

  final String tooltip;
  final bool selected;
  final VoidCallback onTap;
  final Widget child;
  final bool hasUnread;

  @override
  Widget build(BuildContext context) {
    final palette = context.det;
    return Tooltip(
      message: tooltip,
      waitDuration: const Duration(milliseconds: 350),
      child: SizedBox(
        height: 46,
        child: Stack(
          alignment: Alignment.center,
          children: [
            Positioned(
              left: 0,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 150),
                width: 3,
                height: selected ? 24 : (hasUnread ? 8 : 0),
                decoration: BoxDecoration(
                  color: palette.accent,
                  borderRadius: const BorderRadius.horizontal(
                    right: Radius.circular(3),
                  ),
                ),
              ),
            ),
            InkWell(
              onTap: onTap,
              borderRadius: BorderRadius.circular(13),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 150),
                width: 44,
                height: 44,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: selected ? palette.selected : palette.surface,
                  borderRadius: BorderRadius.circular(selected ? 12 : 14),
                  border: Border.all(
                    color: selected
                        ? palette.accent.withValues(alpha: 0.6)
                        : palette.line,
                  ),
                ),
                child: child,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _RailIconButton extends StatelessWidget {
  const _RailIconButton({
    required this.tooltip,
    required this.icon,
    required this.onTap,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: IconButton(
        onPressed: onTap,
        icon: Icon(icon, size: 19),
        color: context.det.textDim,
        style: IconButton.styleFrom(
          minimumSize: const Size(40, 40),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(11),
          ),
        ),
      ),
    );
  }
}

class _SpacePill extends StatelessWidget {
  const _SpacePill({
    required this.label,
    required this.selected,
    required this.onTap,
    this.space,
    this.icon,
    this.compact = false,
    this.hasUnread = false,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final Room? space;
  final IconData? icon;
  final bool compact;
  final bool hasUnread;

  @override
  Widget build(BuildContext context) {
    final palette = context.det;
    final pill = InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        padding: EdgeInsets.symmetric(
          horizontal: compact ? 10 : 10,
          vertical: 6,
        ),
        decoration: BoxDecoration(
          color: selected ? palette.selected : palette.surface,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected
                ? palette.accent.withValues(alpha: 0.6)
                : palette.line,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (space != null)
              RoomAvatar(room: space!, size: 22, radius: 6)
            else if (icon != null)
              Icon(
                icon,
                size: 16,
                color: selected ? palette.accent : palette.textDim,
              ),
            if (!compact) ...[
              const SizedBox(width: 7),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 110),
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: selected ? palette.accent : palette.text,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  ),
                ),
              ),
              if (hasUnread && !selected) ...[
                const SizedBox(width: 6),
                Container(
                  width: 7,
                  height: 7,
                  decoration: BoxDecoration(
                    color: palette.accent,
                    shape: BoxShape.circle,
                  ),
                ),
              ],
            ],
          ],
        ),
      ),
    );
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: compact ? Tooltip(message: label, child: pill) : pill,
    );
  }
}

class _UnjoinedTile extends StatelessWidget {
  const _UnjoinedTile({required this.child, required this.onJoin});

  final ({String roomId, List<String> via}) child;
  final VoidCallback onJoin;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 8),
      leading: Container(
        width: 40,
        height: 40,
        decoration: BoxDecoration(
          color: context.det.surfaceHigh,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: context.det.line),
        ),
        child: Icon(Icons.link, size: 20, color: context.det.textDim),
      ),
      title: Text(
        child.roomId,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: Theme.of(context).textTheme.bodySmall,
      ),
      subtitle: Text(
        context.l10n.spaceUnjoined,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: Theme.of(context).textTheme.labelSmall,
      ),
      trailing: TextButton(
        onPressed: onJoin,
        child: Text(context.l10n.joinRoom),
      ),
      onTap: onJoin,
    );
  }
}

class _RoomTile extends StatelessWidget {
  const _RoomTile({
    required this.room,
    required this.selected,
    required this.onTap,
    required this.onShowMenu,
    this.onRemoveFromSpace,
  });

  final Room room;
  final bool selected;
  final VoidCallback onTap;
  final void Function(Offset? globalPosition) onShowMenu;
  final VoidCallback? onRemoveFromSpace;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final palette = context.det;
    final name = roomName(room);
    final invite = room.membership == Membership.invite;
    final unread = room.notificationCount;
    final highlight = room.highlightCount;
    final muted = room.pushRuleState == PushRuleState.dontNotify;
    final time = room.latestEventReceivedTime;
    final draft = invite
        ? null
        : RoomDrafts.instance.get(room.id, userId: room.client.userID);

    return Material(
      color: selected ? palette.selected : Colors.transparent,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: onTap,
        onLongPress: () {
          if (!isDesktopUi(context)) {
            HapticFeedback.selectionClick();
          }
          onShowMenu(null);
        },
        onSecondaryTapUp: (details) => onShowMenu(details.globalPosition),
        hoverColor: selected ? palette.selected : palette.hover,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: selected
                ? Border.all(color: palette.accent.withValues(alpha: 0.28))
                : null,
          ),
          child: Row(
            children: [
              invite
                  ? InitialAvatar(
                      id: room.id,
                      label: name,
                      size: 42,
                      radius: 12,
                      icon: Icons.mail_outline,
                    )
                  : RoomAvatar(room: room, size: 42, radius: 12),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        if (room.encrypted) ...[
                          Icon(
                            Icons.lock_outline,
                            size: 12.5,
                            color: selected ? palette.accent : palette.textDim,
                          ),
                          const SizedBox(width: 4),
                        ],
                        Expanded(
                          child: Text(
                            name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: textTheme.titleSmall?.copyWith(
                              fontWeight: unread > 0 || selected
                                  ? FontWeight.w600
                                  : FontWeight.w500,
                              color: selected ? palette.text : null,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          formatStamp(
                            time,
                            Localizations.localeOf(context).toString(),
                          ),
                          style: textTheme.labelSmall?.copyWith(
                            fontSize: 11,
                            color: unread > 0
                                ? palette.accent
                                : palette.textDim,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            draft != null
                                ? context.l10n.draftPrefix(
                                    draft.replaceAll('\n', ' ').trim(),
                                  )
                                : invite
                                ? context.l10n.invitePreview
                                : previewFor(room, context.l10n),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: textTheme.bodySmall?.copyWith(
                              color: draft != null
                                  ? palette.accent
                                  : unread > 0
                                  ? palette.text.withValues(alpha: 0.85)
                                  : palette.textDim,
                            ),
                          ),
                        ),
                        if (muted) ...[
                          const SizedBox(width: 5),
                          Icon(
                            Icons.notifications_off_outlined,
                            size: 13.5,
                            color: palette.textDim,
                          ),
                        ],
                        if (unread > 0) ...[
                          const SizedBox(width: 6),
                          _Badge(count: unread, highlight: highlight > 0),
                        ] else if (room.isUnread) ...[
                          const SizedBox(width: 6),
                          Container(
                            width: 7,
                            height: 7,
                            decoration: BoxDecoration(
                              color: palette.accent,
                              shape: BoxShape.circle,
                            ),
                          ),
                        ],
                        if (onRemoveFromSpace != null) ...[
                          const SizedBox(width: 2),
                          IconButton(
                            onPressed: onRemoveFromSpace,
                            tooltip: context.l10n.removeFromSpace,
                            icon: const Icon(
                              Icons.remove_circle_outline,
                              size: 15,
                            ),
                            color: palette.textDim,
                            padding: EdgeInsets.zero,
                            visualDensity: VisualDensity.compact,
                            constraints: const BoxConstraints(
                              minWidth: 22,
                              minHeight: 22,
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
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge({required this.count, this.highlight = false});

  final int count;
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    final palette = context.det;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: highlight ? palette.danger : palette.accent,
        borderRadius: BorderRadius.circular(9),
      ),
      child: Text(
        count > 99 ? '99+' : '$count',
        style: TextStyle(
          color: highlight ? Colors.white : palette.accentInk,
          fontSize: 11,
          fontWeight: FontWeight.w700,
          height: 1.3,
        ),
      ),
    );
  }
}

enum _RoomFilter { unread, favorites, people, rooms }

class _EmptyState extends StatelessWidget {
  const _EmptyState({
    required this.hasQuery,
    this.hasFilter = false,
    this.spaceSelected = false,
    this.onClearFilter,
  });

  final bool hasQuery;
  final bool hasFilter;
  final bool spaceSelected;
  final VoidCallback? onClearFilter;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          DetMark(size: 44, color: context.det.line),
          const SizedBox(height: 18),
          Text(
            hasQuery || hasFilter
                ? context.l10n.noMatchingRooms
                : spaceSelected
                ? context.l10n.spaceNoRooms
                : context.l10n.noRooms,
            style: textTheme.titleMedium,
          ),
          const SizedBox(height: 6),
          Text(
            hasQuery
                ? context.l10n.tryDifferentKeyword
                : hasFilter
                ? context.l10n.noRoomsInFilter
                : spaceSelected
                ? context.l10n.spaceNoRoomsHint
                : context.l10n.emptyRoomsHint,
            style: textTheme.bodySmall,
          ),
          if (onClearFilter != null) ...[
            const SizedBox(height: 12),
            OutlinedButton(
              onPressed: onClearFilter,
              child: Text(context.l10n.clearFilter),
            ),
          ],
        ],
      ),
    );
  }
}
