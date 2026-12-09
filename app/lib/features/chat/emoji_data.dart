import 'dart:convert';

import 'package:flutter/services.dart';

/// Emoji catalog derived from emojibase-data (Unicode CLDR annotations),
/// merged with Chinese labels and keywords so search works in both languages.
class EmojiEntry {
  const EmojiEntry({
    required this.emoji,
    required this.label,
    required this.zhLabel,
    required this.keywords,
  });

  final String emoji;
  final String label;
  final String zhLabel;
  final String keywords;

  bool matches(String query) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return true;
    return emoji == q ||
        label.toLowerCase().contains(q) ||
        zhLabel.contains(q) ||
        keywords.toLowerCase().contains(q);
  }
}

class EmojiGroup {
  const EmojiGroup({required this.id, required this.emojis});

  final String id;
  final List<EmojiEntry> emojis;
}

class EmojiCatalog {
  const EmojiCatalog({required this.groups});

  final List<EmojiGroup> groups;

  List<EmojiEntry> forCategory(String id) {
    for (final group in groups) {
      if (group.id == id) return group.emojis;
    }
    return groups.isEmpty ? const [] : groups.first.emojis;
  }

  Iterable<EmojiEntry> search(String query) sync* {
    for (final group in groups) {
      for (final entry in group.emojis) {
        if (entry.matches(query)) yield entry;
      }
    }
  }

  static EmojiCatalog? _cache;

  static Future<EmojiCatalog> load() async {
    final cached = _cache;
    if (cached != null) return cached;
    final raw = await rootBundle.loadString('assets/emoji/emoji.json');
    final data = jsonDecode(raw) as Map<String, dynamic>;
    final groups = <EmojiGroup>[];
    for (final group in (data['groups'] as List)) {
      final map = group as Map<String, dynamic>;
      groups.add(
        EmojiGroup(
          id: map['id'] as String,
          emojis: [
            for (final emoji in (map['emojis'] as List))
              EmojiEntry(
                emoji: (emoji as Map)['e'] as String,
                label: emoji['l'] as String,
                zhLabel: emoji['z'] as String,
                keywords: emoji['t'] as String,
              ),
          ],
        ),
      );
    }
    final catalog = EmojiCatalog(groups: groups);
    _cache = catalog;
    return catalog;
  }
}
