import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Thin wrapper around system notifications for every target.
///
/// Web needs a user gesture before the browser shows its permission prompt,
/// so [requestPermission] is only called from an explicit user action.
abstract final class DetNotifications {
  static final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();

  static bool _initialized = false;
  static bool _enabled = false;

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
    }
  }

  /// Returns `true` if a new message in [roomId] should trigger a system
  /// notification (suppressed only when the user is actively viewing [roomId]
  /// in the foreground).
  static bool shouldNotifyRoom(String roomId) {
    if (!appInForeground.value) return true;
    return activeRoomId.value != roomId;
  }

  /// Called when the user taps a notification.
  static void Function(String roomId)? onOpenRoom;

  static String? _pendingRoomId;

  static bool get isAvailable => _initialized;
  static bool get isEnabled => _enabled && _initialized;

  static const String _prefKey = 'notifications.enabled';

  static Future<void> init() async {
    const settings = InitializationSettings(
      android: AndroidInitializationSettings('@mipmap/ic_launcher'),
      iOS: DarwinInitializationSettings(),
      macOS: DarwinInitializationSettings(),
      linux: LinuxInitializationSettings(defaultActionName: 'Open'),
      windows: WindowsInitializationSettings(
        appName: 'det',
        appUserModelId: 'top.vaaandark.det',
        guid: '2b6a3f4c-6f0e-4d3e-9c3a-1f6d2b7e8a90',
      ),
      web: WebInitializationSettings(),
    );
    try {
      final result = await _plugin.initialize(
        settings: settings,
        onDidReceiveNotificationResponse: (response) {
          final roomId = response.payload;
          if (roomId == null || roomId.isEmpty) return;
          _pendingRoomId = roomId;
          onOpenRoom?.call(roomId);
        },
      );
      _initialized = result ?? false;
      if (_initialized) {
        final launch = await _plugin.getNotificationAppLaunchDetails();
        final payload = launch?.notificationResponse?.payload;
        if (launch?.didNotificationLaunchApp == true &&
            payload != null &&
            payload.isNotEmpty) {
          _pendingRoomId = payload;
        }
      }
    } catch (_) {
      _initialized = false;
    }

    try {
      final prefs = await SharedPreferences.getInstance();
      _enabled = prefs.getBool(_prefKey) ?? false;
    } catch (_) {
      _enabled = false;
    }
  }

  static Future<bool> setEnabled(bool enabled) async {
    if (enabled) {
      final granted = await requestPermission();
      if (!granted) return false;
    }
    _enabled = enabled;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_prefKey, enabled);
    } catch (_) {
      // Preferences are best effort; keep the in-memory value.
    }
    return true;
  }

  static Future<bool> requestPermission() async {
    if (!_initialized) return false;
    try {
      final android = _plugin
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >();
      if (android != null) {
        return await android.requestNotificationsPermission() ?? false;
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
    } catch (_) {
      return false;
    }
  }

  static Future<void> show({
    required String roomId,
    required String title,
    required String body,
  }) async {
    if (!isEnabled) return;
    const details = NotificationDetails(
      android: AndroidNotificationDetails(
        'messages',
        'Messages',
        channelDescription: 'New message notifications',
        importance: Importance.high,
        priority: Priority.high,
      ),
      iOS: DarwinNotificationDetails(),
      macOS: DarwinNotificationDetails(),
      linux: LinuxNotificationDetails(),
      windows: WindowsNotificationDetails(),
      web: WebNotificationDetails(),
    );
    try {
      await _plugin.show(
        id: roomId.hashCode & 0x7fffffff,
        title: title,
        body: body,
        payload: roomId,
        notificationDetails: details,
      );
    } catch (_) {
      // A failed notification must never break syncing.
    }
  }

  /// Clears any displayed system notification for [roomId].
  static Future<void> cancelRoom(String roomId) async {
    if (!_initialized || roomId.isEmpty) return;
    try {
      await _plugin.cancel(id: roomId.hashCode & 0x7fffffff);
    } catch (_) {
      // Best effort cleanup.
    }
  }

  /// Consumes a tap that happened before the room list was mounted.
  static String? takePendingRoom() {
    final roomId = _pendingRoomId;
    _pendingRoomId = null;
    return roomId;
  }
}
