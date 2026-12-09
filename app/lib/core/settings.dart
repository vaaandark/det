import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../ui/theme.dart';

/// How messages are arranged inside a room timeline.
enum ChatLayout { bubble, stream }

/// User preferences that affect the whole app: palette, brightness, chat
/// layout, privacy controls, and locale.
class AppSettings extends ChangeNotifier {
  AppSettings({
    required this.themeId,
    required this.themeMode,
    required this.locale,
    this.chatLayout = ChatLayout.bubble,
    this.sendTypingIndicators = true,
    this.sendPublicReceipts = true,
    this.hideMembershipEvents = false,
    this.showLinkPreviews = true,
    this.skippedUpdateTag,
    Set<String>? dismissedMissingKeysDevices,
  }) : dismissedMissingKeysDevices = {...?dismissedMissingKeysDevices};

  DetThemeId themeId;
  ThemeMode themeMode;
  ChatLayout chatLayout;
  bool sendTypingIndicators;
  bool sendPublicReceipts;
  bool hideMembershipEvents;
  bool showLinkPreviews;
  String? skippedUpdateTag;
  Set<String> dismissedMissingKeysDevices;

  /// `null` means "follow the system locale".
  Locale? locale;

  static const String _themeKey = 'appearance.theme';
  static const String _modeKey = 'appearance.mode';
  static const String _localeKey = 'appearance.locale';
  static const String _layoutKey = 'appearance.chatLayout';
  static const String _typingKey = 'privacy.typing';
  static const String _publicReceiptsKey = 'privacy.publicReceipts';
  static const String _hideMembershipKey = 'privacy.hideMembership';
  static const String _linkPreviewsKey = 'privacy.linkPreviews';
  static const String _skippedUpdateTagKey = 'updates.skippedTag';
  static const String _dismissedMissingKeysKey =
      'security.dismissedMissingKeysDevices';

  static Future<AppSettings> load() async {
    var themeId = DetThemeId.lime;
    var themeMode = ThemeMode.system;
    var chatLayout = ChatLayout.bubble;
    var sendTyping = true;
    var sendPublicReceipts = true;
    var hideMembership = false;
    var showLinkPreviews = true;
    String? skippedUpdateTag;
    var dismissedMissingKeys = <String>{};
    Locale? locale;
    try {
      final prefs = await SharedPreferences.getInstance();
      final themeName = prefs.getString(_themeKey);
      for (final value in DetThemeId.values) {
        if (value.name == themeName) themeId = value;
      }
      themeMode = switch (prefs.getString(_modeKey)) {
        'light' => ThemeMode.light,
        'dark' => ThemeMode.dark,
        _ => ThemeMode.system,
      };
      chatLayout = switch (prefs.getString(_layoutKey)) {
        'stream' => ChatLayout.stream,
        _ => ChatLayout.bubble,
      };
      sendTyping = prefs.getBool(_typingKey) ?? true;
      sendPublicReceipts = prefs.getBool(_publicReceiptsKey) ?? true;
      hideMembership = prefs.getBool(_hideMembershipKey) ?? false;
      showLinkPreviews = prefs.getBool(_linkPreviewsKey) ?? true;
      skippedUpdateTag = prefs.getString(_skippedUpdateTagKey);
      dismissedMissingKeys =
          (prefs.getStringList(_dismissedMissingKeysKey) ?? const <String>[])
              .toSet();
      locale = switch (prefs.getString(_localeKey)) {
        'zh' => const Locale('zh'),
        'en' => const Locale('en'),
        _ => null,
      };
    } catch (_) {
      // Defaults are fine when preferences are unavailable.
    }
    return AppSettings(
      themeId: themeId,
      themeMode: themeMode,
      locale: locale,
      chatLayout: chatLayout,
      sendTypingIndicators: sendTyping,
      sendPublicReceipts: sendPublicReceipts,
      hideMembershipEvents: hideMembership,
      showLinkPreviews: showLinkPreviews,
      skippedUpdateTag: skippedUpdateTag,
      dismissedMissingKeysDevices: dismissedMissingKeys,
    );
  }

  Future<void> setTheme(DetThemeId value) async {
    if (themeId == value) return;
    themeId = value;
    notifyListeners();
    await _write(_themeKey, value.name);
  }

  Future<void> setThemeMode(ThemeMode value) async {
    if (themeMode == value) return;
    themeMode = value;
    notifyListeners();
    await _write(_modeKey, value.name);
  }

  Future<void> setChatLayout(ChatLayout value) async {
    if (chatLayout == value) return;
    chatLayout = value;
    notifyListeners();
    await _write(_layoutKey, value.name);
  }

  Future<void> setSendTypingIndicators(bool value) async {
    if (sendTypingIndicators == value) return;
    sendTypingIndicators = value;
    notifyListeners();
    await _writeBool(_typingKey, value);
  }

  Future<void> setSendPublicReceipts(bool value) async {
    if (sendPublicReceipts == value) return;
    sendPublicReceipts = value;
    notifyListeners();
    await _writeBool(_publicReceiptsKey, value);
  }

  Future<void> setHideMembershipEvents(bool value) async {
    if (hideMembershipEvents == value) return;
    hideMembershipEvents = value;
    notifyListeners();
    await _writeBool(_hideMembershipKey, value);
  }

  Future<void> setShowLinkPreviews(bool value) async {
    if (showLinkPreviews == value) return;
    showLinkPreviews = value;
    notifyListeners();
    await _writeBool(_linkPreviewsKey, value);
  }

  Future<void> setSkippedUpdateTag(String? tag) async {
    if (skippedUpdateTag == tag) return;
    skippedUpdateTag = tag;
    notifyListeners();
    if (tag == null || tag.isEmpty) {
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.remove(_skippedUpdateTagKey);
      } catch (_) {}
      return;
    }
    await _write(_skippedUpdateTagKey, tag);
  }

  Future<void> setLocale(Locale? value) async {
    if (locale?.languageCode == value?.languageCode) return;
    locale = value;
    notifyListeners();
    await _write(_localeKey, value?.languageCode ?? 'system');
  }

  bool isMissingKeysBannerDismissed(String deviceKey) =>
      dismissedMissingKeysDevices.contains(deviceKey);

  Future<void> dismissMissingKeysBanner(String deviceKey) async {
    if (deviceKey.isEmpty || dismissedMissingKeysDevices.contains(deviceKey)) {
      return;
    }
    dismissedMissingKeysDevices.add(deviceKey);
    notifyListeners();
    await _writeStringList(
      _dismissedMissingKeysKey,
      dismissedMissingKeysDevices.toList()..sort(),
    );
  }

  Future<void> _writeStringList(String key, List<String> value) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(key, value);
    } catch (_) {
      // In-memory value still applies.
    }
  }

  Future<void> _write(String key, String value) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(key, value);
    } catch (_) {
      // In-memory value still applies.
    }
  }

  Future<void> _writeBool(String key, bool value) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(key, value);
    } catch (_) {
      // In-memory value still applies.
    }
  }
}

/// Makes [AppSettings] available to any descendant without threading it
/// through every route constructor.
class AppSettingsScope extends InheritedNotifier<AppSettings> {
  const AppSettingsScope({
    super.key,
    required AppSettings settings,
    required super.child,
  }) : super(notifier: settings);

  static AppSettings? maybeOf(BuildContext context) {
    return context
        .dependOnInheritedWidgetOfExactType<AppSettingsScope>()
        ?.notifier;
  }

  static ChatLayout chatLayoutOf(BuildContext context) {
    return maybeOf(context)?.chatLayout ?? ChatLayout.bubble;
  }
}
