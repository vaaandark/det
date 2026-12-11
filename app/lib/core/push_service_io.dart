import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unifiedpush/unifiedpush.dart';

import 'notifications.dart';

/// Parsed fields extracted from a Matrix UnifiedPush / Sygnal HTTP payload.
class UnifiedPushPayload {
  const UnifiedPushPayload({
    required this.roomId,
    this.eventId,
    this.roomName,
    this.senderName,
    this.body,
  });

  final String roomId;
  final String? eventId;
  final String? roomName;
  final String? senderName;
  final String? body;
}

/// Parses a raw UnifiedPush JSON payload safely, returning `null` for malformed
/// or non-Matrix payloads.
UnifiedPushPayload? parseUnifiedPushPayload(Uint8List content) {
  try {
    final decoded = jsonDecode(utf8.decode(content));
    if (decoded is! Map) return null;
    final notification = decoded['notification'];
    if (notification is! Map) return null;
    final roomId = notification['room_id'];
    if (roomId is! String || roomId.isEmpty) return null;
    final eventId = notification['event_id'] as String?;
    final roomName = notification['room_name'] as String?;
    final senderName = notification['sender_display_name'] as String?;
    final contentMap = notification['content'];
    final body = contentMap is Map ? contentMap['body'] as String? : null;
    return UnifiedPushPayload(
      roomId: roomId,
      eventId: eventId,
      roomName: roomName?.trim().isEmpty == true ? null : roomName?.trim(),
      senderName: senderName?.trim().isEmpty == true
          ? null
          : senderName?.trim(),
      body: body?.trim().isEmpty == true ? null : body?.trim(),
    );
  } catch (_) {
    return null;
  }
}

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
    unawaited(_handleMessage(content));
  }

  static Future<void> _handleMessage(Uint8List content) async {
    final payload = parseUnifiedPushPayload(content);
    if (payload == null) return;
    final roomId = payload.roomId;

    // Never buzz the user for the room they already have open on screen.
    if (DetNotifications.activeRoomId.value == roomId) return;

    final client = _client;
    if (client != null && client.isLogged()) {
      try {
        await client
            .oneShotSync(timeout: const Duration(seconds: 2))
            .timeout(const Duration(seconds: 3));
      } catch (_) {
        // Fall back to cached room metadata or payload fields.
      }
    }

    final room = client?.getRoomById(RoomId(roomId));
    if (room != null && room.pushRuleState == PushRuleState.dontNotify) {
      return;
    }

    final title = room?.getLocalizedDisplayname() ?? payload.roomName ?? 'det';

    String? preview = payload.body;
    final last = room?.lastEvent;
    if (last != null && !last.redacted && !last.isUnableToDecrypt) {
      final candidate = last.body.trim();
      if (candidate.isNotEmpty) {
        preview = room!.isDirectChat
            ? candidate
            : '${last.senderFromMemoryOrFallback.calcDisplayname()}: $candidate';
      }
    } else if (preview != null && payload.senderName != null) {
      preview = '${payload.senderName}: $preview';
    }

    await DetNotifications.show(
      roomId: roomId,
      title: title,
      body: preview ?? 'New message',
    );
  }
}
