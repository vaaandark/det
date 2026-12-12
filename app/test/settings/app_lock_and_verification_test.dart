import 'package:det/core/app_lock.dart';
import 'package:det/core/secure_store.dart';
import 'package:det/features/settings/app_lock_screen.dart';
import 'package:det/features/settings/verification_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/encryption/utils/key_verification.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/mock_homeserver.dart';
import '../helpers/test_app.dart';

class _FakeKeyVerification extends Fake implements KeyVerification {
  _FakeKeyVerification({
    required this.client,
    required this.userId,
    this.deviceId,
    KeyVerificationState initialState = KeyVerificationState.askAccept,
  }) : _state = initialState;

  @override
  final Client client;

  @override
  final UserId userId;

  @override
  final DeviceId? deviceId;

  KeyVerificationState _state;
  @override
  KeyVerificationState get state => _state;

  @override
  void Function()? onUpdate;

  @override
  bool get isDone =>
      _state == KeyVerificationState.done ||
      _state == KeyVerificationState.error ||
      _state == KeyVerificationState.showQRSuccess;

  @override
  String? canceledCode;

  @override
  String? canceledReason;

  @override
  List<String> possibleMethods = const [EventTypes.Sas, EventTypes.Reciprocate];

  @override
  QRCode? qrCode;

  List<KeyVerificationEmoji> mockEmojis = const [];
  @override
  List<KeyVerificationEmoji> get sasEmojis => mockEmojis;

  List<int> mockNumbers = const [];
  @override
  List<int> get sasNumbers => mockNumbers;

  int acceptCount = 0;
  int rejectCount = 0;
  int continueCount = 0;
  int acceptSasCount = 0;
  int rejectSasCount = 0;
  int cancelCount = 0;
  int openSsssCount = 0;

  void transition(KeyVerificationState next) {
    _state = next;
    onUpdate?.call();
  }

  @override
  Future<void> acceptVerification() async {
    acceptCount++;
    transition(KeyVerificationState.askChoice);
  }

  @override
  Future<void> rejectVerification() async {
    rejectCount++;
    canceledCode = 'm.user';
    transition(KeyVerificationState.error);
  }

  @override
  Future<void> continueVerification(
    String method, {
    List<int>? qrDataRawBytes,
  }) async {
    continueCount++;
    transition(KeyVerificationState.askSas);
  }

  @override
  Future<void> acceptSas() async {
    acceptSasCount++;
    transition(KeyVerificationState.done);
  }

  @override
  Future<void> rejectSas() async {
    rejectSasCount++;
    canceledCode = 'm.mismatched_sas';
    transition(KeyVerificationState.error);
  }

  @override
  Future<void> cancel([String code = 'm.unknown', bool quiet = false]) async {
    cancelCount++;
    canceledCode = code;
    transition(KeyVerificationState.error);
  }

  @override
  Future<void> openSSSS({
    String? passphrase,
    String? recoveryKey,
    String? keyOrPassphrase,
    bool skip = false,
  }) async {
    openSsssCount++;
    transition(KeyVerificationState.askChoice);
  }
}

void main() {
  group('AppLockGate & showAppLockSettingsSheet', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
      SecureStore.setBackendForTest(MemorySecureKeyValueStore());
      AppLockService.instance.resetForTest(pbkdf2Iterations: 1000);
    });

    tearDown(() {
      AppLockService.instance.resetForTest();
      SecureStore.setBackendForTest(null);
    });

    testWidgets(
      'AppLockGate renders PIN unlock overlay, rejects wrong PIN, supports backspace, and unlocks on valid PIN',
      (tester) async {
        await pumpDetApp(
          tester,
          home: const AppLockGate(
            child: Scaffold(body: Center(child: Text('Unlocked Content'))),
          ),
        );
        await tester.runAsync(() => AppLockService.instance.setPin('1234'));
        AppLockService.instance.lockNow();
        await tester.pumpAndSettle();
        expect(AppLockService.instance.locked, isTrue);

        // Enter wrong 6-digit PIN -> stays locked and clears
        for (final d in ['9', '9', '9', '9', '9', '9']) {
          await tester.tap(find.text(d));
          await tester.pump();
        }
        expect(AppLockService.instance.locked, isTrue);

        // Tap 1, 2, 5, backspace, 3, 4 -> unlocks!
        await tester.tap(find.text('1'));
        await tester.pump();
        await tester.tap(find.text('2'));
        await tester.pump();
        await tester.tap(find.text('5'));
        await tester.pump();
        await tester.tap(find.byIcon(Icons.backspace_outlined));
        await tester.pump();
        await tester.tap(find.text('3'));
        await tester.pump();
        await tester.tap(find.text('4'));
        await tester.pumpAndSettle();

        expect(AppLockService.instance.locked, isFalse);
        expect(find.text('Unlocked Content'), findsOneWidget);
      },
    );

    testWidgets(
      'showAppLockSettingsSheet sets up PIN, changes timeout, and disables lock',
      (tester) async {
        await pumpDetApp(
          tester,
          home: Scaffold(
            body: Builder(
              builder: (ctx) => Center(
                child: FilledButton(
                  onPressed: () => showAppLockSettingsSheet(ctx),
                  child: const Text('App Lock Sheet'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('App Lock Sheet'));
        await tester.pumpAndSettle();

        // Tap Set PIN -> enter 4321 -> confirm 4321
        await tester.tap(find.byIcon(Icons.lock_outline));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), '4321');
        await tester.pump();
        await tester.tap(find.text('OK'));
        await tester.pumpAndSettle();

        await tester.enterText(find.byType(TextField), '4321');
        await tester.pump();
        await tester.tap(find.text('OK'));
        await tester.pumpAndSettle();
        expect(AppLockService.instance.enabled, isTrue);

        // Change timeout via SegmentedButton
        await tester.tap(find.textContaining('1').first);
        await tester.pumpAndSettle();
        expect(AppLockService.instance.timeoutSeconds, 60);

        // Disable lock -> enter current PIN 4321
        await tester.tap(find.byIcon(Icons.lock_open_outlined));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), '4321');
        await tester.pump();
        await tester.tap(find.text('OK'));
        await tester.pumpAndSettle();
        expect(AppLockService.instance.enabled, isFalse);

        await clearTestToasts(tester);
      },
    );
  });

  testWidgets(
    'VerificationPage drives all Matrix SAS/QR/SSSS/done/error verification states',
    (tester) async {
      final hs = MockMatrixHomeserver();
      final client = (await tester.runAsync(
        () => createTestClient(name: 'det_verify_ui', homeserver: hs),
      ))!;

      final req =
          _FakeKeyVerification(
              client: client,
              userId: UserId('@bob:hs.test'),
              deviceId: DeviceId('BOBDEV1'),
              initialState: KeyVerificationState.askAccept,
            )
            ..mockEmojis = [
              KeyVerificationEmoji(0),
              KeyVerificationEmoji(1),
              KeyVerificationEmoji(2),
            ]
            ..mockNumbers = const [1234, 5678, 9012];

      await pumpDetApp(tester, home: VerificationPage(request: req));

      // 1. askAccept -> tap Start verification
      await tester.tap(find.byType(FilledButton));
      await tester.pumpAndSettle();
      expect(req.acceptCount, 1);
      expect(req.state, KeyVerificationState.askChoice);

      // 2. askChoice -> tap Compare emoji (OutlinedButton on Android, FilledButton on desktop)
      final compareBtn = find.byType(OutlinedButton).evaluate().isNotEmpty
          ? find.byType(OutlinedButton).first
          : find.byType(FilledButton).first;
      await tester.tap(compareBtn);
      await tester.pumpAndSettle();
      expect(req.continueCount, 1);
      expect(req.state, KeyVerificationState.askSas);

      // 3. askSas shows emojis (and decimal numbers fallback when emojis empty)
      expect(find.text(KeyVerificationEmoji(0).emoji), findsOneWidget);
      req.mockEmojis = const [];
      req.transition(KeyVerificationState.askSas);
      await tester.pumpAndSettle();
      expect(find.textContaining('1234'), findsOneWidget);
      await tester.tap(find.byType(FilledButton).first);
      await tester.pumpAndSettle();
      expect(req.acceptSasCount, 1);
      expect(req.state, KeyVerificationState.done);

      // 4. Exercise askSSSS state + Skip SSSS
      req.transition(KeyVerificationState.askSSSS);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'EsTc 1234');
      await tester.pump();
      await tester.tap(find.byType(OutlinedButton).first);
      await tester.pumpAndSettle();
      expect(req.openSsssCount, 1);

      // 5. Exercise waiting & error states
      req.transition(KeyVerificationState.waitingAccept);
      await tester.pump();
      req.transition(KeyVerificationState.waitingSas);
      await tester.pump();
      req.canceledCode = 'm.timeout';
      req.transition(KeyVerificationState.error);
      await tester.pumpAndSettle();
      req.canceledCode = 'm.accepted';
      req.transition(KeyVerificationState.error);
      await tester.pumpAndSettle();
      req.canceledCode = 'm.mismatched_sas';
      req.transition(KeyVerificationState.error);
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await tester.runAsync(() => disposeTestClient(client));
    },
  );
}
