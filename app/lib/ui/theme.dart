import 'package:material_ui/material_ui.dart';

enum DetThemeId { lime, graphite, violet, sunset }

/// Theme-specific colors, exposed as a [ThemeExtension] so widgets can read
/// them without a global palette.
class DetPalette extends ThemeExtension<DetPalette> {
  const DetPalette({
    required this.ink,
    required this.inkSoft,
    required this.surface,
    required this.surfaceHigh,
    required this.line,
    required this.accent,
    required this.accentInk,
    required this.secondary,
    required this.danger,
    required this.text,
    required this.textDim,
  });

  final Color ink;
  final Color inkSoft;
  final Color surface;
  final Color surfaceHigh;
  final Color line;
  final Color accent;
  final Color accentInk;
  final Color secondary;
  final Color danger;
  final Color text;
  final Color textDim;

  @override
  DetPalette copyWith({
    Color? ink,
    Color? inkSoft,
    Color? surface,
    Color? surfaceHigh,
    Color? line,
    Color? accent,
    Color? accentInk,
    Color? secondary,
    Color? danger,
    Color? text,
    Color? textDim,
  }) {
    return DetPalette(
      ink: ink ?? this.ink,
      inkSoft: inkSoft ?? this.inkSoft,
      surface: surface ?? this.surface,
      surfaceHigh: surfaceHigh ?? this.surfaceHigh,
      line: line ?? this.line,
      accent: accent ?? this.accent,
      accentInk: accentInk ?? this.accentInk,
      secondary: secondary ?? this.secondary,
      danger: danger ?? this.danger,
      text: text ?? this.text,
      textDim: textDim ?? this.textDim,
    );
  }

  @override
  DetPalette lerp(covariant DetPalette? other, double t) {
    if (other == null) return this;
    return DetPalette(
      ink: Color.lerp(ink, other.ink, t)!,
      inkSoft: Color.lerp(inkSoft, other.inkSoft, t)!,
      surface: Color.lerp(surface, other.surface, t)!,
      surfaceHigh: Color.lerp(surfaceHigh, other.surfaceHigh, t)!,
      line: Color.lerp(line, other.line, t)!,
      accent: Color.lerp(accent, other.accent, t)!,
      accentInk: Color.lerp(accentInk, other.accentInk, t)!,
      secondary: Color.lerp(secondary, other.secondary, t)!,
      danger: Color.lerp(danger, other.danger, t)!,
      text: Color.lerp(text, other.text, t)!,
      textDim: Color.lerp(textDim, other.textDim, t)!,
    );
  }
}

extension DetThemeContext on BuildContext {
  DetPalette get det => Theme.of(this).extension<DetPalette>()!;
}

abstract final class DetTheme {
  static const List<String> fontFallback = <String>[
    'DetCJK',
    'DetEmoji',
    'Noto Sans SC',
    'Microsoft YaHei UI',
    'PingFang SC',
    'Segoe UI Emoji',
    'Noto Color Emoji',
  ];

  static DetPalette palette(DetThemeId id, Brightness brightness) {
    final dark = brightness == Brightness.dark;
    return switch ((id, dark)) {
      (DetThemeId.lime, true) => const DetPalette(
        ink: Color(0xFF0A0B0D),
        inkSoft: Color(0xFF101318),
        surface: Color(0xFF161A20),
        surfaceHigh: Color(0xFF1E232B),
        line: Color(0xFF2A3038),
        accent: Color(0xFFC9F65A),
        accentInk: Color(0xFF0C1204),
        secondary: Color(0xFF9A8CFF),
        danger: Color(0xFFFF7A7A),
        text: Color(0xFFF2F5F7),
        textDim: Color(0xFF98A2AC),
      ),
      (DetThemeId.lime, false) => const DetPalette(
        ink: Color(0xFFF6F7F2),
        inkSoft: Color(0xFFFFFFFF),
        surface: Color(0xFFFFFFFF),
        surfaceHigh: Color(0xFFEDF0E6),
        line: Color(0xFFDCE1D3),
        accent: Color(0xFF4C6B00),
        accentInk: Color(0xFFFFFFFF),
        secondary: Color(0xFF5B4BC4),
        danger: Color(0xFFB3261E),
        text: Color(0xFF14170F),
        textDim: Color(0xFF5B6254),
      ),
      (DetThemeId.graphite, true) => const DetPalette(
        ink: Color(0xFF0B1011),
        inkSoft: Color(0xFF101719),
        surface: Color(0xFF151E20),
        surfaceHigh: Color(0xFF1D282B),
        line: Color(0xFF2A373B),
        accent: Color(0xFF6EE7D0),
        accentInk: Color(0xFF04231E),
        secondary: Color(0xFF8FB3FF),
        danger: Color(0xFFFF7A7A),
        text: Color(0xFFF0F5F6),
        textDim: Color(0xFF93A3A6),
      ),
      (DetThemeId.graphite, false) => const DetPalette(
        ink: Color(0xFFF4F8F8),
        inkSoft: Color(0xFFFFFFFF),
        surface: Color(0xFFFFFFFF),
        surfaceHigh: Color(0xFFE8F0F0),
        line: Color(0xFFD3E0E0),
        accent: Color(0xFF00796B),
        accentInk: Color(0xFFFFFFFF),
        secondary: Color(0xFF3B5BDB),
        danger: Color(0xFFB3261E),
        text: Color(0xFF0E1415),
        textDim: Color(0xFF4F5F62),
      ),
      (DetThemeId.violet, true) => const DetPalette(
        ink: Color(0xFF0C0A14),
        inkSoft: Color(0xFF120F1D),
        surface: Color(0xFF171325),
        surfaceHigh: Color(0xFF211A33),
        line: Color(0xFF2E2743),
        accent: Color(0xFFB9A6FF),
        accentInk: Color(0xFF1A0F3D),
        secondary: Color(0xFFF0A6FF),
        danger: Color(0xFFFF7A9A),
        text: Color(0xFFF4F1FF),
        textDim: Color(0xFFA79FC0),
      ),
      (DetThemeId.violet, false) => const DetPalette(
        ink: Color(0xFFF7F4FF),
        inkSoft: Color(0xFFFFFFFF),
        surface: Color(0xFFFFFFFF),
        surfaceHigh: Color(0xFFEEE8FF),
        line: Color(0xFFDCD3F2),
        accent: Color(0xFF5B3FD9),
        accentInk: Color(0xFFFFFFFF),
        secondary: Color(0xFF9C27B0),
        danger: Color(0xFFB3261E),
        text: Color(0xFF171227),
        textDim: Color(0xFF5D5573),
      ),
      (DetThemeId.sunset, true) => const DetPalette(
        ink: Color(0xFF120C08),
        inkSoft: Color(0xFF1A110B),
        surface: Color(0xFF21160E),
        surfaceHigh: Color(0xFF2C1E14),
        line: Color(0xFF3C2A1D),
        accent: Color(0xFFFFB26B),
        accentInk: Color(0xFF331A00),
        secondary: Color(0xFFFF8FA3),
        danger: Color(0xFFFF7A7A),
        text: Color(0xFFFFF4EA),
        textDim: Color(0xFFC2A99A),
      ),
      (DetThemeId.sunset, false) => const DetPalette(
        ink: Color(0xFFFFF8F2),
        inkSoft: Color(0xFFFFFFFF),
        surface: Color(0xFFFFFFFF),
        surfaceHigh: Color(0xFFFFEEE0),
        line: Color(0xFFF2DCC8),
        accent: Color(0xFFB45309),
        accentInk: Color(0xFFFFFFFF),
        secondary: Color(0xFFC2185B),
        danger: Color(0xFFB3261E),
        text: Color(0xFF1F1409),
        textDim: Color(0xFF6F5B49),
      ),
    };
  }

  static ThemeData build(
    DetThemeId id,
    Brightness brightness, {
    TargetPlatform? platform,
  }) {
    final palette = DetTheme.palette(id, brightness);
    final heavier = platform == TargetPlatform.windows;
    final scheme =
        ColorScheme.fromSeed(
          seedColor: palette.accent,
          brightness: brightness,
        ).copyWith(
          primary: palette.accent,
          onPrimary: palette.accentInk,
          secondary: palette.secondary,
          onSecondary: palette.accentInk,
          surface: palette.ink,
          onSurface: palette.text,
          onSurfaceVariant: palette.textDim,
          error: palette.danger,
          outlineVariant: palette.line,
          surfaceContainerLowest: palette.inkSoft,
          surfaceContainerLow: palette.surface,
          surfaceContainer: palette.surface,
          surfaceContainerHigh: palette.surfaceHigh,
          surfaceContainerHighest: palette.surfaceHigh,
        );

    final base = ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: scheme,
      fontFamily: 'Inter',
      fontFamilyFallback: fontFallback,
      scaffoldBackgroundColor: palette.ink,
      extensions: [palette],
    );

    final text = base.textTheme
        .apply(
          fontFamily: 'Inter',
          fontFamilyFallback: fontFallback,
          bodyColor: palette.text,
          displayColor: palette.text,
        )
        .copyWith(
          headlineMedium: TextStyle(
            color: palette.text,
            fontSize: 30,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.8,
            height: 1.15,
          ),
          titleLarge: TextStyle(
            color: palette.text,
            fontSize: 19,
            fontWeight: FontWeight.w600,
            letterSpacing: -0.2,
            height: 1.3,
          ),
          titleMedium: TextStyle(
            color: palette.text,
            fontSize: 16,
            fontWeight: FontWeight.w600,
            height: 1.35,
          ),
          bodyLarge: TextStyle(
            color: palette.text,
            fontSize: 15.5,
            fontWeight: heavier ? FontWeight.w500 : FontWeight.w400,
            height: 1.5,
          ),
          bodyMedium: TextStyle(
            color: palette.text,
            fontSize: 14.5,
            fontWeight: heavier ? FontWeight.w500 : FontWeight.w400,
            height: 1.5,
          ),
          bodySmall: TextStyle(
            fontSize: 13,
            fontWeight: heavier ? FontWeight.w500 : FontWeight.w400,
            height: 1.45,
            color: palette.textDim,
          ),
          labelLarge: TextStyle(
            color: palette.text,
            fontSize: 14,
            fontWeight: FontWeight.w600,
            letterSpacing: 0.2,
          ),
          labelSmall: TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w500,
            letterSpacing: 0.4,
            color: palette.textDim,
          ),
        )
        .apply(
          // copyWith() replaces whole styles, so re-apply the bundled family.
          fontFamily: 'Inter',
          fontFamilyFallback: fontFallback,
        );

    return base.copyWith(
      textTheme: text,
      appBarTheme: AppBarTheme(
        backgroundColor: palette.ink,
        foregroundColor: palette.text,
        surfaceTintColor: Colors.transparent,
      ),
      cardTheme: CardThemeData(
        color: palette.surface,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: palette.line),
        ),
      ),
      dividerTheme: DividerThemeData(
        color: palette.line,
        thickness: 1,
        space: 1,
      ),
      inputDecorationTheme: InputDecorationThemeData(
        filled: true,
        fillColor: palette.inkSoft,
        hintStyle: TextStyle(color: palette.textDim),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 16,
        ),
        border: _inputBorder(palette.line),
        enabledBorder: _inputBorder(palette.line),
        focusedBorder: _inputBorder(palette.accent, width: 1.5),
        errorBorder: _inputBorder(palette.danger),
        focusedErrorBorder: _inputBorder(palette.danger, width: 1.5),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: palette.accent,
          foregroundColor: palette.accentInk,
          minimumSize: const Size(0, 50),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          textStyle: const TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w600,
            fontFamily: 'Inter',
            fontFamilyFallback: fontFallback,
          ),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: palette.surfaceHigh,
        contentTextStyle: TextStyle(color: palette.text),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: palette.surface,
        surfaceTintColor: Colors.transparent,
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: palette.surface,
        surfaceTintColor: Colors.transparent,
        modalBackgroundColor: palette.surface,
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: palette.surfaceHigh,
        surfaceTintColor: Colors.transparent,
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
