import 'package:det/features/chat/emoji_data.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('emoji catalog loads all groups and search matches tags', () async {
    final catalog = await EmojiCatalog.load();
    expect(catalog.groups.length, 9);
    final smileys = catalog.groups.firstWhere((g) => g.id == 'smileys');
    expect(smileys.emojis.length, greaterThan(100));
    expect(smileys.emojis.first.emoji, '😀');
    expect(
      catalog.groups
          .expand((g) => g.emojis)
          .where((e) => e.matches('cat'))
          .any((e) => e.emoji == '🐱'),
      isTrue,
    );
    expect(
      catalog.groups.expand((g) => g.emojis).any((e) => e.emoji == '\u{1FAEB}'),
      isFalse,
    );
    expect(
      catalog.groups
          .expand((g) => g.emojis)
          .any((e) => e.emoji == '🙂‍↔️' || e.emoji == '🙂‍↕️'),
      isFalse,
    );
    final smMatches = catalog.search('sm').take(5).toList();
    expect(smMatches, isNotEmpty);
    expect(smMatches.first.label.toLowerCase().startsWith('sm'), isTrue);
  });
}
