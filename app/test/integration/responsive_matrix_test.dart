import 'package:det/core/accounts.dart';
import 'package:det/core/settings.dart';
import 'package:det/features/chat/chat_page.dart';
import 'package:det/features/rooms/explore_page.dart';
import 'package:det/features/rooms/room_info_page.dart';
import 'package:det/features/rooms/room_list_page.dart';
import 'package:det/features/rooms/room_media_page.dart';
import 'package:det/features/rooms/space_lobby_page.dart';
import 'package:det/features/search/search_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/mock_homeserver.dart';
import '../helpers/test_app.dart';

void main() {
  testWidgets(
    'Responsive layout matrix: major screens render with 0 overflows across Mobile & Desktop x Light/Dark x EN/ZH',
    (tester) async {
      final hs = MockMatrixHomeserver();
      hs.seedRoom(
        roomId: '!main:hs.test',
        name: 'General Discussion Room With A Long Name',
        topic: 'Testing narrow mobile and wide desktop responsive breakpoints',
        messages: [
          {
            'type': 'm.room.message',
            'event_id': r'$msg_1',
            'room_id': '!main:hs.test',
            'sender': '@bob:hs.test',
            'origin_server_ts': 1700000001000,
            'content': {
              'msgtype': 'm.text',
              'body': 'Hello **world**! Check https://matrix.org/docs/',
            },
          },
        ],
      );
      hs.seedRoom(
        roomId: '!space:hs.test',
        name: 'Workspace Space',
        isSpace: true,
        spaceChildren: const ['!main:hs.test'],
      );

      final client = (await tester.runAsync(() async {
        SharedPreferences.setMockInitialValues({});
        return createTestClient(name: 'det_resp_matrix', homeserver: hs);
      }))!;
      final settings = (await tester.runAsync(AppSettings.load))!;
      final room = client.getRoomById(RoomId('!main:hs.test'))!;

      final configs = <({Size size, Brightness brightness, Locale locale})>[
        (
          size: kMobileViewport,
          brightness: Brightness.light,
          locale: const Locale('en'),
        ),
        (
          size: kDesktopViewport,
          brightness: Brightness.dark,
          locale: const Locale('zh'),
        ),
      ];

      for (final cfg in configs) {
        final pages = <({String label, Widget widget})>[
          (
            label: 'RoomListPage',
            widget: RoomListPage(
              client: client,
              settings: settings,
              accounts: [
                Account(
                  id: 'default',
                  userId: hs.userId,
                  homeserver: hs.homeserverUri,
                ),
              ],
              activeAccountId: 'default',
              onSwitchAccount: (_) {},
              onAddAccount: () {},
            ),
          ),
          (label: 'ChatPage', widget: ChatPage(room: room)),
          (label: 'RoomInfoPage', widget: RoomInfoPage(room: room)),
          (label: 'RoomMediaPage', widget: RoomMediaPage(room: room)),
          (label: 'SearchPage', widget: SearchPage(client: client, room: room)),
          (
            label: 'ExploreRoomsPage',
            widget: ExploreRoomsPage(client: client, onOpenRoom: (_) {}),
          ),
          (
            label: 'SpaceLobbyPage',
            widget: SpaceLobbyPage(
              client: client,
              spaceId: '!space:hs.test',
              initialName: 'Workspace Space',
            ),
          ),
        ];

        for (final entry in pages) {
          await pumpDetApp(
            tester,
            settings: settings,
            surfaceSize: cfg.size,
            brightness: cfg.brightness,
            locale: cfg.locale,
            home: entry.widget,
          );
          await flushMatrixAsync(tester, rounds: 2);
          final ex = tester.takeException();
          expect(
            ex,
            isNull,
            reason:
                '${entry.label} failed at ${cfg.size} ${cfg.brightness} ${cfg.locale}: $ex',
          );
        }
      }

      // Mount an empty widget to cleanly run all page dispose() methods before
      // disposing the Matrix client.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await clearTestToasts(tester);
      await tester.runAsync(() => disposeTestClient(client));
    },
  );
}
