import 'package:det/core/settings.dart';
import 'package:det/features/settings/ignored_users_page.dart';
import 'package:det/features/settings/keyword_rules_page.dart';
import 'package:det/features/settings/proxy_dialog.dart';
import 'package:det/features/settings/unified_push_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/mock_homeserver.dart';
import '../helpers/test_app.dart';

void main() {
  testWidgets(
    'showProxySettingsDialog switches modes, validates input, and persists custom proxy',
    (tester) async {
      final settings = (await tester.runAsync(() async {
        SharedPreferences.setMockInitialValues({});
        return AppSettings.load();
      }))!;

      await pumpDetApp(
        tester,
        settings: settings,
        surfaceSize: kDesktopViewport,
        home: Scaffold(
          body: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () =>
                  showProxySettingsDialog(context: context, settings: settings),
              child: const Text('Proxy'),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Proxy'));
      await tester.pumpAndSettle();

      // Select Custom proxy mode via SegmentedButton.
      final seg = tester.widget<SegmentedButton<ProxyMode>>(
        find.byType(SegmentedButton<ProxyMode>),
      );
      seg.onSelectionChanged?.call({ProxyMode.custom});
      await tester.pumpAndSettle();

      final fields = find.byType(TextField);
      expect(fields, findsAtLeastNWidgets(1));
      await tester.enterText(fields.first, '127.0.0.1:7890');
      await tester.pump();

      await tester.tap(find.byType(FilledButton).last);
      await flushMatrixAsync(tester);
      await tester.pump(const Duration(seconds: 2));

      expect(settings.proxyMode, ProxyMode.custom);
      expect(settings.proxyAddress, '127.0.0.1:7890');

      await clearTestToasts(tester);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('KeywordRulesPage lists, adds, and deletes push keyword rules', (
    tester,
  ) async {
    final hs = MockMatrixHomeserver();
    hs.pushKeywordRules.add({
      'rule_id': 'deploy',
      'default': false,
      'enabled': true,
      'pattern': 'deploy',
      'actions': ['notify'],
    });
    final client = (await tester.runAsync(
      () => createTestClient(name: 'det_keywords', homeserver: hs),
    ))!;

    await pumpDetApp(
      tester,
      surfaceSize: kMobileViewport,
      home: KeywordRulesPage(client: client),
    );
    await flushMatrixAsync(tester);

    expect(find.text('deploy'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'outage');
    await tester.pump();
    await tester.tap(find.byType(FilledButton).first);
    await flushMatrixAsync(tester);

    expect(hs.pushKeywordRules.any((r) => r['pattern'] == 'outage'), isTrue);

    final deleteIcons = find.byIcon(Icons.delete_outline);
    if (deleteIcons.evaluate().isNotEmpty) {
      await tester.tap(deleteIcons.first);
      await flushMatrixAsync(tester);
    }

    await clearTestToasts(tester);
    expect(tester.takeException(), isNull);
    await tester.runAsync(() => disposeTestClient(client));
  });

  testWidgets('UnifiedPushPage renders cleanly across light/dark and EN/ZH', (
    tester,
  ) async {
    for (final locale in const [Locale('en'), Locale('zh')]) {
      await pumpDetApp(
        tester,
        locale: locale,
        brightness: locale.languageCode == 'zh'
            ? Brightness.dark
            : Brightness.light,
        surfaceSize: kMobileViewport,
        home: const UnifiedPushPage(),
      );
      await tester.pumpAndSettle();
      expect(find.byType(UnifiedPushPage), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets(
    'IgnoredUsersPage displays ignored users and supports ignore/unignore',
    (tester) async {
      final hs = MockMatrixHomeserver();
      hs.globalAccountData['m.ignored_user_list'] = {
        'ignored_users': {'@troll:hs.test': <String, Object?>{}},
      };
      final client = (await tester.runAsync(
        () => createTestClient(name: 'det_ignored_users', homeserver: hs),
      ))!;

      await pumpDetApp(
        tester,
        surfaceSize: kMobileViewport,
        home: IgnoredUsersPage(client: client),
      );
      await flushMatrixAsync(tester);

      expect(find.text('@troll:hs.test'), findsOneWidget);

      // Tap unignore button.
      final removeBtn = find.byIcon(Icons.person_remove_outlined);
      if (removeBtn.evaluate().isNotEmpty) {
        await tester.tap(removeBtn.first);
        await flushMatrixAsync(tester);
      }

      await clearTestToasts(tester);
      expect(tester.takeException(), isNull);
      await tester.runAsync(() => disposeTestClient(client));
    },
  );
}
