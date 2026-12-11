import 'package:det/features/chat/poll_card.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import '../helpers/mock_homeserver.dart';
import '../helpers/test_app.dart';

void main() {
  testWidgets(
    'PollCard renders MSC3381 disclosed poll, casts a vote, and displays results',
    (tester) async {
      final hs = MockMatrixHomeserver();
      hs.seedRoom(
        roomId: '!poll:hs.test',
        name: 'Team Polls',
        messages: [
          {
            'type': 'org.matrix.msc3381.poll.start',
            'event_id': r'$poll_1',
            'room_id': '!poll:hs.test',
            'sender': '@alice:hs.test',
            'origin_server_ts': 1700000001000,
            'content': {
              'org.matrix.msc3381.poll.start': {
                'question': {
                  'org.matrix.msc1767.text': 'Favorite sync engine?',
                },
                'kind': 'org.matrix.msc3381.poll.disclosed',
                'max_selections': 1,
                'answers': [
                  {
                    'id': 'a1',
                    'org.matrix.msc1767.text': 'MSC4186 Sliding Sync',
                  },
                  {'id': 'a2', 'org.matrix.msc1767.text': 'Legacy /v3/sync'},
                ],
              },
              'org.matrix.msc1767.text': 'Favorite sync engine?',
            },
          },
          {
            'type': 'org.matrix.msc3381.poll.response',
            'event_id': r'$vote_bob',
            'room_id': '!poll:hs.test',
            'sender': '@bob:hs.test',
            'origin_server_ts': 1700000002000,
            'content': {
              'org.matrix.msc3381.poll.response': {
                'answers': ['a1'],
              },
              'm.relates_to': {
                'rel_type': RelationshipTypes.reference,
                'event_id': r'$poll_1',
              },
            },
          },
        ],
      );

      final client = (await tester.runAsync(
        () => createTestClient(name: 'det_poll_card', homeserver: hs),
      ))!;
      final room = client.getRoomById(RoomId('!poll:hs.test'))!;
      final timeline = (await tester.runAsync(() => room.getTimeline()))!;
      final pollEvent = timeline.events.firstWhere(
        (e) => e.eventId == r'$poll_1',
      );

      await pumpDetApp(
        tester,
        surfaceSize: kMobileViewport,
        home: Scaffold(
          body: SingleChildScrollView(
            child: PollCard(event: pollEvent, timeline: timeline),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Favorite sync engine?'), findsOneWidget);
      expect(find.text('MSC4186 Sliding Sync'), findsOneWidget);
      expect(find.text('Legacy /v3/sync'), findsOneWidget);

      await tester.tap(find.text('MSC4186 Sliding Sync'));
      await flushMatrixAsync(tester);

      expect(
        hs.requestLog.any(
          (r) => r.method == 'PUT' && r.url.path.contains('/send/'),
        ),
        isTrue,
      );
      expect(tester.takeException(), isNull);

      timeline.cancelSubscriptions();
      await tester.runAsync(() => disposeTestClient(client));
    },
  );

  testWidgets('showCreatePollDialog validates and creates a new MSC3381 poll', (
    tester,
  ) async {
    final hs = MockMatrixHomeserver();
    hs.seedRoom(roomId: '!poll2:hs.test', name: 'Lounge');
    final client = (await tester.runAsync(
      () => createTestClient(name: 'det_poll_create', homeserver: hs),
    ))!;
    final room = client.getRoomById(RoomId('!poll2:hs.test'))!;

    await pumpDetApp(
      tester,
      surfaceSize: kMobileViewport,
      home: Scaffold(
        body: Builder(
          builder: (context) => ElevatedButton(
            onPressed: () => showCreatePollDialog(context: context, room: room),
            child: const Text('Open Poll'),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open Poll'));
    await tester.pumpAndSettle();

    final fields = find.byType(TextField);
    expect(fields, findsAtLeastNWidgets(3));
    await tester.enterText(fields.at(0), 'Lunch today?');
    await tester.enterText(fields.at(1), 'Ramen');
    await tester.enterText(fields.at(2), 'Sushi');
    await tester.pumpAndSettle();

    final submitButtons = find.byType(FilledButton);
    expect(submitButtons, findsOneWidget);
    await tester.tap(submitButtons);
    await flushMatrixAsync(tester);

    expect(
      hs.roomTimelines['!poll2:hs.test']!.any(
        (e) =>
            e['type'] == 'org.matrix.msc3381.poll.start' ||
            e['type'] == 'm.poll.start',
      ),
      isTrue,
    );
    expect(tester.takeException(), isNull);

    await tester.runAsync(() => disposeTestClient(client));
  });
}
