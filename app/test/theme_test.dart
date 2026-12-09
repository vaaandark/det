import 'package:det/core/settings.dart';
import 'package:det/ui/theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test('every palette and brightness builds a complete theme', () {
    for (final id in DetThemeId.values) {
      for (final brightness in Brightness.values) {
        final theme = DetTheme.build(id, brightness);
        final palette = theme.extension<DetPalette>();

        expect(palette, isNotNull, reason: '$id/$brightness has no palette');
        expect(theme.brightness, brightness);
        expect(theme.colorScheme.primary, palette!.accent);
        expect(theme.scaffoldBackgroundColor, palette.ink);
        expect(theme.textTheme.bodyMedium?.fontFamily, 'Inter');
        expect(palette.rail, isNot(equals(palette.surface)));
        expect(palette.bubbleOwn, isNot(equals(palette.bubbleOwnText)));
      }
    }
  });

  test('palette lerp keeps the endpoints', () {
    final dark = DetTheme.palette(DetThemeId.lime, Brightness.dark);
    final light = DetTheme.palette(DetThemeId.lime, Brightness.light);

    expect(dark.lerp(light, 0).accent, dark.accent);
    expect(dark.lerp(light, 1).accent, light.accent);
    expect(dark.lerp(light, 0).rail, dark.rail);
    expect(dark.lerp(light, 1).rail, light.rail);
  });

  test('AppSettings notifies when toggling chat layout', () async {
    final settings = AppSettings(
      themeId: DetThemeId.lime,
      themeMode: ThemeMode.dark,
      locale: null,
    );
    expect(settings.chatLayout, ChatLayout.bubble);
    var notified = 0;
    settings.addListener(() => notified++);
    await settings.setChatLayout(ChatLayout.stream);
    expect(settings.chatLayout, ChatLayout.stream);
    expect(notified, 1);

    await settings.setSendTypingIndicators(false);
    await settings.setSendPublicReceipts(false);
    await settings.setHideMembershipEvents(true);
    expect(settings.sendTypingIndicators, isFalse);
    expect(settings.sendPublicReceipts, isFalse);
    expect(settings.hideMembershipEvents, isTrue);
    expect(notified, 4);
  });
}
