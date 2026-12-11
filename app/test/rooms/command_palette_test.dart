import 'package:det/features/rooms/command_palette.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../helpers/mock_homeserver.dart';
import '../helpers/test_app.dart';

void main() {
  testWidgets(
    'showCommandPalette filters rooms and selects a room via tap and keyboard',
    (tester) async {
      final hs = MockMatrixHomeserver();
      hs.seedRoom(roomId: '!alpha:hs.test', name: 'Alpha Design');
      hs.seedRoom(roomId: '!beta:hs.test', name: 'Beta Releases');
      hs.seedRoom(roomId: '!gamma:hs.test', name: 'Gamma Ops');

      final client = (await tester.runAsync(
        () => createTestClient(name: 'det_cmd_palette', homeserver: hs),
      ))!;

      CommandPaletteResult? picked;
      await pumpDetApp(
        tester,
        surfaceSize: kDesktopViewport,
        home: Scaffold(
          body: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () async {
                picked = await showCommandPalette(
                  context: context,
                  client: client,
                  rooms: client.rooms,
                );
              },
              child: const Text('Palette'),
            ),
          ),
        ),
      );

      // 1. Filter and tap selection
      await tester.tap(find.text('Palette'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Beta');
      await tester.pumpAndSettle();

      expect(find.text('Beta Releases'), findsOneWidget);
      expect(find.text('Alpha Design'), findsNothing);

      await tester.tap(find.text('Beta Releases'));
      await tester.pumpAndSettle();

      expect(picked, isA<CommandPaletteRoomResult>());
      expect((picked as CommandPaletteRoomResult).room.id, '!beta:hs.test');

      // 2. Keyboard navigation (ArrowDown + Enter)
      picked = null;
      await tester.tap(find.text('Palette'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Gamma');
      await tester.pumpAndSettle();
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();

      expect(picked, isA<CommandPaletteRoomResult>());
      expect((picked as CommandPaletteRoomResult).room.id, '!gamma:hs.test');
      expect(tester.takeException(), isNull);

      await tester.runAsync(() => disposeTestClient(client));
    },
  );
}
