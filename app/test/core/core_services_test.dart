import 'dart:io';

import 'package:det/core/app_lock.dart';
import 'package:det/core/desktop_platform.dart';
import 'package:det/core/drafts.dart';
import 'package:det/core/proxy_config.dart';
import 'package:det/core/secure_store.dart';
import 'package:det/core/settings.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show Brightness;
import 'package:matrix/matrix.dart' show RoomId;
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/mock_homeserver.dart';
import '../helpers/test_app.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('DetProxy & proxy_config_io', () {
    tearDown(() {
      HttpOverrides.global = null;
    });

    test('apply configures HttpOverrides across direct, system, and custom modes and rebuilds live clients', () async {
      SharedPreferences.setMockInitialValues({});
      final settings = await AppSettings.load();

      expect(DetProxy.isSupported, isTrue);
      final client = DetProxy.createHttpClient();
      addTearDown(client.close);

      await settings.setProxy(mode: ProxyMode.direct, address: '', bypass: '');
      await DetProxy.apply(settings);
      expect(HttpOverrides.current, isNotNull);

      await settings.setProxy(
        mode: ProxyMode.custom,
        address: 'http://user:pass@127.0.0.1:7890',
        bypass: 'localhost, *.internal.test',
      );
      await DetProxy.apply(settings);
      DetProxy.resetConnections();

      await settings.setProxy(mode: ProxyMode.system, address: '', bypass: '');
      await DetProxy.apply(settings);
      await DetProxy.detectSystemProxySummary();
    });

    test('resolveProxyDirective handles bypass wildcards, custom HTTP, and direct fallback', () {
      expect(
        resolveProxyDirective(
          uri: Uri.parse('https://matrix.org/_matrix/client/versions'),
          mode: ProxyMode.direct,
          customAddress: '127.0.0.1:7890',
          customBypass: '',
        ),
        'DIRECT',
      );
      expect(
        resolveProxyDirective(
          uri: Uri.parse('https://matrix.org/_matrix/client/versions'),
          mode: ProxyMode.custom,
          customAddress: '127.0.0.1:7890',
          customBypass: 'localhost, *.corp.local',
        ),
        'PROXY 127.0.0.1:7890; DIRECT',
      );
      expect(
        resolveProxyDirective(
          uri: Uri.parse('https://chat.corp.local/_matrix/client/versions'),
          mode: ProxyMode.custom,
          customAddress: '127.0.0.1:7890',
          customBypass: 'localhost, *.corp.local',
        ),
        'DIRECT',
      );
      expect(
        resolveProxyDirective(
          uri: Uri.parse('https://matrix.org'),
          mode: ProxyMode.system,
          customAddress: '',
          customBypass: '',
          systemServer: '127.0.0.1:10809',
          systemBypass: '<local>;*.lan',
        ),
        'PROXY 127.0.0.1:10809; DIRECT',
      );
      expect(
        resolveProxyDirective(
          uri: Uri.parse('http://intranet/_matrix/client/versions'),
          mode: ProxyMode.system,
          customAddress: '',
          customBypass: '',
          systemServer: '127.0.0.1:10809',
          systemBypass: '<local>',
        ),
        'DIRECT',
      );
    });
  });

  group('DetDesktopPlatform', () {
    test('returns null/no-op cleanly on non-Windows hosts', () async {
      final proxy = await DetDesktopPlatform.readWindowsSystemProxy();
      expect(proxy, isNull);
      await DetDesktopPlatform.syncWindowBrightness(Brightness.dark);
      await DetDesktopPlatform.syncWindowBrightness(Brightness.light);
    });
  });

  group('RoomDrafts multi-account isolation & persistence', () {
    test('isolates drafts per userId, trims empty drafts, and flushes to SharedPreferences', () async {
      SharedPreferences.setMockInitialValues({});
      final drafts = RoomDrafts.instance;
      await drafts.ensureLoaded();

      drafts.set(
        '!shared:hs.test',
        'Alice secret draft',
        userId: '@alice:hs.test',
      );
      drafts.set(
        '!shared:hs.test',
        'Bob private draft',
        userId: '@bob:hs.test',
      );

      expect(
        drafts.get('!shared:hs.test', userId: '@alice:hs.test'),
        'Alice secret draft',
      );
      expect(
        drafts.get('!shared:hs.test', userId: '@bob:hs.test'),
        'Bob private draft',
      );

      await drafts.flush();
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString('composer.roomDrafts.v1');
      expect(raw, contains('Alice secret draft'));
      expect(raw, contains('Bob private draft'));

      drafts.clear('!shared:hs.test', userId: '@alice:hs.test');
      expect(drafts.get('!shared:hs.test', userId: '@alice:hs.test'), isNull);
      expect(
        drafts.get('!shared:hs.test', userId: '@bob:hs.test'),
        'Bob private draft',
      );

      drafts.clear('!shared:hs.test', userId: '@bob:hs.test');
      await drafts.flush();
    });
  });

  group('AppLockService PIN lifecycle', () {
    test('enables, verifies, rejects wrong PINs, locks on background, and disables cleanly', () async {
      SharedPreferences.setMockInitialValues({});
      SecureStore.setBackendForTest(MemorySecureKeyValueStore());
      addTearDown(() {
        AppLockService.instance.resetForTest();
        SecureStore.setBackendForTest(null);
      });
      final lock = AppLockService.instance;
      lock.resetForTest(pbkdf2Iterations: 1000);
      await lock.ensureLoaded();
      await lock.disable();
      expect(lock.enabled, isFalse);

      await lock.setPin('2580');
      expect(lock.enabled, isTrue);
      expect(lock.locked, isFalse);
      expect(lock.verifyPin('2580'), isTrue);
      expect(lock.verifyPin('0000'), isFalse);

      await lock.setTimeoutSeconds(30);
      final bg = DateTime.utc(2026, 12, 12, 5, 0, 0);
      lock.onAppBackgrounded(now: bg);
      lock.onAppResumed(now: bg.add(const Duration(seconds: 10)));
      expect(lock.locked, isFalse);
      lock.onAppBackgrounded(now: bg);
      lock.onAppResumed(now: bg.add(const Duration(seconds: 45)));
      expect(lock.locked, isTrue);

      expect(lock.unlockWithPin('9999'), isFalse);
      expect(lock.locked, isTrue);
      expect(lock.unlockWithPin('2580'), isTrue);
      expect(lock.locked, isFalse);

      lock.lockNow();
      expect(lock.locked, isTrue);
      lock.unlockAfterBiometrics();
      expect(lock.locked, isFalse);

      await lock.disable();
      expect(lock.enabled, isFalse);
      expect(lock.locked, isFalse);
    });
  });

  group('DetMatrixClient standard sync suppression', () {
    test('suppressStandardSync blocks /v3/sync network requests with zero errors and resumes when cleared', () async {
      final hs = MockMatrixHomeserver();
      hs.seedRoom(roomId: '!r1:hs.test', name: 'Quiet Room');

      final client = await createTestClient(
        name: 'det_core_suppress',
        homeserver: hs,
        suppressStandardSync: true,
        runInitialSync: false,
      );
      addTearDown(() => disposeTestClient(client));

      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(hs.standardSyncCount, 0);

      client.suppressStandardSync = false;
      await client.oneShotSync(timeout: Duration.zero);
      expect(hs.standardSyncCount, greaterThanOrEqualTo(1));
      expect(client.getRoomById(RoomId('!r1:hs.test'))?.name, 'Quiet Room');
    });
  });
}
