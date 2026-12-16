import 'package:det/features/rooms/room_info_controller.dart';
import 'package:det/features/settings/security_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import '../helpers/mock_homeserver.dart';
import '../helpers/test_app.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('RoomInfoController', () {
    test('normalizeAlias handles localparts, domains, and leading #', () {
      expect(
        RoomInfoController.normalizeAlias('general', fallbackDomain: 'hs.test'),
        '#general:hs.test',
      );
      expect(
        RoomInfoController.normalizeAlias('#custom:other.org'),
        '#custom:other.org',
      );
      expect(
        RoomInfoController.normalizeAlias('team:other.org'),
        '#team:other.org',
      );
      expect(RoomInfoController.normalizeAlias('   '), '');
    });

    test('builds matrix.to links and toggles room settings cleanly', () async {
      final hs = MockMatrixHomeserver();
      hs.seedRoom(roomId: '!info_ctrl:hs.test', name: 'Info Ctrl');

      final client = await createTestClient(
        name: 'det_room_info_ctrl',
        homeserver: hs,
      );
      addTearDown(() => disposeTestClient(client));

      final room = client.getRoomById(RoomId('!info_ctrl:hs.test'))!;
      final controller = RoomInfoController(room);
      addTearDown(controller.dispose);

      var notifications = 0;
      controller.addListener(() => notifications++);

      final url = controller.buildMatrixToUrl();
      expect(url, contains('https://matrix.to/#/'));
      expect(url, contains('via=hs.test'));

      await controller.loadMeta();
      await controller.refreshMembers();
      await controller.setName('Renamed Room');
      await controller.setTopic('Updated topic');
      await controller.setPushRule(PushRuleState.dontNotify);
      expect(controller.busy, isFalse);
      expect(notifications, greaterThan(0));
    });
  });

  group('SecurityController', () {
    test('loads server devices, sorts current device first, and manages working state', () async {
      final hs = MockMatrixHomeserver();
      hs.seedRoom(roomId: '!sec_ctrl:hs.test', name: 'Sec Ctrl');
      final client = await createTestClient(
        name: 'det_security_ctrl',
        homeserver: hs,
      );
      addTearDown(() => disposeTestClient(client));

      final controller = SecurityController(client);
      addTearDown(controller.dispose);

      var notifications = 0;
      controller.addListener(() => notifications++);

      await controller.load();
      expect(controller.loading, isFalse);
      expect(controller.error, isNull);
      expect(notifications, greaterThan(0));

      final workResult = await controller.runWorking(() async {
        expect(controller.working, isTrue);
        return 42;
      });
      expect(workResult, 42);
      expect(controller.working, isFalse);

      final sorted = controller.sortedServerDevices();
      if (sorted.isNotEmpty && client.deviceID != null) {
        final hasOwn = sorted.any((d) => d.deviceId == client.deviceID);
        if (hasOwn) {
          expect(sorted.first.deviceId, client.deviceID);
        }
      }
    });
  });
}
