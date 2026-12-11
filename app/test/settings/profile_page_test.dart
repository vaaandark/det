import 'package:det/features/settings/profile_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../helpers/mock_homeserver.dart';
import '../helpers/test_app.dart';

void main() {
  testWidgets(
    'ProfilePage displays current profile and updates display name on homeserver',
    (tester) async {
      final hs = MockMatrixHomeserver(displayName: 'Alice Initial');
      final client = (await tester.runAsync(
        () => createTestClient(name: 'det_profile_page', homeserver: hs),
      ))!;

      await pumpDetApp(
        tester,
        surfaceSize: kMobileViewport,
        home: ProfilePage(client: client),
      );
      await flushMatrixAsync(tester);

      expect(find.textContaining('@alice:hs.test'), findsWidgets);
      expect(find.text('Alice Initial'), findsWidgets);

      // Tap Display name row to open edit dialog, enter new name, and save.
      await tester.tap(find.text('Display name'));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField).first, 'Alice Updated');
      await tester.pump();
      await tester.tap(find.byType(FilledButton).last);
      await flushMatrixAsync(tester);
      expect(hs.displayName, 'Alice Updated');

      await clearTestToasts(tester);
      // Let disposeControllerLater(controller) 1s timer finish cleanly.
      await tester.pump(const Duration(seconds: 2));
      expect(tester.takeException(), isNull);
      await tester.runAsync(() => disposeTestClient(client));
    },
  );
}
