import 'dart:convert';
import 'dart:io';

import 'package:det/core/accounts.dart';
import 'package:det/core/app_lock.dart';
import 'package:det/core/app_updater.dart';
import 'package:det/core/conversation_shortcuts.dart';
import 'package:det/core/det_client.dart';
import 'package:det/core/drafts.dart';
import 'package:det/core/matrix_rtc_livekit.dart';
import 'package:det/core/network_monitor.dart';
import 'package:det/core/notifications.dart';
import 'package:det/core/proxy_config.dart';
import 'package:det/core/push_service_io.dart';
import 'package:det/core/qr_scanner.dart';
import 'package:det/core/secure_store.dart';
import 'package:det/core/settings.dart';
import 'package:det/core/share_receiver.dart';
import 'package:det/core/temp_cleanup_io.dart';
import 'package:det/core/voip_manager.dart';
import 'package:det/core/web_title.dart';
import 'package:det/features/chat/attachments.dart';
import 'package:det/features/chat/chat_page.dart';
import 'package:det/features/chat/composer_autocomplete.dart';
import 'package:det/features/chat/emoji_picker.dart';
import 'package:det/features/chat/jitsi_call.dart';
import 'package:det/features/chat/live_location_service.dart';
import 'package:det/features/chat/location_card.dart';
import 'package:det/features/chat/media_players.dart';
import 'package:det/features/chat/member_profile_sheet.dart';
import 'package:det/features/chat/message_sheets.dart';
import 'package:det/features/chat/reaction_picker.dart';
import 'package:det/features/chat/rich_text_toolbar.dart';
import 'package:det/features/chat/send_queue.dart';
import 'package:det/features/chat/slash_commands.dart';
import 'package:det/features/chat/url_preview.dart';
import 'package:det/features/chat/voice_recorder.dart';
import 'package:det/features/login/login_page.dart';
import 'package:det/features/login/oidc_login.dart';
import 'package:det/features/login/sso_providers.dart';
import 'package:det/features/rooms/explore_page.dart';
import 'package:det/features/rooms/room_info_page.dart';
import 'package:det/features/rooms/room_list_page.dart';
import 'package:det/features/rooms/room_media_page.dart';
import 'package:det/features/rooms/space_lobby_page.dart';
import 'package:det/features/search/search_page.dart';
import 'package:det/features/settings/app_lock_screen.dart';
import 'package:det/features/settings/crypto_recovery.dart';
import 'package:det/features/settings/dev_tools_page.dart';
import 'package:det/features/settings/megolm_key_file.dart';
import 'package:det/features/settings/update_dialog.dart';
import 'package:det/features/settings/verification_page.dart';
import 'package:det/l10n/app_localizations_zh.dart';
import 'package:det/l10n/l10n.dart';
import 'package:det/ui/adaptive_overlay.dart';
import 'package:det/ui/connection_banner.dart';
import 'package:det/ui/det_switch.dart';
import 'package:det/ui/format.dart';
import 'package:det/ui/markdown_text.dart';
import 'package:det/ui/qr_code.dart';
import 'package:det/ui/save_file_io.dart';
import 'package:det/ui/theme.dart';
import 'package:det/ui/toast.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/encryption/encryption.dart';
import 'package:matrix/encryption/ssss.dart';
import 'package:matrix/encryption/utils/key_verification.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<Client> _makeClient(String dbName) async {
  sqfliteFfiInit();
  final database = await MatrixSdkDatabase.init(
    dbName,
    database: await databaseFactoryFfi.openDatabase(inMemoryDatabasePath),
  );
  return Client('Det UX Test', database: database);
}

void main() {
  testWidgets(
    'MarkdownText auto-links bare URLs without trailing punctuation',
    (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: MarkdownText(
              text: 'Visit https://github.com/cinnyapp/cinny.',
            ),
          ),
        ),
      );

      final rich = tester.widget<Text>(find.byType(Text));
      final root = rich.textSpan! as TextSpan;
      final flat = <TextSpan>[];
      void collect(InlineSpan span) {
        if (span is TextSpan) {
          if (span.text != null) flat.add(span);
          span.children?.forEach(collect);
        }
      }

      collect(root);
      final urlSpan = flat.firstWhere(
        (s) => s.text == 'https://github.com/cinnyapp/cinny',
      );
      expect(urlSpan.recognizer, isNotNull);
      expect(flat.any((s) => s.text == '.'), isTrue);
    },
  );

  testWidgets('RoomListPage renders cleanly on desktop wide layout', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final client = (await tester.runAsync(() => _makeClient('det_ux_wide')))!;
    final settings = AppSettings(
      themeId: DetThemeId.lime,
      themeMode: ThemeMode.dark,
      locale: const Locale('zh'),
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: DetTheme.build(DetThemeId.lime, Brightness.dark),
        locale: const Locale('zh'),
        localizationsDelegates: detLocalizationsDelegates,
        home: AppSettingsScope(
          settings: settings,
          child: RoomListPage(
            client: client,
            settings: settings,
            accounts: const [
              Account(
                id: 'default',
                userId: '@alice:example.org',
                homeserver: 'https://example.org',
              ),
            ],
            activeAccountId: 'default',
            onSwitchAccount: (_) {},
            onAddAccount: () {},
          ),
        ),
      ),
    );
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(find.text('det'), findsOneWidget);
    // Desktop split view shows the empty detail prompt.
    expect(find.byIcon(Icons.explore_outlined), findsOneWidget);
  });

  testWidgets('RoomListPage renders cleanly on mobile narrow layout', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final client = (await tester.runAsync(() => _makeClient('det_ux_narrow')))!;
    final settings = AppSettings(
      themeId: DetThemeId.graphite,
      themeMode: ThemeMode.light,
      locale: const Locale('zh'),
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: DetTheme.build(DetThemeId.graphite, Brightness.light),
        locale: const Locale('zh'),
        supportedLocales: const [Locale('en'), Locale('zh')],
        localizationsDelegates: detLocalizationsDelegates,
        home: AppSettingsScope(
          settings: settings,
          child: RoomListPage(
            client: client,
            settings: settings,
            accounts: const [
              Account(
                id: 'default',
                userId: '@alice:example.org',
                homeserver: 'https://example.org',
              ),
            ],
            activeAccountId: 'default',
            onSwitchAccount: (_) {},
            onAddAccount: () {},
          ),
        ),
      ),
    );
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(find.text('det'), findsOneWidget);

    // Tapping the Settings Hub icon opens the cohesive grouped menu sheet
    // instead of an oversized popup menu, with zero overflow.
    await tester.tap(find.byIcon(Icons.tune_rounded));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('切换账号'), findsOneWidget);
    expect(find.text('安全与加密'), findsOneWidget);
  });

  testWidgets(
    'AttachmentImage renders primed local-echo image immediately without retry',
    (tester) async {
      final pngBytes = Uint8List.fromList(const [
        137,
        80,
        78,
        71,
        13,
        10,
        26,
        10,
        0,
        0,
        0,
        13,
        73,
        72,
        68,
        82,
        0,
        0,
        0,
        2,
        0,
        0,
        0,
        2,
        8,
        2,
        0,
        0,
        0,
        253,
        212,
        154,
        115,
        0,
        0,
        0,
        20,
        73,
        68,
        65,
        84,
        120,
        156,
        99,
        248,
        207,
        192,
        192,
        0,
        194,
        12,
        255,
        255,
        255,
        103,
        0,
        0,
        30,
        239,
        4,
        252,
        163,
        200,
        180,
        247,
        0,
        0,
        0,
        0,
        73,
        69,
        78,
        68,
        174,
        66,
        96,
        130,
      ]);

      final client = (await tester.runAsync(() => _makeClient('det_ux_img')))!;
      final room = Room(id: RoomId('!img:example.org'), client: client);
      const txid = 'm_local_tx_1';
      final file = MatrixImageFile(
        bytes: pngBytes,
        name: 'shot.png',
        mimeType: 'image/png',
        width: 1080,
        height: 2400,
      );
      primeAttachmentCache(txid, file);

      final sendingEvent = Event(
        type: EventTypes.Message,
        eventId: EventId(txid),
        senderId: UserId('@alice:example.org'),
        originServerTs: DateTime.now(),
        room: room,
        status: EventStatus.sending,
        content: {
          'msgtype': MessageTypes.Image,
          'body': 'shot.png',
          'info': {'w': 1080, 'h': 2400, 'mimetype': 'image/png'},
        },
        unsigned: {'transaction_id': txid},
      );

      Widget wrap(Event event) => MaterialApp(
        theme: DetTheme.build(DetThemeId.lime, Brightness.light),
        locale: const Locale('zh'),
        localizationsDelegates: detLocalizationsDelegates,
        home: Scaffold(
          body: SizedBox(width: 300, child: AttachmentImage(event: event)),
        ),
      );

      await tester.pumpWidget(wrap(sendingEvent));
      // Frame 1: must already render the image without showing error or retry.
      expect(find.byType(Image), findsOneWidget);
      expect(find.byIcon(Icons.broken_image_outlined), findsNothing);
      expect(find.text('重试'), findsNothing);
      // Upload progress badge is shown while EventStatus.sending.
      expect(find.byType(CircularProgressIndicator), findsOneWidget);

      // Transition to server-synced event sharing transaction_id.
      final syncedEvent = Event(
        type: EventTypes.Message,
        eventId: EventId(r'$server_event_1'),
        senderId: UserId('@alice:example.org'),
        originServerTs: DateTime.now(),
        room: room,
        status: EventStatus.synced,
        content: {
          'msgtype': MessageTypes.Image,
          'body': 'shot.png',
          'url': 'mxc://example.org/abc',
          'info': {'w': 1080, 'h': 2400, 'mimetype': 'image/png'},
        },
        unsigned: {'transaction_id': txid},
      );

      await tester.pumpWidget(wrap(syncedEvent));
      await tester.pump();
      expect(find.byType(Image), findsOneWidget);
      expect(find.byIcon(Icons.broken_image_outlined), findsNothing);
      expect(find.byType(CircularProgressIndicator), findsNothing);
    },
  );

  testWidgets('DevToolsPage renders room account data and filters entries', (
    tester,
  ) async {
    final client = (await tester.runAsync(() => _makeClient('det_ux_dev')))!;
    final room = Room(
      id: RoomId('!dev:example.org'),
      client: client,
      roomAccountData: {
        'm.tag': BasicEvent(
          type: 'm.tag',
          content: {
            'tags': {'m.favourite': {}},
          },
        ),
      },
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: DetTheme.build(DetThemeId.lime, Brightness.dark),
        locale: const Locale('zh'),
        localizationsDelegates: detLocalizationsDelegates,
        home: DevToolsPage(client: client, room: room),
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);

    // Switch to Account data tab and verify filtering works cleanly.
    await tester.tap(find.byType(Tab).last);
    await tester.pumpAndSettle();
    expect(find.text('m.tag'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'nonexistent');
    await tester.pump();
    expect(find.text('m.tag'), findsNothing);
  });

  testWidgets('RoomMediaPage renders three tabs cleanly', (tester) async {
    final client = (await tester.runAsync(() => _makeClient('det_ux_media')))!;
    final room = Room(id: RoomId('!media:example.org'), client: client);

    await tester.pumpWidget(
      MaterialApp(
        theme: DetTheme.build(DetThemeId.lime, Brightness.light),
        locale: const Locale('zh'),
        localizationsDelegates: detLocalizationsDelegates,
        home: RoomMediaPage(room: room),
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(find.byType(TabBar), findsOneWidget);
  });

  testWidgets('SpaceLobbyPage renders header without throwing when offline', (
    tester,
  ) async {
    final client = (await tester.runAsync(() => _makeClient('det_ux_space')))!;
    await tester.pumpWidget(
      MaterialApp(
        theme: DetTheme.build(DetThemeId.lime, Brightness.dark),
        locale: const Locale('zh'),
        localizationsDelegates: detLocalizationsDelegates,
        home: SpaceLobbyPage(
          client: client,
          spaceId: '!space:example.org',
          initialName: 'Engineering',
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(find.text('Engineering'), findsWidgets);
  });

  testWidgets('MemberProfileSheet opens and shows member identity', (
    tester,
  ) async {
    final client = (await tester.runAsync(() => _makeClient('det_ux_member')))!;
    final room = Room(id: RoomId('!mem:example.org'), client: client);
    final member = User(
      UserId('@bob:example.org'),
      room: room,
      displayName: 'Bob',
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: DetTheme.build(DetThemeId.lime, Brightness.light),
        locale: const Locale('zh'),
        localizationsDelegates: detLocalizationsDelegates,
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showMemberProfileSheet(
                context: context,
                room: room,
                member: member,
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('Bob'), findsOneWidget);
    expect(find.text('@bob:example.org'), findsOneWidget);
  });

  test('Megolm key file round-trip and wrong passphrase rejection', () async {
    Uint8List mockCtr({
      required List<int> input,
      required List<int> key,
      required List<int> iv,
    }) {
      // Bit 63 of the IV must be cleared per Matrix spec.
      expect(iv[8] & 0x80, 0);
      final out = Uint8List(input.length);
      for (var i = 0; i < input.length; i++) {
        out[i] = input[i] ^ key[i % key.length] ^ iv[i % iv.length];
      }
      return out;
    }

    final payload = [
      <String, Object?>{
        'algorithm': AlgorithmTypes.megolmV1AesSha2,
        'room_id': '!secret:example.org',
        'session_id': 'sess_1',
        'session_key': 'key_abc',
        'sender_key': 'curve_xyz',
        'sender_claimed_keys': {'ed25519': 'ed_123'},
        'forwarding_curve25519_key_chain': <String>[],
      },
    ];

    final armored = await encryptMegolmKeyFile(
      payload,
      'correct-horse-battery',
      iterations: 200,
      aesCtr: mockCtr,
    );
    expect(armored, contains('-----BEGIN MEGOLM SESSION DATA-----'));
    expect(armored, contains('-----END MEGOLM SESSION DATA-----'));

    final restored = await decryptMegolmKeyFile(
      armored,
      'correct-horse-battery',
      aesCtr: mockCtr,
    );
    expect(restored.length, 1);
    expect(restored.first['room_id'], '!secret:example.org');
    expect(restored.first['session_key'], 'key_abc');

    await expectLater(
      decryptMegolmKeyFile(armored, 'wrong-passphrase', aesCtr: mockCtr),
      throwsFormatException,
    );
  });

  test('parseSsoIdentityProviders extracts multiple IdPs cleanly', () {
    final flows = [
      LoginFlow.fromJson({'type': 'm.login.password'}),
      LoginFlow.fromJson({
        'type': 'm.login.sso',
        'identity_providers': [
          {'id': 'github', 'name': 'GitHub', 'brand': 'github'},
          {'id': 'google', 'name': 'Google', 'brand': 'google'},
        ],
      }),
    ];
    final idps = parseSsoIdentityProviders(flows);
    expect(idps.length, 2);
    expect(idps[0].id, 'github');
    expect(idps[0].name, 'GitHub');
    expect(idps[1].id, 'google');
  });

  test('Jitsi conference ID and URL builder produce deterministic links', () {
    final cid1 = jitsiConferenceIdForRoom('!abc:example.org');
    final cid2 = jitsiConferenceIdForRoom('!abc:example.org');
    expect(cid1, cid2);
    expect(cid1, startsWith('det_'));

    final url = buildJitsiConferenceUrl(
      JitsiCallInfo(
        eventType: kMatrixWidgetEventType,
        stateKey: 'jitsi_$cid1',
        conferenceId: cid1,
        domain: 'https://meet.jit.si/',
        audioOnly: true,
        name: 'Jitsi',
      ),
      displayName: 'Alice',
    );
    expect(url.host, 'meet.jit.si');
    expect(url.path, '/$cid1');
    expect(url.fragment, contains('config.startWithVideoMuted=true'));
    expect(url.fragment, contains('userInfo.displayName='));
  });

  testWidgets(
    'ChatPage composer fits 360px narrow phone and switches mic to send',
    (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final client = (await tester.runAsync(
        () => _makeClient('det_ux_chat360'),
      ))!;
      final room = Room(id: RoomId('!chat360:example.org'), client: client);
      final settings = AppSettings(
        themeId: DetThemeId.lime,
        themeMode: ThemeMode.light,
        locale: const Locale('zh'),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: DetTheme.build(DetThemeId.lime, Brightness.light),
          locale: const Locale('zh'),
          localizationsDelegates: detLocalizationsDelegates,
          home: AppSettingsScope(
            settings: settings,
            child: ChatPage(room: room),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();

      expect(tester.takeException(), isNull);
      // Empty input shows microphone button and photo button without overflow.
      expect(find.byIcon(Icons.photo_outlined), findsOneWidget);
      expect(find.byIcon(Icons.mic_none_outlined), findsOneWidget);

      // Typing text immediately switches the mic button into the send arrow.
      await tester.enterText(find.byType(TextField), '你好');
      await tester.pump();
      expect(find.byIcon(Icons.arrow_upward), findsOneWidget);
      expect(find.byIcon(Icons.mic_none_outlined), findsNothing);
      expect(tester.takeException(), isNull);
      // Drain sqflite's internal 10s transaction timeout timer in FakeAsync.
      await tester.pump(const Duration(seconds: 11));
    },
  );

  testWidgets('Media cards fit 240px narrow mobile bubble without overflow', (
    tester,
  ) async {
    final client = (await tester.runAsync(
      () => _makeClient('det_ux_media240'),
    ))!;
    final room = Room(id: RoomId('!m240:example.org'), client: client);

    final voiceEvent = Event(
      type: EventTypes.Message,
      eventId: EventId(r'$voice_1'),
      senderId: UserId('@alice:example.org'),
      originServerTs: DateTime.now(),
      room: room,
      content: {
        'msgtype': MessageTypes.Audio,
        'body': 'voice.m4a',
        'info': {'duration': 4200, 'mimetype': 'audio/mp4'},
        'org.matrix.msc3245.voice': <String, Object?>{},
        'org.matrix.msc1767.audio': {
          'duration': 4200,
          'waveform': [120, 480, 900, 620, 300, 810, 450, 200],
        },
      },
    );

    final locationEvent = Event(
      type: EventTypes.Message,
      eventId: EventId(r'$loc_1'),
      senderId: UserId('@alice:example.org'),
      originServerTs: DateTime.now(),
      room: room,
      content: {
        'msgtype': MessageTypes.Location,
        'body': 'Beijing',
        'geo_uri': 'geo:39.9042,116.4074',
      },
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: DetTheme.build(DetThemeId.lime, Brightness.dark),
        locale: const Locale('zh'),
        localizationsDelegates: detLocalizationsDelegates,
        home: Scaffold(
          body: SizedBox(
            width: 240,
            child: ListView(
              children: [
                AttachmentAudio(event: voiceEvent),
                const SizedBox(height: 8),
                LocationCard(event: locationEvent),
              ],
            ),
          ),
        ),
      ),
    );
    // Frame 1: renders waveform + metadata duration cleanly within 240px.
    expect(find.text('0:00 / 0:04'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pump();
    // Even after async load fails offline, error card stays inside 240px with
    // zero overflow and zero unhandled root-zone exceptions.
    expect(tester.takeException(), isNull);
  });

  test('DetVoip merges fallback STUN servers and formats durations', () {
    final empty = DetVoip.mergeIceConfiguration({'iceServers': <dynamic>[]});
    final emptyServers = empty['iceServers'] as List<dynamic>;
    expect(emptyServers, isNotEmpty);
    expect(
      emptyServers.any(
        (s) => ((s as Map)['urls'] as List).any(
          (u) => (u as String).startsWith('stun:'),
        ),
      ),
      isTrue,
    );

    final withTurnOnly = DetVoip.mergeIceConfiguration({
      'iceServers': [
        {
          'urls': ['turn:turn.example.org:3478'],
          'username': 'u',
          'credential': 'p',
        },
      ],
    });
    final turnServers = withTurnOnly['iceServers'] as List<dynamic>;
    expect(turnServers.length, 2);

    final withStun = DetVoip.mergeIceConfiguration({
      'iceServers': [
        {'urls': 'stun:custom.example.org:3478'},
      ],
    });
    expect((withStun['iceServers'] as List<dynamic>).length, 1);

    expect(DetVoip.formatDuration(const Duration(seconds: 5)), '00:05');
    expect(
      DetVoip.formatDuration(const Duration(minutes: 3, seconds: 42)),
      '03:42',
    );
    expect(
      DetVoip.formatDuration(const Duration(hours: 1, minutes: 2, seconds: 9)),
      '01:02:09',
    );
  });

  test(
    'Jitsi URL disables mobile deep-link prompt and call events format cleanly',
    () async {
      const info = JitsiCallInfo(
        eventType: kMatrixWidgetEventType,
        stateKey: 'jitsi_abc',
        conferenceId: 'det_abc',
        domain: 'meet.jit.si',
        audioOnly: true,
        name: 'Jitsi',
      );
      final url = buildJitsiConferenceUrl(info, displayName: 'Alice');
      expect(url.fragment, contains('config.disableDeepLinking=true'));

      final client = await _makeClient('det_ux_voip_labels');
      final room = Room(id: RoomId('!voip:example.org'), client: client);
      final l10n = AppLocalizationsZh();
      final hangup = Event(
        type: EventTypes.CallHangup,
        eventId: EventId(r'$h1'),
        senderId: UserId('@alice:example.org'),
        originServerTs: DateTime.now(),
        room: room,
        content: const {'call_id': 'c1'},
      );
      expect(systemEventLabel(hangup, l10n), l10n.callEnded);
      await client.dispose();
    },
  );

  test(
    'AppSettings persists missing-keys banner dismissal per device',
    () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      SharedPreferences.setMockInitialValues({});
      final settings = await AppSettings.load();
      expect(settings.isMissingKeysBannerDismissed('@u:e|DEV1'), isFalse);
      await settings.dismissMissingKeysBanner('@u:e|DEV1');
      expect(settings.isMissingKeysBannerDismissed('@u:e|DEV1'), isTrue);
      expect(settings.isMissingKeysBannerDismissed('@u:e|DEV2'), isFalse);

      // Reload from SharedPreferences to verify persistence across restarts.
      final reloaded = await AppSettings.load();
      expect(reloaded.isMissingKeysBannerDismissed('@u:e|DEV1'), isTrue);
      expect(reloaded.isMissingKeysBannerDismissed('@u:e|DEV2'), isFalse);
    },
  );

  test('extractPreviewUrl ignores code blocks and trims punctuation', () {
    expect(
      extractPreviewUrl('Check https://github.com/vaaandark/det。真的好用')
          ?.toString(),
      'https://github.com/vaaandark/det',
    );
    expect(
      extractPreviewUrl('See [Det](https://example.org/docs?a=1).')?.toString(),
      'https://example.org/docs?a=1',
    );
    expect(
      extractPreviewUrl('Code: `https://ignored.example.org` only'),
      isNull,
    );
    expect(extractPreviewUrl('```\nhttps://ignored.example.org\n```'), isNull);
  });

  test(
    'parseHtmlLinkPreview parses OpenGraph, entities, and relative images',
    () {
      final uri = Uri.parse('https://example.org/articles/1');
      const html = '''
      <html><head>
        <meta property="og:site_name" content="Example &amp; Co">
        <meta content="Det &mdash; Matrix Client" property="og:title">
        <meta name="description" content="Fast &amp; lightweight &quot;Telegram-style&quot; previews.">
        <meta property="og:image" content="/static/cover.png">
        <meta property="og:image:width" content="1200">
        <meta property="og:image:height" content="630">
      </head><body>ignored</body></html>
    ''';
      final data = parseHtmlLinkPreview(uri, html);
      expect(data, isNotNull);
      expect(data!.displaySiteName, 'Example & Co');
      expect(data.title, 'Det — Matrix Client');
      expect(data.description, 'Fast & lightweight "Telegram-style" previews.');
      expect(data.imageUrl.toString(), 'https://example.org/static/cover.png');
      expect(data.useCompactThumbnail, isFalse);

      const smallIconHtml = '''
      <html><head>
        <title>Minimal Page</title>
        <meta property="og:image" content="https://example.org/icon.png">
        <meta property="og:image:width" content="128">
        <meta property="og:image:height" content="128">
      </head></html>
    ''';
      final small = parseHtmlLinkPreview(uri, smallIconHtml);
      expect(small, isNotNull);
      expect(small!.title, 'Minimal Page');
      expect(small.displaySiteName, 'example.org');
      expect(small.useCompactThumbnail, isTrue);
    },
  );

  testWidgets(
    'UrlPreviewCard renders Telegram-style card cleanly in narrow bubble',
    (tester) async {
      UrlPreviewService.clearCache();
      final client = (await tester.runAsync(
        () => _makeClient('det_ux_url_preview'),
      ))!;
      final uri = Uri.parse('https://github.com/vaaandark/det');
      UrlPreviewService.prime(
        uri,
        UrlPreviewData(
          url: uri,
          siteName: 'GitHub',
          title: 'vaaandark/det: A small, multi-platform Matrix client',
          description:
              'Fast Flutter Matrix client with E2EE and native WebRTC calls.',
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: DetTheme.build(DetThemeId.lime, Brightness.light),
          locale: const Locale('zh'),
          supportedLocales: const [Locale('en'), Locale('zh')],
          localizationsDelegates: detLocalizationsDelegates,
          home: Scaffold(
            body: SizedBox(
              width: 240,
              child: UrlPreviewCard(
                client: client,
                url: uri,
                own: false,
                maxWidth: 230,
              ),
            ),
          ),
        ),
      );

      expect(find.text('GitHub'), findsOneWidget);
      expect(
        find.text('vaaandark/det: A small, multi-platform Matrix client'),
        findsOneWidget,
      );
      expect(
        find.text(
          'Fast Flutter Matrix client with E2EE and native WebRTC calls.',
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      UrlPreviewService.clearCache();
    },
  );

  test(
    'AppUpdater compares SemVer, parses SHA256SUMS, and picks platform asset',
    () {
      expect(AppUpdater.compareVersions('v0.2.2', '0.2.1'), greaterThan(0));
      expect(AppUpdater.compareVersions('0.10.0', '0.2.9'), greaterThan(0));
      expect(AppUpdater.compareVersions('0.2.1', 'v0.2.1'), 0);
      expect(AppUpdater.compareVersions('0.2.2-rc.1', '0.2.2'), lessThan(0));

      final sums = AppUpdater.parseSha256Sums(
        'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa  det-android.apk\n'
        'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb *det-windows-x64.zip\n',
      );
      expect(sums['det-android.apk'], 'a' * 64);
      expect(sums['det-windows-x64.zip'], 'b' * 64);

      final info = AppUpdater.parseReleaseJson(
        {
          'tag_name': 'v0.2.2',
          'html_url': 'https://github.com/vaaandark/det/releases/tag/v0.2.2',
          'body': '## Highlights\n- In-app updater',
          'assets': [
            {
              'name': 'det-android.apk',
              'browser_download_url': 'https://github.com/vaaandark/det/releases/download/v0.2.2/det-android.apk',
              'size': 170000000,
            },
            {
              'name': 'SHA256SUMS',
              'browser_download_url': 'https://github.com/vaaandark/det/releases/download/v0.2.2/SHA256SUMS',
              'size': 420,
            },
          ],
        },
        currentVersion: '0.2.1',
        isWebOverride: false,
        platformOverride: TargetPlatform.android,
      );
      expect(info.hasUpdate, isTrue);
      expect(info.latestTag, 'v0.2.2');
      expect(info.platformAsset?.name, 'det-android.apk');
      expect(info.checksumsAsset?.name, 'SHA256SUMS');
    },
  );

  testWidgets(
    'AppUpdateDialog renders release notes and persists skipped version',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final settings = await AppSettings.load();
      final info = AppUpdateInfo(
        currentVersion: '0.2.1',
        latestTag: 'v0.2.2',
        latestVersion: '0.2.2',
        hasUpdate: true,
        releaseNotes: '- Telegram link previews\n- In-app updater',
        htmlUrl: Uri.parse(
          'https://github.com/vaaandark/det/releases/tag/v0.2.2',
        ),
        platformAsset: ReleaseAsset(
          name: 'det-android.apk',
          downloadUrl: Uri.parse(
            'https://github.com/vaaandark/det/releases/download/v0.2.2/det-android.apk',
          ),
          size: 1024 * 1024 * 120,
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: DetTheme.build(DetThemeId.lime, Brightness.light),
          locale: const Locale('zh'),
          supportedLocales: const [Locale('en'), Locale('zh')],
          localizationsDelegates: detLocalizationsDelegates,
          home: Scaffold(
            body: AppUpdateDialog(info: info, settings: settings),
          ),
        ),
      );

      expect(find.text('发现新版本：v0.2.2'), findsOneWidget);
      expect(find.text('下载并安装'), findsOneWidget);
      expect(find.text('忽略此版本'), findsOneWidget);
      await tester.tap(find.text('忽略此版本'));
      await tester.pumpAndSettle();
      expect(settings.skippedUpdateTag, 'v0.2.2');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'AppUpdateDialog shows one-click Update & restart on writable desktop',
    (tester) async {
      final info = AppUpdateInfo(
        currentVersion: '0.2.5',
        latestTag: 'v0.2.6',
        latestVersion: '0.2.6',
        hasUpdate: true,
        releaseNotes: '- Desktop self-updater',
        htmlUrl: Uri.parse(
          'https://github.com/vaaandark/det/releases/tag/v0.2.6',
        ),
        platformAsset: ReleaseAsset(
          name: 'det-windows-x64.zip',
          downloadUrl: Uri.parse(
            'https://github.com/vaaandark/det/releases/download/v0.2.6/det-windows-x64.zip',
          ),
          size: 1024 * 1024 * 45,
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: DetTheme.build(DetThemeId.lime, Brightness.light),
          locale: const Locale('zh'),
          supportedLocales: const [Locale('en'), Locale('zh')],
          localizationsDelegates: detLocalizationsDelegates,
          home: Scaffold(
            body: AppUpdateDialog(info: info, canSelfUpdateOverride: true),
          ),
        ),
      );
      expect(find.text('更新并重启'), findsOneWidget);

      await tester.pumpWidget(
        MaterialApp(
          theme: DetTheme.build(DetThemeId.lime, Brightness.light),
          locale: const Locale('zh'),
          supportedLocales: const [Locale('en'), Locale('zh')],
          localizationsDelegates: detLocalizationsDelegates,
          home: Scaffold(
            body: AppUpdateDialog(info: info, canSelfUpdateOverride: false),
          ),
        ),
      );
      expect(find.text('下载更新包'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets('VerificationPage handles askSSSS and localized error codes', (
    tester,
  ) async {
    final client = (await tester.runAsync(
      () => _makeClient('det_ux_verify_ui'),
    ))!;
    final encryption = Encryption(client: client);
    final req = KeyVerification(
      encryption: encryption,
      userId: UserId('@alice:example.org'),
      deviceId: DeviceId('DEV999'),
    )..state = KeyVerificationState.askSSSS;

    await tester.pumpWidget(
      MaterialApp(
        theme: DetTheme.build(DetThemeId.lime, Brightness.light),
        locale: const Locale('zh'),
        supportedLocales: const [Locale('en'), Locale('zh')],
        localizationsDelegates: detLocalizationsDelegates,
        home: VerificationPage(request: req),
      ),
    );

    expect(find.text('解锁交叉签名'), findsOneWidget);
    expect(find.text('解锁并继续'), findsOneWidget);
    expect(find.text('跳过直接继续'), findsOneWidget);
    expect(tester.takeException(), isNull);

    req.canceledCode = 'm.timeout';
    req.setState(KeyVerificationState.error);
    await tester.pump();
    expect(find.text('验证已超时'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'ImageLightboxPage renders full-screen black viewer with metadata and save action',
    (tester) async {
      final png1x1 = Uint8List.fromList(const [
        137,
        80,
        78,
        71,
        13,
        10,
        26,
        10,
        0,
        0,
        0,
        13,
        73,
        72,
        68,
        82,
        0,
        0,
        0,
        1,
        0,
        0,
        0,
        1,
        8,
        6,
        0,
        0,
        0,
        31,
        21,
        196,
        137,
        0,
        0,
        0,
        10,
        73,
        68,
        65,
        84,
        120,
        156,
        99,
        0,
        1,
        0,
        0,
        5,
        0,
        1,
        13,
        10,
        45,
        180,
        0,
        0,
        0,
        0,
        73,
        69,
        78,
        68,
        174,
        66,
        96,
        130,
      ]);
      await tester.pumpWidget(
        MaterialApp(
          theme: DetTheme.build(DetThemeId.lime, Brightness.light),
          locale: const Locale('zh'),
          supportedLocales: const [Locale('en'), Locale('zh')],
          localizationsDelegates: detLocalizationsDelegates,
          home: ImageLightboxPage(
            bytes: png1x1,
            fileName: 'photo.png',
            dimensions: '1080 × 2400',
          ),
        ),
      );
      expect(find.text('photo.png'), findsOneWidget);
      expect(find.text('1080 × 2400'), findsOneWidget);
      expect(find.byIcon(Icons.download_rounded), findsOneWidget);
      expect(find.byType(InteractiveViewer), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  test('proxy parsing, bypass matching, and directive resolution', () {
    final bare = parseProxyAddress('127.0.0.1:7890');
    expect(bare, isNotNull);
    expect(bare!.hostPort, '127.0.0.1:7890');
    expect(bare.isSocks, isFalse);

    final withAuth = parseProxyAddress(
      'http://alice:s%40cret@proxy.local:8080',
    );
    expect(withAuth, isNotNull);
    expect(withAuth!.hostPort, 'proxy.local:8080');
    expect(withAuth.username, 'alice');
    expect(withAuth.password, 's@cret');

    final ipv6 = parseProxyAddress('[::1]:7890');
    expect(ipv6, isNotNull);
    expect(ipv6!.hostPort, '[::1]:7890');

    final socks = parseProxyAddress('socks5://127.0.0.1:1080');
    expect(socks, isNotNull);
    expect(socks!.isSocks, isTrue);

    expect(parseProxyAddress('not-a-proxy'), isNull);
    expect(parseProxyAddress('127.0.0.1:99999'), isNull);

    final winMap = parseWindowsProxyServer(
      'http=127.0.0.1:7890;https=127.0.0.1:7891',
      scheme: 'https',
    );
    expect(winMap?.hostPort, '127.0.0.1:7891');

    final rules = parseProxyBypassList(
      'localhost, 127.0.0.1; *.corp.local <local>',
    );
    expect(matchesProxyBypass('localhost', rules), isTrue);
    expect(matchesProxyBypass('api.corp.local', rules), isTrue);
    expect(matchesProxyBypass('intranet', rules), isTrue);
    expect(matchesProxyBypass('matrix.org', rules), isFalse);

    expect(
      resolveProxyDirective(
        uri: Uri.https('matrix.org', '/'),
        mode: ProxyMode.direct,
        customAddress: '127.0.0.1:7890',
        customBypass: '',
      ),
      'DIRECT',
    );
    expect(
      resolveProxyDirective(
        uri: Uri.https('matrix.org', '/'),
        mode: ProxyMode.custom,
        customAddress: '127.0.0.1:7890',
        customBypass: 'localhost, 127.0.0.1',
      ),
      'PROXY 127.0.0.1:7890; DIRECT',
    );
    expect(
      resolveProxyDirective(
        uri: Uri.http('127.0.0.1:8008', '/'),
        mode: ProxyMode.custom,
        customAddress: '127.0.0.1:7890',
        customBypass: 'localhost, 127.0.0.1',
      ),
      'DIRECT',
    );
    expect(
      resolveProxyDirective(
        uri: Uri.https('matrix.org', '/'),
        mode: ProxyMode.system,
        customAddress: '',
        customBypass: '',
        systemServer: '127.0.0.1:7897',
        systemBypass: 'localhost;<local>',
      ),
      'PROXY 127.0.0.1:7897; DIRECT',
    );
  });

  test('AppSettings persists proxy mode, address, and bypass list', () async {
    SharedPreferences.setMockInitialValues({});
    final settings = await AppSettings.load();
    expect(settings.proxyMode, ProxyMode.system);
    expect(settings.proxyAddress, isEmpty);

    await settings.setProxy(
      mode: ProxyMode.custom,
      address: ' 127.0.0.1:7890 ',
      bypass: 'localhost, *.local',
    );
    final reloaded = await AppSettings.load();
    expect(reloaded.proxyMode, ProxyMode.custom);
    expect(reloaded.proxyAddress, '127.0.0.1:7890');
    expect(reloaded.proxyBypass, 'localhost, *.local');
  });

  test('Windows theme uses ClearType native fonts without faux-bold body', () {
    final win = DetTheme.build(
      DetThemeId.lime,
      Brightness.light,
      platform: TargetPlatform.windows,
    );
    expect(win.textTheme.bodyMedium?.fontFamily, 'Segoe UI');
    expect(
      win.textTheme.bodyMedium?.fontFamilyFallback?.first,
      'Microsoft YaHei UI',
    );
    expect(win.textTheme.bodyMedium?.fontWeight, FontWeight.w400);
    expect(win.visualDensity, VisualDensity.compact);

    final android = DetTheme.build(
      DetThemeId.lime,
      Brightness.light,
      platform: TargetPlatform.android,
    );
    expect(android.textTheme.bodyMedium?.fontFamily, 'Inter');
    expect(
      android.textTheme.bodyMedium?.fontFamilyFallback,
      containsAllInOrder(['DetEmoji', 'Noto Color Emoji', 'DetCJK']),
    );
    expect(android.visualDensity, VisualDensity.standard);
  });

  test('summarizeReactions deduplicates sender, excludes redactions, and exposes all own ids', () async {
    final client = await _makeClient('det_ux_react');
    final room = Room(id: RoomId('!react:example.org'), client: client);
    final target = Event(
      eventId: EventId('\$msg1'),
      room: room,
      type: EventTypes.Message,
      senderId: UserId('@jyi:example.org'),
      originServerTs: DateTime.now(),
      content: {'msgtype': MessageTypes.Text, 'body': 'hello'},
      unsigned: {
        'm.relations': {
          'm.annotation': {
            'chunk': [
              {'type': 'm.reaction', 'key': '❤️', 'count': 1},
            ],
          },
        },
      },
    );
    final mine1 = Event(
      eventId: EventId('\$r1'),
      room: room,
      type: EventTypes.Reaction,
      senderId: UserId('@me:example.org'),
      originServerTs: DateTime.now(),
      content: {
        'm.relates_to': {
          'rel_type': RelationshipTypes.reaction,
          'event_id': '\$msg1',
          'key': '❤️',
        },
      },
    );
    final mine2 = Event(
      eventId: EventId('\$r2'),
      room: room,
      type: EventTypes.Reaction,
      senderId: UserId('@me:example.org'),
      originServerTs: DateTime.now(),
      content: {
        'm.relates_to': {
          'rel_type': RelationshipTypes.reaction,
          'event_id': '\$msg1',
          'key': '❤️',
        },
      },
    );
    final timeline = await room.getTimeline();
    timeline.events.addAll([mine2, mine1, target]);

    // Two duplicate reactions from @me still count as 1 user, and both IDs
    // are returned so toggling off cancels all of them cleanly.
    final active = summarizeReactions(
      targetEvent: target,
      timeline: timeline,
      myUserId: '@me:example.org',
    );
    expect(active, hasLength(1));
    expect(active.first.key, '❤️');
    expect(active.first.count, 1);
    expect(active.first.mine, isTrue);
    expect(
      active.first.mineEventIds,
      containsAll([EventId('\$r1'), EventId('\$r2')]),
    );

    // Once redacted, the stale chunk count of 1 is decremented to 0 so the
    // chip disappears immediately.
    final redaction1 = Event(
      eventId: EventId('\$red1'),
      room: room,
      type: EventTypes.Redaction,
      senderId: UserId('@me:example.org'),
      originServerTs: DateTime.now(),
      redacts: EventId('\$r1'),
      content: {},
    );
    final redaction2 = Event(
      eventId: EventId('\$red2'),
      room: room,
      type: EventTypes.Redaction,
      senderId: UserId('@me:example.org'),
      originServerTs: DateTime.now(),
      redacts: EventId('\$r2'),
      content: {},
    );
    timeline.events.insertAll(0, [redaction2, redaction1]);
    final after = summarizeReactions(
      targetEvent: target,
      timeline: timeline,
      myUserId: '@me:example.org',
    );
    expect(after, isEmpty);
  });

  test('sanitizeRecoveryKeyInput and formatRecoveryError handle edge cases', () {
    // 48-char Es... recovery key with zero-width chars, quotes, hyphens, newlines
    final raw =
        '\uFEFF"EsT1-2345 6789\nABCD EFGH JKLM NPQR STUV WXYZ abcd efgh ijkm"\u200B';
    final cleaned = sanitizeRecoveryKeyInput(raw);
    expect(cleaned.length, 48);
    expect(cleaned.startsWith('EsT1'), isTrue);
    expect(SSSS.looksLikeRecoveryKey(cleaned), isTrue);

    // Arbitrary passphrase stays intact
    expect(
      sanitizeRecoveryKeyInput('  my secret pass-phrase  '),
      'my secret pass-phrase',
    );

    final l10n = AppLocalizationsZh();
    expect(
      formatRecoveryError(InvalidPassphraseException('Incorrect parity'), l10n),
      l10n.recoveryKeyFormatError,
    );
    expect(
      formatRecoveryError(InvalidPassphraseException('Inalid key'), l10n),
      l10n.recoveryKeyMismatchError,
    );
    expect(
      formatRecoveryError(
        InvalidPassphraseException(
          'Tried to unlock with passphrase while key does not have a passphrase',
        ),
        l10n,
      ),
      l10n.recoveryKeyNoPassphraseError,
    );
  });

  test('Web theme uses bundled fonts and SnackBar inherits CJK fallback', () {
    final webOnWin = DetTheme.build(
      DetThemeId.lime,
      Brightness.dark,
      platform: TargetPlatform.windows,
      isWeb: true,
    );
    expect(webOnWin.textTheme.bodyMedium?.fontFamily, 'Inter');
    expect(webOnWin.textTheme.bodyMedium?.fontFamilyFallback?.first, 'DetCJK');
    expect(webOnWin.snackBarTheme.contentTextStyle?.fontFamily, 'Inter');
    expect(
      webOnWin.snackBarTheme.contentTextStyle?.fontFamilyFallback,
      contains('DetCJK'),
    );
  });

  test(
    'Windows theme prioritizes color emoji over monochrome Segoe UI Symbol',
    () {
      final winTheme = DetTheme.build(
        DetThemeId.lime,
        Brightness.light,
        platform: TargetPlatform.windows,
        isWeb: false,
      );
      final fallback =
          winTheme.textTheme.bodyMedium?.fontFamilyFallback ?? const [];
      expect(fallback.first, 'Microsoft YaHei UI');
      final emojiIdx = fallback.indexOf('DetEmoji');
      final segEmojiIdx = fallback.indexOf('Segoe UI Emoji');
      final symbolIdx = fallback.indexOf('Segoe UI Symbol');
      expect(emojiIdx, greaterThan(0));
      expect(segEmojiIdx, greaterThan(0));
      expect(symbolIdx, greaterThan(emojiIdx));
      expect(symbolIdx, greaterThan(segEmojiIdx));
    },
  );

  testWidgets(
    'menuPositionAt offsets away from cursor and flips near right edge',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      late RelativeRect leftRect;
      late RelativeRect rightRect;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) {
              leftRect = menuPositionAt(context, const Offset(300, 200));
              rightRect = menuPositionAt(context, const Offset(1200, 200));
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      // Normal click shifts right & down so the pointer doesn't hover item 1.
      expect(leftRect.left, greaterThan(300));
      expect(leftRect.top, greaterThan(200));
      // Near right edge flips left of the pointer instead of clamping under it.
      expect(rightRect.left, lessThan(1200 - 150));
    },
  );

  testWidgets('SpoilerText excludes hidden text from semantics until tapped', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    try {
      await tester.pumpWidget(
        MaterialApp(
          theme: DetTheme.build(DetThemeId.lime, Brightness.dark),
          home: const Scaffold(
            body: Center(child: SpoilerText(text: 'top-secret')),
          ),
        ),
      );
      expect(find.bySemanticsLabel('spoiler'), findsOneWidget);
      expect(find.bySemanticsLabel('top-secret'), findsNothing);

      await tester.tap(find.byType(SpoilerText));
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel('top-secret'), findsOneWidget);
    } finally {
      handle.dispose();
    }
  });

  test('Android theme prioritizes color emoji ahead of DetCJK fallback', () {
    final fallback = DetTheme.fontFallbackFor(
      TargetPlatform.android,
      isWeb: false,
    );
    expect(fallback.first, 'DetEmoji');
    expect(
      fallback.indexOf('Noto Color Emoji'),
      lessThan(fallback.indexOf('DetCJK')),
    );
    final emojiStyle = DetTheme.emojiTextStyle(22);
    expect(emojiStyle.fontFamily, 'DetEmoji');
    expect(emojiStyle.fontFamilyFallback, contains('Noto Color Emoji'));
  });

  testWidgets('ExplorePage stacks search inputs cleanly on 360px phone', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 740);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final client = (await tester.runAsync(
      () => _makeClient('explore_narrow_phone'),
    ))!;

    await tester.pumpWidget(
      MaterialApp(
        theme: DetTheme.build(DetThemeId.lime, Brightness.dark),
        localizationsDelegates: detLocalizationsDelegates,
        supportedLocales: const [Locale('en')],
        home: ExploreRoomsPage(client: client, onOpenRoom: (_) {}),
      ),
    );
    await tester.pump();

    final fields = tester.widgetList<TextField>(find.byType(TextField));
    expect(fields.length, 2);
    final queryRect = tester.getRect(find.byType(TextField).first);
    final serverRect = tester.getRect(find.byType(TextField).last);
    // Stacked vertically rather than squeezed onto one horizontal row.
    expect(serverRect.top, greaterThan(queryRect.bottom));
    expect(serverRect.width, greaterThan(160));
    expect(tester.takeException(), isNull);
  });

  testWidgets('showAdaptiveSheet uses rounded top corners on mobile', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    late BuildContext hostContext;
    await tester.pumpWidget(
      MaterialApp(
        theme: DetTheme.build(DetThemeId.lime, Brightness.dark),
        home: Scaffold(
          body: Builder(
            builder: (context) {
              hostContext = context;
              return const SizedBox.shrink();
            },
          ),
        ),
      ),
    );

    showAdaptiveSheet<void>(
      context: hostContext,
      builder: (_) => const SizedBox(height: 160, child: Text('Mobile sheet')),
    );
    await tester.pumpAndSettle();

    expect(find.text('Mobile sheet'), findsOneWidget);
    final sheet = tester.widget<BottomSheet>(find.byType(BottomSheet));
    expect(sheet.clipBehavior, Clip.antiAlias);
    expect(sheet.shape, isA<RoundedRectangleBorder>());
  });

  test('RoomDrafts persists, restores, and clears per-room drafts', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final drafts = RoomDrafts.instance;
    drafts.resetForTest();

    await drafts.ensureLoaded();
    expect(drafts.get('!r1:example.org', userId: '@me:example.org'), isNull);

    drafts.set('!r1:example.org', 'half written', userId: '@me:example.org');
    expect(
      drafts.get('!r1:example.org', userId: '@me:example.org'),
      'half written',
    );
    expect(drafts.get('!r1:example.org', userId: '@other:example.org'), isNull);
    await drafts.flush();

    drafts.resetForTest();
    await drafts.ensureLoaded();
    expect(
      drafts.get('!r1:example.org', userId: '@me:example.org'),
      'half written',
    );

    drafts.clear('!r1:example.org', userId: '@me:example.org');
    await drafts.flush();
    expect(drafts.get('!r1:example.org', userId: '@me:example.org'), isNull);
  });

  testWidgets('RoomInfoPage shows quick action tiles on 390px phone', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final client = (await tester.runAsync(
      () => _makeClient('room_info_quick_actions'),
    ))!;
    final room = Room(id: RoomId('!info:example.org'), client: client);

    await tester.pumpWidget(
      MaterialApp(
        theme: DetTheme.build(DetThemeId.lime, Brightness.dark),
        localizationsDelegates: detLocalizationsDelegates,
        supportedLocales: const [Locale('en')],
        home: RoomInfoPage(room: room),
      ),
    );
    await tester.pump();

    expect(find.text('Favourite'), findsOneWidget);
    expect(find.text('Mute'), findsOneWidget);
    expect(find.text('Share link'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'showReactionDetailsSheet lists reactors and triggers own-reaction removal',
    (tester) async {
      final client = (await tester.runAsync(
        () => _makeClient('reaction_details_sheet'),
      ))!;
      final room = Room(id: RoomId('!reacts:example.org'), client: client);

      late BuildContext hostContext;
      String? toggledKey;
      await tester.pumpWidget(
        MaterialApp(
          theme: DetTheme.build(DetThemeId.lime, Brightness.dark),
          localizationsDelegates: detLocalizationsDelegates,
          supportedLocales: const [Locale('en')],
          home: Scaffold(
            body: Builder(
              builder: (context) {
                hostContext = context;
                return const SizedBox.shrink();
              },
            ),
          ),
        ),
      );

      final summaries = [
        ReactionSummary(
          '👍',
          2,
          false,
          const [],
          senders: [
            ReactionSender('@alice:example.org', time: DateTime(2026, 1, 1)),
            ReactionSender('@bob:example.org', time: DateTime(2026, 1, 2)),
          ],
        ),
        ReactionSummary(
          '❤️',
          1,
          false,
          const [],
          senders: [
            ReactionSender('@carol:example.org', time: DateTime(2026, 1, 3)),
          ],
        ),
      ];

      showReactionDetailsSheet(
        context: hostContext,
        room: room,
        summaries: summaries,
        initialKey: '👍',
        onToggleReaction: (key) async => toggledKey = key,
      );
      await tester.pumpAndSettle();

      expect(find.text('Reactions'), findsOneWidget);
      expect(find.text('@alice:example.org'), findsOneWidget);
      expect(find.text('@bob:example.org'), findsOneWidget);

      await tester.tap(find.text('❤️'));
      await tester.pumpAndSettle();
      expect(find.text('@carol:example.org'), findsOneWidget);
      expect(toggledKey, isNull);
      await tester.pump(const Duration(seconds: 11));
    },
  );

  testWidgets('ReadReceiptsRow renders compact stack and opens Read by sheet', (
    tester,
  ) async {
    final client = (await tester.runAsync(
      () => _makeClient('read_receipts_sheet'),
    ))!;
    final room = Room(id: RoomId('!receipts:example.org'), client: client);
    final receipts = [
      Receipt(
        User(UserId('@alice:example.org'), room: room, displayName: 'Alice'),
        DateTime(2026, 12, 10, 3, 45),
      ),
      Receipt(
        User(UserId('@bob:example.org'), room: room, displayName: 'Bob'),
        DateTime(2026, 12, 10, 3, 46),
      ),
      Receipt(
        User(UserId('@carol:example.org'), room: room, displayName: 'Carol'),
        DateTime(2026, 12, 10, 3, 47),
      ),
      Receipt(
        User(UserId('@dave:example.org'), room: room, displayName: 'Dave'),
        DateTime(2026, 12, 10, 3, 48),
      ),
    ];

    await tester.pumpWidget(
      MaterialApp(
        theme: DetTheme.build(DetThemeId.lime, Brightness.dark),
        localizationsDelegates: detLocalizationsDelegates,
        supportedLocales: const [Locale('en')],
        home: Scaffold(
          body: Builder(
            builder: (context) => ReadReceiptsRow(
              room: room,
              receipts: receipts,
              onTap: () => showReadReceiptsSheet(
                context: context,
                room: room,
                receipts: receipts,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('+1'), findsOneWidget);
    await tester.tap(find.byType(ReadReceiptsRow));
    await tester.pumpAndSettle();

    expect(find.text('Read by 4'), findsOneWidget);
    expect(find.text('Alice'), findsOneWidget);
    expect(find.text('Dave'), findsOneWidget);
  });

  test(
    'AppLockService hashes PIN with salt, enforces timeout, and unlocks',
    () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      SecureStore.setBackendForTest(MemorySecureKeyValueStore());
      final lock = AppLockService.instance;
      lock.resetForTest(pbkdf2Iterations: 1000);
      addTearDown(() {
        lock.resetForTest();
        SecureStore.setBackendForTest(null);
      });
      await lock.ensureLoaded();
      expect(lock.enabled, isFalse);
      expect(lock.locked, isFalse);

      await lock.setPin('1357');
      expect(lock.enabled, isTrue);
      expect(lock.locked, isFalse);
      expect(lock.verifyPin('1357'), isTrue);
      expect(lock.verifyPin('0000'), isFalse);

      await lock.setTimeoutSeconds(60);
      final t0 = DateTime(2026, 12, 10, 4, 0, 0);
      lock.onAppBackgrounded(now: t0);
      lock.onAppResumed(now: t0.add(const Duration(seconds: 30)));
      expect(lock.locked, isFalse);

      lock.onAppBackgrounded(now: t0);
      lock.onAppResumed(now: t0.add(const Duration(seconds: 65)));
      expect(lock.locked, isTrue);

      expect(lock.unlockWithPin('9999'), isFalse);
      expect(lock.locked, isTrue);
      expect(lock.unlockWithPin('1357'), isTrue);
      expect(lock.locked, isFalse);

      await lock.disable();
      expect(lock.enabled, isFalse);
    },
  );

  testWidgets('AppLockGate blocks content when locked and unlocks via keypad', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    SecureStore.setBackendForTest(MemorySecureKeyValueStore());
    final lock = AppLockService.instance;
    lock.resetForTest(pbkdf2Iterations: 1000);
    await lock.ensureLoaded();
    await lock.setPin('2468');
    lock.lockNow();
    addTearDown(() {
      lock.resetForTest();
      SecureStore.setBackendForTest(null);
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: DetTheme.build(DetThemeId.lime, Brightness.dark),
        localizationsDelegates: detLocalizationsDelegates,
        supportedLocales: const [Locale('en')],
        home: const AppLockGate(
          child: Scaffold(body: Center(child: Text('Unlocked Body'))),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('Enter PIN to unlock det'), findsOneWidget);
    for (final digit in ['2', '4', '6', '8']) {
      await tester.tap(find.text(digit));
      await tester.pump();
    }
    expect(find.text('Enter PIN to unlock det'), findsNothing);
    expect(find.text('Unlocked Body'), findsOneWidget);
  });

  test('ShareReceiver delivers pending external shares once', () {
    final receiver = ShareReceiver.instance;
    receiver.resetForTest();
    expect(receiver.takePending(), isNull);

    receiver.injectForTest(const IncomingShare(text: 'https://example.org'));
    final first = receiver.takePending();
    expect(first?.text, 'https://example.org');
    expect(receiver.takePending(), isNull);
  });

  testWidgets('QrCodeView renders text and raw binary Matrix QR payloads', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: DetTheme.build(DetThemeId.lime, Brightness.dark),
        home: Scaffold(
          body: Column(
            children: [
              const QrCodeView.text(
                data: 'https://matrix.to/#/@det:example.org',
                size: 160,
              ),
              QrCodeView.bytes(
                bytes: Uint8List.fromList([
                  0x4D,
                  0x41,
                  0x54,
                  0x52,
                  0x49,
                  0x58,
                  0x02,
                  0x00,
                  0x01,
                  0x02,
                ]),
                size: 160,
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.byType(QrCodeView), findsNWidgets(2));
    expect(tester.takeException(), isNull);
  });

  test(
    'shouldReconnectOnResume handles offline, pause duration, and errors',
    () {
      expect(
        shouldReconnectOnResume(
          pausedDuration: const Duration(minutes: 5),
          currentState: SyncConnectionState.offline,
          isOnline: false,
        ),
        isFalse,
      );
      expect(
        shouldReconnectOnResume(
          pausedDuration: const Duration(milliseconds: 500),
          currentState: SyncConnectionState.connected,
          isOnline: true,
        ),
        isFalse,
      );
      expect(
        shouldReconnectOnResume(
          pausedDuration: const Duration(seconds: 3),
          currentState: SyncConnectionState.connected,
          isOnline: true,
          isMobile: true,
        ),
        isFalse,
      );
      expect(
        shouldReconnectOnResume(
          pausedDuration: const Duration(seconds: 6),
          currentState: SyncConnectionState.connected,
          isOnline: true,
          isMobile: true,
        ),
        isTrue,
      );
      expect(
        shouldReconnectOnResume(
          pausedDuration: const Duration(seconds: 20),
          currentState: SyncConnectionState.connected,
          isOnline: true,
          isMobile: false,
        ),
        isFalse,
      );
      expect(
        shouldReconnectOnResume(
          pausedDuration: const Duration(seconds: 65),
          currentState: SyncConnectionState.connected,
          isOnline: true,
          isMobile: false,
        ),
        isTrue,
      );
      expect(
        shouldReconnectOnResume(
          pausedDuration: null,
          currentState: SyncConnectionState.connected,
          isOnline: true,
          isMobile: true,
          lastSyncedAge: const Duration(seconds: 45),
        ),
        isTrue,
      );
      expect(
        shouldReconnectOnResume(
          pausedDuration: null,
          currentState: SyncConnectionState.error,
          isOnline: true,
          isMobile: false,
        ),
        isTrue,
      );
    },
  );

  test(
    'shouldReconnectOnNetworkChange detects recovery and WiFi/5G handoff',
    () {
      expect(
        shouldReconnectOnNetworkChange(
          wasOnline: true,
          isOnline: false,
          previousNetworkId: '100',
          nextNetworkId: null,
          previousTransport: 'wifi',
          nextTransport: 'none',
        ),
        isFalse,
      );
      expect(
        shouldReconnectOnNetworkChange(
          wasOnline: false,
          isOnline: true,
          previousNetworkId: null,
          nextNetworkId: '101',
          previousTransport: 'none',
          nextTransport: 'cellular',
        ),
        isTrue,
      );
      expect(
        shouldReconnectOnNetworkChange(
          wasOnline: true,
          isOnline: true,
          wasValidated: false,
          isValidated: true,
          previousNetworkId: '101',
          nextNetworkId: '101',
          previousTransport: 'wifi',
          nextTransport: 'wifi',
        ),
        isTrue,
      );
      expect(
        shouldReconnectOnNetworkChange(
          wasOnline: true,
          isOnline: true,
          previousNetworkId: '100',
          nextNetworkId: '101',
          previousTransport: 'wifi',
          nextTransport: 'cellular',
        ),
        isTrue,
      );
      expect(
        shouldReconnectOnNetworkChange(
          wasOnline: true,
          isOnline: true,
          previousNetworkId: '100',
          nextNetworkId: '100',
          previousTransport: 'wifi',
          nextTransport: 'wifi',
        ),
        isFalse,
      );
    },
  );

  test('shouldAutoLoadHistory paginates sparse rooms up to page cap', () {
    expect(
      shouldAutoLoadHistory(
        visibleCount: 0,
        canRequestHistory: true,
        loading: false,
        pagesFetched: 0,
      ),
      isTrue,
    );
    expect(
      shouldAutoLoadHistory(
        visibleCount: 25,
        canRequestHistory: true,
        loading: false,
        pagesFetched: 0,
      ),
      isFalse,
    );
    expect(
      shouldAutoLoadHistory(
        visibleCount: 2,
        canRequestHistory: false,
        loading: false,
        pagesFetched: 0,
      ),
      isFalse,
    );
    expect(
      shouldAutoLoadHistory(
        visibleCount: 2,
        canRequestHistory: true,
        loading: false,
        pagesFetched: 4,
      ),
      isFalse,
    );
  });

  testWidgets('ConnectionStatusBanner hides when synced and shows offline', (
    tester,
  ) async {
    final client = (await tester.runAsync(() => _makeClient('det_ux_net')))!;
    final controller = DetNetworkController.instance;
    controller.setTestState(
      isOnline: true,
      state: SyncConnectionState.connected,
    );
    addTearDown(
      () => controller.setTestState(
        isOnline: true,
        state: SyncConnectionState.connected,
      ),
    );

    final l10n = AppLocalizationsZh();
    await tester.pumpWidget(
      MaterialApp(
        theme: DetTheme.build(DetThemeId.lime, Brightness.light),
        locale: const Locale('zh'),
        supportedLocales: const [Locale('zh')],
        localizationsDelegates: detLocalizationsDelegates,
        home: Scaffold(body: ConnectionStatusBanner(client: client)),
      ),
    );
    await tester.pump();
    expect(find.text(l10n.connectionOffline), findsNothing);

    controller.setTestState(
      isOnline: false,
      state: SyncConnectionState.offline,
    );
    await tester.pump();
    expect(find.text(l10n.connectionOffline), findsOneWidget);
    expect(find.text(l10n.reconnectNow), findsOneWidget);
  });

  testWidgets('AttachmentAudio and AttachmentVideo render lazily before tap', (
    tester,
  ) async {
    final client = (await tester.runAsync(() => _makeClient('det_ux_lazy')))!;
    final room = Room(id: RoomId('!lazy:example.org'), client: client);
    final voiceEvent = Event(
      type: EventTypes.Message,
      eventId: EventId(r'$voice1'),
      senderId: UserId('@alice:example.org'),
      originServerTs: DateTime.now(),
      room: room,
      content: {
        'msgtype': MessageTypes.Audio,
        'body': 'voice.ogg',
        'url': 'mxc://example.org/voice',
        'org.matrix.msc3245.voice': <String, Object?>{},
        'org.matrix.msc1767.audio': {'duration': 12000},
        'info': {'duration': 12000, 'mimetype': 'audio/ogg'},
      },
    );
    final videoEvent = Event(
      type: EventTypes.Message,
      eventId: EventId(r'$video1'),
      senderId: UserId('@alice:example.org'),
      originServerTs: DateTime.now(),
      room: room,
      content: {
        'msgtype': MessageTypes.Video,
        'body': 'clip.mp4',
        'url': 'mxc://example.org/clip',
        'info': {'w': 1280, 'h': 720, 'duration': 45000, 'size': 2097152},
      },
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: DetTheme.build(DetThemeId.lime, Brightness.dark),
        locale: const Locale('zh'),
        localizationsDelegates: detLocalizationsDelegates,
        home: Scaffold(
          body: Column(
            children: [
              AttachmentAudio(event: voiceEvent),
              AttachmentVideo(event: videoEvent),
            ],
          ),
        ),
      ),
    );
    await tester.pump();

    // Neither widget should eagerly spin a loader before user tap.
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.byIcon(Icons.play_arrow), findsOneWidget);
    expect(find.byIcon(Icons.play_arrow_rounded), findsOneWidget);
    expect(find.textContaining('0:12'), findsOneWidget);
    expect(find.text('clip.mp4'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('previewFor shows deleted label for redacted last event', () async {
    final client = await _makeClient('det_ux_preview');
    final room = Room(id: RoomId('!redacted:example.org'), client: client);
    final redacted = Event(
      type: EventTypes.Message,
      eventId: EventId(r'$redacted1'),
      senderId: UserId('@alice:example.org'),
      originServerTs: DateTime.now(),
      room: room,
      content: const <String, Object?>{},
      unsigned: {
        'redacted_because': {
          'type': EventTypes.Redaction,
          'sender': '@alice:example.org',
        },
      },
    );
    final roomWithLast = Room(
      id: RoomId('!redacted:example.org'),
      client: client,
      lastEvent: redacted,
    );
    final l10n = AppLocalizationsZh();
    expect(previewFor(roomWithLast, l10n), contains(l10n.messageDeleted));
  });

  test(
    'imageDecodeCacheWidth bounds mobile RAM and preserves animated images',
    () {
      expect(
        imageDecodeCacheWidth(
          logicalWidth: 240,
          devicePixelRatio: 3.0,
          mimeType: 'image/jpeg',
        ),
        720,
      );
      expect(
        imageDecodeCacheWidth(
          logicalWidth: 24,
          devicePixelRatio: 1.0,
          mimeType: 'image/png',
        ),
        64,
      );
      expect(
        imageDecodeCacheWidth(
          logicalWidth: 900,
          devicePixelRatio: 3.0,
          mimeType: 'image/png',
        ),
        1600,
      );
      expect(
        imageDecodeCacheWidth(
          logicalWidth: 240,
          devicePixelRatio: 3.0,
          mimeType: 'image/gif',
        ),
        isNull,
      );
      expect(
        imageDecodeCacheWidth(
          logicalWidth: 240,
          devicePixelRatio: 3.0,
          mimeType: 'image/webp',
        ),
        isNull,
      );
    },
  );

  test('UrlPreviewService.clearNegativeCache drops failed lookups only', () {
    UrlPreviewService.clearCache();
    final okUrl = Uri.parse('https://example.org/ok');
    final failedUrl = Uri.parse('https://example.org/offline');
    UrlPreviewService.prime(
      okUrl,
      UrlPreviewData(url: okUrl, title: 'Example'),
    );
    UrlPreviewService.prime(failedUrl, null);
    expect(UrlPreviewService.hasCached(okUrl), isTrue);
    expect(UrlPreviewService.hasCached(failedUrl), isTrue);

    UrlPreviewService.clearNegativeCache();
    expect(UrlPreviewService.hasCached(okUrl), isTrue);
    expect(UrlPreviewService.hasCached(failedUrl), isFalse);
  });

  testWidgets('ImageLightboxPage forces light system icons on black backdrop', (
    tester,
  ) async {
    final pngBytes = Uint8List.fromList(const [
      137,
      80,
      78,
      71,
      13,
      10,
      26,
      10,
      0,
      0,
      0,
      13,
      73,
      72,
      68,
      82,
      0,
      0,
      0,
      1,
      0,
      0,
      0,
      1,
      8,
      6,
      0,
      0,
      0,
      31,
      21,
      196,
      137,
      0,
      0,
      0,
      13,
      73,
      68,
      65,
      84,
      120,
      156,
      99,
      248,
      255,
      255,
      63,
      0,
      5,
      254,
      2,
      254,
      167,
      53,
      129,
      132,
      0,
      0,
      0,
      0,
      73,
      69,
      78,
      68,
      174,
      66,
      96,
      130,
    ]);
    await tester.pumpWidget(
      MaterialApp(
        theme: DetTheme.build(DetThemeId.lime, Brightness.light),
        locale: const Locale('zh'),
        supportedLocales: const [Locale('zh')],
        localizationsDelegates: detLocalizationsDelegates,
        home: ImageLightboxPage(
          bytes: pngBytes,
          fileName: 'photo.png',
          dimensions: '1080 × 2400',
        ),
      ),
    );
    await tester.pump();
    final region = tester.widget<AnnotatedRegion<SystemUiOverlayStyle>>(
      find.byType(AnnotatedRegion<SystemUiOverlayStyle>).first,
    );
    expect(region.value.statusBarIconBrightness, Brightness.light);
    expect(region.value.systemNavigationBarColor, Colors.black);
    expect(find.text('photo.png'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'ImageLightboxPage.gallery swipes between room photos with counter',
    (tester) async {
      final pngBytes = Uint8List.fromList(const [
        137,
        80,
        78,
        71,
        13,
        10,
        26,
        10,
        0,
        0,
        0,
        13,
        73,
        72,
        68,
        82,
        0,
        0,
        0,
        1,
        0,
        0,
        0,
        1,
        8,
        6,
        0,
        0,
        0,
        31,
        21,
        196,
        137,
        0,
        0,
        0,
        13,
        73,
        68,
        65,
        84,
        120,
        156,
        99,
        248,
        255,
        255,
        63,
        0,
        5,
        254,
        2,
        254,
        167,
        53,
        129,
        132,
        0,
        0,
        0,
        0,
        73,
        69,
        78,
        68,
        174,
        66,
        96,
        130,
      ]);
      final client = (await tester.runAsync(() => _makeClient('det_ux_gal')))!;
      final room = Room(id: RoomId('!gal:example.org'), client: client);
      final file1 = MatrixImageFile(
        bytes: pngBytes,
        name: 'first.png',
        mimeType: 'image/png',
      );
      final file2 = MatrixImageFile(
        bytes: pngBytes,
        name: 'second.png',
        mimeType: 'image/png',
      );
      primeAttachmentCache(r'$img1', file1);
      primeAttachmentCache(r'$img2', file2);

      final ev1 = Event(
        type: EventTypes.Message,
        eventId: EventId(r'$img1'),
        senderId: UserId('@alice:example.org'),
        originServerTs: DateTime.now(),
        room: room,
        content: {
          'msgtype': MessageTypes.Image,
          'body': 'first.png',
          'info': {'w': 800, 'h': 600},
        },
      );
      final ev2 = Event(
        type: EventTypes.Message,
        eventId: EventId(r'$img2'),
        senderId: UserId('@alice:example.org'),
        originServerTs: DateTime.now(),
        room: room,
        content: {
          'msgtype': MessageTypes.Image,
          'body': 'second.png',
          'info': {'w': 1024, 'h': 768},
        },
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: DetTheme.build(DetThemeId.lime, Brightness.dark),
          locale: const Locale('zh'),
          supportedLocales: const [Locale('zh')],
          localizationsDelegates: detLocalizationsDelegates,
          home: ImageLightboxPage.gallery(events: [ev1, ev2], initialIndex: 0),
        ),
      );
      await tester.pump();
      expect(find.text('first.png'), findsOneWidget);
      expect(find.text('1 / 2 · 800 × 600'), findsOneWidget);

      await tester.drag(find.byType(PageView), const Offset(-500, 0));
      await tester.pumpAndSettle();
      expect(find.text('second.png'), findsOneWidget);
      expect(find.text('2 / 2 · 1024 × 768'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  test(
    'RecentEmojis records MRU order and persists via SharedPreferences',
    () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final recent = RecentEmojis.instance;
      recent.resetForTest();
      addTearDown(recent.resetForTest);

      await recent.ensureLoaded();
      expect(recent.emojis, isEmpty);

      await recent.record('🔥');
      await recent.record('😂');
      await recent.record('🔥');
      expect(recent.emojis, ['🔥', '😂']);

      // Verify persistence across cold reload.
      recent.resetForTest();
      await recent.ensureLoaded();
      expect(recent.emojis, ['🔥', '😂']);
    },
  );

  test('parseUnifiedPushPayload extracts fields and rejects invalid input', () {
    final valid = Uint8List.fromList(
      utf8.encode(
        jsonEncode({
          'notification': {
            'room_id': '!chat:example.org',
            'event_id': r'$ev1',
            'room_name': 'General',
            'sender_display_name': 'Alice',
            'content': {'body': 'Hello!'},
          },
        }),
      ),
    );
    final parsed = parseUnifiedPushPayload(valid);
    expect(parsed, isNotNull);
    expect(parsed!.roomId, '!chat:example.org');
    expect(parsed.eventId, r'$ev1');
    expect(parsed.roomName, 'General');
    expect(parsed.senderName, 'Alice');
    expect(parsed.body, 'Hello!');

    expect(
      parseUnifiedPushPayload(Uint8List.fromList(utf8.encode('not json'))),
      isNull,
    );
    expect(
      parseUnifiedPushPayload(
        Uint8List.fromList(utf8.encode(jsonEncode({'notification': {}}))),
      ),
      isNull,
    );
  });

  test(
    'nextPlaybackSpeed and formatPlaybackSpeed cycle 1x -> 1.5x -> 2x -> 1x',
    () {
      expect(formatPlaybackSpeed(1.0), '1x');
      final s1 = nextPlaybackSpeed(1.0);
      expect(s1, 1.5);
      expect(formatPlaybackSpeed(s1), '1.5x');
      final s2 = nextPlaybackSpeed(s1);
      expect(s2, 2.0);
      expect(formatPlaybackSpeed(s2), '2x');
      final s3 = nextPlaybackSpeed(s2);
      expect(s3, 1.0);
      expect(formatPlaybackSpeed(s3), '1x');
    },
  );

  testWidgets('AttachmentAudio toggles shared playback speed chip', (
    tester,
  ) async {
    ActiveMediaCoordinator.playbackSpeed.value = 1.0;
    addTearDown(() => ActiveMediaCoordinator.playbackSpeed.value = 1.0);
    final client = (await tester.runAsync(() => _makeClient('det_ux_speed')))!;
    final room = Room(id: RoomId('!spd:example.org'), client: client);
    final voiceEvent = Event(
      type: EventTypes.Message,
      eventId: EventId(r'$voice_spd'),
      senderId: UserId('@alice:example.org'),
      originServerTs: DateTime.now(),
      room: room,
      content: {
        'msgtype': MessageTypes.Audio,
        'body': 'voice.ogg',
        'url': 'mxc://example.org/voice',
        'org.matrix.msc3245.voice': <String, Object?>{},
        'info': {'duration': 20000, 'mimetype': 'audio/ogg'},
      },
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: DetTheme.build(DetThemeId.lime, Brightness.dark),
        locale: const Locale('zh'),
        supportedLocales: const [Locale('zh')],
        localizationsDelegates: detLocalizationsDelegates,
        home: Scaffold(body: AttachmentAudio(event: voiceEvent)),
      ),
    );
    await tester.pump();
    expect(find.text('1x'), findsOneWidget);

    await tester.tap(find.text('1x'));
    await tester.pump();
    expect(find.text('1.5x'), findsOneWidget);

    await tester.tap(find.text('1.5x'));
    await tester.pump();
    expect(find.text('2x'), findsOneWidget);
  });

  test(
    'firstUnreadEventId locates oldest unread event from others only',
    () async {
      final client = await _makeClient('det_ux_unread');
      final room = Room(id: RoomId('!unread:example.org'), client: client);
      Event mk(String id, String sender) => Event(
        type: EventTypes.Message,
        eventId: EventId(id),
        senderId: UserId(sender),
        originServerTs: DateTime.now(),
        room: room,
        content: {'msgtype': MessageTypes.Text, 'body': id},
      );

      // Newest-first order: ev3 (newest), ev2, ev1 (oldest).
      final events = [
        mk(r'$ev3', '@bob:example.org'),
        mk(r'$ev2', '@bob:example.org'),
        mk(r'$ev1', '@alice:example.org'),
      ];
      expect(
        firstUnreadEventId(events, r'$ev1', myUserId: '@alice:example.org'),
        r'$ev2',
      );
      // Already read up to newest event -> no divider.
      expect(
        firstUnreadEventId(events, r'$ev3', myUserId: '@alice:example.org'),
        isNull,
      );
      // Unread events are all from self -> no divider.
      final ownOnly = [
        mk(r'$m2', '@alice:example.org'),
        mk(r'$m1', '@bob:example.org'),
      ];
      expect(
        firstUnreadEventId(ownOnly, r'$m1', myUserId: '@alice:example.org'),
        isNull,
      );
    },
  );

  test('extractHomeserverFromUserId derives server from full Matrix IDs', () {
    expect(extractHomeserverFromUserId('@alice:example.org'), 'example.org');
    expect(
      extractHomeserverFromUserId('  @bob:matrix.example.org:8448  '),
      'matrix.example.org:8448',
    );
    expect(extractHomeserverFromUserId('alice'), isNull);
    expect(extractHomeserverFromUserId('@alice:'), isNull);
    expect(extractHomeserverFromUserId('@:example.org'), isNull);
  });

  testWidgets('LoginPage wraps credential fields in AutofillGroup', (
    tester,
  ) async {
    final client = (await tester.runAsync(() => _makeClient('det_ux_login')))!;
    await tester.pumpWidget(
      MaterialApp(
        theme: DetTheme.build(DetThemeId.lime, Brightness.dark),
        locale: const Locale('zh'),
        supportedLocales: const [Locale('zh')],
        localizationsDelegates: detLocalizationsDelegates,
        home: LoginPage(client: client),
      ),
    );
    await tester.pump();
    expect(find.byType(AutofillGroup), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'showAdaptiveSheet lifts mobile bottom sheet above keyboard insets',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      tester.view.viewInsets = const FakeViewPadding(bottom: 280);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        tester.view.resetViewInsets();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: DetTheme.build(DetThemeId.lime, Brightness.dark),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showAdaptiveSheet<void>(
                  context: context,
                  builder: (_) => const SizedBox(
                    height: 120,
                    child: Center(child: Text('Sheet Input')),
                  ),
                ),
                child: const Text('Launch Sheet'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Launch Sheet'));
      await tester.pumpAndSettle();

      final padding = tester.widget<AnimatedPadding>(
        find.byType(AnimatedPadding).last,
      );
      expect(padding.padding, const EdgeInsets.only(bottom: 280));
      expect(find.text('Sheet Input'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  test('mergeQuickReactions prioritizes recent emojis without duplicates', () {
    final merged = mergeQuickReactions(['🚀', '😂', '🚀', '💯']);
    expect(merged.length, 10);
    expect(merged.take(3).toList(), ['🚀', '😂', '💯']);
    expect(merged.toSet().length, 10);
    expect(merged.contains('👍'), isTrue);
  });

  test('detectAutocompleteTrigger supports inline CJK mentions without matching emails', () {
    const cjkMention = '你好@ali';
    final hit = detectAutocompleteTrigger(cjkMention, cjkMention.length);
    expect(hit, isNotNull);
    expect(hit!.kind, AutocompleteTriggerKind.mention);
    expect(hit.query, 'ali');
    expect(hit.start, 2);

    const cjkEmoji = '真棒:fir';
    final emojiHit = detectAutocompleteTrigger(cjkEmoji, cjkEmoji.length);
    expect(emojiHit, isNotNull);
    expect(emojiHit!.kind, AutocompleteTriggerKind.emoji);
    expect(emojiHit.query, 'fir');

    const email = 'contact alice@example.org';
    expect(detectAutocompleteTrigger(email, email.length), isNull);
  });

  test('deleteLastGraphemeAtSelection deletes complex emojis, flags, and ranges cleanly', () {
    const family = 'hi 👨‍👩‍👧‍👦';
    final afterFamily = deleteLastGraphemeAtSelection(
      const TextEditingValue(
        text: family,
        selection: TextSelection.collapsed(offset: family.length),
      ),
    );
    expect(afterFamily.text, 'hi ');
    expect(afterFamily.selection.baseOffset, 3);

    const flagMiddle = 'a🇨🇳b';
    final afterFlag = deleteLastGraphemeAtSelection(
      TextEditingValue(
        text: flagMiddle,
        selection: TextSelection.collapsed(offset: 'a🇨🇳'.length),
      ),
    );
    expect(afterFlag.text, 'ab');
    expect(afterFlag.selection.baseOffset, 1);

    const ranged = TextEditingValue(
      text: 'hello world',
      selection: TextSelection(baseOffset: 1, extentOffset: 5),
    );
    final afterRange = deleteLastGraphemeAtSelection(ranged);
    expect(afterRange.text, 'h world');
    expect(afterRange.selection.baseOffset, 1);

    const unfocused = TextEditingValue(text: 'ok😀');
    final afterUnfocused = deleteLastGraphemeAtSelection(unfocused);
    expect(afterUnfocused.text, 'ok');
  });

  testWidgets(
    'ChatPage mobile emoji picker docks inline below composer so input stays visible',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final client = (await tester.runAsync(
        () => _makeClient('det_ux_inline_emoji'),
      ))!;
      final room = Room(
        id: RoomId('!inline_emoji:example.org'),
        client: client,
      );
      final settings = AppSettings(
        themeId: DetThemeId.lime,
        themeMode: ThemeMode.light,
        locale: const Locale('zh'),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: DetTheme.build(DetThemeId.lime, Brightness.light),
          locale: const Locale('zh'),
          supportedLocales: const [Locale('en'), Locale('zh')],
          localizationsDelegates: detLocalizationsDelegates,
          home: AppSettingsScope(
            settings: settings,
            child: ChatPage(room: room),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();

      final composerField = find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.hintText == '发送消息',
      );
      expect(composerField, findsOneWidget);

      await tester.enterText(composerField, 'hi 👨‍👩‍👧‍👦');
      await tester.pump();

      // Open mobile emoji picker: it must dock inline BELOW the composer so
      // the text field and Send button remain visible above it.
      await tester.tap(find.byIcon(Icons.emoji_emotions_outlined));
      await tester.pump();
      await tester.pump();

      final panelFinder = find.byKey(const ValueKey('inline_emoji_panel'));
      expect(panelFinder, findsOneWidget);
      expect(find.byType(EmojiBoard), findsOneWidget);
      expect(composerField, findsOneWidget);
      expect(find.byIcon(Icons.arrow_upward), findsOneWidget);
      expect(find.byIcon(Icons.keyboard_outlined), findsOneWidget);

      final composerRect = tester.getRect(composerField);
      final panelRect = tester.getRect(panelFinder);
      expect(composerRect.bottom, lessThanOrEqualTo(panelRect.top));

      // Backspace button removes the whole ZWJ emoji grapheme in one tap.
      await tester.tap(find.byKey(const ValueKey('emoji_board_backspace')));
      await tester.pump();
      final fieldWidget = tester.widget<TextField>(composerField);
      expect(fieldWidget.controller?.text, 'hi ');

      // Even if emoji search opens the soft keyboard, layout stays overflow-free.
      tester.view.viewInsets = const FakeViewPadding(bottom: 280);
      await tester.pump();
      expect(tester.takeException(), isNull);
      tester.view.resetViewInsets();
      await tester.pump();

      // Tapping the keyboard icon closes the inline emoji panel.
      await tester.tap(find.byIcon(Icons.keyboard_outlined));
      await tester.pump();
      expect(panelFinder, findsNothing);
      expect(tester.takeException(), isNull);

      await tester.pump(const Duration(seconds: 11));
    },
  );

  test('mergeSearchHits deduplicates by eventId and orders newest-first while cleanSearchBody strips fallbacks', () {
    expect(
      cleanSearchBody('> <@a:example.org> hi\n\nactual reply'),
      'actual reply',
    );
    expect(cleanSearchBody('* edited message'), 'edited message');

    final older = MatrixEvent(
      type: EventTypes.Message,
      eventId: EventId(r'$old'),
      senderId: UserId('@a:example.org'),
      originServerTs: DateTime.utc(2026, 1, 1, 10, 0),
      content: const {'body': 'older'},
    );
    final newer = MatrixEvent(
      type: EventTypes.Message,
      eventId: EventId(r'$new'),
      senderId: UserId('@b:example.org'),
      originServerTs: DateTime.utc(2026, 1, 1, 12, 0),
      content: const {'body': 'newer'},
    );
    final duplicateNewer = MatrixEvent(
      type: EventTypes.Message,
      eventId: EventId(r'$new'),
      senderId: UserId('@b:example.org'),
      originServerTs: DateTime.utc(2026, 1, 1, 12, 0),
      content: const {'body': 'newer server copy'},
    );

    final merged = mergeSearchHits(
      [
        SearchHit(event: older, body: 'older'),
        SearchHit(event: newer, body: 'newer'),
      ],
      [SearchHit(event: duplicateNewer, body: 'newer server copy')],
    );
    expect(merged.map((h) => h.event.eventId).toList(), [r'$new', r'$old']);
    expect(merged.first.body, 'newer');
  });

  testWidgets(
    'AppLockGate unlock screen fits landscape mobile without overflow or keypad jump',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      SecureStore.setBackendForTest(MemorySecureKeyValueStore());
      AppLockService.instance.resetForTest(pbkdf2Iterations: 1000);
      await AppLockService.instance.setPin('123456');
      AppLockService.instance.lockNow();
      addTearDown(() {
        AppLockService.instance.resetForTest();
        SecureStore.setBackendForTest(null);
      });

      // Portrait: keypad stays at the exact same vertical offset after typing 4 digits.
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          theme: DetTheme.build(DetThemeId.lime, Brightness.dark),
          locale: const Locale('zh'),
          supportedLocales: const [Locale('en'), Locale('zh')],
          localizationsDelegates: detLocalizationsDelegates,
          home: const AppLockGate(child: Scaffold(body: Text('Unlocked'))),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);

      final digit1Finder = find.text('1');
      final beforeRect = tester.getRect(digit1Finder);

      for (final d in ['1', '2', '3', '4']) {
        await tester.tap(find.text(d));
        await tester.pump();
      }
      final afterRect = tester.getRect(digit1Finder);
      expect(afterRect.top, closeTo(beforeRect.top, 0.5));
      expect(tester.takeException(), isNull);

      // Compact landscape: remains scrollable with zero layout overflow.
      tester.view.physicalSize = const Size(640, 360);
      await tester.pump();
      expect(tester.takeException(), isNull);
    },
  );

  test('inferSaveMimeType maps images, videos, audio, and generic documents for public storage', () {
    expect(inferSaveMimeType('IMG_001.JPG'), 'image/jpeg');
    expect(inferSaveMimeType('screenshot.png'), 'image/png');
    expect(inferSaveMimeType('anim.webp'), 'image/webp');
    expect(inferSaveMimeType('clip.mp4'), 'video/mp4');
    expect(inferSaveMimeType('voice.m4a'), 'audio/mp4');
    expect(inferSaveMimeType('det-room-keys.txt'), 'text/plain');
    expect(inferSaveMimeType('report.pdf'), 'application/pdf');
    expect(inferSaveMimeType('blob.bin'), 'application/octet-stream');
  });

  test('formatBrowserTabTitle renders unread badge, mention marker, and active room name', () {
    expect(formatBrowserTabTitle(totalUnread: 0), 'det');
    expect(
      formatBrowserTabTitle(totalUnread: 0, activeRoomName: 'General'),
      'General · det',
    );
    expect(formatBrowserTabTitle(totalUnread: 3), '(3) det');
    expect(
      formatBrowserTabTitle(
        totalUnread: 5,
        hasHighlight: true,
        activeRoomName: 'Dev',
      ),
      '(5!) Dev · det',
    );
    expect(formatBrowserTabTitle(totalUnread: 150), '(99+) det');
  });

  test('DetNotifications.shouldNotifyRoom suppresses active room only while app is in foreground', () {
    DetNotifications.activeRoomId.value = '!roomA:example.org';
    DetNotifications.appInForeground.value = true;
    addTearDown(() {
      DetNotifications.activeRoomId.value = null;
      DetNotifications.appInForeground.value = true;
    });

    expect(DetNotifications.shouldNotifyRoom('!roomA:example.org'), isFalse);
    expect(DetNotifications.shouldNotifyRoom('!roomB:example.org'), isTrue);

    DetNotifications.appInForeground.value = false;
    expect(DetNotifications.shouldNotifyRoom('!roomA:example.org'), isTrue);
    expect(DetNotifications.shouldNotifyRoom('!roomB:example.org'), isTrue);
  });

  test('parseSlashCommand parses /unban and /spoiler commands cleanly', () {
    final unban = parseSlashCommand('/unban @alice:example.org');
    expect(unban?.name, 'unban');
    expect(unban?.args, '@alice:example.org');

    final spoiler = parseSlashCommand('/spoiler secret ending');
    expect(spoiler?.name, 'spoiler');
    expect(spoiler?.args, 'secret ending');

    expect(kSlashCommands.any((c) => c.name == 'unban'), isTrue);
    expect(kSlashCommands.any((c) => c.name == 'spoiler'), isTrue);
  });

  test('DetNotifications routes mentions, reserves summary/call IDs, and deduplicates stacked history', () {
    expect(
      DetNotifications.channelFor(isMention: false),
      DetNotifications.messagesChannelId,
    );
    expect(
      DetNotifications.channelFor(isMention: true),
      DetNotifications.mentionsChannelId,
    );

    // Room notification IDs must never collide with group summary (0) or call (1).
    for (final roomId in [
      '!a:example.org',
      '!b:example.org',
      '!general:matrix.org',
      '',
    ]) {
      expect(
        DetNotifications.roomNotificationId(roomId),
        greaterThanOrEqualTo(2),
      );
    }

    final base = DateTime(2026, 12, 11, 10, 0, 0);
    final history = <NotificationMessageEntry>[];

    // Duplicate UnifiedPush + sync message within 2s is suppressed.
    expect(
      DetNotifications.appendMessageEntry(
        history,
        NotificationMessageEntry(sender: 'Alice', text: 'Hi', timestamp: base),
      ),
      isTrue,
    );
    expect(
      DetNotifications.appendMessageEntry(
        history,
        NotificationMessageEntry(
          sender: 'Alice',
          text: 'Hi',
          timestamp: base.add(const Duration(milliseconds: 800)),
        ),
      ),
      isFalse,
    );
    expect(history.length, 1);

    // Distinct messages stack up to maxHistoryPerRoom (6) keeping the newest.
    for (var i = 1; i <= 8; i++) {
      DetNotifications.appendMessageEntry(
        history,
        NotificationMessageEntry(
          sender: 'Alice',
          text: 'msg $i',
          timestamp: base.add(Duration(seconds: i * 5)),
        ),
      );
    }
    expect(history.length, DetNotifications.maxHistoryPerRoom);
    expect(history.first.text, 'msg 3');
    expect(history.last.text, 'msg 8');
  });

  test(
    'formatPushPreview replaces raw media filenames with friendly labels',
    () {
      expect(
        formatPushPreview(
          eventType: EventTypes.Message,
          messageType: MessageTypes.Image,
          body: 'IMG_20261211_123456.jpg',
          isZh: true,
        ),
        '[图片]',
      );
      expect(
        formatPushPreview(
          eventType: EventTypes.Message,
          messageType: MessageTypes.Audio,
          body: 'voice.m4a',
          isZh: true,
        ),
        '[语音]',
      );
      expect(
        formatPushPreview(
          eventType: EventTypes.Message,
          messageType: MessageTypes.Video,
          body: 'clip.mp4',
          isZh: false,
        ),
        '[Video]',
      );
      expect(
        formatPushPreview(
          eventType: EventTypes.Message,
          messageType: MessageTypes.File,
          body: 'report.pdf',
          isZh: false,
        ),
        '[File]',
      );
      expect(
        formatPushPreview(
          eventType: EventTypes.Sticker,
          body: 'cat.webp',
          isZh: true,
        ),
        '[贴纸]',
      );
      expect(
        formatPushPreview(
          eventType: EventTypes.Message,
          body: '  Hello\nworld  ',
          isZh: false,
        ),
        'Hello world',
      );
      expect(
        formatPushPreview(
          eventType: EventTypes.Message,
          unableToDecrypt: true,
          isZh: true,
        ),
        '加密消息',
      );
    },
  );

  test('selectTopConversationRooms prioritizes favourites, excludes spaces, and caps at 4', () async {
    final client = await _makeClient('det_ux_conv_shortcuts');
    final now = DateTime(2026, 12, 11, 12, 0);
    Room makeRoom(
      String id, {
      required DateTime ts,
      bool favourite = false,
      bool isSpace = false,
      Membership membership = Membership.join,
    }) {
      final room = Room(
        id: RoomId(id),
        client: client,
        membership: membership,
        summary: RoomSummary.fromJson({}),
        roomAccountData: favourite
            ? {
                'm.tag': BasicEvent(
                  type: 'm.tag',
                  content: {
                    'tags': {'m.favourite': {}},
                  },
                ),
              }
            : {},
      );
      if (isSpace) {
        // ignore: invalid_use_of_internal_member
        room.setState(
          Event(
            type: EventTypes.RoomCreate,
            stateKey: '',
            content: {'type': 'm.space'},
            eventId: EventId('\$create_$id'),
            senderId: UserId('@a:e'),
            originServerTs: ts,
            room: room,
          ),
        );
      }
      // ignore: invalid_use_of_internal_member
      room.lastEvent = Event(
        type: EventTypes.Message,
        content: {'msgtype': MessageTypes.Text, 'body': 'hi'},
        eventId: EventId('\$ev_$id'),
        senderId: UserId('@a:e'),
        originServerTs: ts,
        room: room,
      );
      return room;
    }

    final rooms = [
      makeRoom('!space:e', ts: now, isSpace: true),
      makeRoom('!invite:e', ts: now, membership: Membership.invite),
      makeRoom(
        '!old_fav:e',
        ts: now.subtract(const Duration(hours: 5)),
        favourite: true,
      ),
      makeRoom('!r1:e', ts: now.subtract(const Duration(minutes: 1))),
      makeRoom('!r2:e', ts: now.subtract(const Duration(minutes: 2))),
      makeRoom('!r3:e', ts: now.subtract(const Duration(minutes: 3))),
      makeRoom('!r4:e', ts: now.subtract(const Duration(minutes: 4))),
    ];

    final selected = selectTopConversationRooms(rooms, limit: 4);
    expect(selected.map((r) => r.id).toList(), [
      '!old_fav:e',
      '!r1:e',
      '!r2:e',
      '!r3:e',
    ]);

    const directShare = IncomingShare(text: 'hello', targetRoomId: '!r1:e');
    expect(directShare.targetRoomId, '!r1:e');
    expect(directShare.isEmpty, isFalse);
  });

  test('classifyVoiceDrag distinguishes cancel, lock, and neutral offsets', () {
    expect(classifyVoiceDrag(const Offset(-20, -10)), VoiceDragIntent.none);
    expect(classifyVoiceDrag(const Offset(-95, -5)), VoiceDragIntent.cancel);
    expect(classifyVoiceDrag(const Offset(-10, -75)), VoiceDragIntent.lock);
    expect(classifyVoiceDrag(const Offset(-90, -75)), VoiceDragIntent.cancel);
  });

  test(
    'findNextVoiceEventId advances chronologically within the same room only',
    () {
      final t = DateTime(2026, 12, 11, 15, 0);
      final entries = [
        VoiceQueueEntry(
          roomId: '!r1:e',
          eventId: '\$v3',
          timestamp: t.add(const Duration(seconds: 30)),
        ),
        VoiceQueueEntry(
          roomId: '!r2:e',
          eventId: '\$other',
          timestamp: t.add(const Duration(seconds: 15)),
        ),
        VoiceQueueEntry(roomId: '!r1:e', eventId: '\$v1', timestamp: t),
        VoiceQueueEntry(
          roomId: '!r1:e',
          eventId: '\$v2',
          timestamp: t.add(const Duration(seconds: 10)),
        ),
      ];

      expect(findNextVoiceEventId(entries, '\$v1'), '\$v2');
      expect(findNextVoiceEventId(entries, '\$v2'), '\$v3');
      expect(findNextVoiceEventId(entries, '\$v3'), isNull);
      expect(findNextVoiceEventId(entries, '\$other'), isNull);
    },
  );

  testWidgets('VoicePreviewBar renders duration, waveform, discard, and send', (
    tester,
  ) async {
    var discarded = false;
    var sent = false;
    final voice = RecordedVoice(
      bytes: Uint8List.fromList([0, 1, 2, 3]),
      name: 'voice.m4a',
      mimeType: 'audio/mp4',
      durationMs: 12000,
      waveform: const [200, 600, 900, 400],
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: DetTheme.build(DetThemeId.lime, Brightness.light),
        locale: const Locale('zh'),
        localizationsDelegates: detLocalizationsDelegates,
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(12),
            child: VoicePreviewBar(
              voice: voice,
              onDiscard: () => discarded = true,
              onSend: () => sent = true,
            ),
          ),
        ),
      ),
    );
    expect(find.text('0:12'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.delete_outline));
    expect(discarded, isTrue);
    await tester.tap(find.byIcon(Icons.arrow_upward));
    expect(sent, isTrue);
  });

  test(
    'applyMarkdownFormat wraps, toggles, prefixes lines, and formats links',
    () {
      final bolded = applyMarkdownFormat(
        const TextEditingValue(
          text: 'hello world',
          selection: TextSelection(baseOffset: 6, extentOffset: 11),
        ),
        MarkdownFormatAction.bold,
      );
      expect(bolded.text, 'hello **world**');
      expect(
        bolded.selection,
        const TextSelection(baseOffset: 8, extentOffset: 13),
      );

      // Applying bold again toggles it back off cleanly.
      final unbolded = applyMarkdownFormat(bolded, MarkdownFormatAction.bold);
      expect(unbolded.text, 'hello world');

      // Empty selection places caret inside spoiler delimiters.
      final spoiler = applyMarkdownFormat(
        const TextEditingValue(
          text: 'say ',
          selection: TextSelection.collapsed(offset: 4),
        ),
        MarkdownFormatAction.spoiler,
      );
      expect(spoiler.text, 'say ||||');
      expect(spoiler.selection, const TextSelection.collapsed(offset: 6));

      // Quote prefixes every selected line.
      final quoted = applyMarkdownFormat(
        const TextEditingValue(
          text: 'a\nb',
          selection: TextSelection(baseOffset: 0, extentOffset: 3),
        ),
        MarkdownFormatAction.quote,
      );
      expect(quoted.text, '> a\n> b');

      // URL selection wraps as [](url) with caret inside [].
      final linked = applyMarkdownFormat(
        const TextEditingValue(
          text: 'https://example.org',
          selection: TextSelection(baseOffset: 0, extentOffset: 19),
        ),
        MarkdownFormatAction.link,
      );
      expect(linked.text, '[](https://example.org)');
      expect(linked.selection, const TextSelection.collapsed(offset: 1));
    },
  );

  test('AppSettings persists clamped fontScale preference', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    final settings = await AppSettings.load();
    expect(settings.fontScale, 1.0);
    await settings.setFontScale(1.12);
    expect(settings.fontScale, closeTo(1.12, 0.001));
    await settings.setFontScale(2.5);
    expect(settings.fontScale, closeTo(1.35, 0.001));

    final reloaded = await AppSettings.load();
    expect(reloaded.fontScale, closeTo(1.35, 0.001));
  });

  testWidgets(
    'summarizeSendQueue orders pending/failed chronologically and SendQueueBanner wires actions',
    (tester) async {
      final client = (await tester.runAsync(
        () => _makeClient('det_ux_send_q'),
      ))!;
      final room = Room(id: RoomId('!q:example.org'), client: client);
      final t = DateTime(2026, 12, 11, 16, 0);
      Event mk(String id, EventStatus status, int sec) => Event(
        type: EventTypes.Message,
        content: {'msgtype': MessageTypes.Text, 'body': id},
        eventId: EventId(id),
        senderId: UserId('@me:e'),
        originServerTs: t.add(Duration(seconds: sec)),
        status: status,
        room: room,
      );

      final summary = summarizeSendQueue([
        mk('\$ok', EventStatus.synced, 1),
        mk('~fail2', EventStatus.error, 20),
        mk('~pend1', EventStatus.sending, 5),
        mk('~fail1', EventStatus.error, 10),
      ]);

      expect(summary.pending.map((e) => e.eventId).toList(), ['~pend1']);
      expect(summary.failed.map((e) => e.eventId).toList(), [
        '~fail1',
        '~fail2',
      ]);

      var retried = false;
      var discarded = false;
      await tester.pumpWidget(
        MaterialApp(
          theme: DetTheme.build(DetThemeId.lime, Brightness.light),
          locale: const Locale('zh'),
          supportedLocales: const [Locale('en'), Locale('zh')],
          localizationsDelegates: detLocalizationsDelegates,
          home: Scaffold(
            body: SendQueueBanner(
              summary: summary,
              retrying: false,
              onRetryAll: () => retried = true,
              onDiscardAll: () => discarded = true,
            ),
          ),
        ),
      );
      expect(find.text('2 条消息发送失败'), findsOneWidget);
      await tester.tap(find.text('全部重试'));
      expect(retried, isTrue);
      await tester.tap(find.text('清除'));
      expect(discarded, isTrue);
    },
  );

  test(
    'parseMatrixToQrTarget extracts user, room alias, and room ID links',
    () {
      expect(
        parseMatrixToQrTarget('https://matrix.to/#/@alice:example.org'),
        '@alice:example.org',
      );
      expect(
        parseMatrixToQrTarget(
          'https://matrix.to/#/%23det:example.org?via=example.org',
        ),
        '#det:example.org',
      );
      expect(
        parseMatrixToQrTarget('https://matrix.to/#/!room1:example.org'),
        '!room1:example.org',
      );
      expect(parseMatrixToQrTarget('@bob:example.org'), '@bob:example.org');
      expect(parseMatrixToQrTarget('https://example.org/not-matrix'), isNull);
    },
  );

  test(
    'OIDC callback parser, client cache, and web PKCE state round-trip cleanly',
    () async {
      final queryParams = parseOidcCallbackParams(
        Uri.parse('http://127.0.0.1:43210/sso-callback?code=abc123&state=xyz'),
      );
      expect(queryParams.isSuccess, isTrue);
      expect(queryParams.code, 'abc123');
      expect(queryParams.state, 'xyz');

      final fragParams = parseOidcCallbackParams(
        Uri.parse('https://vaaandark.top/det/#code=web456&state=st9'),
      );
      expect(fragParams.isSuccess, isTrue);
      expect(fragParams.code, 'web456');
      expect(fragParams.state, 'st9');

      final errParams = parseOidcCallbackParams(
        Uri.parse(
          'http://127.0.0.1:43210/sso-callback?error=access_denied&error_description=Cancelled',
        ),
      );
      expect(errParams.isSuccess, isFalse);
      expect(errParams.error, 'access_denied');
      expect(errParams.errorDescription, 'Cancelled');

      TestWidgetsFlutterBinding.ensureInitialized();
      SharedPreferences.setMockInitialValues({});
      final clientData = OidcClientData(
        clientId: 'det_dyn_client_1',
        clientIdIssuedAt: null,
        clientInformation: OidcClientInformation(
          clientName: 'det',
          clientUri: Uri.parse('https://vaaandark.top/det/'),
          logoUri: null,
          tosUri: null,
          policyUri: null,
        ),
        additionalProperties: const {},
      );
      await OidcClientCache.save(
        issuer: 'https://auth.example.org',
        appType: OidcApplicationType.native,
        redirectBase: Uri.parse('http://127.0.0.1:51234/sso-callback'),
        data: clientData,
      );
      // Ephemeral loopback port changes must still hit the cached registration.
      final loaded = await OidcClientCache.load(
        issuer: 'https://auth.example.org',
        appType: OidcApplicationType.native,
        redirectBase: Uri.parse('http://127.0.0.1:61234/sso-callback'),
      );
      expect(loaded?.clientId, 'det_dyn_client_1');

      final pending = encodePendingWebOidc(
        homeserver: 'https://matrix.example.org',
        session: OidcLoginSession(
          oidcClientData: clientData,
          authenticationUri: Uri.parse('https://auth.example.org/authorize'),
          redirectUri: Uri.parse('https://vaaandark.top/det/'),
          codeVerifier: 'verifier_123',
          state: 'state_456',
        ),
      );
      final decoded = decodePendingWebOidc(pending);
      expect(decoded?.homeserver, 'https://matrix.example.org');
      expect(decoded?.session.oidcClientData.clientId, 'det_dyn_client_1');
      expect(decoded?.session.codeVerifier, 'verifier_123');
      expect(decoded?.session.state, 'state_456');
    },
  );

  test('buildDetSyncFilter enables lazy loading, caps timeline limit, and filters presence', () {
    final json = buildDetSyncFilter().toJson();
    final presence = json['presence'] as Map<String, Object?>;
    expect(presence['not_types'], ['*']);

    final room = json['room'] as Map<String, Object?>;
    expect(room['include_leave'], isFalse);

    final state = room['state'] as Map<String, Object?>;
    expect(state['lazy_load_members'], isTrue);

    final timeline = room['timeline'] as Map<String, Object?>;
    expect(timeline['limit'], 15);
    expect(timeline['lazy_load_members'], isTrue);
    expect(timeline['unread_thread_notifications'], isTrue);
  });

  test('mergeSyncedRecentEmojis keeps local MRU first and appends remote counts by frequency', () {
    final merged = mergeSyncedRecentEmojis(
      local: const ['🔥', '👍'],
      remote: const {'❤️': 12, '👍': 20, '🎉': 5, '😂': 30},
      maxItems: 4,
    );
    expect(merged, ['🔥', '👍', '😂', '❤️']);
  });

  test('parseRtcFociFromWellKnown discovers MSC4143 LiveKit SFU foci and builds Element Call URL', () {
    final foci = parseRtcFociFromWellKnown({
      'm.homeserver': {'base_url': 'https://matrix.example.org'},
      'org.matrix.msc4143.rtc_foci': [
        {'type': 'unknown', 'url': 'https://ignored.example.org'},
        {
          'type': 'livekit',
          'livekit_service_url': 'https://livekit-jwt.example.org',
        },
      ],
    });
    expect(foci.length, 1);
    expect(foci.first.serviceUrl.toString(), 'https://livekit-jwt.example.org');

    final url = buildElementCallLaunchUrl(
      roomId: '!abc:example.org',
      livekitServiceUrl: 'https://livekit-jwt.example.org',
    );
    expect(url.host, 'call.element.io');
    expect(url.fragment, contains('perParticipantE2EE=true'));
    expect(url.fragment, contains('livekit-jwt.example.org'));
  });

  test('MSC3489 / MSC3672 live location beacon builders format spec-compliant payloads', () {
    final info = buildBeaconInfoContent(
      timeoutMs: 900000,
      live: true,
      description: 'On my way',
      tsMs: 1700000000000,
    );
    expect(info['live'], isTrue);
    expect(info['timeout'], 900000);
    expect(info['description'], 'On my way');
    expect(info['org.matrix.msc3488.ts'], 1700000000000);
    expect(info['org.matrix.msc3488.asset'], {'type': 'm.self'});

    final beacon = buildBeaconLocationContent(
      beaconInfoEventId: '\$info1',
      latitude: 31.2304,
      longitude: 121.4737,
      tsMs: 1700000030000,
    );
    expect(beacon['m.relates_to'], {
      'rel_type': 'm.reference',
      'event_id': '\$info1',
    });
    expect(beacon['org.matrix.msc3488.location'], {
      'uri': 'geo:31.2304,121.4737',
    });
    expect(beacon['org.matrix.msc3488.ts'], 1700000030000);
  });

  test('live location beacons and MatrixRTC events format cleanly for notifications and push', () async {
    final client = await _makeClient('det_ux_beacon_rtc_labels');
    final room = Room(id: RoomId('!beacon:example.org'), client: client);
    final l10n = AppLocalizationsZh();

    final beacon = Event(
      type: kBeaconEventType,
      eventId: EventId(r'$b1'),
      senderId: UserId('@alice:example.org'),
      originServerTs: DateTime.now(),
      room: room,
      content: buildBeaconLocationContent(
        beaconInfoEventId: r'$info1',
        latitude: 31.2304,
        longitude: 121.4737,
      ),
    );
    final beaconRoom = Room(
      id: RoomId('!beacon_last:example.org'),
      client: client,
      lastEvent: beacon,
    );
    expect(notificationBodyFor(beaconRoom, l10n), l10n.location);
    expect(systemEventLabel(beacon, l10n), l10n.location);
    expect(formatPushPreview(eventType: kBeaconEventType, isZh: true), '[位置]');
    expect(
      formatPushPreview(eventType: kBeaconEventType, isZh: false),
      '[Location]',
    );

    final rtcNotify = Event(
      type: 'org.matrix.msc4075.call.notify',
      eventId: EventId(r'$n1'),
      senderId: UserId('@alice:example.org'),
      originServerTs: DateTime.now(),
      room: room,
      content: const {'application': 'm.call', 'call_id': 'g1'},
    );
    final rtcRoom = Room(
      id: RoomId('!rtc_last:example.org'),
      client: client,
      lastEvent: rtcNotify,
    );
    expect(notificationBodyFor(rtcRoom, l10n), l10n.callInvite);
    expect(systemEventLabel(rtcNotify, l10n), l10n.callInvite);
    expect(
      formatPushPreview(
        eventType: 'org.matrix.msc4075.call.notify',
        isZh: true,
      ),
      '来电邀请',
    );
    expect(
      formatPushPreview(
        eventType: 'org.matrix.msc4075.call.notify',
        isZh: false,
      ),
      'Incoming call',
    );

    await client.dispose();
  });

  testWidgets('LocationCard renders MSC3672 live location beacon cleanly', (
    tester,
  ) async {
    final client = (await tester.runAsync(
      () => _makeClient('det_ux_beacon_card'),
    ))!;
    final room = Room(id: RoomId('!loccard:example.org'), client: client);
    final beacon = Event(
      type: kBeaconEventType,
      eventId: EventId(r'$b_card'),
      senderId: UserId('@alice:example.org'),
      originServerTs: DateTime.now(),
      room: room,
      content: buildBeaconLocationContent(
        beaconInfoEventId: r'$info_card',
        latitude: 31.23041,
        longitude: 121.47372,
      ),
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: DetTheme.build(DetThemeId.lime, Brightness.light),
        locale: const Locale('zh'),
        supportedLocales: const [Locale('en'), Locale('zh')],
        localizationsDelegates: detLocalizationsDelegates,
        home: Scaffold(
          body: Center(child: LocationCard(event: beacon)),
        ),
      ),
    );
    await tester.pump();

    expect(find.byIcon(Icons.my_location_rounded), findsOneWidget);
    expect(find.text('31.23041, 121.47372'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.runAsync(client.dispose);
  });

  testWidgets(
    'ChatPage mounts persistent voice hold gesture on idle composer',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final client = (await tester.runAsync(
        () => _makeClient('det_ux_voice_gesture'),
      ))!;
      final room = Room(
        id: RoomId('!voice:example.org'),
        client: client,
        membership: Membership.join,
      );
      final settings = AppSettings(
        themeId: DetThemeId.lime,
        themeMode: ThemeMode.light,
        locale: const Locale('zh'),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: DetTheme.build(DetThemeId.lime, Brightness.light),
          locale: const Locale('zh'),
          supportedLocales: const [Locale('en'), Locale('zh')],
          localizationsDelegates: detLocalizationsDelegates,
          home: AppSettingsScope(
            settings: settings,
            child: ChatPage(room: room),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();

      expect(find.byKey(const ValueKey('voice_hold_gesture')), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.runAsync(client.dispose);
    },
  );

  test('DetVoip.countMatrixRtcStateMap counts MSC3401 and MSC4143 active members while ignoring expired/left', () {
    final now = DateTime.utc(2026, 12, 11, 12, 0, 0);
    final nowMs = now.millisecondsSinceEpoch;
    final states = <String, Map<String, StrippedStateEvent>>{
      'org.matrix.msc3401.call.member': {
        '@alice:example.org': StrippedStateEvent(
          type: 'org.matrix.msc3401.call.member',
          stateKey: '@alice:example.org',
          senderId: UserId('@alice:example.org'),
          content: {
            'memberships': [
              {
                'application': 'm.call',
                'call_id': '',
                'device_id': 'DEV_A',
                'expires': 3600000,
              },
              {
                'application': 'm.call',
                'call_id': '',
                'device_id': 'DEV_OLD',
                'expires_ts': nowMs - 1000,
              },
            ],
          },
        ),
      },
      'm.call.member': {
        '_@bob:example.org_DEV_B_m.call': StrippedStateEvent(
          type: 'm.call.member',
          stateKey: '_@bob:example.org_DEV_B_m.call',
          senderId: UserId('@bob:example.org'),
          content: {
            'application': 'm.call',
            'call_id': '',
            'device_id': 'DEV_B',
            'expires_ts': nowMs + 60000,
          },
        ),
        '_@carol:example.org_DEV_C_m.call': StrippedStateEvent(
          type: 'm.call.member',
          stateKey: '_@carol:example.org_DEV_C_m.call',
          senderId: UserId('@carol:example.org'),
          content: const {},
        ),
      },
    };

    expect(DetVoip.countMatrixRtcStateMap(states, now: now), 2);
  });

  testWidgets(
    'DetSwitch toggles cleanly on a single tap without dragging and delegates when embedded',
    (tester) async {
      var value = false;
      var taps = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: DetTheme.build(DetThemeId.lime, Brightness.light),
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) => Column(
                children: [
                  DetSwitch(
                    key: const ValueKey('standalone_switch'),
                    value: value,
                    onChanged: (next) => setState(() {
                      value = next;
                      taps++;
                    }),
                  ),
                  InkWell(
                    key: const ValueKey('embedded_row'),
                    onTap: () => setState(() {
                      value = !value;
                      taps++;
                    }),
                    child: Row(
                      children: [
                        const Text('Notifications'),
                        DetSwitch(value: value, interactive: false),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.byKey(const ValueKey('standalone_switch')));
      await tester.pump();
      expect(value, isTrue);
      expect(taps, 1);

      // Tapping directly on the embedded DetSwitch pixel delegates cleanly to
      // the parent row InkWell and toggles exactly once.
      await tester.tapAt(tester.getCenter(find.byType(DetSwitch).last));
      await tester.pump();
      expect(value, isFalse);
      expect(taps, 2);
    },
  );

  testWidgets(
    'DetToast floats at top, auto-replaces without queueing, and never blocks bottom controls',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      addTearDown(DetToast.dismiss);

      var bottomTaps = 0;
      var actionTaps = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: DetTheme.build(DetThemeId.lime, Brightness.light),
          home: Scaffold(
            body: Builder(
              builder: (context) => Column(
                children: [
                  Center(
                    child: FilledButton(
                      key: const ValueKey('show_toast_1'),
                      onPressed: () =>
                          DetToast.show(context, 'First notice', isError: true),
                      child: const Text('Show 1'),
                    ),
                  ),
                  Center(
                    child: FilledButton(
                      key: const ValueKey('show_toast_2'),
                      onPressed: () => DetToast.show(
                        context,
                        'Permission denied',
                        isError: true,
                        actionLabel: 'Open settings',
                        onAction: () => actionTaps++,
                      ),
                      child: const Text('Show 2'),
                    ),
                  ),
                  const Spacer(),
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: FilledButton(
                      key: const ValueKey('bottom_composer_btn'),
                      onPressed: () => bottomTaps++,
                      child: const Text('Bottom Composer'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );

      // Trigger first toast, then immediately trigger second: second replaces first.
      await tester.tap(find.byKey(const ValueKey('show_toast_1')));
      await tester.pump();
      expect(find.text('First notice'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('show_toast_2')));
      await tester.pump();
      expect(find.text('First notice'), findsNothing);
      expect(find.text('Permission denied'), findsOneWidget);

      // Toast stays near the top so the bottom composer button remains 100% tappable.
      final toastRect = tester.getRect(find.text('Permission denied'));
      final bottomRect = tester.getRect(
        find.byKey(const ValueKey('bottom_composer_btn')),
      );
      expect(toastRect.bottom, lessThan(140));
      expect(bottomRect.top, greaterThan(700));

      await tester.tap(find.byKey(const ValueKey('bottom_composer_btn')));
      await tester.pump();
      expect(bottomTaps, 1);

      // Action button triggers callback and dismisses immediately.
      await tester.tap(find.text('Open settings'));
      await tester.pump();
      expect(actionTaps, 1);
      expect(find.text('Permission denied'), findsNothing);
    },
  );

  test(
    'collapseLiveBeacons keeps only the newest update per beacon_info session',
    () async {
      final client = await _makeClient('det_ux_collapse_beacons');
      final room = Room(id: RoomId('!beacons:example.org'), client: client);
      final now = DateTime.utc(2026, 12, 12, 0, 15, 0);

      Event beacon(String id, String infoId, double lat, int deltaSec) => Event(
        type: kBeaconEventType,
        eventId: EventId(id),
        senderId: UserId('@alice:example.org'),
        originServerTs: now.add(Duration(seconds: deltaSec)),
        room: room,
        content: buildBeaconLocationContent(
          beaconInfoEventId: infoId,
          latitude: lat,
          longitude: 121.47,
        ),
      );

      final textMsg = Event(
        type: EventTypes.Message,
        eventId: EventId(r'$t1'),
        senderId: UserId('@alice:example.org'),
        originServerTs: now.add(const Duration(seconds: 40)),
        room: room,
        content: const {'msgtype': 'm.text', 'body': 'hi'},
      );

      // Newest-first timeline order: b3 (session1), text, b2 (session1), bOther (session2), b1 (session1)
      final collapsed = collapseLiveBeacons([
        beacon(r'$b3', r'$info1', 31.25, 60),
        textMsg,
        beacon(r'$b2', r'$info1', 31.24, 30),
        beacon(r'$b_other', r'$info2', 31.20, 15),
        beacon(r'$b1', r'$info1', 31.23, 0),
      ]);

      expect(collapsed.map((e) => e.eventId).toList(), [
        r'$b3',
        r'$t1',
        r'$b_other',
      ]);
      await client.dispose();
    },
  );

  test(
    'Android release build keeps notification icon and ActionBroadcastReceiver',
    () {
      final keepXml = File('android/app/src/main/res/raw/keep.xml');
      expect(keepXml.existsSync(), isTrue);
      final keepContent = keepXml.readAsStringSync();
      expect(keepContent, contains('@drawable/ic_stat_det'));

      final manifest = File('android/app/src/main/AndroidManifest.xml');
      expect(manifest.existsSync(), isTrue);
      final manifestContent = manifest.readAsStringSync();
      expect(
        manifestContent,
        contains(
          'com.dexterous.flutterlocalnotifications.ActionBroadcastReceiver',
        ),
      );
    },
  );

  test('AppUpdater prefers matching Android ABI split APK and falls back to universal', () {
    final splitRelease = <String, dynamic>{
      'tag_name': 'v0.2.19',
      'html_url': 'https://github.com/vaaandark/det/releases/tag/v0.2.19',
      'body': 'Split ABI release',
      'assets': [
        {
          'name': 'det-android.apk',
          'browser_download_url': 'https://github.com/vaaandark/det/releases/download/v0.2.19/det-android.apk',
          'size': 170000000,
        },
        {
          'name': 'det-android-arm64.apk',
          'browser_download_url': 'https://github.com/vaaandark/det/releases/download/v0.2.19/det-android-arm64.apk',
          'size': 55000000,
        },
        {
          'name': 'det-android-armeabi-v7a.apk',
          'browser_download_url': 'https://github.com/vaaandark/det/releases/download/v0.2.19/det-android-armeabi-v7a.apk',
          'size': 50000000,
        },
      ],
    };

    final arm64 = AppUpdater.parseReleaseJson(
      splitRelease,
      currentVersion: '0.2.18',
      isWebOverride: false,
      platformOverride: TargetPlatform.android,
      androidAbis: const ['arm64-v8a', 'armeabi-v7a'],
    );
    expect(arm64.platformAsset?.name, 'det-android-arm64.apk');

    final armv7 = AppUpdater.parseReleaseJson(
      splitRelease,
      currentVersion: '0.2.18',
      isWebOverride: false,
      platformOverride: TargetPlatform.android,
      androidAbis: const ['armeabi-v7a'],
    );
    expect(armv7.platformAsset?.name, 'det-android-armeabi-v7a.apk');

    final fallback = AppUpdater.parseReleaseJson(
      splitRelease,
      currentVersion: '0.2.18',
      isWebOverride: false,
      platformOverride: TargetPlatform.android,
      androidAbis: const ['x86_64'],
    );
    expect(fallback.platformAsset?.name, 'det-android.apk');
  });

  test(
    'Attachment cache enforces LRU byte and entry budgets and clears cleanly',
    () {
      clearAttachmentCache();
      configureAttachmentCacheForTest(
        maxEntries: 3,
        maxBytes: 10,
        maxSingleBytes: 10,
      );
      addTearDown(() {
        configureAttachmentCacheForTest();
        clearAttachmentCache();
      });

      MatrixFile fileOf(int size, String name) =>
          MatrixFile(bytes: Uint8List(size), name: name);

      primeAttachmentCache('a', fileOf(4, 'a.bin'));
      primeAttachmentCache('b', fileOf(4, 'b.bin'));
      expect(attachmentCacheEntryCount, 2);
      expect(attachmentCacheByteSize, 8);

      // Adding 4 more bytes exceeds maxBytes (10), evicting oldest ('a').
      primeAttachmentCache('c', fileOf(4, 'c.bin'));
      expect(attachmentCacheEntryCount, 2);
      expect(attachmentCacheByteSize, 8);

      // Clearing resets entries and byte accounting.
      clearAttachmentCache();
      expect(attachmentCacheEntryCount, 0);
      expect(attachmentCacheByteSize, 0);
    },
  );

  test(
    'Sync update filters skip unrelated ticks and detect room/emote changes',
    () {
      final keepalive = SyncUpdate(nextBatch: 's1');
      expect(syncUpdateHasRoomListChanges(keepalive), isFalse);
      expect(syncUpdateTouchesRoom(keepalive, '!r1:example.org'), isFalse);
      expect(
        syncUpdateTouchesEmotePacks(keepalive, '!r1:example.org'),
        isFalse,
      );

      final otherRoom = SyncUpdate(
        nextBatch: 's2',
        rooms: RoomsUpdate(join: {'!other:example.org': JoinedRoomUpdate()}),
      );
      expect(syncUpdateHasRoomListChanges(otherRoom), isTrue);
      expect(syncUpdateTouchesRoom(otherRoom, '!r1:example.org'), isFalse);

      final targetRoom = SyncUpdate(
        nextBatch: 's3',
        rooms: RoomsUpdate(
          join: {
            '!r1:example.org': JoinedRoomUpdate(
              state: [
                MatrixEvent(
                  type: 'im.ponies.room_emotes',
                  eventId: EventId(r'$e1'),
                  senderId: UserId('@alice:example.org'),
                  originServerTs: DateTime.utc(2026),
                  content: const {},
                ),
              ],
            ),
          },
        ),
      );
      expect(syncUpdateTouchesRoom(targetRoom, '!r1:example.org'), isTrue);
      expect(
        syncUpdateTouchesEmotePacks(targetRoom, '!r1:example.org'),
        isTrue,
      );

      final userEmotes = SyncUpdate(
        nextBatch: 's4',
        accountData: [
          BasicEvent(type: 'im.ponies.user_emotes', content: const {}),
        ],
      );
      expect(syncUpdateHasRoomListChanges(userEmotes), isTrue);
      expect(
        syncUpdateTouchesEmotePacks(userEmotes, '!r1:example.org'),
        isTrue,
      );
    },
  );

  test(
    'pruneStaleTempFilesInDir removes only stale det temp artifacts',
    () async {
      final dir = await Directory.systemTemp.createTemp('det_cleanup_test_');
      addTearDown(() async {
        if (await dir.exists()) await dir.delete(recursive: true);
      });

      final now = DateTime.utc(2026, 12, 12, 12, 0);
      final oldTime = now.subtract(const Duration(hours: 30));
      final freshTime = now.subtract(const Duration(hours: 2));

      Future<File> touch(String relPath, DateTime mtime) async {
        final f = File('${dir.path}/$relPath');
        await f.parent.create(recursive: true);
        await f.writeAsBytes(const [1, 2, 3]);
        await f.setLastModified(mtime);
        return f;
      }

      final oldPick = await touch('det_pick_old.jpg', oldTime);
      final freshShare = await touch('det_share_fresh.png', freshTime);
      final foreignOld = await touch('other_app_cache.tmp', oldTime);
      final oldMedia = await touch('det_media/old_video.mp4', oldTime);
      final freshMedia = await touch('det_media/fresh_voice.m4a', freshTime);
      final oldApk = await touch('updates/det-android-arm64.apk', oldTime);

      final removed = await pruneStaleTempFilesInDir(
        dir,
        maxAge: const Duration(hours: 24),
        now: now,
      );
      expect(removed, 3);
      expect(await oldPick.exists(), isFalse);
      expect(await oldMedia.exists(), isFalse);
      expect(await oldApk.exists(), isFalse);
      expect(await freshShare.exists(), isTrue);
      expect(await foreignOld.exists(), isTrue);
      expect(await freshMedia.exists(), isTrue);
    },
  );

  test('maskSpoilersForPreview and formatPushPreview hide spoiler text in previews and notifications', () {
    expect(
      maskSpoilersForPreview(
        'Spoiler test: ||secret ending||!',
        label: 'Spoiler',
      ),
      'Spoiler test: [Spoiler]!',
    );
    expect(
      maskSpoilersForPreview(
        'plain fallback',
        formattedBody: '<span data-mx-spoiler>hidden</span>',
        label: '剧透隐藏',
      ),
      '[剧透隐藏]',
    );
    expect(
      formatPushPreview(
        eventType: EventTypes.Message,
        messageType: MessageTypes.Text,
        body: 'Watch out: ||Darth Vader||',
        isZh: true,
      ),
      'Watch out: [剧透隐藏]',
    );
  });

  test(
    'every getTimeline() call site cancels subscriptions to prevent leaks',
    () {
      final libDir = Directory('lib');
      expect(libDir.existsSync(), isTrue);
      final offenders = <String>[];
      for (final entity in libDir.listSync(recursive: true)) {
        if (entity is! File || !entity.path.endsWith('.dart')) continue;
        final source = entity.readAsStringSync();
        if (source.contains('getTimeline(') &&
            !source.contains('cancelSubscriptions(')) {
          offenders.add(entity.path);
        }
      }
      expect(offenders, isEmpty);
    },
  );

  test(
    'DetNotifications.clearAll resets active room and notification state',
    () async {
      DetNotifications.resetTestState();
      DetNotifications.activeRoomId.value = '!acctA:example.org';
      await DetNotifications.clearAll();
      expect(DetNotifications.activeRoomId.value, isNull);
      expect(DetNotifications.takePendingRoom(), isNull);
    },
  );
}
