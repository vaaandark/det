import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../ui/theme.dart';

/// How messages are arranged inside a room timeline.
enum ChatLayout { bubble, stream }

/// User preferences that affect the whole app: palette, brightness, chat
/// layout, and locale.
class AppSettings extends ChangeNotifier {
  AppSettings({
    required this.themeId,
    required this.themeMode,
    required this.locale,
    this.chatLayout = ChatLayout.bubble,
  });

  DetThemeId themeId;
  ThemeMode themeMode;
  ChatLayout chatLayout;

  /// `null` means "follow the system locale".
  Locale? locale;

  static const String _themeKey = 'appearance.theme';
  static const String _modeKey = 'appearance.mode';
  static const String _localeKey = 'appearance.locale';
  static const String _layoutKey = 'appearance.chatLayout';

  static Future<AppSettings> load() async {
    var themeId = DetThemeId.lime;
    var themeMode = ThemeMode.system;
    var chatLayout = ChatLayout.bubble;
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

  Future<void> setLocale(Locale? value) async {
    if (locale?.languageCode == value?.languageCode) return;
    locale = value;
    notifyListeners();
    await _write(_localeKey, value?.languageCode ?? 'system');
  }

  Future<void> _write(String key, String value) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(key, value);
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
