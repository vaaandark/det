import 'package:det/features/chat/chat_page.dart';
import 'package:det/features/search/search_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import '../helpers/mock_homeserver.dart';
import '../helpers/test_app.dart';

void main() {
  test('cleanSearchBody strips reply fallback and edit prefix', () {
    expect(cleanSearchBody(null), '');
    expect(cleanSearchBody(42), '');
    expect(
      cleanSearchBody('> <@bob:hs.test> old\n\nActual reply'),
      'Actual reply',
    );
    expect(cleanSearchBody('* Edited body'), 'Edited body');
  });

  testWidgets(
    'SearchPage performs global search with pagination, highlighting, clear, and opens ChatPage',
    (tester) async {
      final hs = MockMatrixHomeserver()..searchPageSize = 1;
      hs.seedRoom(
        roomId: '!s1:hs.test',
        name: 'Engineering',
        messages: [
          {
            'type': 'm.room.message',
            'event_id': r'$s_ctx',
            'room_id': '!s1:hs.test',
            'sender': '@bob:hs.test',
            'origin_server_ts': 1700000001000,
            'content': {'msgtype': 'm.text', 'body': 'Context before deploy'},
          },
          {
            'type': 'm.room.message',
            'event_id': r'$s_hit1',
            'room_id': '!s1:hs.test',
            'sender': '@bob:hs.test',
            'origin_server_ts': 1700000002000,
            'content': {
              'msgtype': 'm.text',
              'body': 'Release pipeline ready for beta',
            },
          },
          {
            'type': 'm.room.message',
            'event_id': r'$s_hit2',
            'room_id': '!s1:hs.test',
            'sender': '@alice:hs.test',
            'origin_server_ts': 1700000003000,
            'content': {
              'msgtype': 'm.text',
              'body': 'Second pipeline update shipped',
            },
          },
        ],
      );

      final client = (await tester.runAsync(
        () => createTestClient(name: 'det_search_global', homeserver: hs),
      ))!;

      await pumpDetApp(
        tester,
        surfaceSize: kDesktopViewport,
        home: SearchPage(client: client),
      );
      await flushMatrixAsync(tester);

      // Submit search matching 2 events (page size = 1 -> shows Load more)
      final field = find.byType(TextField);
      await tester.enterText(field, 'pipeline');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await flushMatrixAsync(tester);

      expect(find.textContaining('Second pipeline update'), findsOneWidget);
      expect(find.text('Load more'), findsOneWidget);

      // Load second page
      await tester.tap(find.text('Load more'));
      await flushMatrixAsync(tester);
      expect(find.textContaining('Release pipeline ready'), findsWidgets);
      expect(find.text('Load more'), findsNothing);

      // Tapping a global hit navigates to ChatPage
      await tester.tap(find.textContaining('Second pipeline update').first);
      await flushMatrixAsync(tester);
      expect(find.byType(ChatPage), findsOneWidget);

      // Navigate back and test clear button + server failure banner
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.close));
      await tester.pump();
      expect(find.textContaining('Second pipeline update'), findsNothing);

      hs.failSearch = true;
      await tester.enterText(field, 'failing');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await flushMatrixAsync(tester);
      expect(find.textContaining('Search failed'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await clearTestToasts(tester);
      await tester.runAsync(() => disposeTestClient(client));
    },
  );

  testWidgets(
    'SearchPage scans local timeline in encrypted rooms and returns eventId on single-room tap',
    (tester) async {
      final hs = MockMatrixHomeserver();
      hs.seedRoom(
        roomId: '!enc:hs.test',
        name: 'Secret Room',
        encrypted: true,
        messages: [
          {
            'type': 'm.room.message',
            'event_id': r'$enc_prev',
            'room_id': '!enc:hs.test',
            'sender': '@bob:hs.test',
            'origin_server_ts': 1700000001000,
            'content': {'msgtype': 'm.text', 'body': 'Earlier note'},
          },
          {
            'type': 'm.room.message',
            'event_id': r'$enc_hit',
            'room_id': '!enc:hs.test',
            'sender': '@bob:hs.test',
            'origin_server_ts': 1700000002000,
            'content': {
              'msgtype': 'm.text',
              'body': 'Encrypted phoenix secret',
            },
          },
        ],
      );

      final client = (await tester.runAsync(
        () => createTestClient(name: 'det_search_enc', homeserver: hs),
      ))!;
      final room = client.getRoomById(RoomId('!enc:hs.test'))!;

      String? poppedEventId;
      await pumpDetApp(
        tester,
        home: Scaffold(
          body: Builder(
            builder: (ctx) => Center(
              child: FilledButton(
                onPressed: () async {
                  poppedEventId = await Navigator.of(ctx).push<String>(
                    MaterialPageRoute(
                      builder: (_) => SearchPage(client: client, room: room),
                    ),
                  );
                },
                child: const Text('Open Room Search'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Room Search'));
      await tester.pumpAndSettle();

      // Encrypted hint is visible
      expect(find.byIcon(Icons.lock_outline), findsOneWidget);

      await tester.enterText(find.byType(TextField), 'phoenix');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await flushMatrixAsync(tester);

      expect(find.textContaining('Encrypted phoenix secret'), findsOneWidget);
      await tester.tap(find.textContaining('Encrypted phoenix secret').first);
      await tester.pumpAndSettle();
      expect(poppedEventId, r'$enc_hit');

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await clearTestToasts(tester);
      await tester.runAsync(() => disposeTestClient(client));
    },
  );
}
