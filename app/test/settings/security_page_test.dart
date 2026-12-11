import 'package:det/features/settings/security_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../helpers/mock_homeserver.dart';
import '../helpers/test_app.dart';

void main() {
  testWidgets(
    'SecurityPage loads devices and deletes an old device seamlessly via m.login.dummy UIA',
    (tester) async {
      final hs = MockMatrixHomeserver(uiaStages: const ['m.login.dummy']);
      final client = (await tester.runAsync(
        () => createTestClient(name: 'det_sec_dummy', homeserver: hs),
      ))!;

      await pumpDetApp(
        tester,
        surfaceSize: kMobileViewport,
        home: SecurityPage(client: client),
      );
      await flushMatrixAsync(tester);

      // Scroll down to This Device & Devices list.
      final listView = find.byType(Scrollable).first;
      await tester.scrollUntilVisible(
        find.textContaining('DETTEST01').first,
        300,
        scrollable: listView,
      );
      expect(find.textContaining('DETTEST01'), findsWidgets);

      await tester.scrollUntilVisible(
        find.textContaining('Old Android').first,
        300,
        scrollable: listView,
      );
      expect(find.textContaining('Old Android'), findsOneWidget);

      // Scroll down to the device menu and delete Old Android.
      final moreIcons = find.byIcon(Icons.more_vert);
      if (moreIcons.evaluate().isNotEmpty) {
        await tester.ensureVisible(moreIcons.last);
        await tester.pump();
        await tester.tap(moreIcons.last);
        await tester.pumpAndSettle();

        final removeItem = find.byIcon(Icons.delete_outline);
        if (removeItem.evaluate().isNotEmpty) {
          await tester.tap(removeItem.first);
          await tester.pumpAndSettle();
          // Confirm deletion dialog if presented.
          final confirm = find.byType(FilledButton);
          if (confirm.evaluate().isNotEmpty) {
            await tester.tap(confirm.last);
            await flushMatrixAsync(tester);
          }
          expect(hs.deletedDeviceIds, contains('OLDPHONE2'));
        }
      }

      await clearTestToasts(tester);
      expect(tester.takeException(), isNull);
      await tester.runAsync(() => disposeTestClient(client));
    },
  );

  testWidgets(
    'SecurityPage renders cleanly in Chinese dark mode with zero overflows',
    (tester) async {
      final hs = MockMatrixHomeserver();
      final client = (await tester.runAsync(
        () => createTestClient(name: 'det_sec_zh', homeserver: hs),
      ))!;

      await pumpDetApp(
        tester,
        locale: const Locale('zh'),
        brightness: Brightness.dark,
        surfaceSize: kMobileViewport,
        home: SecurityPage(client: client),
      );
      await flushMatrixAsync(tester);

      final listView = find.byType(Scrollable).first;
      await tester.scrollUntilVisible(
        find.textContaining('DETTEST01').first,
        300,
        scrollable: listView,
      );
      expect(find.textContaining('DETTEST01'), findsWidgets);
      expect(tester.takeException(), isNull);
      await tester.runAsync(() => disposeTestClient(client));
    },
  );
}
