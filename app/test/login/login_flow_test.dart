import 'package:det/core/det_client.dart';
import 'package:det/features/login/login_page.dart';
import 'package:det/features/login/sso_session_io.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../helpers/mock_homeserver.dart';
import '../helpers/test_app.dart';

Future<Client> _createLoggedOutClient(
  String name,
  MockMatrixHomeserver hs,
) async {
  sqfliteFfiInit();
  final db = await databaseFactoryFfiNoIsolate.openDatabase(
    inMemoryDatabasePath,
    options: OpenDatabaseOptions(singleInstance: false),
  );
  final client = DetMatrixClient(
    name,
    httpClient: hs.createHttpClient(),
    database: await MatrixSdkDatabase.init(name, database: db),
  )..suppressStandardSync = true;
  await client.init(
    waitForFirstSync: false,
    waitUntilLoadCompletedLoaded: false,
  );
  return client;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'extractHomeserverFromUserId parses MXIDs and ignores bare localparts',
    () {
      expect(extractHomeserverFromUserId('@alice:matrix.org'), 'matrix.org');
      expect(
        extractHomeserverFromUserId('  @bob:hs.test:8448  '),
        'hs.test:8448',
      );
      expect(extractHomeserverFromUserId('alice'), isNull);
      expect(extractHomeserverFromUserId('@:matrix.org'), isNull);
      expect(extractHomeserverFromUserId('@alice:'), isNull);
      expect(extractHomeserverFromUserId('@alice:bad host'), isNull);
    },
  );

  test(
    'sso_session_io path matching and native stub helpers behave cleanly',
    () {
      expect(
        isSsoCallbackPath(Uri.parse('http://127.0.0.1:8080/sso-callback')),
        isTrue,
      );
      expect(
        isSsoCallbackPath(Uri.parse('http://127.0.0.1:8080/favicon.ico')),
        isFalse,
      );
      expect(currentWebSsoReturnUrl().host, '127.0.0.1');
      expect(consumeWebSsoCallback(), isNull);
      expect(consumeWebOidcCallback(), isNull);
      startWebSsoRedirect(Uri.parse('https://hs.test/sso'), 'https://hs.test');
      startWebOidcRedirect(
        Uri.parse('https://auth.hs.test/authorize'),
        pendingState: const {'homeserver': 'https://hs.test'},
      );
    },
  );

  testWidgets(
    'LoginPage validates inputs, handles error codes, toggles password/register, and logs in',
    (tester) async {
      final hs = MockMatrixHomeserver();
      final client = (await tester.runAsync(
        () => _createLoggedOutClient('det_login_ui', hs),
      ))!;

      var cancelled = false;
      await pumpDetApp(
        tester,
        surfaceSize: kDesktopViewport,
        home: LoginPage(
          client: client,
          notice: 'Session expired notice',
          onCancel: () => cancelled = true,
        ),
      );

      expect(find.text('Session expired notice'), findsOneWidget);

      // 1. Empty submission -> fillHomeserver error
      await tester.tap(find.byType(FilledButton));
      await tester.pump();
      expect(find.textContaining('homeserver'), findsWidgets);

      // 2. Homeserver filled, credentials empty -> fillCredentials error
      final fields = find.byType(TextField);
      await tester.enterText(fields.at(0), 'https://hs.test');
      await tester.tap(find.byType(FilledButton));
      await tester.pump();
      expect(find.textContaining('username'), findsWidgets);

      // 3. Toggle password visibility
      await tester.tap(find.byIcon(Icons.visibility_outlined));
      await tester.pump();
      expect(find.byIcon(Icons.visibility_off_outlined), findsOneWidget);

      // 4. Failed login (M_FORBIDDEN) displays localized error
      hs.failLoginErrcode = 'M_FORBIDDEN';
      await tester.enterText(fields.at(1), '@alice:hs.test');
      await tester.enterText(fields.at(2), 'wrongpass');
      await tester.ensureVisible(find.byType(FilledButton));
      await tester.tap(find.byType(FilledButton));
      await flushMatrixAsync(tester, rounds: 8);
      expect(find.byIcon(Icons.error_outline), findsOneWidget);

      // 5. SSO button on password-only server shows ssoUnavailable error
      await tester.ensureVisible(find.byType(OutlinedButton));
      await tester.tap(find.byType(OutlinedButton));
      await flushMatrixAsync(tester, rounds: 8);
      expect(find.byIcon(Icons.error_outline), findsOneWidget);

      // 6. Switch to Register mode, verify mismatch validation + UIA token flow
      await tester.ensureVisible(find.textContaining('Register').first);
      await tester.tap(find.textContaining('Register').first);
      await tester.pumpAndSettle();
      final regFields = find.byType(TextField);
      await tester.enterText(regFields.at(2), 'secret123');
      await tester.enterText(regFields.at(3), 'different');
      await tester.ensureVisible(find.byType(FilledButton));
      await tester.tap(find.byType(FilledButton));
      await tester.pump();
      expect(find.byIcon(Icons.error_outline), findsOneWidget);

      hs.requiredRegistrationToken = 'INVITE-42';
      await tester.enterText(regFields.at(3), 'secret123');
      await tester.enterText(regFields.at(4), '');
      await tester.ensureVisible(find.byType(FilledButton));
      await tester.tap(find.byType(FilledButton));
      await flushMatrixAsync(tester, rounds: 8);
      expect(find.byIcon(Icons.error_outline), findsOneWidget);

      // Switch back to Login mode and succeed with valid password
      await tester.ensureVisible(find.textContaining('Sign in').last);
      await tester.tap(find.textContaining('Sign in').last);
      await tester.pumpAndSettle();
      hs.failLoginErrcode = null;
      await tester.enterText(find.byType(TextField).at(0), '');
      await tester.enterText(find.byType(TextField).at(1), '@alice:hs.test');
      await tester.enterText(find.byType(TextField).at(2), 'correctpass');
      await tester.ensureVisible(find.byType(FilledButton));
      await tester.tap(find.byType(FilledButton));
      await flushMatrixAsync(tester, rounds: 8);
      expect(client.isLogged(), isTrue);
      client.backgroundSync = false;

      // Back button invokes onCancel
      await tester.ensureVisible(find.text('Back'));
      await tester.tap(find.text('Back'));
      await tester.pump();
      expect(cancelled, isTrue);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 45));
      await clearTestToasts(tester);
      await tester.runAsync(() => disposeTestClient(client));
    },
  );
}
