import 'package:det/core/det_client.dart';
import 'package:det/core/settings.dart';
import 'package:det/core/sliding_sync.dart';
import 'package:det/l10n/l10n.dart';
import 'package:det/ui/theme.dart';
import 'package:det/ui/toast.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'mock_homeserver.dart';

/// Standard mobile & desktop viewport presets for responsive widget tests.
const Size kMobileViewport = Size(390, 844);
const Size kDesktopViewport = Size(1280, 800);

/// Creates a logged-in [DetMatrixClient] backed by an isolated in-memory
/// SQLite database (`singleInstance: false`) and [homeserver], optionally
/// pre-syncing its rooms so widget tests can open screens immediately.
Future<DetMatrixClient> createTestClient({
  required String name,
  required MockMatrixHomeserver homeserver,
  bool suppressStandardSync = true,
  bool runInitialSync = true,
}) async {
  sqfliteFfiInit();
  final db = await MatrixSdkDatabase.init(
    name,
    database: await databaseFactoryFfiNoIsolate.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(singleInstance: false),
    ),
  );
  final client = DetMatrixClient(
    name,
    database: db,
    httpClient: homeserver.createHttpClient(),
    importantStateEvents: {
      EventTypes.RoomPowerLevels,
      EventTypes.RoomTopic,
      EventTypes.RoomPinnedEvents,
      EventTypes.RoomJoinRules,
      EventTypes.HistoryVisibility,
      EventTypes.GroupCallMember,
      'org.matrix.msc3401.call.member',
      'm.call.member',
      'org.matrix.msc3672.beacon_info',
      'im.ponies.room_emotes',
      'im.vector.modular.widgets',
      'm.widget',
    },
    logLevel: Level.error,
  );
  client.suppressStandardSync = suppressStandardSync;
  client.backgroundSync = false;
  await client.init(
    newToken: homeserver.accessToken,
    newUserID: UserId(homeserver.userId),
    newHomeserver: Uri.parse(homeserver.homeserverUri),
    newDeviceID: DeviceId(homeserver.deviceId),
    newDeviceName: 'Det Test',
    waitForFirstSync: false,
    waitUntilLoadCompletedLoaded: true,
  );
  if (runInitialSync) {
    final prevSuppress = client.suppressStandardSync;
    client.suppressStandardSync = false;
    await client.oneShotSync(timeout: Duration.zero);
    client.suppressStandardSync = prevSuppress;
    homeserver.standardSyncCount = 0;
  }
  return client;
}

/// Advances both Flutter's fake clock (for SDK timers/animations) and the real
/// async loop (for `sqflite_common_ffi` transactions & HTTP mock futures).
Future<void> flushMatrixAsync(WidgetTester tester, {int rounds = 3}) async {
  for (var i = 0; i < rounds; i++) {
    await tester.pump(const Duration(milliseconds: 50));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 40)),
    );
  }
  await tester.pump();
}

/// Dismisses any lingering [DetToast] overlay timer before a widget test ends.
Future<void> clearTestToasts(WidgetTester tester) async {
  DetToast.dismiss();
  await tester.pump(const Duration(seconds: 3));
}

/// Safely disposes a test [Client] and detaches [SlidingSyncController].
Future<void> disposeTestClient(Client client) async {
  await SlidingSyncController.instance.detach();
  client.backgroundSync = false;
  await client.dispose();
}

/// Wraps [home] in a full `AppSettingsScope` + `MaterialApp` configured with
/// [DetTheme], [locale], and [brightness] for deterministic widget tests.
Future<AppSettings> pumpDetApp(
  WidgetTester tester, {
  required Widget home,
  Locale locale = const Locale('en'),
  Brightness brightness = Brightness.light,
  DetThemeId themeId = DetThemeId.lime,
  Size? surfaceSize,
  AppSettings? settings,
}) async {
  if (surfaceSize != null) {
    tester.view.physicalSize = surfaceSize;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
  }

  final effectiveSettings =
      settings ??
      (await tester.runAsync(() async {
        SharedPreferences.setMockInitialValues({});
        return AppSettings.load();
      }))!;

  await tester.pumpWidget(
    AppSettingsScope(
      settings: effectiveSettings,
      child: MaterialApp(
        theme: DetTheme.build(themeId, brightness),
        locale: locale,
        supportedLocales: const [Locale('en'), Locale('zh')],
        localizationsDelegates: detLocalizationsDelegates,
        home: home,
      ),
    ),
  );
  await tester.pump();
  return effectiveSettings;
}
