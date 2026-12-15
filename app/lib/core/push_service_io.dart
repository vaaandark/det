import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unifiedpush/unifiedpush.dart';

import 'background_client.dart';
import 'conversation_shortcuts.dart';
import 'notifications.dart';

import 'error_log.dart';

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
    final rawEventId = notification['event_id'];
    final rawRoomName = notification['room_name'];
    final rawSenderName = notification['sender_display_name'];
    final eventId = rawEventId is String ? rawEventId : null;
    final roomName = rawRoomName is String ? rawRoomName : null;
    final senderName = rawSenderName is String ? rawSenderName : null;
    final contentMap = notification['content'];
    final rawBody = contentMap is Map ? contentMap['body'] : null;
    final body = rawBody is String ? rawBody : null;
    return UnifiedPushPayload(
      roomId: roomId,
      eventId: eventId,
      roomName: roomName?.trim().isEmpty == true ? null : roomName?.trim(),
      senderName: senderName?.trim().isEmpty == true
          ? null
          : senderName?.trim(),
      body: body?.trim().isEmpty == true ? null : body?.trim(),
    );
  } on Object catch (e, s) {
    DetErrorLog.warn('push_service_io:55', e, s);
    return null;
  }
}

/// Formats a Matrix message type / body into a human-friendly notification
/// preview string (without leaking raw filenames for images/voice/video).
String formatPushPreview({
  required String eventType,
  String? messageType,
  String? body,
  bool redacted = false,
  bool unableToDecrypt = false,
  bool? isZh,
}) {
  final zh = isZh ?? (PlatformDispatcher.instance.locale.languageCode == 'zh');
  if (redacted) {
    return zh ? '消息已撤回' : 'Message deleted';
  }
  if (unableToDecrypt) {
    return zh ? '加密消息' : 'Encrypted message';
  }
  if (eventType == EventTypes.Sticker) {
    return zh ? '[贴纸]' : '[Sticker]';
  }
  if (eventType == 'org.matrix.msc3381.poll.start') {
    return zh ? '[投票]' : '[Poll]';
  }
  if (eventType == EventTypes.CallInvite ||
      eventType == 'org.matrix.msc4075.call.notify' ||
      eventType == 'm.call.notify') {
    return zh ? '来电邀请' : 'Incoming call';
  }
  if (eventType == 'org.matrix.msc3672.beacon') {
    return zh ? '[位置]' : '[Location]';
  }
  if (eventType == EventTypes.Reaction) {
    return zh ? '回应了消息' : 'Reacted to a message';
  }
  if (eventType == EventTypes.Message) {
    final mediaLabel = switch (messageType) {
      MessageTypes.Image => zh ? '[图片]' : '[Image]',
      MessageTypes.Video => zh ? '[视频]' : '[Video]',
      MessageTypes.Audio => zh ? '[语音]' : '[Audio]',
      MessageTypes.File => zh ? '[文件]' : '[File]',
      MessageTypes.Sticker => zh ? '[贴纸]' : '[Sticker]',
      MessageTypes.Location => zh ? '[位置]' : '[Location]',
      _ => null,
    };
    if (mediaLabel != null) return mediaLabel;
  }
  final spoilerMasked = (body ?? '').replaceAll(
    RegExp(r'\|\|.+?\|\|', dotAll: true),
    zh ? '[剧透隐藏]' : '[Spoiler]',
  );
  final trimmed = spoilerMasked.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (trimmed.isNotEmpty) return trimmed;
  return zh ? '新消息' : 'New message';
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
  static List<String> availableDistributors = const [];
  static String? error;

  static Client? _client;
  static bool _initialized = false;
  static bool _wanted = false;
  static Future<void> _pushChain = Future<void>.value();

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
      availableDistributors = List<String>.unmodifiable(distributors);
      final saved = await UnifiedPush.getDistributor();
      distributor = (saved != null && distributors.contains(saved))
          ? saved
          : (distributors.isEmpty ? null : distributors.first);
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

  /// Selects a specific UnifiedPush distributor (when multiple are installed)
  /// and re-registers if push is currently enabled.
  static Future<void> selectDistributor(String name) async {
    if (!supported) return;
    if (!availableDistributors.contains(name)) return;
    final wasActive =
        _wanted ||
        status.value == PushStatus.enabled ||
        status.value == PushStatus.registering;
    if (wasActive && distributor != name) {
      await disable();
    }
    distributor = name;
    await UnifiedPush.saveDistributor(name);
    if (wasActive) {
      await enable(preferredDistributor: name);
    } else {
      status.value = PushStatus.disabled;
    }
  }

  static void attachClient(Client? client) {
    _client = client;
    if (client != null && endpoint != null) {
      _registerPusher(endpoint!).catchError((_) {});
    }
  }

  static void detachClient(Client client) {
    if (!identical(_client, client)) return;
    _client = null;
  }

  static Future<void> enable({String? preferredDistributor}) async {
    if (!supported) {
      throw UnsupportedError('UnifiedPush is only supported on Android');
    }
    // Ensure Android 13+ POST_NOTIFICATIONS runtime permission is requested so
    // background UnifiedPush notifications are not silently dropped by the OS.
    if (!DetNotifications.isEnabled) {
      await DetNotifications.setEnabled(true);
    }
    final distributors = await UnifiedPush.getDistributors();
    availableDistributors = List<String>.unmodifiable(distributors);
    if (distributors.isEmpty) {
      status.value = PushStatus.noDistributor;
      return;
    }
    if (preferredDistributor != null &&
        distributors.contains(preferredDistributor)) {
      distributor = preferredDistributor;
    } else if (distributor == null || !distributors.contains(distributor)) {
      distributor = distributors.first;
    }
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
    } on Object catch (e, s) {
      DetErrorLog.warn('push_service_io:272', e, s);
    }
    final client = _client;
    final pushkey = endpoint;
    endpoint = null;
    if (client != null && pushkey != null) {
      try {
        await client.deletePusher(PusherId(appId: _appId, pushkey: pushkey));
      } on Object catch (e, s) {
        DetErrorLog.warn('push_service_io:279', e, s);
      }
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
        lang: PlatformDispatcher.instance.locale.languageCode,
      ),
      append: false,
    );
  }

  static void _onMessage(Uint8List content, String instance) {
    _pushChain = _pushChain
        .then((_) => _handleMessage(content))
        .catchError((_) {});
  }

  static Future<void> _handleMessage(Uint8List content) async {
    final payload = parseUnifiedPushPayload(content);
    if (payload == null) return;
    final roomId = payload.roomId;

    // Suppress only when the user is actively viewing this room in the
    // foreground; if the screen is locked or app is backgrounded, still notify.
    if (!DetNotifications.shouldNotifyRoom(roomId)) return;

    final liveClient = _client;
    if (liveClient != null && liveClient.isLogged()) {
      await _deliverWithClient(liveClient, payload);
      return;
    }

    // Cold-start background wakeup (app process was killed): spin up a
    // short-lived headless client so we can sync & decrypt E2EE messages.
    final delivered = await runWithHeadlessClient<bool>((client, _) async {
      await _deliverWithClient(client, payload);
      return true;
    });

    if (delivered != true) {
      final title = payload.roomName ?? 'det';
      final body =
          payload.body ?? formatPushPreview(eventType: EventTypes.Message);
      await DetNotifications.show(
        roomId: roomId,
        title: title,
        body: body,
        senderName: payload.senderName ?? title,
        shortcutId: roomId,
        force: true,
      );
    }
  }

  static Future<void> _deliverWithClient(
    Client client,
    UnifiedPushPayload payload,
  ) async {
    final roomId = payload.roomId;
    try {
      await client
          .oneShotSync(timeout: Duration.zero)
          .timeout(const Duration(seconds: 4));
    } on Object catch (e, s) {
      DetErrorLog.warn('push_service_io:361', e, s);
      // Fall back to cached room metadata or payload fields.
    }

    final room = client.getRoomById(RoomId(roomId));
    if (room != null && room.pushRuleState == PushRuleState.dontNotify) {
      return;
    }

    final title = room?.getLocalizedDisplayname() ?? payload.roomName ?? 'det';
    final isGroup = room != null ? !room.isDirectChat : false;
    final isMention = (room?.highlightCount ?? 0) > 0;

    Event? event;
    if (room != null && payload.eventId != null) {
      try {
        event = await room
            .getEventById(EventId(payload.eventId!))
            .timeout(const Duration(seconds: 2));
      } on Object catch (e, s) {
        DetErrorLog.warn('push_service_io:380', e, s);
      }
    }
    event ??= room?.lastEvent;

    String? senderName = payload.senderName;
    String body;
    DateTime? timestamp;

    if (event != null) {
      senderName = event.senderFromMemoryOrFallback.calcDisplayname();
      timestamp = event.originServerTs;
      body = formatPushPreview(
        eventType: event.type,
        messageType: event.type == EventTypes.Message
            ? event.messageType
            : null,
        body: event.body,
        redacted: event.redacted,
        unableToDecrypt: event.isUnableToDecrypt,
      );
    } else {
      body = payload.body ?? formatPushPreview(eventType: EventTypes.Message);
    }

    Uint8List? avatarBytes;
    Uint8List? imagePreviewBytes;
    if (room != null) {
      avatarBytes = await ConversationShortcuts.instance
          .ensureConversationShortcut(room);
    }
    if (event != null &&
        event.type == EventTypes.Message &&
        event.messageType == MessageTypes.Image &&
        !event.isUnableToDecrypt) {
      try {
        final downloaded = await event
            .downloadAndDecryptAttachment(getThumbnail: true)
            .timeout(const Duration(seconds: 3));
        if (downloaded.bytes.isNotEmpty) {
          imagePreviewBytes = downloaded.bytes;
        }
      } on Object catch (e, s) {
        DetErrorLog.warn('push_service_io:421', e, s);
      }
    }

    await DetNotifications.show(
      roomId: roomId,
      title: title,
      body: body,
      senderName: senderName ?? title,
      isGroup: isGroup,
      isMention: isMention,
      timestamp: timestamp,
      shortcutId: roomId,
      avatarBytes: avatarBytes,
      imagePreviewBytes: imagePreviewBytes,
      force: true,
    );
  }
}
