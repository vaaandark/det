import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unifiedpush/unifiedpush.dart';

import 'notifications.dart';

enum PushStatus {
  unsupported,
  noDistributor,
  disabled,
  registering,
  enabled,
  error,
}

/// Thin bridge between a UnifiedPush distributor and the Matrix pusher API.
///
/// Only Android is implemented; Windows/Linux keep the local notification path.
abstract final class PushService {
  static const _appId = 'top.vaaandark.det';
  static const _enabledPref = 'unifiedpush.enabled';

  static final ValueNotifier<PushStatus> status = ValueNotifier(
    PushStatus.unsupported,
  );
  static String? endpoint;
  static String? distributor;
  static String? error;

  static Client? _client;
  static bool _initialized = false;
  static bool _wanted = false;

  static bool get supported => Platform.isAndroid;

  static Future<void> init() async {
    if (!supported) {
      status.value = PushStatus.unsupported;
      return;
    }
    if (_initialized) return;
    _initialized = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      _wanted = prefs.getBool(_enabledPref) ?? false;
      await UnifiedPush.initialize(
        onNewEndpoint: _onEndpoint,
        onRegistrationFailed: (instance) {
          error = 'registration failed';
          status.value = PushStatus.error;
        },
        onUnregistered: (instance) {
          endpoint = null;
          status.value = PushStatus.disabled;
        },
        onMessage: _onMessage,
      );
      await refreshDistributors(registerIfWanted: true);
    } catch (e) {
      error = '$e';
      status.value = PushStatus.error;
    }
  }

  static Future<void> refreshDistributors({
    bool registerIfWanted = false,
  }) async {
    if (!supported) return;
    try {
      final distributors = await UnifiedPush.getDistributors();
      distributor =
          await UnifiedPush.getDistributor() ??
          (distributors.isEmpty ? null : distributors.first);
      if (distributors.isEmpty) {
        status.value = PushStatus.noDistributor;
        return;
      }
      if (_wanted && registerIfWanted) {
        status.value = PushStatus.registering;
        await UnifiedPush.registerApp();
      } else {
        status.value = endpoint == null
            ? PushStatus.disabled
            : PushStatus.enabled;
      }
    } catch (e) {
      error = '$e';
      status.value = PushStatus.error;
    }
  }

  static void attachClient(Client? client) {
    _client = client;
    if (client != null && endpoint != null) {
      _registerPusher(endpoint!).catchError((_) {});
    }
  }

  static Future<void> enable() async {
    if (!supported) {
      throw UnsupportedError('UnifiedPush is only supported on Android');
    }
    final distributors = await UnifiedPush.getDistributors();
    if (distributors.isEmpty) {
      status.value = PushStatus.noDistributor;
      return;
    }
    distributor = distributors.first;
    await UnifiedPush.saveDistributor(distributor!);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_enabledPref, true);
    _wanted = true;
    status.value = PushStatus.registering;
    await UnifiedPush.registerApp();
  }

  static Future<void> disable() async {
    _wanted = false;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_enabledPref, false);
    try {
      await UnifiedPush.unregister();
    } catch (_) {}
    final client = _client;
    final pushkey = endpoint;
    endpoint = null;
    if (client != null && pushkey != null) {
      try {
        await client.deletePusher(PusherId(appId: _appId, pushkey: pushkey));
      } catch (_) {}
    }
    status.value = PushStatus.disabled;
  }

  static Future<void> _onEndpoint(String url, String instance) async {
    endpoint = url;
    status.value = PushStatus.enabled;
    if (_client != null) {
      await _registerPusher(url);
    }
  }

  static Future<void> _registerPusher(String url) async {
    final client = _client;
    if (client == null) return;
    await client.postPusher(
      Pusher(
        appId: _appId,
        pushkey: url,
        appDisplayName: 'det',
        data: PusherData(format: 'event_id_only', url: Uri.parse(url)),
        deviceDisplayName: client.deviceName ?? 'Android',
        kind: 'http',
        lang: 'en',
      ),
      append: false,
    );
  }

  static void _onMessage(Uint8List content, String instance) {
    try {
      final data = jsonDecode(utf8.decode(content));
      final notification = data is Map ? data['notification'] : null;
      final roomId = notification is Map ? notification['room_id'] : null;
      final room = roomId is String
          ? _client?.getRoomById(RoomId(roomId))
          : null;
      DetNotifications.show(
        roomId: roomId is String ? roomId : '',
        title: room?.getLocalizedDisplayname() ?? 'det',
        body: 'New message',
      );
    } catch (_) {
      // Malformed push payloads are ignored.
    }
  }
}
