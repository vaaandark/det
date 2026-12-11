import 'dart:convert';

import 'package:flutter/services.dart';

/// Emoji catalog derived from emojibase-data (Unicode CLDR annotations),
/// merged with Chinese labels and keywords so search works in both languages.
class EmojiEntry {
  EmojiEntry({
    required this.emoji,
    required this.label,
    required this.zhLabel,
    required this.keywords,
  }) : labelLower = label.toLowerCase(),
       keywordsLower = keywords.toLowerCase();

  final String emoji;
  final String label;
  final String zhLabel;
  final String keywords;
  final String labelLower;
  final String keywordsLower;

  bool matches(String query) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return true;
    return emoji == q ||
        labelLower.contains(q) ||
        zhLabel.contains(q) ||
        keywordsLower.contains(q);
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

  Iterable<EmojiEntry> search(String query) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) {
      return groups.expand((g) => g.emojis);
    }
    final scored = <(int, int, EmojiEntry)>[];
    var order = 0;
    for (final group in groups) {
      for (final entry in group.emojis) {
        final score = _matchScore(entry, q);
        if (score != null) {
          scored.add((score, order, entry));
        }
        order++;
      }
    }
    scored.sort((a, b) {
      final byScore = a.$1.compareTo(b.$1);
      return byScore != 0 ? byScore : a.$2.compareTo(b.$2);
    });
    return scored.map((item) => item.$3);
  }

  /// Zero-allocation check for whether any space-delimited word in [haystack]
  /// begins with [q] (equivalent to `haystack.split(' ').any((w) => w.startsWith(q))`).
  static bool _hasWordPrefix(String haystack, String q) {
    if (haystack.startsWith(q)) return true;
    final spaceIdx = haystack.indexOf(' ');
    if (spaceIdx < 0) return false;
    var pos = spaceIdx;
    final qLen = q.length;
    final hLen = haystack.length;
    while (pos >= 0) {
      final start = pos + 1;
      if (start + qLen <= hLen && haystack.startsWith(q, start)) {
        return true;
      }
      pos = haystack.indexOf(' ', start);
    }
    return false;
  }

  static int? _matchScore(EmojiEntry entry, String q) {
    if (entry.emoji == q) return 0;
    final label = entry.labelLower;
    if (label == q || entry.zhLabel == q) return 1;
    if (label.startsWith(q) || entry.zhLabel.startsWith(q)) return 2;
    if (_hasWordPrefix(label, q)) return 3;
    if (label.contains(q) || entry.zhLabel.contains(q)) return 4;
    final kw = entry.keywordsLower;
    if (_hasWordPrefix(kw, q)) return 5;
    if (kw.contains(q)) return 6;
    return null;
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
