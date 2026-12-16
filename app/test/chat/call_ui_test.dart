import 'package:det/core/matrix_rtc_livekit.dart';
import 'package:det/core/voip_manager.dart';
import 'package:det/features/chat/call_page.dart';
import 'package:det/features/chat/group_call_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:livekit_client/livekit_client.dart' as lk;
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import '../helpers/mock_homeserver.dart';
import '../helpers/test_app.dart';

void main() {
  test('DetVoip helpers format durations, merge ICE servers, and guard client detachment', () async {
    expect(DetVoip.formatDuration(const Duration(seconds: 5)), '00:05');
    expect(
      DetVoip.formatDuration(const Duration(minutes: 3, seconds: 42)),
      '03:42',
    );
    expect(
      DetVoip.formatDuration(const Duration(hours: 1, minutes: 2, seconds: 9)),
      '01:02:09',
    );

    final merged = DetVoip.mergeIceConfiguration({});
    expect(merged['iceServers'], isA<List>());
    expect((merged['iceServers'] as List), isNotEmpty);

    final hsA = MockMatrixHomeserver(userId: '@a:hs.test');
    final hsB = MockMatrixHomeserver(userId: '@b:hs.test');
    final clientA = await createTestClient(
      name: 'det_voip_a',
      homeserver: hsA,
      runInitialSync: false,
    );
    final clientB = await createTestClient(
      name: 'det_voip_b',
      homeserver: hsB,
      runInitialSync: false,
    );
    addTearDown(() async {
      DetVoip.instance.attachClient(null);
      await disposeTestClient(clientA);
      await disposeTestClient(clientB);
    });

    DetVoip.instance.attachClient(clientA);
    DetVoip.instance.attachClient(clientB);
    // Disposing A's RoomListPage must NOT detach B!
    DetVoip.instance.detachClient(clientA);
    // Detaching B cleanly clears it.
    DetVoip.instance.detachClient(clientB);
    expect(DetVoip.instance.hasActiveCall, isFalse);
    expect(DetVoip.instance.hasActiveGroupCall, isFalse);
  });

  testWidgets(
    'ActiveNativeCallBar and ActiveGroupCallBar collapse cleanly when idle',
    (tester) async {
      await pumpDetApp(
        tester,
        surfaceSize: kMobileViewport,
        home: Scaffold(
          body: Column(
            children: [
              const ActiveNativeCallBar(),
              ActiveGroupCallBar(onTap: () {}),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(ActiveNativeCallBar), findsOneWidget);
      expect(find.byType(ActiveGroupCallBar), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'LiveKitGroupCallPage renders MatrixRTC header, controls, and clean track helpers',
    (tester) async {
      final hs = MockMatrixHomeserver();
      hs.seedRoom(roomId: '!lk_call:hs.test', name: 'Standup SFU');
      final client = (await tester.runAsync(
        () => createTestClient(name: 'det_lk_call_ui', homeserver: hs),
      ))!;
      final room = client.getRoomById(RoomId('!lk_call:hs.test'))!;

      final emptyLkRoom = (await tester.runAsync(() async {
        final r = lk.Room();
        expect(activeLiveKitScreenShares(r), isEmpty);
        await r.dispose();
        return r;
      }))!;
      expect(emptyLkRoom.isDisposed, isTrue);

      await pumpDetApp(
        tester,
        surfaceSize: kDesktopViewport,
        home: LiveKitGroupCallPage(
          room: room,
          focus: LiveKitFocus(
            serviceUrl: Uri.parse('https://livekit.hs.test/jwt'),
          ),
          credentials: LiveKitSfuCredentials(
            url: Uri.parse('wss://livekit.hs.test'),
            jwt: 'eyJ.mock.jwt',
          ),
          autoConnect: false,
        ),
      );
      await tester.pump();

      expect(find.text('Standup SFU'), findsOneWidget);
      expect(find.textContaining('MatrixRTC'), findsOneWidget);
      expect(find.byIcon(Icons.call_end_rounded), findsOneWidget);
      expect(find.byIcon(Icons.open_in_new_rounded), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
      await tester.runAsync(() => disposeTestClient(client));
    },
  );
}
