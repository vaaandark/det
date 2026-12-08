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
}
