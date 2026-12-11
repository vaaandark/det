import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../../ui/adaptive_overlay.dart';
import '../../ui/theme.dart';
import 'emoji_data.dart';
import 'emoji_picker.dart';
import 'image_packs.dart';

const List<String> _kQuickReactions = [
  '👍',
  '❤️',
  '😂',
  '🎉',
  '👀',
  '🔥',
  '🤔',
  '😢',
  '🙏',
  '✅',
];

/// Builds the top 10 quick-reaction glyphs by placing the user's most recently
/// used emojis ahead of the curated defaults without duplicates.
List<String> mergeQuickReactions(List<String> recent) {
  final out = <String>[];
  final seen = <String>{};
  for (final glyph in [...recent, ..._kQuickReactions]) {
    if (glyph.isEmpty || !seen.add(glyph)) continue;
    out.add(glyph);
    if (out.length >= _kQuickReactions.length) break;
  }
  return out;
}

/// Opens a reaction picker sheet with quick-tap emojis, custom room/user
/// emotes, and searchable access to the full 1900+ Twemoji catalog.
Future<void> showReactionPicker({
  required BuildContext context,
  required ImagePacks packs,
  required ValueChanged<String> onSelect,
}) {
  return showAdaptiveSheet<void>(
    context: context,
    desktopMaxWidth: 400,
    builder: (sheet) => SafeArea(
      top: false,
      child: _ReactionPickerSheet(
        packs: packs,
        onSelect: (key) {
          Navigator.pop(sheet);
          onSelect(key);
        },
      ),
    ),
  );
}

class _ReactionPickerSheet extends StatefulWidget {
  const _ReactionPickerSheet({required this.packs, required this.onSelect});

  final ImagePacks packs;
  final ValueChanged<String> onSelect;

  @override
  State<_ReactionPickerSheet> createState() => _ReactionPickerSheetState();
}

class _ReactionPickerSheetState extends State<_ReactionPickerSheet> {
  final _search = TextEditingController();
  EmojiCatalog? _catalog;
  String _query = '';

  @override
  void initState() {
    super.initState();
    RecentEmojis.instance.ensureLoaded();
    RecentEmojis.instance.addListener(_onRecentChanged);
    EmojiCatalog.load().then((catalog) {
      if (mounted) setState(() => _catalog = catalog);
    });
  }

  @override
  void dispose() {
    RecentEmojis.instance.removeListener(_onRecentChanged);
    _search.dispose();
    super.dispose();
  }

  void _onRecentChanged() {
    if (mounted) setState(() {});
  }

  void _choose(String key, {bool recordRecent = true}) {
    HapticFeedback.selectionClick();
    if (recordRecent) {
      unawaited(RecentEmojis.instance.record(key));
    }
    widget.onSelect(key);
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.det;
    final textTheme = Theme.of(context).textTheme;
    final catalog = _catalog;
    final trimmed = _query.trim();
    final filteredEmojis = catalog == null
        ? const <EmojiEntry>[]
        : trimmed.isEmpty
        ? catalog.forCategory('smileys').take(64).toList()
        : catalog.search(trimmed).take(80).toList();
    final filteredCustom = trimmed.isEmpty
        ? widget.packs.emoticons
        : widget.packs.emoticons
              .where(
                (e) =>
                    e.shortcode.toLowerCase().contains(trimmed.toLowerCase()),
              )
              .toList();

    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.65,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(
              16,
              isDesktopUi(context) ? 14 : 0,
              16,
              10,
            ),
            child: TextField(
              controller: _search,
              onChanged: (value) => setState(() => _query = value),
              decoration: InputDecoration(
                isDense: true,
                hintText: context.l10n.emojiSearchHint,
                prefixIcon: const Icon(Icons.search, size: 19),
                suffixIcon: _query.isNotEmpty
                    ? IconButton(
                        tooltip: context.l10n.clearSearch,
                        onPressed: () {
                          _search.clear();
                          setState(() => _query = '');
                        },
                        icon: const Icon(Icons.close, size: 17),
                      )
                    : null,
              ),
            ),
          ),
          Flexible(
            child: SingleChildScrollView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (trimmed.isEmpty) ...[
                    GridView.count(
                      crossAxisCount: 5,
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      mainAxisSpacing: 6,
                      crossAxisSpacing: 6,
                      childAspectRatio: 1.25,
                      children: [
                        for (final emoji in mergeQuickReactions(
                          RecentEmojis.instance.emojis,
                        ))
                          _EmojiTile(
                            onTap: () => _choose(emoji),
                            child: Text(
                              emoji,
                              style: DetTheme.emojiTextStyle(22),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 14),
                  ],
                  if (filteredCustom.isNotEmpty) ...[
                    Text(
                      context.l10n.customEmojiTab,
                      style: textTheme.labelSmall,
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final emote in filteredCustom)
                          _EmojiTile(
                            onTap: () => _choose(
                              ':${emote.shortcode}:',
                              recordRecent: false,
                            ),
                            child: CustomEmojiImage(emoji: emote, size: 28),
                          ),
                      ],
                    ),
                    const SizedBox(height: 14),
                  ],
                  Text(context.l10n.allEmoji, style: textTheme.labelSmall),
                  const SizedBox(height: 6),
                  if (catalog == null)
                    Padding(
                      padding: const EdgeInsets.all(16),
                      child: Center(
                        child: SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: palette.accent,
                          ),
                        ),
                      ),
                    )
                  else
                    Wrap(
                      spacing: 4,
                      runSpacing: 4,
                      children: [
                        for (final entry in filteredEmojis)
                          _EmojiTile(
                            size: 42,
                            onTap: () => _choose(entry.emoji),
                            child: Text(
                              entry.emoji,
                              style: DetTheme.emojiTextStyle(21),
                            ),
                          ),
                      ],
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _EmojiTile extends StatelessWidget {
  const _EmojiTile({required this.onTap, required this.child, this.size = 46});

  final VoidCallback onTap;
  final Widget child;
  final double size;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(11),
      child: Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(11),
          color: context.det.surfaceHigh,
        ),
        child: child,
      ),
    );
  }
}
