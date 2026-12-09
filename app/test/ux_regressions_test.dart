import 'package:det/core/accounts.dart';
import 'package:det/core/settings.dart';
import 'package:det/features/rooms/room_list_page.dart';
import 'package:det/l10n/l10n.dart';
import 'package:det/ui/markdown_text.dart';
import 'package:det/ui/theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<Client> _makeClient(String dbName) async {
  sqfliteFfiInit();
  final database = await MatrixSdkDatabase.init(
    dbName,
    database: await databaseFactoryFfi.openDatabase(inMemoryDatabasePath),
  );
  return Client('Det UX Test', database: database);
}

void main() {
  testWidgets(
    'MarkdownText auto-links bare URLs without trailing punctuation',
    (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: MarkdownText(
              text: 'Visit https://github.com/cinnyapp/cinny.',
            ),
          ),
        ),
      );

      final rich = tester.widget<Text>(find.byType(Text));
      final root = rich.textSpan! as TextSpan;
      final flat = <TextSpan>[];
      void collect(InlineSpan span) {
        if (span is TextSpan) {
          if (span.text != null) flat.add(span);
          span.children?.forEach(collect);
        }
      }

      collect(root);
      final urlSpan = flat.firstWhere(
        (s) => s.text == 'https://github.com/cinnyapp/cinny',
      );
      expect(urlSpan.recognizer, isNotNull);
      expect(flat.any((s) => s.text == '.'), isTrue);
    },
  );

  testWidgets('RoomListPage renders cleanly on desktop wide layout', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final client = (await tester.runAsync(() => _makeClient('det_ux_wide')))!;
    final settings = AppSettings(
      themeId: DetThemeId.lime,
      themeMode: ThemeMode.dark,
      locale: const Locale('zh'),
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: DetTheme.build(DetThemeId.lime, Brightness.dark),
        locale: const Locale('zh'),
        localizationsDelegates: detLocalizationsDelegates,
        home: AppSettingsScope(
          settings: settings,
          child: RoomListPage(
            client: client,
            settings: settings,
            accounts: const [
              Account(
                id: 'default',
                userId: '@alice:example.org',
                homeserver: 'https://example.org',
              ),
            ],
            activeAccountId: 'default',
            onSwitchAccount: (_) {},
            onAddAccount: () {},
          ),
        ),
      ),
    );
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(find.text('det'), findsOneWidget);
    // Desktop split view shows the empty detail prompt.
    expect(find.byIcon(Icons.explore_outlined), findsOneWidget);
  });

  testWidgets('RoomListPage renders cleanly on mobile narrow layout', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final client = (await tester.runAsync(() => _makeClient('det_ux_narrow')))!;
    final settings = AppSettings(
      themeId: DetThemeId.graphite,
      themeMode: ThemeMode.light,
      locale: const Locale('zh'),
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: DetTheme.build(DetThemeId.graphite, Brightness.light),
        locale: const Locale('zh'),
        localizationsDelegates: detLocalizationsDelegates,
        home: AppSettingsScope(
          settings: settings,
          child: RoomListPage(
            client: client,
            settings: settings,
            accounts: const [
              Account(
                id: 'default',
                userId: '@alice:example.org',
                homeserver: 'https://example.org',
              ),
            ],
            activeAccountId: 'default',
            onSwitchAccount: (_) {},
            onAddAccount: () {},
          ),
        ),
      ),
    );
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(find.text('det'), findsOneWidget);
  });
}
