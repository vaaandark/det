import 'package:det/ui/markdown_text.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('spoiler is hidden until tapped', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Center(child: MarkdownText(text: 'before ||secret|| after')),
        ),
      ),
    );

    final spoiler = find.byType(SpoilerText);
    expect(spoiler, findsOneWidget);

    Text textWidget() => tester.widget<Text>(
      find.descendant(of: spoiler, matching: find.byType(Text)).first,
    );

    expect(textWidget().style?.color, Colors.transparent);
    await tester.tap(spoiler);
    await tester.pump(const Duration(milliseconds: 200));
    expect(textWidget().style?.color, isNot(Colors.transparent));
    expect(find.text('secret'), findsOneWidget);
  });

  testWidgets('inline and block LaTeX render with Math widgets', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              MarkdownText(text: r'Euler: $e^{i\pi}+1=0$'),
              MarkdownText(text: r'$$\frac{a}{b}$$'),
            ],
          ),
        ),
      ),
    );

    expect(find.byType(Math), findsNWidgets(2));
  });

  testWidgets('renders fenced code blocks, blockquotes, headings, and lists', (
    tester,
  ) async {
    const sample = '''
# Title
> quoted line
- bullet one
1. ordered one
```dart
final x = 42;
```
''';
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(child: MarkdownText(text: sample)),
        ),
      ),
    );

    expect(find.text('dart'), findsOneWidget);
    expect(find.text('final x = 42;'), findsOneWidget);
    expect(find.byIcon(Icons.copy), findsOneWidget);
    expect(find.text('•'), findsOneWidget);
    expect(find.text('1.'), findsOneWidget);
  });

  test(
    'countEmojiOnly and jumboEmojiFontSize handle complex emoji clusters',
    () {
      expect(countEmojiOnly('😗'), 1);
      expect(jumboEmojiFontSize('😗'), 54);
      expect(isFramelessJumboEmoji('😗'), isTrue);

      expect(countEmojiOnly('👨‍👩‍👧‍👦 👍🏽'), 2);
      expect(jumboEmojiFontSize('👨‍👩‍👧‍👦 👍🏽'), 44);

      expect(countEmojiOnly('🇨🇳🔥1️⃣'), 3);
      expect(jumboEmojiFontSize('🇨🇳🔥1️⃣'), 36);
      expect(isFramelessJumboEmoji('🇨🇳🔥1️⃣'), isTrue);

      expect(countEmojiOnly('😀😃😄😁'), 4);
      expect(jumboEmojiFontSize('😀😃😄😁'), 28);
      expect(isFramelessJumboEmoji('😀😃😄😁'), isFalse);

      expect(countEmojiOnly('hello 😗'), 0);
      expect(jumboEmojiFontSize('hello 😗'), isNull);
      expect(countEmojiOnly('12345'), 0);
      expect(countEmojiOnly('你好'), 0);
    },
  );

  testWidgets('MarkdownText renders single emoji at Telegram jumbo size', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: MarkdownText(text: '😗', style: TextStyle(fontSize: 14)),
        ),
      ),
    );

    final textWidget = tester.widget<Text>(find.byType(Text));
    expect(textWidget.style?.fontSize, 54);
  });
}
