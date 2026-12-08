import 'package:det/ui/det_mark.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('DetMark renders inside a Material app', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: Center(child: DetMark(size: 48))),
      ),
    );

    expect(find.byType(DetMark), findsOneWidget);
  });
}
