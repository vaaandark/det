import 'dart:async';
import 'dart:convert';

import 'package:det/core/det_client.dart';
import 'package:det/core/proxy_config.dart';
import 'package:det/core/settings.dart';
import 'package:det/core/sliding_sync.dart';
import 'package:det/core/sliding_sync_translator.dart';
import 'package:det/features/rooms/room_list_page.dart';
import 'package:det/features/settings/dev_tools_page.dart';
import 'package:det/l10n/l10n.dart';
import 'package:det/ui/theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<DetMatrixClient> _makeLoggedInTestClient(
  String name,
  http.Client httpClient, {
  bool suppressStandardSync = true,
}) async {
  sqfliteFfiInit();
  final db = await MatrixSdkDatabase.init(
    name,
    database: await databaseFactoryFfi.openDatabase(inMemoryDatabasePath),
  );
  final client = DetMatrixClient(
    name,
    database: db,
    httpClient: httpClient,
    logLevel: Level.error,
  );
  client.suppressStandardSync = suppressStandardSync;
  client.backgroundSync = false;
  await client.init(
    newToken: 'syt_test_token',
    newUserID: UserId('@alice:example.org'),
    newHomeserver: Uri.parse('https://example.org'),
    newDeviceID: DeviceId('DETTEST1'),
    newDeviceName: 'Det Test',
    waitForFirstSync: false,
    waitUntilLoadCompletedLoaded: true,
  );
  return client;
}

void main() {
  test(
    'supportsSimplifiedSlidingSync detects MSC4186 unstable feature flag',
    () {
      expect(
        supportsSimplifiedSlidingSync({
          'versions': ['v1.11'],
          'unstable_features': {kSimplifiedSlidingSyncFeature: true},
        }),
        isTrue,
      );
      expect(
        supportsSimplifiedSlidingSync({
          'versions': ['v1.11'],
          'unstable_features': {kSimplifiedSlidingSyncFeature: false},
        }),
        isFalse,
      );
      expect(
        supportsSimplifiedSlidingSync({
          'versions': ['v1.11'],
        }),
        isFalse,
      );
    },
  );

  test(
    'error classifiers distinguish M_UNKNOWN_POS from unsupported server',
    () {
      expect(
        isUnknownSlidingSyncPosError(statusCode: 400, errcode: 'M_UNKNOWN_POS'),
        isTrue,
      );
      expect(
        isUnknownSlidingSyncPosError(
          statusCode: 404,
          errcode: 'M_UNRECOGNIZED',
        ),
        isFalse,
      );
      expect(
        isUnsupportedSlidingSyncError(
          statusCode: 404,
          errcode: 'M_UNRECOGNIZED',
        ),
        isTrue,
      );
      expect(
        isUnsupportedSlidingSyncError(statusCode: 501, errcode: null),
        isTrue,
      );
      expect(
        isUnsupportedSlidingSyncError(statusCode: 502, errcode: null),
        isFalse,
      );
    },
  );

  test('buildSlidingSyncRequestBody matches Synapse MSC4186 stateless SlidingSyncBody schema', () {
    final active = buildSlidingSyncRequestBody(
      connId: 'det-main',
      roomRangeEnd: 29,
      activeSubscriptions: {'!active:example.org'},
      activeTypingRoomId: '!active:example.org',
      toDeviceSince: '1234',
    );
    expect(active['conn_id'], 'det-main');
    expect(active.containsKey('unsubscribe_rooms'), isFalse);

    final lists = active['lists'] as Map;
    expect(lists.keys, containsAll(['rooms', 'invites', 'spaces']));
    for (final listName in ['rooms', 'invites', 'spaces']) {
      final cfg = lists[listName] as Map;
      expect(cfg['ranges'], isA<List>());
      expect(cfg['required_state'], isA<List>());
      expect(cfg['timeline_limit'], isA<int>());
    }
    expect(((lists['spaces'] as Map)['filters'] as Map)['room_types'], [
      'm.space',
    ]);

    final subs = active['room_subscriptions'] as Map;
    expect(subs.keys, ['!active:example.org']);
    expect((subs['!active:example.org'] as Map)['required_state'], isA<List>());
    expect((subs['!active:example.org'] as Map)['timeline_limit'], 20);

    final ext = active['extensions'] as Map;
    expect((ext['e2ee'] as Map)['enabled'], isTrue);
    expect((ext['to_device'] as Map)['enabled'], isTrue);
    expect((ext['to_device'] as Map)['since'], '1234');
    expect((ext['account_data'] as Map)['enabled'], isTrue);
    expect((ext['receipts'] as Map)['enabled'], isTrue);
    expect((ext['typing'] as Map)['enabled'], isTrue);
    expect((ext['typing'] as Map)['lists'], isEmpty);
    expect((ext['typing'] as Map)['rooms'], ['!active:example.org']);

    // When idle (no open room), room_subscriptions and typing are omitted,
    // while lists and core extensions remain enabled on every POST.
    final idle = buildSlidingSyncRequestBody(
      connId: 'det-main',
      roomRangeEnd: 99,
      toDeviceSince: '1235',
    );
    expect(idle.containsKey('room_subscriptions'), isFalse);
    expect(idle.containsKey('unsubscribe_rooms'), isFalse);
    expect(((idle['lists'] as Map)['rooms'] as Map)['ranges'], [
      [0, 99],
    ]);
    final idleExt = idle['extensions'] as Map;
    expect(idleExt.containsKey('typing'), isFalse);
    expect((idleExt['e2ee'] as Map)['enabled'], isTrue);
    expect((idleExt['to_device'] as Map)['enabled'], isTrue);
    expect((idleExt['to_device'] as Map)['since'], '1235');
  });

  test('translateSlidingSyncResponse handles stripped_state, hero name/avatar, and never resurrects left rooms', () {
    final translated = translateSlidingSyncResponse({
      'pos': 'pos_spec',
      'rooms': {
        '!hero_dm:example.org': {
          'heroes': [
            {
              'user_id': '@peer:example.org',
              'name': 'Peer Legacy',
              'avatar': 'mxc://example.org/peer',
            },
          ],
          'joined_count': 2,
          'timeline': [],
        },
        '!spec_invite:example.org': {
          'stripped_state': [
            {
              'type': 'm.room.name',
              'state_key': '',
              'sender': '@bob:example.org',
              'content': {'name': 'Spec Invite'},
            },
          ],
        },
        '!left_room:example.org': {'membership': 'leave', 'timeline': []},
      },
      'extensions': {
        'account_data': {
          'rooms': {
            '!left_room:example.org': [
              {
                'type': 'm.fully_read',
                'content': {'event_id': r'$e1'},
              },
            ],
            '!spec_invite:example.org': [
              {
                'type': 'm.tag',
                'content': {'tags': {}},
              },
            ],
          },
        },
        'receipts': {
          'rooms': {
            '!left_room:example.org': {'type': 'm.receipt', 'content': {}},
          },
        },
        'typing': {
          'rooms': {
            '!left_room:example.org': {
              'type': 'm.typing',
              'content': {
                'user_ids': ['@bob:example.org'],
              },
            },
          },
        },
      },
    }, currentUserId: '@alice:example.org');

    final rooms = translated.syncUpdate.rooms!;
    expect(rooms.invite?.containsKey('!spec_invite:example.org'), isTrue);
    expect(rooms.leave?.containsKey('!left_room:example.org'), isTrue);
    expect(
      rooms.leave!['!left_room:example.org']!.accountData?.single.type,
      'm.fully_read',
    );
    // Neither the left room nor the invite may be resurrected into rooms.join.
    expect(rooms.join?.containsKey('!left_room:example.org'), isFalse);
    expect(rooms.join?.containsKey('!spec_invite:example.org'), isFalse);

    final heroState = rooms.join!['!hero_dm:example.org']!.state!;
    expect(heroState.single.stateKey, '@peer:example.org');
    expect(heroState.single.content['displayname'], 'Peer Legacy');
    expect(heroState.single.content['avatar_url'], 'mxc://example.org/peer');
  });

  test('translateSlidingSyncResponse maps rooms, invites, leaves, e2ee, to_device, account_data, receipts, and typing', () {
    final payload = <String, Object?>{
      'pos': 'pos_42',
      'lists': {
        'rooms': {'count': 128},
        'invites': {'count': 1},
      },
      'rooms': {
        '!joined:example.org': {
          'heroes': [
            {'user_id': '@bob:example.org', 'displayname': 'Bob'},
          ],
          'joined_count': 2,
          'invited_count': 0,
          'notification_count': 3,
          'highlight_count': 1,
          'limited': true,
          'prev_batch': 'pb_joined_1',
          'required_state': [
            {
              'type': 'm.room.name',
              'state_key': '',
              'event_id': r'$st1',
              'sender': '@bob:example.org',
              'origin_server_ts': 1700000000000,
              'content': {'name': 'Sliding Room'},
            },
          ],
          'timeline': [
            {
              'type': 'm.room.message',
              'event_id': r'$m1',
              'sender': '@bob:example.org',
              'origin_server_ts': 1700000001000,
              'content': {'msgtype': 'm.text', 'body': 'hello sliding sync'},
            },
          ],
        },
        '!invite:example.org': {
          'invite_state': [
            {
              'type': 'm.room.name',
              'state_key': '',
              'sender': '@carol:example.org',
              'content': {'name': 'Invite Room'},
            },
          ],
        },
        '!left:example.org': {
          'timeline': [
            {
              'type': 'm.room.member',
              'state_key': '@me:example.org',
              'event_id': r'$lv1',
              'sender': '@me:example.org',
              'origin_server_ts': 1700000002000,
              'content': {'membership': 'leave'},
            },
          ],
        },
      },
      'extensions': {
        'e2ee': {
          'device_lists': {
            'changed': ['@bob:example.org'],
            'left': ['@old:example.org'],
          },
          'device_one_time_keys_count': {'signed_curve25519': 47},
          'device_unused_fallback_key_types': ['signed_curve25519'],
        },
        'to_device': {
          'next_batch': 'td_99',
          'events': [
            {
              'type': 'm.room_key',
              'sender': '@bob:example.org',
              'content': {'algorithm': 'm.megolm.v1.aes-sha2'},
            },
          ],
        },
        'account_data': {
          'global': [
            {
              'type': 'm.direct',
              'content': {
                '@bob:example.org': ['!joined:example.org'],
              },
            },
          ],
          'rooms': {
            '!joined:example.org': [
              {
                'type': 'm.fully_read',
                'content': {'event_id': r'$m1'},
              },
            ],
          },
        },
        'receipts': {
          'rooms': {
            '!joined:example.org': {
              'type': 'm.receipt',
              'content': {
                r'$m1': {
                  'm.read': {
                    '@bob:example.org': {'ts': 1700000001500},
                  },
                },
              },
            },
          },
        },
        'typing': {
          'rooms': {
            '!joined:example.org': {
              'type': 'm.typing',
              'content': {
                'user_ids': ['@bob:example.org'],
              },
            },
          },
        },
      },
    };

    final translated = translateSlidingSyncResponse(
      payload,
      currentUserId: '@me:example.org',
    );

    expect(translated.pos, 'pos_42');
    expect(translated.toDeviceNextBatch, 'td_99');
    expect(translated.listCounts, {'rooms': 128, 'invites': 1});
    expect(translated.roomsTouched, 3);

    final sync = translated.syncUpdate;
    expect(sync.nextBatch, 'pos_42');

    final joined = sync.rooms?.join?['!joined:example.org'];
    expect(joined, isNotNull);
    expect(joined!.summary?.mHeroes, ['@bob:example.org']);
    expect(joined.summary?.mJoinedMemberCount, 2);
    expect(joined.unreadNotifications?.notificationCount, 3);
    expect(joined.unreadNotifications?.highlightCount, 1);
    expect(joined.state?.map((e) => e.type), contains('m.room.name'));
    expect(
      joined.state?.any(
        (e) =>
            e.type == 'm.room.member' &&
            e.stateKey == '@bob:example.org' &&
            e.content['displayname'] == 'Bob',
      ),
      isTrue,
    );
    expect(joined.timeline?.events?.single.eventId, r'$m1');
    expect(joined.timeline?.limited, isTrue);
    expect(joined.timeline?.prevBatch, 'pb_joined_1');
    expect(joined.accountData?.single.type, 'm.fully_read');
    expect(
      joined.ephemeral?.map((e) => e.type).toList(),
      containsAll(['m.receipt', 'm.typing']),
    );

    final invited = sync.rooms?.invite?['!invite:example.org'];
    expect(invited?.inviteState?.single.type, 'm.room.name');

    final left = sync.rooms?.leave?['!left:example.org'];
    expect(left?.timeline?.events?.single.eventId, r'$lv1');

    expect(sync.deviceLists?.changed, ['@bob:example.org']);
    expect(sync.deviceLists?.left, ['@old:example.org']);
    expect(sync.deviceOneTimeKeysCount, {'signed_curve25519': 47});
    expect(sync.deviceUnusedFallbackKeyTypes, ['signed_curve25519']);
    expect(sync.toDevice?.single.type, 'm.room_key');
    expect(sync.accountData?.single.type, 'm.direct');
  });

  test('SlidingSyncController probes MSC4186, syncs rooms, recovers from M_UNKNOWN_POS, and handles room subscriptions', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    SlidingSyncController.clearCapabilityCache();

    final controller = SlidingSyncController.instance;
    controller.initialBackoff = const Duration(milliseconds: 50);
    controller.pollTimeout = const Duration(milliseconds: 200);

    final seenBodies = <Map<String, Object?>>[];
    final seenPos = <String?>[];
    var syncCall = 0;
    final firstSyncDone = Completer<void>();
    final thirdSyncDone = Completer<void>();

    http.Client makeMockHttp() => MockClient((request) async {
      if (request.url.path.contains('/filter')) {
        return http.Response(jsonEncode({'filter_id': 'f1'}), 200);
      }
      if (request.url.path == '/_matrix/client/versions') {
        return http.Response(
          jsonEncode({
            'versions': ['v1.11'],
            'unstable_features': {kSimplifiedSlidingSyncFeature: true},
          }),
          200,
        );
      }
      if (request.url.path == kSimplifiedSlidingSyncPath) {
        syncCall++;
        final body = jsonDecode(request.body) as Map<String, Object?>;
        seenBodies.add(body);
        seenPos.add(request.url.queryParameters['pos']);

        if (syncCall == 1) {
          if (!firstSyncDone.isCompleted) firstSyncDone.complete();
          return http.Response(
            jsonEncode({
              'pos': 'p1',
              'lists': {
                'rooms': {'count': 1},
                'invites': {'count': 0},
              },
              'rooms': {
                '!r1:example.org': {
                  'joined_count': 2,
                  'notification_count': 1,
                  'required_state': [
                    {
                      'type': 'm.room.name',
                      'state_key': '',
                      'event_id': r'$s1',
                      'sender': '@bob:example.org',
                      'origin_server_ts': 1700000000000,
                      'content': {'name': 'Fast Room'},
                    },
                  ],
                  'timeline': [
                    {
                      'type': 'm.room.message',
                      'event_id': r'$m1',
                      'sender': '@bob:example.org',
                      'origin_server_ts': 1700000001000,
                      'content': {
                        'msgtype': 'm.text',
                        'body': 'hi from msc4186',
                      },
                    },
                  ],
                },
              },
              'extensions': {
                'to_device': {'next_batch': 'td_keep', 'events': []},
              },
            }),
            200,
          );
        }

        if (syncCall == 2) {
          // Simulate server expiring sliding sync pos.
          return http.Response(
            jsonEncode({'errcode': 'M_UNKNOWN_POS', 'error': 'Unknown pos'}),
            400,
          );
        }

        if (syncCall == 3) {
          if (!thirdSyncDone.isCompleted) thirdSyncDone.complete();
          return http.Response(
            jsonEncode({
              'pos': 'p2',
              'lists': {
                'rooms': {'count': 1},
              },
              'rooms': {},
            }),
            200,
          );
        }

        await Future<void>.delayed(const Duration(milliseconds: 200));
        return http.Response(jsonEncode({'pos': 'p2', 'rooms': {}}), 200);
      }
      return http.Response('{}', 200);
    });

    controller.httpClientFactory = makeMockHttp;
    final client = await _makeLoggedInTestClient(
      'det_ss_ctrl_ok',
      makeMockHttp(),
    );
    addTearDown(() async {
      controller.httpClientFactory = DetProxy.createHttpClient;
      await controller.detach();
      await client.dispose();
      SlidingSyncController.clearCapabilityCache();
    });

    await controller.attach(
      client,
      accountId: 'acc1',
      mode: SyncTransportMode.auto,
    );
    await firstSyncDone.future.timeout(const Duration(seconds: 5));
    controller.subscribeRoom('!r1:example.org');

    await thirdSyncDone.future.timeout(const Duration(seconds: 5));
    await Future<void>.delayed(const Duration(milliseconds: 50));

    expect(controller.activeTransport, ActiveSyncTransport.slidingSync);
    expect(controller.serverSupportsSlidingSync, isTrue);
    expect(controller.pos, 'p2');

    final room = client.getRoomById(RoomId('!r1:example.org'));
    expect(room, isNotNull);
    expect(room!.name, 'Fast Room');
    expect(room.lastEvent?.body, 'hi from msc4186');

    // Call 1: initial sync (no pos, includes sticky lists).
    expect(seenPos[0], isNull);
    expect(seenBodies[0]['lists'], isNotNull);

    // Call 2: sent pos='p1', got 400 M_UNKNOWN_POS.
    expect(seenPos[1], 'p1');

    // Call 3: recovered with pos=null, re-sent sticky lists + active room_subscriptions,
    // AND preserved to_device.since='td_keep'.
    expect(seenPos[2], isNull);
    expect(seenBodies[2]['lists'], isNotNull);
    expect((seenBodies[2]['room_subscriptions'] as Map).keys, [
      '!r1:example.org',
    ]);
    final ext3 = seenBodies[2]['extensions'] as Map;
    expect((ext3['to_device'] as Map)['since'], 'td_keep');
  });

  test('SlidingSyncController automatically falls back to standard /sync when server does not support MSC4186', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    SlidingSyncController.clearCapabilityCache();

    final controller = SlidingSyncController.instance;
    http.Client makeLegacyMockHttp() => MockClient((request) async {
      if (request.url.path.contains('/filter')) {
        return http.Response(jsonEncode({'filter_id': 'f1'}), 200);
      }
      if (request.url.path == '/_matrix/client/versions') {
        return http.Response(
          jsonEncode({
            'versions': ['v1.11'],
            'unstable_features': {},
          }),
          200,
        );
      }
      return http.Response(
        jsonEncode({'next_batch': 'legacy_1', 'rooms': {}}),
        200,
      );
    });

    controller.httpClientFactory = makeLegacyMockHttp;
    final client = await _makeLoggedInTestClient(
      'det_ss_ctrl_fallback',
      makeLegacyMockHttp(),
    );
    addTearDown(() async {
      controller.httpClientFactory = DetProxy.createHttpClient;
      await controller.detach();
      client.backgroundSync = false;
      await client.dispose();
      SlidingSyncController.clearCapabilityCache();
    });

    await controller.attach(
      client,
      accountId: 'acc_legacy',
      mode: SyncTransportMode.auto,
    );

    expect(controller.activeTransport, ActiveSyncTransport.standard);
    expect(controller.serverSupportsSlidingSync, isFalse);
    expect(controller.isSlidingSyncActive, isFalse);
  });

  test(
    'SlidingSyncController degrades gracefully on runtime 404 M_UNRECOGNIZED',
    () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      SharedPreferences.setMockInitialValues({});
      SlidingSyncController.clearCapabilityCache();

      final controller = SlidingSyncController.instance;
      controller.pollTimeout = const Duration(milliseconds: 200);
      final fellBack = Completer<void>();

      http.Client makeBrokenMscHttp() => MockClient((request) async {
        if (request.url.path.contains('/filter')) {
          return http.Response(jsonEncode({'filter_id': 'f1'}), 200);
        }
        if (request.url.path == '/_matrix/client/versions') {
          return http.Response(
            jsonEncode({
              'versions': ['v1.11'],
              'unstable_features': {kSimplifiedSlidingSyncFeature: true},
            }),
            200,
          );
        }
        if (request.url.path == kSimplifiedSlidingSyncPath) {
          return http.Response(
            jsonEncode({
              'errcode': 'M_UNRECOGNIZED',
              'error': 'Unrecognized request',
            }),
            404,
          );
        }
        return http.Response(
          jsonEncode({'next_batch': 'fallback_ok', 'rooms': {}}),
          200,
        );
      });

      void onChange() {
        if (controller.activeTransport == ActiveSyncTransport.standard &&
            controller.serverSupportsSlidingSync == false &&
            !fellBack.isCompleted) {
          fellBack.complete();
        }
      }

      controller.addListener(onChange);
      controller.httpClientFactory = makeBrokenMscHttp;
      final client = await _makeLoggedInTestClient(
        'det_ss_ctrl_404',
        makeBrokenMscHttp(),
      );
      addTearDown(() async {
        controller.removeListener(onChange);
        controller.httpClientFactory = DetProxy.createHttpClient;
        await controller.detach();
        client.backgroundSync = false;
        await client.dispose();
        SlidingSyncController.clearCapabilityCache();
      });

      await controller.attach(
        client,
        accountId: 'acc_404',
        mode: SyncTransportMode.auto,
      );
      await fellBack.future.timeout(const Duration(seconds: 5));

      expect(controller.activeTransport, ActiveSyncTransport.standard);
      expect(controller.serverSupportsSlidingSync, isFalse);
      expect(controller.lastFallbackReason, contains('404'));
    },
  );

  test('SlidingSyncController auto-expands room window and supports live setMode switching', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    SlidingSyncController.clearCapabilityCache();

    final controller = SlidingSyncController.instance;
    controller.pollTimeout = const Duration(milliseconds: 200);
    final expandedPollSeen = Completer<void>();

    http.Client makeLargeAccountHttp() => MockClient((request) async {
      if (request.url.path.contains('/filter')) {
        return http.Response(jsonEncode({'filter_id': 'f1'}), 200);
      }
      if (request.url.path == '/_matrix/client/versions') {
        return http.Response(
          jsonEncode({
            'versions': ['v1.11'],
            'unstable_features': {kSimplifiedSlidingSyncFeature: true},
          }),
          200,
        );
      }
      if (request.url.path == kSimplifiedSlidingSyncPath) {
        final body = jsonDecode(request.body) as Map<String, Object?>;
        final lists = body['lists'] as Map?;
        final rooms = lists?['rooms'] as Map?;
        final ranges = rooms?['ranges'] as List?;
        if (ranges != null &&
            ranges.isNotEmpty &&
            (ranges.first as List)[1] == 99 &&
            !expandedPollSeen.isCompleted) {
          expandedPollSeen.complete();
        }
        await Future<void>.delayed(const Duration(milliseconds: 30));
        return http.Response(
          jsonEncode({
            'pos': 'pos_large',
            'lists': {
              'rooms': {'count': 150},
              'invites': {'count': 0},
            },
            'rooms': {},
          }),
          200,
        );
      }
      return http.Response(
        jsonEncode({'next_batch': 'std_1', 'rooms': {}}),
        200,
      );
    });

    controller.httpClientFactory = makeLargeAccountHttp;
    final client = await _makeLoggedInTestClient(
      'det_ss_ctrl_expand',
      makeLargeAccountHttp(),
    );
    addTearDown(() async {
      controller.httpClientFactory = DetProxy.createHttpClient;
      await controller.detach();
      client.backgroundSync = false;
      await client.dispose();
      SlidingSyncController.clearCapabilityCache();
    });

    await controller.attach(
      client,
      accountId: 'acc_large',
      mode: SyncTransportMode.auto,
    );
    await expandedPollSeen.future.timeout(const Duration(seconds: 5));

    expect(controller.roomRangeEnd, 99);
    expect(controller.totalRoomsCount, 150);

    controller.ensureRoomWindow(120);
    expect(controller.roomRangeEnd, 140);

    await controller.setMode(SyncTransportMode.standardOnly);
    expect(controller.activeTransport, ActiveSyncTransport.standard);
    expect(controller.isSlidingSyncActive, isFalse);

    await controller.setMode(SyncTransportMode.auto);
    expect(controller.activeTransport, ActiveSyncTransport.slidingSync);
    expect(controller.isSlidingSyncActive, isTrue);
  });

  testWidgets(
    'DevToolsPage renders Sync Engine card and toggles SyncTransportMode',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final settings = (await tester.runAsync(AppSettings.load))!;
      expect(settings.syncTransportMode, SyncTransportMode.auto);

      final client = (await tester.runAsync(
        () => _makeLoggedInTestClient(
          'det_ss_devtools_ui',
          MockClient((_) async => http.Response('{}', 200)),
        ),
      ))!;

      await tester.pumpWidget(
        AppSettingsScope(
          settings: settings,
          child: MaterialApp(
            theme: DetTheme.build(DetThemeId.lime, Brightness.light),
            locale: const Locale('zh'),
            supportedLocales: const [Locale('en'), Locale('zh')],
            localizationsDelegates: detLocalizationsDelegates,
            home: DevToolsPage(client: client),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('同步引擎'), findsOneWidget);
      expect(find.text('自动（优先 Sliding Sync）'), findsOneWidget);

      await tester.tap(find.text('自动（优先 Sliding Sync）'));
      await tester.pumpAndSettle();
      expect(settings.syncTransportMode, SyncTransportMode.standardOnly);

      final reloaded = (await tester.runAsync(AppSettings.load))!;
      expect(reloaded.syncTransportMode, SyncTransportMode.standardOnly);
      expect(tester.takeException(), isNull);

      await tester.runAsync(() async {
        client.backgroundSync = false;
        await client.dispose();
      });
    },
  );

  test('translateSlidingSyncResponse downgrades limited=true on initial sync when no gap exists', () {
    final initialPayload = <String, Object?>{
      'pos': 'pos_recover',
      'rooms': {
        '!no_gap:example.org': {
          'initial': true,
          'limited': true,
          'prev_batch': 'pb_1',
          'timeline': [
            {
              'type': 'm.room.message',
              'event_id': r'$known_last',
              'sender': '@bob:example.org',
              'origin_server_ts': 1700000001000,
              'content': {'msgtype': 'm.text', 'body': 'latest'},
            },
          ],
        },
        '!real_gap:example.org': {
          'initial': true,
          'limited': true,
          'prev_batch': 'pb_2',
          'timeline': [
            {
              'type': 'm.room.message',
              'event_id': r'$brand_new',
              'sender': '@bob:example.org',
              'origin_server_ts': 1700000099000,
              'content': {'msgtype': 'm.text', 'body': 'much newer'},
            },
          ],
        },
      },
    };

    final translated = translateSlidingSyncResponse(
      initialPayload,
      currentUserId: '@alice:example.org',
      knownRoomLastEventIds: const {
        '!no_gap:example.org': r'$known_last',
        '!real_gap:example.org': r'$old_before_gap',
      },
    );

    expect(
      translated
          .syncUpdate
          .rooms
          ?.join?['!no_gap:example.org']
          ?.timeline
          ?.limited,
      isFalse,
    );
    expect(
      translated
          .syncUpdate
          .rooms
          ?.join?['!real_gap:example.org']
          ?.timeline
          ?.limited,
      isTrue,
    );
  });

  test('shouldFireSyncRoomNotification suppresses stale unread rooms discovered by window expansion', () {
    final now = DateTime.utc(2026, 12, 12, 4, 10);
    expect(
      shouldFireSyncRoomNotification(
        previousCount: null,
        currentCount: 5,
        lastEventTs: now.subtract(const Duration(hours: 2)),
        now: now,
      ),
      isFalse,
    );
    expect(
      shouldFireSyncRoomNotification(
        previousCount: null,
        currentCount: 1,
        lastEventTs: now.subtract(const Duration(seconds: 10)),
        now: now,
      ),
      isTrue,
    );
    expect(
      shouldFireSyncRoomNotification(
        previousCount: 1,
        currentCount: 2,
        lastEventTs: now.subtract(const Duration(hours: 1)),
        now: now,
      ),
      isTrue,
    );
    expect(
      shouldFireSyncRoomNotification(
        previousCount: 2,
        currentCount: 2,
        lastEventTs: now,
        now: now,
      ),
      isFalse,
    );
  });

  test('SlidingSyncController.syncOnce wakes Sliding Sync with timeout=0 and never hits /v3/sync', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    SlidingSyncController.clearCapabilityCache();

    final controller = SlidingSyncController.instance;
    controller.pollTimeout = const Duration(milliseconds: 500);
    var standardSyncHits = 0;
    var slidingHits = 0;
    final recordedTimeouts = <String>[];
    final initialDone = Completer<void>();

    http.Client makeHttp() => MockClient((request) async {
      if (request.url.path.contains('/filter')) {
        return http.Response(jsonEncode({'filter_id': 'f1'}), 200);
      }
      if (request.url.path.contains('/v3/sync')) {
        standardSyncHits++;
        return http.Response(
          jsonEncode({'next_batch': 'bad_v3', 'rooms': {}}),
          200,
        );
      }
      if (request.url.path == '/_matrix/client/versions') {
        return http.Response(
          jsonEncode({
            'versions': ['v1.11'],
            'unstable_features': {kSimplifiedSlidingSyncFeature: true},
          }),
          200,
        );
      }
      if (request.url.path == kSimplifiedSlidingSyncPath) {
        slidingHits++;
        final t = request.url.queryParameters['timeout'] ?? '';
        recordedTimeouts.add(t);
        if (slidingHits == 1) {
          return http.Response(
            jsonEncode({
              'pos': 'pos_1',
              'lists': {
                'rooms': {'count': 1},
              },
              'rooms': {},
            }),
            200,
          );
        }
        if (t != '0') {
          await Future<void>.delayed(const Duration(milliseconds: 40));
        }
        return http.Response(
          jsonEncode({'pos': 'pos_$slidingHits', 'rooms': {}}),
          200,
        );
      }
      return http.Response('{}', 200);
    });

    void onChange() {
      if (controller.pos == 'pos_1' && !initialDone.isCompleted) {
        initialDone.complete();
      }
    }

    controller.addListener(onChange);
    controller.httpClientFactory = makeHttp;
    final client = await _makeLoggedInTestClient(
      'det_ss_ctrl_synconce',
      makeHttp(),
    );
    addTearDown(() async {
      controller.removeListener(onChange);
      controller.httpClientFactory = DetProxy.createHttpClient;
      controller.pollTimeout = const Duration(seconds: 30);
      await controller.detach();
      client.backgroundSync = false;
      await client.dispose();
      SlidingSyncController.clearCapabilityCache();
    });

    await controller.attach(
      client,
      accountId: 'acc_synconce',
      mode: SyncTransportMode.auto,
    );
    await initialDone.future.timeout(const Duration(seconds: 5));

    final hitsBefore = slidingHits;
    await SlidingSyncController.syncOnce(client);

    expect(standardSyncHits, 0);
    expect(slidingHits, greaterThan(hitsBefore));
    // Both the initial poll and at least one syncOnce tick used timeout=0.
    expect(
      recordedTimeouts.where((t) => t == '0').length,
      greaterThanOrEqualTo(2),
    );
  });

  test('SlidingSyncController.setOfflinePaused suspends polling offline and resumes immediately with timeout=0', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    SlidingSyncController.clearCapabilityCache();

    final controller = SlidingSyncController.instance;
    controller.pollTimeout = const Duration(milliseconds: 200);
    var slidingHits = 0;
    final resumedImmediate = Completer<void>();
    var resumePhase = false;
    final initialDone = Completer<void>();

    http.Client makeHttp() => MockClient((request) async {
      if (request.url.path.contains('/filter')) {
        return http.Response(jsonEncode({'filter_id': 'f1'}), 200);
      }
      if (request.url.path == '/_matrix/client/versions') {
        return http.Response(
          jsonEncode({
            'versions': ['v1.11'],
            'unstable_features': {kSimplifiedSlidingSyncFeature: true},
          }),
          200,
        );
      }
      if (request.url.path == kSimplifiedSlidingSyncPath) {
        slidingHits++;
        final t = request.url.queryParameters['timeout'] ?? '';
        if (resumePhase && t == '0' && !resumedImmediate.isCompleted) {
          resumedImmediate.complete();
        }
        if (slidingHits > 1 && t != '0') {
          await Future<void>.delayed(const Duration(milliseconds: 30));
        }
        return http.Response(
          jsonEncode({
            'pos': 'pos_$slidingHits',
            'lists': {
              'rooms': {'count': 1},
            },
            'rooms': {},
          }),
          200,
        );
      }
      return http.Response('{}', 200);
    });

    void onChange() {
      if (controller.pos == 'pos_1' && !initialDone.isCompleted) {
        initialDone.complete();
      }
    }

    controller.addListener(onChange);
    controller.httpClientFactory = makeHttp;
    final client = await _makeLoggedInTestClient(
      'det_ss_ctrl_offline',
      makeHttp(),
    );
    addTearDown(() async {
      controller.removeListener(onChange);
      controller.httpClientFactory = DetProxy.createHttpClient;
      controller.pollTimeout = const Duration(seconds: 30);
      await controller.detach();
      client.backgroundSync = false;
      await client.dispose();
      SlidingSyncController.clearCapabilityCache();
    });

    await controller.attach(
      client,
      accountId: 'acc_offline',
      mode: SyncTransportMode.auto,
    );
    await initialDone.future.timeout(const Duration(seconds: 5));

    controller.setOfflinePaused(true);
    expect(controller.isOfflinePaused, isTrue);
    // Let any in-flight mock request settle, then verify polling stays quiet.
    await Future<void>.delayed(const Duration(milliseconds: 60));
    final hitsWhilePaused = slidingHits;
    await Future<void>.delayed(const Duration(milliseconds: 120));
    expect(slidingHits, hitsWhilePaused);

    resumePhase = true;
    controller.setOfflinePaused(false);
    expect(controller.isOfflinePaused, isFalse);
    await resumedImmediate.future.timeout(const Duration(seconds: 3));
    expect(slidingHits, greaterThan(hitsWhilePaused));
  });

  test('SlidingSyncController.ensureRoomWindow does not throw when totalRoomsCount <= 29', () async {
    SharedPreferences.setMockInitialValues({});
    SlidingSyncController.clearCapabilityCache();
    final controller = SlidingSyncController.instance;
    controller.initialBackoff = const Duration(milliseconds: 20);

    final initialDone = Completer<void>();

    http.Client makeSmallAccountHttp() => MockClient((request) async {
      if (request.url.path == '/_matrix/client/versions') {
        return http.Response(
          jsonEncode({
            'versions': ['v1.11'],
            'unstable_features': {kSimplifiedSlidingSyncFeature: true},
          }),
          200,
        );
      }
      if (request.url.path == kSimplifiedSlidingSyncPath) {
        if (request.url.queryParameters['pos'] != null) {
          await Future<void>.delayed(const Duration(milliseconds: 500));
        }
        return http.Response(
          jsonEncode({
            'pos': 'pos_small',
            'lists': {
              'rooms': {'count': 3},
              'invites': {'count': 0},
            },
            'rooms': {},
          }),
          200,
        );
      }
      return http.Response(
        jsonEncode({'next_batch': 'std_1', 'rooms': {}}),
        200,
      );
    });

    void onChange() {
      if (controller.totalRoomsCount == 3 && !initialDone.isCompleted) {
        initialDone.complete();
      }
    }

    controller.addListener(onChange);
    controller.httpClientFactory = makeSmallAccountHttp;
    final client = await _makeLoggedInTestClient(
      'det_ss_ctrl_small',
      makeSmallAccountHttp(),
    );
    addTearDown(() async {
      controller.removeListener(onChange);
      controller.httpClientFactory = DetProxy.createHttpClient;
      await controller.detach();
      client.backgroundSync = false;
      await client.dispose();
      SlidingSyncController.clearCapabilityCache();
    });

    await controller.attach(
      client,
      accountId: 'acc_small',
      mode: SyncTransportMode.auto,
    );
    await initialDone.future.timeout(const Duration(seconds: 5));

    expect(controller.isSlidingSyncActive, isTrue);
    expect(controller.totalRoomsCount, 3);
    expect(controller.roomRangeEnd, 29);

    // Must not throw ArgumentError (clamp lowerLimit 29 > upperLimit 2)
    // when scrolling a small account's room list.
    expect(() => controller.ensureRoomWindow(28), returnsNormally);
    expect(() => controller.ensureRoomWindow(50), returnsNormally);
    expect(controller.roomRangeEnd, 29);
  });
}
