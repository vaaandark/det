import 'dart:async';
import 'dart:ui' show Color, PlatformDispatcher;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'background_client.dart';
import 'linux_dbus.dart';
import 'message_outbox.dart';

import 'error_log.dart';

/// Top-level background entry point invoked by Android when the user taps
/// "Mark as read" or submits an inline "Reply" from a notification while the
/// main Flutter UI isolate is not alive.
@pragma('vm:entry-point')
Future<void> detNotificationBackgroundHandler(
  NotificationResponse response,
) async {
  final roomId = response.payload?.trim() ?? '';
  if (roomId.isEmpty || roomId == DetNotifications.callPayload) return;
  final actionId = response.actionId;
  if (actionId != DetNotifications.actionMarkRead &&
      actionId != DetNotifications.actionReply) {
    return;
  }
  final replyText = response.input?.trim() ?? '';
  if (actionId == DetNotifications.actionReply && replyText.isEmpty) return;

  await runWithHeadlessClient<void>((client, sendPublicReceipts) async {
    var room = client.getRoomById(RoomId(roomId));
    if (room == null) {
      try {
        await client
            .oneShotSync(timeout: Duration.zero)
            .timeout(const Duration(seconds: 4));
      } on Object catch (e, s) {
        DetErrorLog.warn('notifications:38', e, s);
      }
      room = client.getRoomById(RoomId(roomId));
    }
    if (room == null) return;

    if (actionId == DetNotifications.actionReply) {
      await MessageOutbox.instance.sendText(room, replyText);
    }

    final last = room.lastEvent;
    if (last != null && last.status.isSent && !last.eventId.startsWith('~')) {
      try {
        await room.setReadMarker(
          last.eventId,
          mRead: last.eventId,
          public: sendPublicReceipts,
        );
      } on Object catch (e, s) {
        DetErrorLog.warn('notifications:55', e, s);
      }
    }
    if (room.markedUnread) {
      try {
        await room.markUnread(false);
      } on Object catch (e, s) {
        DetErrorLog.warn('notifications:60', e, s);
      }
    }
  });

  try {
    await FlutterLocalNotificationsPlugin().cancel(
      id: DetNotifications.roomNotificationId(roomId),
    );
  } on Object catch (e, s) {
    DetErrorLog.debug('notifications:68', e, s);
  }
}

/// A single entry in a room's stacked Android `MessagingStyle` notification.
class NotificationMessageEntry {
  const NotificationMessageEntry({
    required this.sender,
    required this.text,
    required this.timestamp,
    this.isMe = false,
    this.avatarBytes,
  });

  final String sender;
  final String text;
  final DateTime timestamp;
  final bool isMe;
  final Uint8List? avatarBytes;
}

class _RoomNotificationState {
  _RoomNotificationState({
    required this.title,
    required this.isGroup,
    required this.isMention,
    required this.replyLabel,
    required this.replyHint,
    required this.markReadLabel,
    required this.meLabel,
    this.shortcutId,
    this.roomAvatarBytes,
  });

  String title;
  bool isGroup;
  bool isMention;
  String replyLabel;
  String replyHint;
  String markReadLabel;
  String meLabel;
  String? shortcutId;
  Uint8List? roomAvatarBytes;
  Uint8List? latestImageBytes;
  final List<NotificationMessageEntry> messages = [];
}

/// Thin wrapper around system notifications for every target.
///
/// On Android, notifications use a dedicated monochrome status-bar icon
/// (`ic_stat_det`), brand-tinted `MessagingStyleInformation` with stacked
/// per-room history, grouped summary bundling, separate channels for messages /
/// mentions / incoming calls, and interactive Mark-as-Read & Inline-Reply
/// actions.
///
/// Web needs a user gesture before the browser shows its permission prompt,
/// so [requestPermission] is only called from an explicit user action.
abstract final class DetNotifications {
  static final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();

  static const Color _brandColor = Color(0xFF4C6B00);
  static const String _groupKey = 'top.vaaandark.det.MESSAGES';
  static const int _summaryId = 0;
  static const int _callNotificationId = 1;
  static const String callPayload = '__det_incoming_call__';

  static const String messagesChannelId = 'messages';
  static const String mentionsChannelId = 'mentions';
  static const String callsChannelId = 'calls';

  static const String actionMarkRead = 'mark_read';
  static const String actionReply = 'reply';
  static const String actionAcceptCall = 'accept_call';
  static const String actionDeclineCall = 'decline_call';

  static const int maxHistoryPerRoom = 6;

  static const String _defaultAndroidIcon = 'ic_stat_det';
  static const String _fallbackAndroidIcon = '@mipmap/ic_launcher';
  static String _androidIcon = _defaultAndroidIcon;

  static bool _initialized = false;
  static bool _enabled = false;
  static bool _pendingEnableAfterSettings = false;

  /// Reactive mirror of [isEnabled] so open settings sheets reflect changes
  /// immediately (e.g. when returning from Android system notification settings).
  static final ValueNotifier<bool> enabledNotifier = ValueNotifier<bool>(false);

  static void _syncEnabledNotifier() {
    final effective = _enabled && _initialized;
    if (enabledNotifier.value != effective) {
      enabledNotifier.value = effective;
    }
  }

  /// Active per-room stacked message history shown in Android `MessagingStyle`
  /// notifications and the group summary.
  static final Map<String, _RoomNotificationState> _activeRooms = {};

  /// The room currently on screen, so we do not notify about it while the app
  /// is visible in the foreground.
  static final ValueNotifier<String?> activeRoomId = ValueNotifier<String?>(
    null,
  );

  /// Whether the app window / browser tab is currently visible in the
  /// foreground. When `false` (minimized desktop window, hidden browser tab,
  /// or backgrounded mobile app), messages in [activeRoomId] are neither
  /// silently marked read nor suppressed from system notifications.
  static final ValueNotifier<bool> appInForeground = ValueNotifier<bool>(true);

  /// Updates [appInForeground] from `WidgetsBindingObserver`. When returning
  /// to the foreground, clears any pending notification for [activeRoomId].
  static void setAppInForeground(bool foreground) {
    if (appInForeground.value == foreground) return;
    appInForeground.value = foreground;
    if (foreground) {
      final active = activeRoomId.value;
      if (active != null && active.isNotEmpty) {
        cancelRoom(active);
      }
      if (_pendingEnableAfterSettings) {
        _pendingEnableAfterSettings = false;
        unawaited(_tryEnableAfterSystemSettings());
      }
    }
  }

  static Future<void> _tryEnableAfterSystemSettings() async {
    if (isEnabled) return;
    if (await areSystemNotificationsEnabled()) {
      await setEnabled(true);
    }
  }

  /// Returns `true` if a new message in [roomId] should trigger a system
  /// notification (suppressed only when the user is actively viewing [roomId]
  /// in the foreground).
  static bool shouldNotifyRoom(String roomId) {
    if (!appInForeground.value) return true;
    return activeRoomId.value != roomId;
  }

  /// Selects the Android notification channel id for a chat message.
  @visibleForTesting
  static String channelFor({required bool isMention}) =>
      isMention ? mentionsChannelId : messagesChannelId;

  /// Stable positive Android notification ID for [roomId] that never collides
  /// with [_summaryId] (0) or [_callNotificationId] (1).
  @visibleForTesting
  static int roomNotificationId(String roomId) {
    final raw = roomId.hashCode & 0x7fffffff;
    return raw < 2 ? raw + 2 : raw;
  }

  /// Appends [entry] into [history], suppressing exact `(sender, text)`
  /// duplicates within 2 seconds (e.g. when UnifiedPush and live sync race)
  /// and capping the list at [maxHistoryPerRoom].
  @visibleForTesting
  static bool appendMessageEntry(
    List<NotificationMessageEntry> history,
    NotificationMessageEntry entry,
  ) {
    if (history.isNotEmpty) {
      final last = history.last;
      final deltaMs = entry.timestamp
          .difference(last.timestamp)
          .inMilliseconds
          .abs();
      if (last.isMe == entry.isMe &&
          last.sender == entry.sender &&
          last.text == entry.text &&
          deltaMs <= 2000) {
        return false;
      }
    }
    history.add(entry);
    if (history.length > maxHistoryPerRoom) {
      history.removeRange(0, history.length - maxHistoryPerRoom);
    }
    return true;
  }

  /// Called when the user taps a room notification.
  static void Function(String roomId)? onOpenRoom;

  /// Called when the user taps the Android "Mark as read" notification action.
  static Future<void> Function(String roomId)? onMarkRoomRead;

  /// Called when the user submits an inline reply from an Android notification.
  static Future<void> Function(String roomId, String text)? onReplyRoom;

  /// Called when the user taps an incoming call notification or "Accept".
  static Future<void> Function()? onOpenIncomingCall;

  /// Called when the user taps "Decline" on an incoming call notification.
  static Future<void> Function()? onDeclineIncomingCall;

  static String? _pendingRoomId;

  static bool get isAvailable => _initialized;
  static bool get isEnabled => _enabled && _initialized;

  static const String _prefKey = 'notifications.enabled';

  static bool get _isZh =>
      PlatformDispatcher.instance.locale.languageCode == 'zh';

  static Future<bool> _initializeWithAndroidIcon(String androidIcon) async {
    final settings = InitializationSettings(
      android: AndroidInitializationSettings(androidIcon),
      iOS: const DarwinInitializationSettings(),
      macOS: const DarwinInitializationSettings(),
      linux: const LinuxInitializationSettings(defaultActionName: 'Open'),
      windows: const WindowsInitializationSettings(
        appName: 'det',
        appUserModelId: 'top.vaaandark.det',
        guid: '2b6a3f4c-6f0e-4d3e-9c3a-1f6d2b7e8a90',
      ),
      web: const WebInitializationSettings(),
    );
    final result = await _plugin.initialize(
      settings: settings,
      onDidReceiveNotificationResponse: _handleResponse,
      onDidReceiveBackgroundNotificationResponse:
          detNotificationBackgroundHandler,
    );
    return result ?? false;
  }

  static Future<void> init() async {
    final canInitPlugin =
        kIsWeb ||
        defaultTargetPlatform != TargetPlatform.linux ||
        hasLinuxSessionDbus();
    if (canInitPlugin) {
      try {
        var ok = false;
        try {
          ok = await _initializeWithAndroidIcon(_defaultAndroidIcon);
          if (ok) _androidIcon = _defaultAndroidIcon;
        } on Object catch (e, s) {
          DetErrorLog.warn('notifications:311', e, s);
          ok = false;
        }
        if (!ok && !kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
          ok = await _initializeWithAndroidIcon(_fallbackAndroidIcon);
          if (ok) _androidIcon = _fallbackAndroidIcon;
        }
        _initialized = ok;
        if (_initialized) {
          await _ensureAndroidChannels();
          final launch = await _plugin.getNotificationAppLaunchDetails();
          final payload = launch?.notificationResponse?.payload;
          if (launch?.didNotificationLaunchApp == true &&
              payload != null &&
              payload.isNotEmpty &&
              payload != callPayload) {
            _pendingRoomId = payload;
          }
        }
      } on Object catch (e, s) {
        DetErrorLog.warn('notifications:330', e, s);
        _initialized = false;
      }
    } else {
      _initialized = false;
    }

    try {
      final prefs = await SharedPreferences.getInstance();
      _enabled = prefs.getBool(_prefKey) ?? false;
    } on Object catch (e, s) {
      DetErrorLog.warn('notifications:340', e, s);
      _enabled = false;
    }
    _syncEnabledNotifier();
  }

  static Future<void> _ensureAndroidChannels() async {
    final android = _plugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >();
    if (android == null) return;
    final zh = _isZh;
    final channels = [
      AndroidNotificationChannel(
        messagesChannelId,
        zh ? '聊天消息' : 'Messages',
        description: zh ? '新聊天消息通知' : 'New chat message notifications',
        importance: Importance.high,
        showBadge: true,
      ),
      AndroidNotificationChannel(
        mentionsChannelId,
        zh ? '提及与关键词' : 'Mentions & keywords',
        description: zh ? '@提及与关键词高亮提醒' : 'Direct mentions and keyword alerts',
        importance: Importance.max,
        showBadge: true,
      ),
      AndroidNotificationChannel(
        callsChannelId,
        zh ? '来电提醒' : 'Incoming calls',
        description: zh ? '语音与视频来电通知' : 'Incoming voice and video calls',
        importance: Importance.max,
        showBadge: false,
        audioAttributesUsage: AudioAttributesUsage.notificationRingtone,
      ),
    ];
    for (final channel in channels) {
      try {
        await android.createNotificationChannel(channel);
      } on Object catch (e, s) {
        DetErrorLog.warn('notifications:380', e, s);
        // Best effort channel setup.
      }
    }
  }

  static void _handleResponse(NotificationResponse response) {
    final payload = response.payload;
    if (payload == null || payload.isEmpty) return;

    if (payload == callPayload) {
      unawaited(cancelIncomingCall());
      if (response.actionId == actionDeclineCall) {
        unawaited(onDeclineIncomingCall?.call());
      } else {
        unawaited(onOpenIncomingCall?.call());
      }
      return;
    }

    if (response.actionId == actionMarkRead) {
      unawaited(cancelRoom(payload));
      unawaited(onMarkRoomRead?.call(payload));
      return;
    }

    if (response.actionId == actionReply) {
      final replyText = response.input?.trim() ?? '';
      if (replyText.isEmpty) return;
      unawaited(_handleInlineReply(payload, replyText));
      return;
    }

    _pendingRoomId = payload;
    onOpenRoom?.call(payload);
  }

  static Future<void> _handleInlineReply(String roomId, String text) async {
    final handler = onReplyRoom;
    if (handler == null) return;
    try {
      await handler(roomId, text);
      final state = _activeRooms[roomId];
      if (state == null || !_initialized) {
        await cancelRoom(roomId);
        return;
      }
      appendMessageEntry(
        state.messages,
        NotificationMessageEntry(
          sender: state.meLabel,
          text: text,
          timestamp: DateTime.now(),
          isMe: true,
        ),
      );
      await _postRoomNotification(
        roomId: roomId,
        state: state,
        fallbackBody: text,
        silentUpdate: true,
      );
    } on Object catch (e, s) {
      DetErrorLog.warn('notifications:442', e, s);
      // Best effort inline reply; avoid leaving a stuck RemoteInput spinner.
      await cancelRoom(roomId);
    }
  }

  static bool get canOpenSystemNotificationSettings =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static const MethodChannel _nativeChannel = MethodChannel(
    'top.vaaandark.det/notifications',
  );

  /// Opens the Android system notification settings screen for this app so the
  /// user can re-enable notification permission after denying it.
  static Future<bool> openSystemNotificationSettings() async {
    if (!canOpenSystemNotificationSettings) return false;
    try {
      final opened =
          await _nativeChannel.invokeMethod<bool>('openNotificationSettings') ??
          false;
      if (opened) {
        _pendingEnableAfterSettings = true;
      }
      return opened;
    } on Object catch (e, s) {
      DetErrorLog.warn('notifications:467', e, s);
      return false;
    }
  }

  /// Returns whether the host OS currently allows notifications for this app.
  static Future<bool> areSystemNotificationsEnabled() async {
    if (!_initialized) {
      await init();
    }
    if (!_initialized) return false;
    try {
      final android = _plugin
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >();
      if (android != null) {
        return await android.areNotificationsEnabled() ?? false;
      }
      return true;
    } on Object catch (e, s) {
      DetErrorLog.warn('notifications:487', e, s);
      return false;
    }
  }

  static Future<bool> setEnabled(bool enabled) async {
    if (enabled) {
      final granted = await requestPermission();
      if (!granted) {
        _syncEnabledNotifier();
        return false;
      }
    }
    _enabled = enabled;
    _pendingEnableAfterSettings = false;
    _syncEnabledNotifier();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_prefKey, enabled);
    } on Object catch (e, s) {
      DetErrorLog.warn('notifications:506', e, s);
      // Preferences are best effort; keep the in-memory value.
    }
    return true;
  }

  static Future<bool> requestPermission() async {
    if (!_initialized) {
      await init();
    }
    if (!_initialized) return false;
    try {
      final android = _plugin
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >();
      if (android != null) {
        if (await android.areNotificationsEnabled() == true) {
          return true;
        }
        final granted = await android.requestNotificationsPermission() ?? false;
        if (granted) return true;
        return await android.areNotificationsEnabled() ?? false;
      }
      final ios = _plugin
          .resolvePlatformSpecificImplementation<
            IOSFlutterLocalNotificationsPlugin
          >();
      if (ios != null) {
        return await ios.requestPermissions(
              alert: true,
              badge: true,
              sound: true,
            ) ??
            false;
      }
      final macos = _plugin
          .resolvePlatformSpecificImplementation<
            MacOSFlutterLocalNotificationsPlugin
          >();
      if (macos != null) {
        return await macos.requestPermissions(
              alert: true,
              badge: true,
              sound: true,
            ) ??
            false;
      }
      final web = _plugin
          .resolvePlatformSpecificImplementation<
            WebFlutterLocalNotificationsPlugin
          >();
      if (web != null) {
        return await web.requestNotificationsPermission() ?? false;
      }
      // Linux and Windows do not gate notifications behind a permission.
      return true;
    } on Object catch (e, s) {
      DetErrorLog.warn('notifications:563', e, s);
      return false;
    }
  }

  /// Displays (or appends to) a notification for [roomId].
  ///
  /// Pass [force] `true` for UnifiedPush background deliveries so they still
  /// display even if the separate local-notifications switch is off.
  static Future<void> show({
    required String roomId,
    required String title,
    required String body,
    String? senderName,
    bool isGroup = false,
    bool isMention = false,
    DateTime? timestamp,
    bool force = false,
    String? shortcutId,
    Uint8List? avatarBytes,
    Uint8List? imagePreviewBytes,
    String? replyLabel,
    String? replyHint,
    String? markReadLabel,
  }) async {
    if (!_initialized) {
      await init();
    }
    if (!_initialized) return;
    if (!force && !_enabled) return;

    final zh = _isZh;
    final cleanSender = (senderName != null && senderName.trim().isNotEmpty)
        ? senderName.trim()
        : title;
    final cleanBody = body.trim().isEmpty
        ? (zh ? '新消息' : 'New message')
        : body.trim();
    final ts = timestamp ?? DateTime.now();

    final state = _activeRooms.putIfAbsent(
      roomId,
      () => _RoomNotificationState(
        title: title,
        isGroup: isGroup,
        isMention: isMention,
        replyLabel: replyLabel ?? (zh ? '回复' : 'Reply'),
        replyHint: replyHint ?? (zh ? '输入回复…' : 'Reply…'),
        markReadLabel: markReadLabel ?? (zh ? '标为已读' : 'Mark as read'),
        meLabel: zh ? '我' : 'Me',
        shortcutId: shortcutId ?? roomId,
        roomAvatarBytes: avatarBytes,
      ),
    );
    state
      ..title = title
      ..isGroup = isGroup
      ..isMention = state.isMention || isMention
      ..latestImageBytes = imagePreviewBytes;
    if (shortcutId != null && shortcutId.isNotEmpty) {
      state.shortcutId = shortcutId;
    }
    if (avatarBytes != null && avatarBytes.isNotEmpty) {
      state.roomAvatarBytes = avatarBytes;
    }
    if (replyLabel != null) state.replyLabel = replyLabel;
    if (replyHint != null) state.replyHint = replyHint;
    if (markReadLabel != null) state.markReadLabel = markReadLabel;

    final added = appendMessageEntry(
      state.messages,
      NotificationMessageEntry(
        sender: cleanSender,
        text: cleanBody,
        timestamp: ts,
        avatarBytes: avatarBytes,
      ),
    );
    if (!added) return;

    final fallbackBody = isGroup && cleanSender != title
        ? '$cleanSender: $cleanBody'
        : cleanBody;

    await _postRoomNotification(
      roomId: roomId,
      state: state,
      fallbackBody: fallbackBody,
      silentUpdate: false,
    );
    await _updateGroupSummary();
  }

  static Future<void> _postRoomNotification({
    required String roomId,
    required _RoomNotificationState state,
    required String fallbackBody,
    required bool silentUpdate,
  }) async {
    final zh = _isZh;
    final channelId = channelFor(isMention: state.isMention);
    final isMentionChannel = channelId == mentionsChannelId;
    final channelName = isMentionChannel
        ? (zh ? '提及与关键词' : 'Mentions & keywords')
        : (zh ? '聊天消息' : 'Messages');
    final channelDesc = isMentionChannel
        ? (zh ? '@提及与关键词高亮提醒' : 'Direct mentions and keyword alerts')
        : (zh ? '新聊天消息通知' : 'New chat message notifications');

    final StyleInformation styleInfo;
    if (state.messages.length == 1 &&
        state.latestImageBytes != null &&
        state.latestImageBytes!.isNotEmpty) {
      styleInfo = BigPictureStyleInformation(
        ByteArrayAndroidBitmap(state.latestImageBytes!),
        largeIcon:
            state.roomAvatarBytes != null && state.roomAvatarBytes!.isNotEmpty
            ? ByteArrayAndroidBitmap(state.roomAvatarBytes!)
            : null,
        contentTitle: state.title,
        summaryText: fallbackBody,
        hideExpandedLargeIcon: false,
      );
    } else {
      styleInfo = MessagingStyleInformation(
        Person(name: state.meLabel, key: 'me'),
        conversationTitle: state.isGroup ? state.title : null,
        groupConversation: state.isGroup,
        messages: [
          for (final entry in state.messages)
            Message(
              entry.text,
              entry.timestamp,
              entry.isMe
                  ? null
                  : Person(
                      name: entry.sender,
                      key: entry.sender,
                      icon:
                          entry.avatarBytes != null &&
                              entry.avatarBytes!.isNotEmpty
                          ? ByteArrayAndroidIcon(entry.avatarBytes!)
                          : null,
                    ),
            ),
        ],
      );
    }

    final actions = <AndroidNotificationAction>[
      AndroidNotificationAction(
        actionReply,
        state.replyLabel,
        showsUserInterface: false,
        cancelNotification: false,
        semanticAction: SemanticAction.reply,
        inputs: [AndroidNotificationActionInput(label: state.replyHint)],
      ),
      AndroidNotificationAction(
        actionMarkRead,
        state.markReadLabel,
        showsUserInterface: false,
        cancelNotification: true,
        semanticAction: SemanticAction.markAsRead,
      ),
    ];

    final latestTs = state.messages.isNotEmpty
        ? state.messages.last.timestamp.millisecondsSinceEpoch
        : null;

    final details = NotificationDetails(
      android: AndroidNotificationDetails(
        channelId,
        channelName,
        channelDescription: channelDesc,
        icon: _androidIcon,
        color: _brandColor,
        largeIcon:
            state.roomAvatarBytes != null && state.roomAvatarBytes!.isNotEmpty
            ? ByteArrayAndroidBitmap(state.roomAvatarBytes!)
            : null,
        importance: isMentionChannel ? Importance.max : Importance.high,
        priority: isMentionChannel ? Priority.max : Priority.high,
        category: AndroidNotificationCategory.message,
        styleInformation: styleInfo,
        shortcutId: state.shortcutId ?? roomId,
        groupKey: _groupKey,
        groupAlertBehavior: GroupAlertBehavior.children,
        silent: silentUpdate,
        onlyAlertOnce: silentUpdate,
        when: latestTs,
        number: state.messages.length,
        actions: actions.isEmpty ? null : actions,
      ),
      iOS: const DarwinNotificationDetails(),
      macOS: const DarwinNotificationDetails(),
      linux: const LinuxNotificationDetails(),
      windows: const WindowsNotificationDetails(),
      web: const WebNotificationDetails(),
    );

    try {
      await _plugin.show(
        id: roomNotificationId(roomId),
        title: state.title,
        body: fallbackBody,
        payload: roomId,
        notificationDetails: details,
      );
    } on Object catch (e, s) {
      DetErrorLog.warn('notifications:773', e, s);
      // A failed notification must never break syncing.
    }
  }

  static Future<void> _updateGroupSummary() async {
    if (!_initialized ||
        kIsWeb ||
        defaultTargetPlatform != TargetPlatform.android) {
      return;
    }
    if (_activeRooms.length < 2) {
      try {
        await _plugin.cancel(id: _summaryId);
      } on Object catch (e, s) {
        DetErrorLog.debug('notifications:787', e, s);
      }
      return;
    }

    final zh = _isZh;
    final lines = <String>[];
    var totalMessages = 0;
    for (final state in _activeRooms.values) {
      totalMessages += state.messages.length;
      if (state.messages.isEmpty) continue;
      final last = state.messages.last;
      final line = state.isGroup
          ? '${state.title} · ${last.sender}: ${last.text}'
          : '${state.title}: ${last.text}';
      lines.add(line);
    }

    final summaryText = zh
        ? '${_activeRooms.length} 个会话 · $totalMessages 条新消息'
        : '$totalMessages messages in ${_activeRooms.length} chats';

    final details = NotificationDetails(
      android: AndroidNotificationDetails(
        messagesChannelId,
        zh ? '聊天消息' : 'Messages',
        channelDescription: zh ? '新聊天消息通知' : 'New chat message notifications',
        icon: _androidIcon,
        color: _brandColor,
        importance: Importance.high,
        priority: Priority.high,
        category: AndroidNotificationCategory.message,
        groupKey: _groupKey,
        setAsGroupSummary: true,
        groupAlertBehavior: GroupAlertBehavior.children,
        silent: true,
        onlyAlertOnce: true,
        styleInformation: InboxStyleInformation(
          lines,
          contentTitle: 'det',
          summaryText: summaryText,
        ),
      ),
    );

    try {
      await _plugin.show(
        id: _summaryId,
        title: 'det',
        body: summaryText,
        notificationDetails: details,
      );
    } on Object catch (e, s) {
      DetErrorLog.warn('notifications:838', e, s);
      // Best effort summary.
    }
  }

  /// Displays a high-priority incoming call notification when the app is
  /// backgrounded and a Matrix WebRTC call invite arrives.
  static Future<void> showIncomingCall({
    required String callerName,
    required bool isVideo,
    String? acceptLabel,
    String? declineLabel,
  }) async {
    if (!_initialized) {
      await init();
    }
    if (!_initialized) return;
    final zh = _isZh;
    final title = callerName.trim().isEmpty ? 'det' : callerName.trim();
    final body = isVideo
        ? (zh ? '视频来电' : 'Incoming video call')
        : (zh ? '语音来电' : 'Incoming voice call');

    final details = NotificationDetails(
      android: AndroidNotificationDetails(
        callsChannelId,
        zh ? '来电提醒' : 'Incoming calls',
        channelDescription: zh ? '语音与视频来电通知' : 'Incoming voice and video calls',
        icon: _androidIcon,
        color: _brandColor,
        importance: Importance.max,
        priority: Priority.max,
        category: AndroidNotificationCategory.call,
        ongoing: true,
        autoCancel: true,
        timeoutAfter: 45000,
        audioAttributesUsage: AudioAttributesUsage.notificationRingtone,
        actions: [
          AndroidNotificationAction(
            actionAcceptCall,
            acceptLabel ?? (zh ? '接听' : 'Accept'),
            showsUserInterface: true,
            cancelNotification: true,
            semanticAction: SemanticAction.call,
          ),
          AndroidNotificationAction(
            actionDeclineCall,
            declineLabel ?? (zh ? '挂断' : 'Decline'),
            showsUserInterface: false,
            cancelNotification: true,
            semanticAction: SemanticAction.delete,
          ),
        ],
      ),
      iOS: const DarwinNotificationDetails(),
      macOS: const DarwinNotificationDetails(),
      linux: const LinuxNotificationDetails(),
      windows: const WindowsNotificationDetails(),
      web: const WebNotificationDetails(),
    );

    try {
      await _plugin.show(
        id: _callNotificationId,
        title: title,
        body: body,
        payload: callPayload,
        notificationDetails: details,
      );
    } on Object catch (e, s) {
      DetErrorLog.warn('notifications:907', e, s);
      // Best effort call alert.
    }
  }

  /// Dismisses any active incoming call notification.
  static Future<void> cancelIncomingCall() async {
    if (!_initialized) return;
    try {
      await _plugin.cancel(id: _callNotificationId);
    } on Object catch (e, s) {
      DetErrorLog.debug('notifications:917', e, s);
    }
  }

  /// Clears any displayed system notification and stacked history for [roomId].
  static Future<void> cancelRoom(String roomId) async {
    _activeRooms.remove(roomId);
    if (!_initialized || roomId.isEmpty) return;
    try {
      await _plugin.cancel(id: roomNotificationId(roomId));
    } on Object catch (e, s) {
      DetErrorLog.debug('notifications:926', e, s);
      // Best effort cleanup.
    }
    await _updateGroupSummary();
  }

  /// Clears all active in-memory notification state and OS notifications on
  /// account switch or logout so messages from a previous account never linger.
  static Future<void> clearAll() async {
    _activeRooms.clear();
    _pendingRoomId = null;
    activeRoomId.value = null;
    if (!_initialized) return;
    try {
      await _plugin.cancelAll();
    } on Object catch (e, s) {
      DetErrorLog.warn('notifications:941', e, s);
      // Best effort cleanup.
    }
  }

  /// Consumes a tap that happened before the room list was mounted.
  static String? takePendingRoom() {
    final roomId = _pendingRoomId;
    _pendingRoomId = null;
    return roomId;
  }

  /// Resets in-memory stacked room state (for unit tests).
  @visibleForTesting
  static void resetTestState() {
    _activeRooms.clear();
    _pendingRoomId = null;
    activeRoomId.value = null;
    appInForeground.value = true;
  }
}
