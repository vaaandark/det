import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';

enum DetThemeId { lime, graphite, violet, sunset }

/// Theme-specific colors, exposed as a [ThemeExtension] so widgets can read
/// semantic surface, border, and accent tokens without a global palette.
class DetPalette extends ThemeExtension<DetPalette> {
  const DetPalette({
    required this.rail,
    required this.sidebar,
    required this.ink,
    required this.inkSoft,
    required this.surface,
    required this.surfaceHigh,
    required this.hover,
    required this.selected,
    required this.line,
    required this.accent,
    required this.accentInk,
    required this.bubbleOwn,
    required this.bubbleOwnText,
    required this.bubbleOther,
    required this.secondary,
    required this.danger,
    required this.text,
    required this.textDim,
  });

  /// Deepest chrome surface (desktop Space rail).
  final Color rail;

  /// Room list sidebar surface.
  final Color sidebar;

  /// Primary chat / page canvas background.
  final Color ink;

  /// Recessed input / subtle container fill.
  final Color inkSoft;

  /// Elevated card, sheet, and dialog surface.
  final Color surface;

  /// Secondary elevated chip / hover pill surface.
  final Color surfaceHigh;

  /// Subtle interactive hover fill.
  final Color hover;

  /// Active room / active navigation pill fill.
  final Color selected;

  /// Hairline divider & container border.
  final Color line;

  /// Primary brand accent.
  final Color accent;

  /// High-contrast foreground on [accent].
  final Color accentInk;

  /// Comfortable surface for own outgoing chat bubbles.
  final Color bubbleOwn;

  /// Foreground text color inside [bubbleOwn].
  final Color bubbleOwnText;

  /// Surface for incoming chat bubbles.
  final Color bubbleOther;

  /// Secondary highlight (sender names, links).
  final Color secondary;

  /// Destructive actions and error states.
  final Color danger;

  /// Primary text color.
  final Color text;

  /// Muted metadata and secondary labels.
  final Color textDim;

  @override
  DetPalette copyWith({
    Color? rail,
    Color? sidebar,
    Color? ink,
    Color? inkSoft,
    Color? surface,
    Color? surfaceHigh,
    Color? hover,
    Color? selected,
    Color? line,
    Color? accent,
    Color? accentInk,
    Color? bubbleOwn,
    Color? bubbleOwnText,
    Color? bubbleOther,
    Color? secondary,
    Color? danger,
    Color? text,
    Color? textDim,
  }) {
    return DetPalette(
      rail: rail ?? this.rail,
      sidebar: sidebar ?? this.sidebar,
      ink: ink ?? this.ink,
      inkSoft: inkSoft ?? this.inkSoft,
      surface: surface ?? this.surface,
      surfaceHigh: surfaceHigh ?? this.surfaceHigh,
      hover: hover ?? this.hover,
      selected: selected ?? this.selected,
      line: line ?? this.line,
      accent: accent ?? this.accent,
      accentInk: accentInk ?? this.accentInk,
      bubbleOwn: bubbleOwn ?? this.bubbleOwn,
      bubbleOwnText: bubbleOwnText ?? this.bubbleOwnText,
      bubbleOther: bubbleOther ?? this.bubbleOther,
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
      rail: Color.lerp(rail, other.rail, t)!,
      sidebar: Color.lerp(sidebar, other.sidebar, t)!,
      ink: Color.lerp(ink, other.ink, t)!,
      inkSoft: Color.lerp(inkSoft, other.inkSoft, t)!,
      surface: Color.lerp(surface, other.surface, t)!,
      surfaceHigh: Color.lerp(surfaceHigh, other.surfaceHigh, t)!,
      hover: Color.lerp(hover, other.hover, t)!,
      selected: Color.lerp(selected, other.selected, t)!,
      line: Color.lerp(line, other.line, t)!,
      accent: Color.lerp(accent, other.accent, t)!,
      accentInk: Color.lerp(accentInk, other.accentInk, t)!,
      bubbleOwn: Color.lerp(bubbleOwn, other.bubbleOwn, t)!,
      bubbleOwnText: Color.lerp(bubbleOwnText, other.bubbleOwnText, t)!,
      bubbleOther: Color.lerp(bubbleOther, other.bubbleOther, t)!,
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

  /// Windows renders ClearType-hinted system fonts (`Segoe UI` + `Microsoft
  /// YaHei UI`) far more crisply than unhinted bundled TTFs at 100%–150% DPI.
  /// Keep `DetEmoji` ahead of `Segoe UI Symbol` so emojis always render in
  /// full color rather than monochrome outline glyphs.
  static const List<String> windowsFontFallback = <String>[
    'Microsoft YaHei UI',
    'DetEmoji',
    'Segoe UI Emoji',
    'DetCJK',
    'Segoe UI Symbol',
  ];

  static const List<String> macOsFontFallback = <String>[
    'PingFang SC',
    'Apple Color Emoji',
    'DetCJK',
    'DetEmoji',
  ];

  /// Android already ships full Noto Sans CJK & Noto Color Emoji; placing
  /// `DetEmoji` / `Noto Color Emoji` ahead of `DetCJK` ensures emoji
  /// codepoints such as U+2764 render in full color rather than monochrome
  /// CJK glyphs while keeping crisp bundled CJK fallback.
  static const List<String> androidFontFallback = <String>[
    'DetEmoji',
    'Noto Color Emoji',
    'DetCJK',
    'Noto Sans SC',
  ];

  /// Dedicated style for standalone emoji glyphs (quick reactions, pickers,
  /// reaction chips) so color emoji fonts always take precedence over CJK or
  /// monochrome symbol fonts on every platform.
  static TextStyle emojiTextStyle(double fontSize, {double? height}) {
    return TextStyle(
      fontSize: fontSize,
      height: height,
      fontFamily: 'DetEmoji',
      fontFamilyFallback: const [
        'Segoe UI Emoji',
        'Apple Color Emoji',
        'Noto Color Emoji',
      ],
    );
  }

  static String primaryFontFamily(
    TargetPlatform? platform, {
    bool isWeb = kIsWeb,
  }) {
    if (isWeb) return 'Inter';
    return platform == TargetPlatform.windows ? 'Segoe UI' : 'Inter';
  }

  static List<String> fontFallbackFor(
    TargetPlatform? platform, {
    bool isWeb = kIsWeb,
  }) {
    if (isWeb) return fontFallback;
    return switch (platform) {
      TargetPlatform.windows => windowsFontFallback,
      TargetPlatform.macOS => macOsFontFallback,
      TargetPlatform.android => androidFontFallback,
      _ => fontFallback,
    };
  }

  static DetPalette palette(DetThemeId id, Brightness brightness) {
    final dark = brightness == Brightness.dark;
    return switch ((id, dark)) {
      // Lime: refined neutral obsidian / warm ivory with restrained chartreuse.
      (DetThemeId.lime, true) => const DetPalette(
        rail: Color(0xFF0A0C0F),
        sidebar: Color(0xFF0F1216),
        ink: Color(0xFF13171D),
        inkSoft: Color(0xFF191E26),
        surface: Color(0xFF1B2028),
        surfaceHigh: Color(0xFF232933),
        hover: Color(0xFF1C222B),
        selected: Color(0xFF232B24),
        line: Color(0xFF282F3A),
        accent: Color(0xFFB7EC51),
        accentInk: Color(0xFF0D1404),
        bubbleOwn: Color(0xFF243415),
        bubbleOwnText: Color(0xFFEDF8D8),
        bubbleOther: Color(0xFF1C212A),
        secondary: Color(0xFF9EA8FF),
        danger: Color(0xFFF27676),
        text: Color(0xFFF1F4F8),
        textDim: Color(0xFF8E99A8),
      ),
      (DetThemeId.lime, false) => const DetPalette(
        rail: Color(0xFFECEFE9),
        sidebar: Color(0xFFF4F6F1),
        ink: Color(0xFFFAFBF8),
        inkSoft: Color(0xFFF0F2EC),
        surface: Color(0xFFFFFFFF),
        surfaceHigh: Color(0xFFE9EDE3),
        hover: Color(0xFFEDF1E8),
        selected: Color(0xFFE1EBD3),
        line: Color(0xFFDCE2D5),
        accent: Color(0xFF426A14),
        accentInk: Color(0xFFFFFFFF),
        bubbleOwn: Color(0xFFE3F0CE),
        bubbleOwnText: Color(0xFF162409),
        bubbleOther: Color(0xFFFFFFFF),
        secondary: Color(0xFF4F46B5),
        danger: Color(0xFFC42B23),
        text: Color(0xFF141812),
        textDim: Color(0xFF5D6659),
      ),
      // Graphite: calm Nordic slate with crisp sea-mint accent.
      (DetThemeId.graphite, true) => const DetPalette(
        rail: Color(0xFF0A0E10),
        sidebar: Color(0xFF0F1518),
        ink: Color(0xFF131A1E),
        inkSoft: Color(0xFF192227),
        surface: Color(0xFF1B252B),
        surfaceHigh: Color(0xFF233037),
        hover: Color(0xFF1C272D),
        selected: Color(0xFF1A2F32),
        line: Color(0xFF29363D),
        accent: Color(0xFF5CE1CA),
        accentInk: Color(0xFF04221D),
        bubbleOwn: Color(0xFF143533),
        bubbleOwnText: Color(0xFFDFFAF4),
        bubbleOther: Color(0xFF1C262C),
        secondary: Color(0xFF88B4FF),
        danger: Color(0xFFF27676),
        text: Color(0xFFF0F5F7),
        textDim: Color(0xFF8C9FA6),
      ),
      (DetThemeId.graphite, false) => const DetPalette(
        rail: Color(0xFFE8EFF0),
        sidebar: Color(0xFFF2F6F7),
        ink: Color(0xFFF9FBFB),
        inkSoft: Color(0xFFEDF2F3),
        surface: Color(0xFFFFFFFF),
        surfaceHigh: Color(0xFFE4ECEE),
        hover: Color(0xFFE9F0F2),
        selected: Color(0xFFD6ECE9),
        line: Color(0xFFD6E1E4),
        accent: Color(0xFF0D766A),
        accentInk: Color(0xFFFFFFFF),
        bubbleOwn: Color(0xFFD8F0EC),
        bubbleOwnText: Color(0xFF0A2622),
        bubbleOther: Color(0xFFFFFFFF),
        secondary: Color(0xFF2E59C9),
        danger: Color(0xFFC42B23),
        text: Color(0xFF101719),
        textDim: Color(0xFF526368),
      ),
      // Violet: deep midnight indigo with luminous lavender accent.
      (DetThemeId.violet, true) => const DetPalette(
        rail: Color(0xFF0B0A12),
        sidebar: Color(0xFF110F1B),
        ink: Color(0xFF151322),
        inkSoft: Color(0xFF1C192C),
        surface: Color(0xFF1F1C31),
        surfaceHigh: Color(0xFF292440),
        hover: Color(0xFF221E36),
        selected: Color(0xFF2B2447),
        line: Color(0xFF312B4A),
        accent: Color(0xFFB39DFF),
        accentInk: Color(0xFF180E3B),
        bubbleOwn: Color(0xFF2C2350),
        bubbleOwnText: Color(0xFFF0ECFF),
        bubbleOther: Color(0xFF1E1B2F),
        secondary: Color(0xFFE5A4F8),
        danger: Color(0xFFF27694),
        text: Color(0xFFF4F2FA),
        textDim: Color(0xFF9F97B8),
      ),
      (DetThemeId.violet, false) => const DetPalette(
        rail: Color(0xFFEDEAF6),
        sidebar: Color(0xFFF5F3FA),
        ink: Color(0xFFFAF9FD),
        inkSoft: Color(0xFFF0EDF7),
        surface: Color(0xFFFFFFFF),
        surfaceHigh: Color(0xFFEAE5F6),
        hover: Color(0xFFEEEAF8),
        selected: Color(0xFFE2DAF9),
        line: Color(0xFFDDD7EC),
        accent: Color(0xFF5A3ED6),
        accentInk: Color(0xFFFFFFFF),
        bubbleOwn: Color(0xFFE6DFFC),
        bubbleOwnText: Color(0xFF1B1142),
        bubbleOther: Color(0xFFFFFFFF),
        secondary: Color(0xFF9327A8),
        danger: Color(0xFFC42B23),
        text: Color(0xFF171326),
        textDim: Color(0xFF605878),
      ),
      // Sunset: warm espresso charcoal / alabaster with copper-amber accent.
      (DetThemeId.sunset, true) => const DetPalette(
        rail: Color(0xFF100C09),
        sidebar: Color(0xFF17120E),
        ink: Color(0xFF1C1611),
        inkSoft: Color(0xFF241D17),
        surface: Color(0xFF271F19),
        surfaceHigh: Color(0xFF332820),
        hover: Color(0xFF2A211A),
        selected: Color(0xFF39281B),
        line: Color(0xFF3D3026),
        accent: Color(0xFFF6A860),
        accentInk: Color(0xFF2D1602),
        bubbleOwn: Color(0xFF3F2918),
        bubbleOwnText: Color(0xFFFFF1E3),
        bubbleOther: Color(0xFF251E18),
        secondary: Color(0xFFF393A8),
        danger: Color(0xFFF27676),
        text: Color(0xFFFAF3EC),
        textDim: Color(0xFFB39F90),
      ),
      (DetThemeId.sunset, false) => const DetPalette(
        rail: Color(0xFFF3ECE6),
        sidebar: Color(0xFFF9F4F0),
        ink: Color(0xFFFDFBF9),
        inkSoft: Color(0xFFF5EFEA),
        surface: Color(0xFFFFFFFF),
        surfaceHigh: Color(0xFFF3E8DF),
        hover: Color(0xFFF5ECE5),
        selected: Color(0xFFF7E2CE),
        line: Color(0xFFE9DDD2),
        accent: Color(0xFFB85412),
        accentInk: Color(0xFFFFFFFF),
        bubbleOwn: Color(0xFFFBE6D2),
        bubbleOwnText: Color(0xFF2B1404),
        bubbleOther: Color(0xFFFFFFFF),
        secondary: Color(0xFFBA215B),
        danger: Color(0xFFC42B23),
        text: Color(0xFF1E150E),
        textDim: Color(0xFF6E5D50),
      ),
    };
  }

  static ThemeData build(
    DetThemeId id,
    Brightness brightness, {
    TargetPlatform? platform,
    bool isWeb = kIsWeb,
  }) {
    final palette = DetTheme.palette(id, brightness);
    final isDesktop =
        platform == TargetPlatform.windows ||
        platform == TargetPlatform.linux ||
        platform == TargetPlatform.macOS;
    final family = primaryFontFamily(platform, isWeb: isWeb);
    final fallback = fontFallbackFor(platform, isWeb: isWeb);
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
          surfaceContainerLowest: palette.rail,
          surfaceContainerLow: palette.sidebar,
          surfaceContainer: palette.surface,
          surfaceContainerHigh: palette.surfaceHigh,
          surfaceContainerHighest: palette.surfaceHigh,
        );

    final base = ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: scheme,
      fontFamily: family,
      fontFamilyFallback: fallback,
      visualDensity: isDesktop ? VisualDensity.compact : VisualDensity.standard,
      scaffoldBackgroundColor: palette.ink,
      extensions: [palette],
    );

    final text = base.textTheme
        .apply(
          fontFamily: family,
          fontFamilyFallback: fallback,
          bodyColor: palette.text,
          displayColor: palette.text,
        )
        .copyWith(
          headlineMedium: TextStyle(
            color: palette.text,
            fontSize: 28,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.7,
            height: 1.18,
          ),
          titleLarge: TextStyle(
            color: palette.text,
            fontSize: 18,
            fontWeight: FontWeight.w600,
            letterSpacing: -0.25,
            height: 1.3,
          ),
          titleMedium: TextStyle(
            color: palette.text,
            fontSize: 15,
            fontWeight: FontWeight.w600,
            letterSpacing: -0.1,
            height: 1.35,
          ),
          titleSmall: TextStyle(
            color: palette.text,
            fontSize: 13.5,
            fontWeight: FontWeight.w600,
            letterSpacing: 0.1,
            height: 1.35,
          ),
          bodyLarge: TextStyle(
            color: palette.text,
            fontSize: isDesktop ? 14.5 : 15,
            fontWeight: FontWeight.w400,
            height: 1.5,
          ),
          bodyMedium: TextStyle(
            color: palette.text,
            fontSize: isDesktop ? 13.8 : 14.2,
            fontWeight: FontWeight.w400,
            height: 1.48,
          ),
          bodySmall: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w400,
            height: 1.45,
            color: palette.textDim,
          ),
          labelLarge: TextStyle(
            color: palette.text,
            fontSize: 13.5,
            fontWeight: FontWeight.w600,
            letterSpacing: 0.1,
          ),
          labelSmall: TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w500,
            letterSpacing: 0.2,
            color: palette.textDim,
          ),
        )
        .apply(
          // copyWith() replaces whole styles, so re-apply the resolved family.
          fontFamily: family,
          fontFamilyFallback: fallback,
        );

    return base.copyWith(
      textTheme: text,
      hoverColor: palette.hover,
      splashColor: palette.accent.withValues(alpha: 0.08),
      highlightColor: palette.accent.withValues(alpha: 0.06),
      appBarTheme: AppBarTheme(
        backgroundColor: palette.ink,
        foregroundColor: palette.text,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        titleTextStyle: text.titleMedium,
      ),
      cardTheme: CardThemeData(
        color: palette.surface,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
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
          horizontal: 14,
          vertical: 14,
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
          elevation: 0,
          minimumSize: const Size(0, 46),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          textStyle: TextStyle(
            fontSize: isDesktop ? 13.8 : 14.5,
            fontWeight: FontWeight.w600,
            fontFamily: family,
            fontFamilyFallback: fallback,
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: palette.text,
          side: BorderSide(color: palette.line),
          minimumSize: Size(0, isDesktop ? 36 : 40),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(11),
          ),
          textStyle: TextStyle(
            fontSize: 13.5,
            fontWeight: FontWeight.w500,
            fontFamily: family,
            fontFamilyFallback: fallback,
          ),
        ),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          backgroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.selected)) {
              return palette.selected;
            }
            return palette.inkSoft;
          }),
          foregroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.selected)) {
              return palette.accent;
            }
            return palette.textDim;
          }),
          side: WidgetStatePropertyAll(BorderSide(color: palette.line)),
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(11)),
          ),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: palette.surfaceHigh,
        contentTextStyle: TextStyle(
          color: palette.text,
          fontSize: isDesktop ? 13.5 : 14,
          fontFamily: family,
          fontFamilyFallback: fallback,
        ),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: palette.line),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: palette.surface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: palette.line),
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: palette.surface,
        surfaceTintColor: Colors.transparent,
        modalBackgroundColor: palette.surface,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
        ),
      ),
      scrollbarTheme: ScrollbarThemeData(
        interactive: true,
        radius: const Radius.circular(4),
        thickness: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.hovered) ||
              states.contains(WidgetState.dragged)) {
            return 7;
          }
          return isDesktop ? 5 : 4;
        }),
        thumbColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.hovered) ||
              states.contains(WidgetState.dragged)) {
            return palette.textDim.withValues(alpha: 0.55);
          }
          return palette.textDim.withValues(alpha: 0.25);
        }),
      ),
      tooltipTheme: TooltipThemeData(
        waitDuration: const Duration(milliseconds: 450),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: palette.surfaceHigh,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: palette.line),
        ),
        textStyle: TextStyle(
          fontSize: 12,
          color: palette.text,
          fontFamily: family,
          fontFamilyFallback: fallback,
        ),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: palette.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 6,
        shadowColor: Colors.black.withValues(
          alpha: brightness == Brightness.dark ? 0.50 : 0.12,
        ),
        position: PopupMenuPosition.under,
        menuPadding: const EdgeInsets.symmetric(vertical: 6),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: palette.line),
        ),
        labelTextStyle: WidgetStatePropertyAll(
          TextStyle(
            fontSize: 13.5,
            fontWeight: FontWeight.w500,
            color: palette.text,
            fontFamily: family,
            fontFamilyFallback: fallback,
          ),
        ),
      ),
    );
  }

  static OutlineInputBorder _inputBorder(Color color, {double width = 1}) {
    return OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: BorderSide(color: color, width: width),
    );
  }
}
