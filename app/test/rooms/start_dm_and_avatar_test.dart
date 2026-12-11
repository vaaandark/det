import 'package:det/features/rooms/start_dm_dialog.dart';
import 'package:det/ui/room_avatar.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import '../helpers/mock_homeserver.dart';
import '../helpers/test_app.dart';

void main() {
  testWidgets('showStartDmDialog searches user directory and starts a new DM', (
    tester,
  ) async {
    final hs = MockMatrixHomeserver();
    final client = (await tester.runAsync(
      () => createTestClient(name: 'det_start_dm', homeserver: hs),
    ))!;

    String? dmRoomId;
    await pumpDetApp(
      tester,
      surfaceSize: kMobileViewport,
      home: Scaffold(
        body: Builder(
          builder: (context) => ElevatedButton(
            onPressed: () async {
              dmRoomId = await showStartDmDialog(
                context: context,
                client: client,
              );
            },
            child: const Text('New DM'),
          ),
        ),
      ),
    );

    await tester.tap(find.text('New DM'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'Bob');
    await tester.pump(const Duration(milliseconds: 350));
    await flushMatrixAsync(tester);

    expect(find.text('Bob Builder'), findsOneWidget);
    await tester.tap(find.text('Bob Builder'));
    // First flush lets createRoom complete and enter waitForRoomInSync(6s);
    // then advance fake clock past 6s and flush syncOnce.
    await flushMatrixAsync(tester);
    await tester.pump(const Duration(seconds: 7));
    await flushMatrixAsync(tester);

    expect(dmRoomId, isNotNull);
    expect(dmRoomId, startsWith('!created_'));
    expect(tester.takeException(), isNull);

    await tester.runAsync(() => disposeTestClient(client));
  });

  testWidgets(
    'RoomAvatar, UserAvatar, and MatrixAvatar render initials cleanly across light & dark themes',
    (tester) async {
      final hs = MockMatrixHomeserver();
      hs.seedRoom(roomId: '!design:hs.test', name: 'Design Studio');
      hs.seedRoom(roomId: '!space1:hs.test', name: 'HQ Space', isSpace: true);

      final client = (await tester.runAsync(
        () => createTestClient(name: 'det_avatars', homeserver: hs),
      ))!;
      final room = client.getRoomById(RoomId('!design:hs.test'))!;
      final space = client.getRoomById(RoomId('!space1:hs.test'))!;

      for (final brightness in [Brightness.light, Brightness.dark]) {
        await pumpDetApp(
          tester,
          brightness: brightness,
          surfaceSize: kMobileViewport,
          home: Scaffold(
            body: Row(
              children: [
                RoomAvatar(room: room, size: 42),
                RoomAvatar(room: space, size: 42),
                UserAvatar(
                  client: client,
                  userId: '@bob:hs.test',
                  displayName: 'Bob Builder',
                  size: 36,
                ),
                MatrixAvatar(
                  client: client,
                  id: '!seed:hs.test',
                  mxc: null,
                  label: 'Matrix Room',
                  size: 40,
                ),
              ],
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(RoomAvatar), findsNWidgets(2));
        expect(find.byType(UserAvatar), findsOneWidget);
        expect(find.byType(MatrixAvatar), findsNWidgets(4));
        expect(tester.takeException(), isNull);
      }

      await tester.runAsync(() => disposeTestClient(client));
    },
  );
}
