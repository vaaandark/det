// Exercises the E2EE path: vodozemac init, login, crypto identity state and
// (if needed) bootstrapping cross-signing + key backup.
//
//   DET_HOMESERVER=... DET_USER=... DET_PASSWORD=... \
//   DET_VODOZEMAC_LIB=build/linux/x64/debug/bundle/lib/ \
//   dart run tool/smoke_crypto.dart
import 'dart:io';

import 'package:matrix/encryption/utils/crypto_setup_extension.dart';
import 'package:matrix/encryption/utils/key_verification.dart';
import 'package:matrix/matrix.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:vodozemac/vodozemac.dart' as vod;

Future<void> main() async {
  final server = Platform.environment['DET_HOMESERVER'];
  final user = Platform.environment['DET_USER'];
  final password = Platform.environment['DET_PASSWORD'];
  final libraryPath = Platform.environment['DET_VODOZEMAC_LIB'];
  final keyFile = Platform.environment['DET_RECOVERY_KEY_FILE'];
  final restoreKey = Platform.environment['DET_RESTORE_KEY'];
  final forceReset = Platform.environment['DET_FORCE_RESET'] == '1';

  if (server == null || user == null || password == null) {
    stderr.writeln('missing DET_HOMESERVER / DET_USER / DET_PASSWORD');
    exit(2);
  }

  if (libraryPath != null) {
    await vod.init(
      libraryPath: libraryPath.endsWith('/') ? libraryPath : '$libraryPath/',
    );
  } else {
    await vod.init();
  }
  stdout.writeln('vodozemac ok');

  sqfliteFfiInit();
  final database = await MatrixSdkDatabase.init(
    'det_crypto_smoke',
    database: await databaseFactoryFfi.openDatabase(inMemoryDatabasePath),
  );
  final client = Client(
    'Det Crypto Smoke',
    database: database,
    verificationMethods: {
      KeyVerificationMethod.emoji,
      KeyVerificationMethod.numbers,
    },
  );

  client.onUiaRequest.stream.listen((uia) async {
    stdout.writeln('uia: ${uia.nextStages.join(', ')}');
    await uia.completeStage(
      AuthenticationData(
        type: AuthenticationTypes.password,
        session: uia.session,
        additionalFields: {
          'identifier': {
            'type': AuthenticationIdentifierTypes.userId,
            'user': client.userID,
          },
          'password': password,
        },
      ),
    );
  });

  await client.init();
  await client.checkHomeserver(Uri.parse(server));
  await client.login(
    LoginType.mLoginPassword,
    identifier: AuthenticationUserIdentifier(user: user),
    password: password,
    initialDeviceDisplayName: 'det-crypto-smoke',
  );
  stdout.writeln('login ok, encryption=${client.encryption != null}');

  await client.oneShotSync(timeout: const Duration(seconds: 20));

  var state = await client.getCryptoIdentityState();
  stdout.writeln(
    'identity: initialized=${state.initialized} connected=${state.connected} '
    'backup=${state.keyBackupEnabled} crossSigning=${state.crossSigningEnabled}',
  );

  if (!state.initialized || forceReset) {
    final key = await client.initCryptoIdentity();
    // Never print the key itself.
    stdout.writeln('identity created, recovery key length=${key.length}');
    if (keyFile != null) {
      await File(keyFile).writeAsString(key);
      stdout.writeln('recovery key written to $keyFile');
    }
    state = await client.getCryptoIdentityState();
    stdout.writeln(
      'identity after: initialized=${state.initialized} '
      'connected=${state.connected}',
    );
  } else if (!state.connected && restoreKey != null) {
    await client.restoreCryptoIdentity(restoreKey);
    state = await client.getCryptoIdentityState();
    stdout.writeln('restored: connected=${state.connected}');
  }

  await client.logout();
  stdout.writeln('logout ok');
  exit(0);
}
