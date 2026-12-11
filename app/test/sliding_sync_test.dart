import 'package:det/core/sliding_sync_translator.dart';
import 'package:flutter_test/flutter_test.dart';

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

  test('buildSlidingSyncRequestBody sends full sticky params initially and lean deltas later', () {
    final initial = buildSlidingSyncRequestBody(
      connId: 'det-main',
      includeStickyParams: true,
      roomRangeEnd: 29,
      activeSubscriptions: {'!active:example.org'},
      activeTypingRoomId: '!active:example.org',
      toDeviceSince: 'td_1',
    );
    expect(initial['conn_id'], 'det-main');
    expect((initial['lists'] as Map).keys, containsAll(['rooms', 'invites']));
    expect((initial['room_subscriptions'] as Map).keys, [
      '!active:example.org',
    ]);
    final ext = initial['extensions'] as Map;
    expect((ext['e2ee'] as Map)['enabled'], isTrue);
    expect((ext['to_device'] as Map)['since'], 'td_1');
    expect((ext['typing'] as Map)['rooms'], ['!active:example.org']);

    // Steady-state incremental poll with no changes sends only conn_id.
    final steady = buildSlidingSyncRequestBody(
      connId: 'det-main',
      includeStickyParams: false,
      roomRangeEnd: 29,
      activeSubscriptions: {'!active:example.org'},
      activeTypingRoomId: '!active:example.org',
    );
    expect(steady, {'conn_id': 'det-main'});

    // Incremental poll after switching active room sends only delta fields.
    final switched = buildSlidingSyncRequestBody(
      connId: 'det-main',
      includeStickyParams: false,
      roomRangeEnd: 79,
      rangesChanged: true,
      newSubscriptions: {'!room2:example.org'},
      activeSubscriptions: {'!room2:example.org'},
      unsubscribedRooms: {'!active:example.org'},
      activeTypingRoomId: '!room2:example.org',
      typingChanged: true,
      toDeviceSince: 'td_2',
      toDeviceSinceChanged: true,
    );
    expect(((switched['lists'] as Map)['rooms'] as Map)['ranges'], [
      [0, 79],
    ]);
    expect(switched['unsubscribe_rooms'], ['!active:example.org']);
    expect((switched['room_subscriptions'] as Map).keys, [
      '!room2:example.org',
    ]);
    final swExt = switched['extensions'] as Map;
    expect((swExt['to_device'] as Map)['since'], 'td_2');
    expect((swExt['typing'] as Map)['rooms'], ['!room2:example.org']);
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
    expect(joined.state?.single.type, 'm.room.name');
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
}
