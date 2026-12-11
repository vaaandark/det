import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:det/core/app_updater_io.dart';
import 'package:det/core/matrix_rtc_livekit.dart';
import 'package:det/core/network_monitor.dart';
import 'package:det/core/notifications.dart';
import 'package:det/core/push_service_io.dart';
import 'package:det/core/sliding_sync.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/mock_homeserver.dart';
import '../helpers/test_app.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('DetNetworkController', () {
    test(
      'shouldReconnectOnResume & shouldReconnectOnNetworkChange pure helpers',
      () {
        expect(
          shouldReconnectOnResume(
            pausedDuration: const Duration(minutes: 5),
            currentState: SyncConnectionState.connected,
            isOnline: false,
          ),
          isFalse,
        );
        expect(
          shouldReconnectOnResume(
            pausedDuration: null,
            currentState: SyncConnectionState.error,
            isOnline: true,
          ),
          isTrue,
        );
        expect(
          shouldReconnectOnResume(
            pausedDuration: const Duration(seconds: 2),
            currentState: SyncConnectionState.connected,
            isOnline: true,
            isMobile: true,
            lastSyncedAge: const Duration(seconds: 45),
          ),
          isTrue,
        );
        expect(
          shouldReconnectOnResume(
            pausedDuration: const Duration(seconds: 10),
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
          shouldReconnectOnNetworkChange(
            wasOnline: true,
            isOnline: false,
            previousNetworkId: '1',
            nextNetworkId: '2',
            previousTransport: 'wifi',
            nextTransport: 'cellular',
          ),
          isFalse,
        );
        expect(
          shouldReconnectOnNetworkChange(
            wasOnline: false,
            isOnline: true,
            previousNetworkId: null,
            nextNetworkId: null,
            previousTransport: null,
            nextTransport: null,
          ),
          isTrue,
        );
        expect(
          shouldReconnectOnNetworkChange(
            wasOnline: true,
            isOnline: true,
            wasValidated: false,
            isValidated: true,
            previousNetworkId: '1',
            nextNetworkId: '1',
            previousTransport: 'wifi',
            nextTransport: 'wifi',
          ),
          isTrue,
        );
        expect(
          shouldReconnectOnNetworkChange(
            wasOnline: true,
            isOnline: true,
            previousNetworkId: '1',
            nextNetworkId: '2',
            previousTransport: 'wifi',
            nextTransport: 'wifi',
          ),
          isTrue,
        );
        expect(
          shouldReconnectOnNetworkChange(
            wasOnline: true,
            isOnline: true,
            previousNetworkId: '1',
            nextNetworkId: '1',
            previousTransport: 'wifi',
            nextTransport: 'cellular',
          ),
          isTrue,
        );
        expect(
          shouldReconnectOnNetworkChange(
            wasOnline: true,
            isOnline: true,
            previousNetworkId: '1',
            nextNetworkId: '1',
            previousTransport: 'wifi',
            nextTransport: 'wifi',
          ),
          isFalse,
        );
      },
    );

    test(
      'attach, sync status transitions, reconnectNow, and lifecycle hooks',
      () async {
        final hs = MockMatrixHomeserver()..supportsSlidingSync = false;
        hs.seedRoom(roomId: '!net:hs.test', name: 'Net Test');
        final client = await createTestClient(
          name: 'det_net_ctrl',
          homeserver: hs,
          suppressStandardSync: false,
        );

        final ctrl = DetNetworkController.instance;
        ctrl.attach(client);
        expect(ctrl.state, SyncConnectionState.connected);

        // Simulate offline -> reconnectNow stays offline
        ctrl.setTestState(isOnline: false, state: SyncConnectionState.offline);
        await ctrl.reconnectNow(client);
        expect(ctrl.state, SyncConnectionState.offline);

        // Restore online and trigger explicit reconnectNow -> increments reconnectEpoch
        final epochBefore = ctrl.reconnectEpoch.value;
        ctrl.setTestState(isOnline: true, state: SyncConnectionState.error);
        await ctrl.reconnectNow(client);
        expect(ctrl.state, SyncConnectionState.connected);
        expect(ctrl.reconnectEpoch.value, greaterThan(epochBefore));

        // Lifecycle pause -> resume
        ctrl.onAppLifecycleChanged(AppLifecycleState.paused);
        ctrl.onAppLifecycleChanged(AppLifecycleState.resumed);
        await Future<void>.delayed(const Duration(milliseconds: 30));

        // SyncStatus.error while connected triggers silent reconnect or error
        client.onSyncStatus.add(const SyncStatusUpdate(SyncStatus.error));
        await Future<void>.delayed(const Duration(milliseconds: 50));

        // SyncStatus.finished recovers cleanly
        client.onSyncStatus.add(const SyncStatusUpdate(SyncStatus.finished));
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(ctrl.state, SyncConnectionState.connected);

        // Reconnect under active Sliding Sync path
        hs.supportsSlidingSync = true;
        await SlidingSyncController.instance.attach(
          client,
          accountId: 'acc_net',
        );
        ctrl.setTestState(isOnline: true, state: SyncConnectionState.error);
        await ctrl.reconnectNow(client);
        await Future<void>.delayed(const Duration(milliseconds: 30));
        await SlidingSyncController.instance.detach();

        ctrl.detach(client);
        await disposeTestClient(client);
      },
    );
  });

  group('DetNotifications', () {
    test(
      'channelFor, roomNotificationId, foreground suppression, and dedupe/cap',
      () {
        expect(
          DetNotifications.channelFor(isMention: false),
          DetNotifications.messagesChannelId,
        );
        expect(
          DetNotifications.channelFor(isMention: true),
          DetNotifications.mentionsChannelId,
        );

        final id1 = DetNotifications.roomNotificationId('!roomA:hs.test');
        final id2 = DetNotifications.roomNotificationId('!roomA:hs.test');
        expect(id1, id2);
        expect(id1, greaterThanOrEqualTo(2));

        DetNotifications.activeRoomId.value = '!active:hs.test';
        DetNotifications.setAppInForeground(true);
        expect(DetNotifications.shouldNotifyRoom('!active:hs.test'), isFalse);
        expect(DetNotifications.shouldNotifyRoom('!other:hs.test'), isTrue);

        DetNotifications.setAppInForeground(false);
        expect(DetNotifications.shouldNotifyRoom('!active:hs.test'), isTrue);
        DetNotifications.setAppInForeground(true);
        DetNotifications.activeRoomId.value = null;

        final history = <NotificationMessageEntry>[];
        final t0 = DateTime(2026, 1, 1, 12, 0, 0);
        expect(
          DetNotifications.appendMessageEntry(
            history,
            NotificationMessageEntry(sender: 'Bob', text: 'hi', timestamp: t0),
          ),
          isTrue,
        );
        // Exact duplicate within 2 seconds is suppressed
        expect(
          DetNotifications.appendMessageEntry(
            history,
            NotificationMessageEntry(
              sender: 'Bob',
              text: 'hi',
              timestamp: t0.add(const Duration(milliseconds: 500)),
            ),
          ),
          isFalse,
        );
        // Same text > 2s later is accepted; cap stays at maxHistoryPerRoom (6)
        for (var i = 1; i <= 8; i++) {
          DetNotifications.appendMessageEntry(
            history,
            NotificationMessageEntry(
              sender: 'Bob',
              text: 'msg $i',
              timestamp: t0.add(Duration(seconds: i * 5)),
            ),
          );
        }
        expect(history.length, DetNotifications.maxHistoryPerRoom);
        expect(history.last.text, 'msg 8');
      },
    );
  });

  group('app_updater_io.dart', () {
    test(
      'quoting, updater scripts, payload resolution, and writability checks',
      () async {
        expect(
          quotePowerShellLiteral("C:\\O'Brien\\det"),
          "'C:\\O''Brien\\det'",
        );
        expect(quotePosixShellLiteral("/opt/it's/det"), "'/opt/it'\\''s/det'");

        final winScript = buildWindowsUpdaterScript(
          targetPid: 1234,
          stageRoot: r'C:\tmp\stage',
          stageDir: r'C:\tmp\stage',
          installDir: r'C:\det',
          exePath: r'C:\det\det.exe',
          archivePath: r'C:\tmp\det.zip',
          relaunch: true,
        );
        expect(winScript, contains('robocopy.exe'));
        expect(winScript, contains('Start-Process'));

        final linScript = buildLinuxUpdaterScript(
          targetPid: 5678,
          stageRoot: '/tmp/stage',
          stageDir: '/tmp/stage',
          installDir: '/opt/det',
          exePath: '/opt/det/det',
          archivePath: '/tmp/det.tar.gz',
          relaunch: false,
        );
        expect(linScript, contains('cp -af'));
        expect(linScript, isNot(contains('nohup')));

        // Temp directory tests for resolveExtractedPayloadDir & canSelfUpdateDesktopImpl
        final tmp = await Directory.systemTemp.createTemp('det_upd_test_');
        try {
          // Root executable
          final exeFile = File(p.join(tmp.path, 'det'));
          await exeFile.writeAsString('#!/bin/sh\n');
          expect(
            await resolveExtractedPayloadDir(tmp.path, isWindows: false),
            tmp.path,
          );
          expect(
            await canSelfUpdateDesktopImpl(
              executablePathOverride: exeFile.path,
              isWindowsOverride: false,
              isLinuxOverride: true,
            ),
            isTrue,
          );
          // Sandbox paths must reject self-update
          expect(
            await canSelfUpdateDesktopImpl(
              executablePathOverride: '/tmp/.mount_det123/det',
              isWindowsOverride: false,
              isLinuxOverride: true,
            ),
            isFalse,
          );
          expect(
            await canSelfUpdateDesktopImpl(
              executablePathOverride: '/app/bin/det',
              isWindowsOverride: false,
              isLinuxOverride: true,
            ),
            isFalse,
          );
          expect(
            await canSelfUpdateDesktopImpl(
              executablePathOverride: '/snap/det/current/det',
              isWindowsOverride: false,
              isLinuxOverride: true,
            ),
            isFalse,
          );
          // Wrong binary name rejected
          expect(
            await canSelfUpdateDesktopImpl(
              executablePathOverride: p.join(tmp.path, 'other'),
              isWindowsOverride: false,
              isLinuxOverride: true,
            ),
            isFalse,
          );

          // Nested wrapper directory resolution
          final nestedStage = Directory(p.join(tmp.path, 'nested_stage'));
          final inner = Directory(p.join(nestedStage.path, 'det-linux'));
          await inner.create(recursive: true);
          await File(p.join(inner.path, 'det.exe')).writeAsString('bin');
          expect(
            await resolveExtractedPayloadDir(nestedStage.path, isWindows: true),
            inner.path,
          );

          await deleteFileQuietly(exeFile.path);
          expect(await exeFile.exists(), isFalse);
          await deleteDirQuietly(nestedStage.path);
          expect(await nestedStage.exists(), isFalse);
        } finally {
          await deleteDirQuietly(tmp.path);
        }
      },
    );

    test('extractDesktopUpdate unpacks valid Linux tar.gz and rejects missing binary', () async {
      if (!Platform.isLinux) return;
      final tmp = await Directory.systemTemp.createTemp('det_extract_test_');
      try {
        // 1. Valid archive containing det binary inside wrapper dir
        final srcDir = Directory(p.join(tmp.path, 'src', 'det-bundle'));
        await srcDir.create(recursive: true);
        await File(p.join(srcDir.path, 'det')).writeAsString('#!/bin/sh\n');
        final validArchive = p.join(tmp.path, 'valid.tar.gz');
        final tarOk = await Process.run('tar', [
          '-czf',
          validArchive,
          '-C',
          p.join(tmp.path, 'src'),
          'det-bundle',
        ]);
        expect(tarOk.exitCode, 0);

        final extracted = await extractDesktopUpdate(
          archivePath: validArchive,
          stageParentDir: tmp.path,
        );
        expect(
          await File(p.join(extracted.payloadRoot, 'det')).exists(),
          isTrue,
        );
        await deleteDirQuietly(extracted.stageDir);

        // 2. Archive missing det executable throws FormatException and cleans up
        final badSrc = Directory(p.join(tmp.path, 'bad'));
        await badSrc.create(recursive: true);
        await File(p.join(badSrc.path, 'readme.txt')).writeAsString('nope');
        final badArchive = p.join(tmp.path, 'bad.tar.gz');
        await Process.run('tar', ['-czf', badArchive, '-C', badSrc.path, '.']);
        await expectLater(
          () => extractDesktopUpdate(
            archivePath: badArchive,
            stageParentDir: tmp.path,
          ),
          throwsFormatException,
        );
      } finally {
        await deleteDirQuietly(tmp.path);
      }
    });
  });

  group('push_service_io.dart', () {
    test('parseUnifiedPushPayload & formatPushPreview handle all Matrix event kinds', () {
      expect(
        parseUnifiedPushPayload(Uint8List.fromList(utf8.encode('not json'))),
        isNull,
      );
      expect(
        parseUnifiedPushPayload(Uint8List.fromList(utf8.encode('{}'))),
        isNull,
      );
      expect(
        parseUnifiedPushPayload(
          Uint8List.fromList(utf8.encode('{"notification":{"room_id":""}}')),
        ),
        isNull,
      );

      final parsed = parseUnifiedPushPayload(
        Uint8List.fromList(
          utf8.encode(
            jsonEncode({
              'notification': {
                'room_id': '!r:hs.test',
                'event_id': r'$e1',
                'room_name': '  Team  ',
                'sender_display_name': 'Bob',
                'content': {'body': 'Hello push'},
              },
            }),
          ),
        ),
      );
      expect(parsed?.roomId, '!r:hs.test');
      expect(parsed?.eventId, r'$e1');
      expect(parsed?.roomName, 'Team');
      expect(parsed?.senderName, 'Bob');
      expect(parsed?.body, 'Hello push');

      expect(
        formatPushPreview(
          eventType: EventTypes.Message,
          redacted: true,
          isZh: false,
        ),
        'Message deleted',
      );
      expect(
        formatPushPreview(
          eventType: EventTypes.Message,
          redacted: true,
          isZh: true,
        ),
        '消息已撤回',
      );
      expect(
        formatPushPreview(
          eventType: EventTypes.Message,
          unableToDecrypt: true,
          isZh: false,
        ),
        'Encrypted message',
      );
      expect(
        formatPushPreview(eventType: EventTypes.Sticker, isZh: false),
        '[Sticker]',
      );
      expect(
        formatPushPreview(
          eventType: 'org.matrix.msc3381.poll.start',
          isZh: false,
        ),
        '[Poll]',
      );
      expect(
        formatPushPreview(eventType: EventTypes.CallInvite, isZh: false),
        'Incoming call',
      );
      expect(
        formatPushPreview(eventType: 'org.matrix.msc3672.beacon', isZh: false),
        '[Location]',
      );
      expect(
        formatPushPreview(eventType: EventTypes.Reaction, isZh: false),
        'Reacted to a message',
      );
      for (final entry in {
        MessageTypes.Image: '[Image]',
        MessageTypes.Video: '[Video]',
        MessageTypes.Audio: '[Audio]',
        MessageTypes.File: '[File]',
        MessageTypes.Sticker: '[Sticker]',
        MessageTypes.Location: '[Location]',
      }.entries) {
        expect(
          formatPushPreview(
            eventType: EventTypes.Message,
            messageType: entry.key,
            isZh: false,
          ),
          entry.value,
        );
      }
      expect(
        formatPushPreview(
          eventType: EventTypes.Message,
          messageType: MessageTypes.Text,
          body: 'Watch out: ||Darth Vader||!',
          isZh: false,
        ),
        'Watch out: [Spoiler]!',
      );
      expect(
        formatPushPreview(
          eventType: EventTypes.Message,
          messageType: MessageTypes.Text,
          body: '   ',
          isZh: true,
        ),
        '新消息',
      );
    });

    test(
      'PushService safely reports unsupported on non-Android host',
      () async {
        expect(PushService.supported, isFalse);
        await PushService.init();
        expect(PushService.status.value, PushStatus.unsupported);
        await expectLater(PushService.enable(), throwsUnsupportedError);
      },
    );
  });

  group('matrix_rtc_livekit.dart', () {
    test('parseRtcFociFromWellKnown, discoverLiveKitFocus, requestLiveKitSfuCredentials, and Element Call URL', () async {
      expect(parseRtcFociFromWellKnown({}), isEmpty);
      final parsed = parseRtcFociFromWellKnown({
        'org.matrix.msc4143.rtc_foci': [
          {'type': 'other', 'livekit_service_url': 'https://ignore.test'},
          {'type': 'livekit', 'livekit_service_url': 'ftp://bad.test'},
          {'type': 'livekit', 'livekit_service_url': 'https://lk.hs.test/'},
        ],
      });
      expect(parsed.length, 1);
      expect(parsed.first.serviceUrl.toString(), 'https://lk.hs.test/');

      final callUrl = buildElementCallLaunchUrl(
        roomId: '!call:hs.test',
        livekitServiceUrl: 'https://lk.hs.test/',
      );
      expect(callUrl.host, 'call.element.io');
      expect(callUrl.fragment, contains('livekit_service_url'));

      final hs = MockMatrixHomeserver()..livekitServiceUrl = 'https://hs.test/';
      final client = await createTestClient(
        name: 'det_lk_test',
        homeserver: hs,
      );
      final focus = await discoverLiveKitFocus(client);
      expect(focus, isNotNull);
      expect(focus!.serviceUrl.toString(), 'https://hs.test/');

      final creds = await requestLiveKitSfuCredentials(
        client,
        roomId: '!call:hs.test',
        focus: focus,
      );
      expect(creds.url.toString(), 'wss://livekit.hs.test');
      expect(creds.jwt, 'eyJ.mock.jwt');

      await disposeTestClient(client);
    });
  });

  group('DetNotifications lifecycle & background handler guards', () {
    test('init, setEnabled(false), show, incoming call, cancel, clearAll, and background handler guards behave safely', () async {
      SharedPreferences.setMockInitialValues({'notifications.enabled': false});
      await DetNotifications.init();
      await DetNotifications.areSystemNotificationsEnabled();
      await DetNotifications.openSystemNotificationSettings();
      expect(await DetNotifications.setEnabled(false), isTrue);

      await DetNotifications.show(
        roomId: '!n1:hs.test',
        title: 'Bob',
        body: 'First DM',
        senderName: 'Bob',
        isGroup: false,
        imagePreviewBytes: Uint8List.fromList([1, 2, 3, 4]),
        avatarBytes: Uint8List.fromList([5, 6, 7]),
        force: true,
      );
      await DetNotifications.showIncomingCall(callerName: 'Bob', isVideo: true);
      await DetNotifications.cancelIncomingCall();
      await DetNotifications.cancelRoom('!n1:hs.test');
      await DetNotifications.clearAll();

      // Background handler early-exit guards (empty payload, call payload,
      // unknown action, empty reply input) must return cleanly without IO.
      await detNotificationBackgroundHandler(
        const NotificationResponse(
          notificationResponseType:
              NotificationResponseType.selectedNotificationAction,
          payload: '',
          actionId: DetNotifications.actionMarkRead,
        ),
      );
      await detNotificationBackgroundHandler(
        const NotificationResponse(
          notificationResponseType:
              NotificationResponseType.selectedNotificationAction,
          payload: DetNotifications.callPayload,
          actionId: DetNotifications.actionMarkRead,
        ),
      );
      await detNotificationBackgroundHandler(
        const NotificationResponse(
          notificationResponseType:
              NotificationResponseType.selectedNotificationAction,
          payload: '!r:hs.test',
          actionId: 'unknown_action',
        ),
      );
      await detNotificationBackgroundHandler(
        const NotificationResponse(
          notificationResponseType:
              NotificationResponseType.selectedNotificationAction,
          payload: '!r:hs.test',
          actionId: DetNotifications.actionReply,
          input: '   ',
        ),
      );
    });
  });
}
