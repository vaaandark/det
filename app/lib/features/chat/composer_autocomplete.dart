import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import '../../ui/format.dart';
import '../../ui/room_avatar.dart';
import '../../ui/theme.dart';
import 'emoji_data.dart';
import 'image_packs.dart';
import 'slash_commands.dart';

enum AutocompleteTriggerKind { command, mention, room, emoji }

class AutocompleteTrigger {
  const AutocompleteTrigger({
    required this.kind,
    required this.start,
    required this.end,
    required this.query,
  });

  final AutocompleteTriggerKind kind;
  final int start;
  final int end;
  final String query;
}

class AutocompleteItem {
  const AutocompleteItem({
    required this.label,
    required this.insertText,
    this.subtitle,
    this.leading,
  });

  final String label;
  final String insertText;
  final String? subtitle;
  final Widget? leading;
}

/// Detects an active `/command`, `@mention`, `#room`, or `:emoji` token at
/// [cursor] inside [text].
AutocompleteTrigger? detectAutocompleteTrigger(String text, int cursor) {
  if (cursor <= 0 || cursor > text.length) return null;
  final before = text.substring(0, cursor);

  // Slash command only at the very start of the message with no spaces yet.
  if (before.startsWith('/') &&
      !before.startsWith('//') &&
      !before.contains(RegExp(r'\s'))) {
    return AutocompleteTrigger(
      kind: AutocompleteTriggerKind.command,
      start: 0,
      end: cursor,
      query: before.substring(1).toLowerCase(),
    );
  }

  // Find the start of the current trigger token. In addition to whitespace,
  // allow `@mention`, `#room`, or `:emoji` directly after CJK characters or
  // punctuation (e.g. `你好@alice`), while still ignoring email addresses like
  // `alice@example.org` where an ASCII identifier precedes `@`.
  var tokenStart = cursor - 1;
  while (tokenStart > 0 && !RegExp(r'\s').hasMatch(before[tokenStart - 1])) {
    final ch = before[tokenStart];
    if ((ch == '@' || ch == '#' || ch == ':') &&
        !RegExp(r'[A-Za-z0-9._+-]').hasMatch(before[tokenStart - 1])) {
      break;
    }
    tokenStart--;
  }
  final token = before.substring(tokenStart, cursor);
  if (token.isEmpty) return null;

  final prefix = token[0];
  final query = token.substring(1);
  return switch (prefix) {
    '@' => AutocompleteTrigger(
      kind: AutocompleteTriggerKind.mention,
      start: tokenStart,
      end: cursor,
      query: query.toLowerCase(),
    ),
    '#' => AutocompleteTrigger(
      kind: AutocompleteTriggerKind.room,
      start: tokenStart,
      end: cursor,
      query: query.toLowerCase(),
    ),
    ':' when query.isNotEmpty && !query.contains(':') => AutocompleteTrigger(
      kind: AutocompleteTriggerKind.emoji,
      start: tokenStart,
      end: cursor,
      query: query.toLowerCase(),
    ),
    _ => null,
  };
}

/// Replaces the triggered token range with [insertText] and moves the cursor
/// right after it.
TextEditingValue applyAutocomplete(
  TextEditingValue value,
  AutocompleteTrigger trigger,
  String insertText,
) {
  final start = trigger.start.clamp(0, value.text.length);
  final end = trigger.end.clamp(start, value.text.length);
  final next = value.text.replaceRange(start, end, insertText);
  return TextEditingValue(
    text: next,
    selection: TextSelection.collapsed(offset: start + insertText.length),
  );
}

/// Computes up to 8 matching autocomplete suggestions for [trigger].
List<AutocompleteItem> buildAutocompleteItems({
  required AutocompleteTrigger trigger,
  required Room room,
  required ImagePacks packs,
  required EmojiCatalog? catalog,
  required DetPalette palette,
}) {
  final q = trigger.query;
  switch (trigger.kind) {
    case AutocompleteTriggerKind.command:
      return [
        for (final spec in kSlashCommands)
          if (q.isEmpty || spec.name.startsWith(q) || spec.name.contains(q))
            AutocompleteItem(
              label: spec.usage,
              subtitle: spec.summary,
              insertText: spec.name == 'leave' ? '/leave' : '/${spec.name} ',
              leading: Icon(Icons.terminal, size: 17, color: palette.accent),
            ),
      ].take(8).toList();

    case AutocompleteTriggerKind.mention:
      final items = <AutocompleteItem>[];
      if (q.isEmpty || 'room'.startsWith(q)) {
        items.add(
          AutocompleteItem(
            label: '@room',
            subtitle: 'Notify everyone in this room',
            insertText: '@room ',
            leading: Icon(
              Icons.campaign_outlined,
              size: 18,
              color: palette.accent,
            ),
          ),
        );
      }
      final participants = room.getParticipants()
        ..sort(
          (a, b) => a.calcDisplayname().toLowerCase().compareTo(
            b.calcDisplayname().toLowerCase(),
          ),
        );
      for (final member in participants) {
        if (member.id == room.client.userID) continue;
        final name = member.calcDisplayname();
        if (q.isNotEmpty &&
            !name.toLowerCase().contains(q) &&
            !member.id.toLowerCase().contains(q)) {
          continue;
        }
        items.add(
          AutocompleteItem(
            label: name,
            subtitle: member.id,
            insertText: '${member.id} ',
            leading: UserAvatar(
              client: room.client,
              userId: member.id,
              displayName: name,
              avatarUrl: member.avatarUrl,
              size: 26,
              radius: 8,
            ),
          ),
        );
        if (items.length >= 8) break;
      }
      return items;

    case AutocompleteTriggerKind.room:
      final items = <AutocompleteItem>[];
      for (final candidate in room.client.rooms) {
        if (candidate.isSpace || !candidate.canonicalAlias.isValid) continue;
        final alias = candidate.canonicalAlias.toString();
        final name = roomName(candidate);
        if (q.isNotEmpty &&
            !alias.toLowerCase().contains(q) &&
            !name.toLowerCase().contains(q)) {
          continue;
        }
        items.add(
          AutocompleteItem(
            label: name,
            subtitle: alias,
            insertText: '$alias ',
            leading: RoomAvatar(room: candidate, size: 26, radius: 8),
          ),
        );
        if (items.length >= 8) break;
      }
      return items;

    case AutocompleteTriggerKind.emoji:
      final items = <AutocompleteItem>[];
      for (final emote in packs.emoticons) {
        if (!emote.shortcode.toLowerCase().contains(q)) continue;
        items.add(
          AutocompleteItem(
            label: ':${emote.shortcode}:',
            insertText: ':${emote.shortcode}: ',
            leading: CustomEmojiImage(emoji: emote, size: 22),
          ),
        );
        if (items.length >= 8) return items;
      }
      if (catalog != null) {
        for (final entry in catalog.search(q).take(8 - items.length)) {
          items.add(
            AutocompleteItem(
              label: ':${entry.label}:',
              subtitle: entry.zhLabel.isNotEmpty ? entry.zhLabel : null,
              insertText: '${entry.emoji} ',
              leading: Text(entry.emoji, style: const TextStyle(fontSize: 19)),
            ),
          );
        }
      }
      return items;
  }
}

/// Inline suggestion popup anchored directly above the composer input.
class ComposerAutocompleteBar extends StatelessWidget {
  const ComposerAutocompleteBar({
    super.key,
    required this.items,
    required this.selectedIndex,
    required this.onSelect,
    required this.onHover,
  });

  final List<AutocompleteItem> items;
  final int selectedIndex;
  final ValueChanged<AutocompleteItem> onSelect;
  final ValueChanged<int> onHover;

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) return const SizedBox.shrink();
    final palette = context.det;
    final textTheme = Theme.of(context).textTheme;

    return Material(
      elevation: 8,
      shadowColor: Colors.black.withValues(alpha: 0.2),
      color: palette.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: palette.line),
      ),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 248),
        child: ListView.builder(
          shrinkWrap: true,
          padding: const EdgeInsets.all(4),
          itemCount: items.length,
          itemBuilder: (context, index) {
            final item = items[index];
            final selected = index == selectedIndex;
            return Material(
              color: selected ? palette.selected : Colors.transparent,
              borderRadius: BorderRadius.circular(10),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: () {
                  HapticFeedback.selectionClick();
                  onSelect(item);
                },
                onHover: (hovering) {
                  if (hovering) onHover(index);
                },
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  child: Row(
                    children: [
                      if (item.leading != null) ...[
                        SizedBox(
                          width: 26,
                          child: Center(child: item.leading!),
                        ),
                        const SizedBox(width: 8),
                      ],
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              item.label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: textTheme.bodySmall?.copyWith(
                                color: selected ? palette.accent : palette.text,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            if (item.subtitle != null &&
                                item.subtitle!.isNotEmpty)
                              Text(
                                item.subtitle!,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: textTheme.labelSmall?.copyWith(
                                  fontSize: 11,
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
        ),
      ),
    );
  }
}
