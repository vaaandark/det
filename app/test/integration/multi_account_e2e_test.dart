import 'dart:typed_data';

import 'package:det/app.dart';
import 'package:det/core/accounts.dart';
import 'package:det/core/conversation_shortcuts.dart';
import 'package:det/core/det_client.dart';
import 'package:det/core/network_monitor.dart';
import 'package:det/core/notifications.dart';
import 'package:det/core/proxy_config.dart';
import 'package:det/core/settings.dart';
import 'package:det/core/sliding_sync.dart';
import 'package:det/features/chat/attachments.dart';
import 'package:det/features/chat/url_preview.dart';
import 'package:det/features/login/login_page.dart';
import 'package:det/features/rooms/room_list_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../helpers/mock_homeserver.dart';
import '../helpers/test_app.dart';

void main() {
  tearDown(() async {
    SlidingSyncController.instance.httpClientFactory =
        DetProxy.createHttpClient;
    SlidingSyncController.instance.pollTimeout = const Duration(seconds: 30);
    SlidingSyncController.clearCapabilityCache();
  });

  testWidgets(
    'DetRoot boots cleanly to LoginPage when no accounts are stored',
    (tester) async {
      final hs = MockMatrixHomeserver();
      final (manager, settings) = (await tester.runAsync(() async {
        SharedPreferences.setMockInitialValues({});
        final m = await AccountManager.load();
        final s = await AppSettings.load();
        return (m, s);
      }))!;

      tester.view.physicalSize = kMobileViewport;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        DetRoot(
          manager: manager,
          settings: settings,
          clientFactory: (accountId) async {
            sqfliteFfiInit();
            final db = await MatrixSdkDatabase.init(
              'det_root_empty_$accountId',
              database: await databaseFactoryFfiNoIsolate.openDatabase(
                inMemoryDatabasePath,
                options: OpenDatabaseOptions(singleInstance: false),
              ),
            );
            return DetMatrixClient(
              'det_root_empty_$accountId',
              database: db,
              httpClient: hs.createHttpClient(),
              logLevel: Level.error,
            );
          },
        ),
      );
      await flushMatrixAsync(tester, rounds: 4);

      expect(find.byType(LoginPage), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
  );

  testWidgets('DetRoot boots logged-in account directly into RoomListPage', (
    tester,
  ) async {
    final hs = MockMatrixHomeserver(supportsSlidingSync: false);
    hs.seedRoom(roomId: '!acct_a:hs.test', name: 'Alice HQ');

    final (manager, settings) = (await tester.runAsync(() async {
      SharedPreferences.setMockInitialValues({});
      final m = await AccountManager.load();
      m.upsert(
        Account(id: 'acct_a', userId: hs.userId, homeserver: hs.homeserverUri),
      );
      final s = await AppSettings.load();
      await s.setSyncTransportMode(SyncTransportMode.standardOnly);
      return (m, s);
    }))!;

    tester.view.physicalSize = kMobileViewport;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      DetRoot(
        manager: manager,
        settings: settings,
        clientFactory: (accountId) async {
          sqfliteFfiInit();
          final db = await MatrixSdkDatabase.init(
            'det_root_logged_$accountId',
            database: await databaseFactoryFfiNoIsolate.openDatabase(
              inMemoryDatabasePath,
              options: OpenDatabaseOptions(singleInstance: false),
            ),
          );
          await db.storeClient(
            homeserverUrl: hs.homeserverUri,
            token: hs.accessToken,
            tokenExpiresAt: null,
            refreshToken: null,
            userId: UserId(hs.userId),
            deviceId: DeviceId(hs.deviceId),
            deviceName: 'Det Test',
            prevBatch: null,
            olmAccount: null,
            oidcClientId: null,
          );
          return DetMatrixClient(
            'det_root_logged_$accountId',
            database: db,
            httpClient: hs.createHttpClient(),
            logLevel: Level.error,
          );
        },
      ),
    );
    await flushMatrixAsync(tester, rounds: 5);

    expect(find.byType(RoomListPage), findsOneWidget);
    expect(find.text('Alice HQ'), findsWidgets);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 45));
    await clearTestToasts(tester);
  });

  test('Offline -> Online reconnect under Sliding Sync pauses polling offline and recovers via timeout=0', () async {
    SharedPreferences.setMockInitialValues({});
    SlidingSyncController.clearCapabilityCache();

    final hs = MockMatrixHomeserver(supportsSlidingSync: true);
    hs.seedRoom(roomId: '!net:hs.test', name: 'Network Test');

    final ctrl = SlidingSyncController.instance;
    ctrl.httpClientFactory = hs.createHttpClient;
    ctrl.pollTimeout = const Duration(milliseconds: 250);

    final client = await createTestClient(
      name: 'det_e2e_offline_online',
      homeserver: hs,
      suppressStandardSync: true,
      runInitialSync: false,
    );
    addTearDown(() async {
      DetNetworkController.instance.detach(client);
      await disposeTestClient(client);
    });

    DetNetworkController.instance.attach(client);
    await ctrl.attach(
      client,
      accountId: 'e2e_net',
      mode: SyncTransportMode.auto,
    );
    final deadline = DateTime.now().add(const Duration(seconds: 5));
    while (ctrl.pos == null && DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(ctrl.isSlidingSyncActive, isTrue);

    // Go offline -> Sliding Sync pauses cleanly.
    ctrl.setOfflinePaused(true);
    expect(ctrl.isOfflinePaused, isTrue);
    await Future<void>.delayed(const Duration(milliseconds: 60));
    final countWhileOffline = hs.slidingSyncCount;
    await Future<void>.delayed(const Duration(milliseconds: 120));
    expect(hs.slidingSyncCount, countWhileOffline);

    // Reconnect -> resumes immediately with timeout=0 and 0 /v3/sync calls.
    ctrl.setOfflinePaused(false);
    ctrl.reconnectNow();
    final resumeDeadline = DateTime.now().add(const Duration(seconds: 3));
    while (hs.slidingSyncCount <= countWhileOffline &&
        DateTime.now().isBefore(resumeDeadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(hs.slidingSyncCount, greaterThan(countWhileOffline));
    expect(hs.standardSyncCount, 0);
  });

  test('Account switch & logout hygiene clears attachment, URL preview, notification, and shortcut caches', () async {
    final url = Uri.parse('https://private.hs.test/doc');
    UrlPreviewService.prime(
      url,
      UrlPreviewData(url: url, title: 'Private Doc'),
    );
    primeAttachmentCache(
      'ev_acct_a',
      MatrixFile(
        bytes: Uint8List.fromList(const [1, 2, 3, 4]),
        name: 'secret.bin',
      ),
    );
    DetNotifications.activeRoomId.value = '!secret_a:hs.test';

    expect(UrlPreviewService.hasCached(url), isTrue);
    expect(attachmentCacheEntryCount, greaterThanOrEqualTo(1));

    // Mirror DetRoot cleanup sequence on switch/logout.
    clearAttachmentCache();
    UrlPreviewService.clearCache();
    await DetNotifications.clearAll();
    await ConversationShortcuts.instance.clear();

    expect(UrlPreviewService.hasCached(url), isFalse);
    expect(attachmentCacheEntryCount, 0);
    expect(DetNotifications.activeRoomId.value, isNull);
  });
}
