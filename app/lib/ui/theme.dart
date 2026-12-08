import 'package:material_ui/material_ui.dart';

/// det palette. Everything lives in one place so the whole app stays in tune.
abstract final class DetColors {
  static const Color ink = Color(0xFF0A0B0D);
  static const Color inkSoft = Color(0xFF101318);
  static const Color surface = Color(0xFF161A20);
  static const Color surfaceHigh = Color(0xFF1E232B);
  static const Color line = Color(0xFF2A3038);
  static const Color accent = Color(0xFFC9F65A);
  static const Color accentInk = Color(0xFF0C1204);
  static const Color violet = Color(0xFF9A8CFF);
  static const Color danger = Color(0xFFFF7A7A);
  static const Color text = Color(0xFFF2F5F7);
  static const Color textDim = Color(0xFF98A2AC);
}

/// Builds the Material 3 theme.
///
/// Windows renders text thinner than the other platforms, so body weights are
/// nudged up there. All fonts are bundled instead of taken from the system.
abstract final class DetTheme {
  static const List<String> fallback = <String>[
    'DetCJK',
    'Noto Sans SC',
    'Microsoft YaHei UI',
    'PingFang SC',
    'Segoe UI Emoji',
    'Noto Color Emoji',
  ];

  static ThemeData dark({TargetPlatform? platform}) {
    final heavier = platform == TargetPlatform.windows;
    final scheme =
        ColorScheme.fromSeed(
          seedColor: DetColors.accent,
          brightness: Brightness.dark,
        ).copyWith(
          primary: DetColors.accent,
          onPrimary: DetColors.accentInk,
          secondary: DetColors.violet,
          surface: DetColors.ink,
          onSurface: DetColors.text,
          error: DetColors.danger,
        );

    final base = ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorScheme: scheme,
      fontFamily: 'Inter',
      fontFamilyFallback: fallback,
      scaffoldBackgroundColor: DetColors.ink,
    );

    final text = base.textTheme
        .apply(
          fontFamily: 'Inter',
          fontFamilyFallback: fallback,
          bodyColor: DetColors.text,
          displayColor: DetColors.text,
        )
        .copyWith(
          headlineMedium: const TextStyle(
            fontSize: 30,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.8,
            height: 1.15,
          ),
          titleLarge: const TextStyle(
            fontSize: 19,
            fontWeight: FontWeight.w600,
            letterSpacing: -0.2,
            height: 1.3,
          ),
          titleMedium: const TextStyle(
            fontSize: 15.5,
            fontWeight: FontWeight.w600,
            height: 1.35,
          ),
          bodyLarge: TextStyle(
            fontSize: 15,
            fontWeight: heavier ? FontWeight.w500 : FontWeight.w400,
            height: 1.5,
          ),
          bodyMedium: TextStyle(
            fontSize: 14,
            fontWeight: heavier ? FontWeight.w500 : FontWeight.w400,
            height: 1.5,
          ),
          bodySmall: TextStyle(
            fontSize: 12.5,
            fontWeight: heavier ? FontWeight.w500 : FontWeight.w400,
            height: 1.45,
            color: DetColors.textDim,
          ),
          labelLarge: const TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w600,
            letterSpacing: 0.2,
          ),
          labelSmall: const TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w500,
            letterSpacing: 0.4,
            color: DetColors.textDim,
          ),
        );

    return base.copyWith(
      textTheme: text,
      cardTheme: CardThemeData(
        color: DetColors.surface,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: const BorderSide(color: DetColors.line),
        ),
      ),
      dividerTheme: const DividerThemeData(
        color: DetColors.line,
        thickness: 1,
        space: 1,
      ),
      inputDecorationTheme: InputDecorationThemeData(
        filled: true,
        fillColor: DetColors.inkSoft,
        hintStyle: const TextStyle(color: DetColors.textDim),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 16,
        ),
        border: _inputBorder(DetColors.line),
        enabledBorder: _inputBorder(DetColors.line),
        focusedBorder: _inputBorder(DetColors.accent, width: 1.5),
        errorBorder: _inputBorder(DetColors.danger),
        focusedErrorBorder: _inputBorder(DetColors.danger, width: 1.5),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: DetColors.accent,
          foregroundColor: DetColors.accentInk,
          minimumSize: const Size(0, 50),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          textStyle: const TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w600,
            fontFamily: 'Inter',
            fontFamilyFallback: fallback,
          ),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: DetColors.surfaceHigh,
        contentTextStyle: const TextStyle(color: DetColors.text),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    );
  }

  static OutlineInputBorder _inputBorder(Color color, {double width = 1}) {
    return OutlineInputBorder(
      borderRadius: BorderRadius.circular(14),
      borderSide: BorderSide(color: color, width: width),
    );
  }
}
