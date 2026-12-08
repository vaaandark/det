import 'package:det/features/login/login_page.dart';
import 'package:det/l10n/app_localizations.dart';
import 'package:det/l10n/l10n.dart';
import 'package:det/ui/theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<Client> _client() async {
  sqfliteFfiInit();
  final database = await MatrixSdkDatabase.init(
    'det_login_test',
    database: await databaseFactoryFfi.openDatabase(inMemoryDatabasePath),
  );
  return Client('Det Test', database: database);
}

void main() {
  testWidgets('login page starts empty and has the three fields', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 2160);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    final client = (await tester.runAsync(_client))!;
    await tester.pumpWidget(
      MaterialApp(
        theme: DetTheme.build(DetThemeId.lime, Brightness.dark),
        locale: const Locale('zh'),
        localizationsDelegates: detLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: LoginPage(client: client),
      ),
    );
    await tester.pump();

    expect(find.text('登录'), findsWidgets);
    expect(find.byType(TextField), findsNWidgets(3));

    final fields = tester.widgetList<TextField>(find.byType(TextField));
    for (final field in fields) {
      expect(field.controller?.text, isEmpty);
    }
  });
}
