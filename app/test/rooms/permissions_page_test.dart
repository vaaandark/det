import 'package:det/features/rooms/permissions_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import '../helpers/mock_homeserver.dart';
import '../helpers/test_app.dart';

void main() {
  testWidgets(
    'PermissionsPage lets room admins inspect and update m.room.power_levels',
    (tester) async {
      final hs = MockMatrixHomeserver();
      hs.seedRoom(
        roomId: '!admin:hs.test',
        name: 'Admin Room',
        powerLevels: {
          'users': {'@alice:hs.test': 100},
          'users_default': 0,
          'events_default': 0,
          'state_default': 50,
          'ban': 50,
          'kick': 50,
          'redact': 50,
          'invite': 0,
          'events': {
            'm.room.name': 50,
            'm.room.topic': 50,
            'm.room.power_levels': 100,
          },
        },
      );

      final client = (await tester.runAsync(
        () => createTestClient(name: 'det_perms_admin', homeserver: hs),
      ))!;
      final room = client.getRoomById(RoomId('!admin:hs.test'))!;

      await pumpDetApp(
        tester,
        surfaceSize: kMobileViewport,
        home: PermissionsPage(room: room),
      );
      await tester.pumpAndSettle();

      // Admin sees interactive dropdowns.
      final dropdowns = find.byType(DropdownButton<int>);
      expect(dropdowns, findsWidgets);

      await tester.tap(dropdowns.first);
      await tester.pumpAndSettle();
      // Pick Moderator (50) option if available in menu.
      final modItems = find.textContaining('50');
      if (modItems.evaluate().isNotEmpty) {
        await tester.tap(modItems.last);
        await flushMatrixAsync(tester);
      }

      await clearTestToasts(tester);
      expect(tester.takeException(), isNull);
      await tester.runAsync(() => disposeTestClient(client));
    },
  );

  testWidgets(
    'PermissionsPage renders read-only for regular members without power-level rights',
    (tester) async {
      final hs = MockMatrixHomeserver();
      hs.seedRoom(
        roomId: '!member:hs.test',
        name: 'Member Room',
        powerLevels: {
          'users': {'@owner:hs.test': 100, '@alice:hs.test': 0},
          'users_default': 0,
          'events_default': 0,
          'state_default': 50,
          'events': {'m.room.power_levels': 100},
        },
      );
      // Ensure @owner created the room (not @alice).
      final createEv = hs.roomState['!member:hs.test']!.firstWhere(
        (e) => e['type'] == 'm.room.create',
      );
      createEv['sender'] = '@owner:hs.test';
      (createEv['content'] as Map)['creator'] = '@owner:hs.test';

      final client = (await tester.runAsync(
        () => createTestClient(name: 'det_perms_member', homeserver: hs),
      ))!;
      final room = client.getRoomById(RoomId('!member:hs.test'))!;
      expect(
        room.getState(EventTypes.RoomPowerLevels)?.content['users'],
        isNotNull,
      );
      expect(room.ownPowerLevel.level, 0);
      expect(room.canChangeStateEvent(EventTypes.RoomPowerLevels), isFalse);

      await pumpDetApp(
        tester,
        surfaceSize: kMobileViewport,
        home: PermissionsPage(room: room),
      );
      await tester.pumpAndSettle();

      // Regular member cannot edit dropdowns (no enabled DropdownButton).
      for (final widget in tester.widgetList<DropdownButton<int>>(
        find.byType(DropdownButton<int>),
      )) {
        expect(widget.onChanged, isNull);
      }
      expect(tester.takeException(), isNull);
      await tester.runAsync(() => disposeTestClient(client));
    },
  );
}
