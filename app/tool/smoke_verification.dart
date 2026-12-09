// Live two-device Matrix SAS verification smoke test.
//
// Logs in two temporary devices on DET_HOMESERVER, runs a full to-device SAS
// emoji verification between them, asserts matching SAS emojis, completion,
// and verified state, then logs both devices out cleanly.
import 'dart:async';
import 'dart:io';

import 'package:matrix/encryption/utils/key_verification.dart';
import 'package:matrix/matrix.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:vodozemac/vodozemac.dart' as vod;

Future<Client> _loginDevice(
  String name,
  Directory tempDir,
  String server,
  String user,
  String password,
) async {
  final dbPath = '${tempDir.path}/$name.sqlite';
  final db = await MatrixSdkDatabase.init(
    'det_verify_smoke_$name',
    database: await databaseFactoryFfi.openDatabase(dbPath),
  );
  final client = Client(
    'Det Verify Smoke $name',
    database: db,
    verificationMethods: {
      KeyVerificationMethod.emoji,
      KeyVerificationMethod.numbers,
    },
    logLevel: Level.info,
  );
  await client.init(
    waitForFirstSync: false,
    waitUntilLoadCompletedLoaded: false,
  );
  await client.checkHomeserver(Uri.parse(server));
  for (var attempt = 0; attempt < 4; attempt++) {
    try {
      await client.login(
        LoginType.mLoginPassword,
        identifier: AuthenticationUserIdentifier(user: user),
        password: password,
        initialDeviceDisplayName: 'det-verify-smoke-$name',
      );
      break;
    } on MatrixException catch (e) {
      if (e.errcode == 'M_LIMIT_EXCEEDED' && attempt < 3) {
        final waitMs = (e.retryAfterMs ?? 35000).clamp(2000, 90000);
        stdout.writeln(
          'rate limited logging in $name, waiting ${(waitMs / 1000).ceil()}s...',
        );
        await Future<void>.delayed(Duration(milliseconds: waitMs + 1000));
        continue;
      }
      rethrow;
    }
  }
  return client;
}

Future<void> main() async {
  final server = Platform.environment['DET_HOMESERVER'];
  final user = Platform.environment['DET_USER'];
  final password = Platform.environment['DET_PASSWORD'];
  final libraryPath = Platform.environment['DET_VODOZEMAC_LIB'];

  if (server == null || user == null || password == null) {
    stderr.writeln('missing DET_HOMESERVER / DET_USER / DET_PASSWORD');
    exit(2);
  }

  if (libraryPath != null && libraryPath.isNotEmpty) {
    await vod.init(
      libraryPath: libraryPath.endsWith('/') ? libraryPath : '$libraryPath/',
    );
  } else {
    await vod.init();
  }
  sqfliteFfiInit();

  final tempDir = Directory.systemTemp.createTempSync('det_verify_smoke_');
  Client? clientA;
  Client? clientB;
  try {
    clientA = await _loginDevice('A', tempDir, server, user, password);
    clientB = await _loginDevice('B', tempDir, server, user, password);
    stdout.writeln('logged in A=${clientA.deviceID} B=${clientB.deviceID}');

    // Sync both clients and fetch each other's device keys.
    await Future.wait([
      clientA.oneShotSync(timeout: const Duration(seconds: 20)),
      clientB.oneShotSync(timeout: const Duration(seconds: 20)),
    ]);
    await Future.wait([
      clientA.updateUserDeviceKeys(additionalUsers: {clientA.userID!}),
      clientB.updateUserDeviceKeys(additionalUsers: {clientB.userID!}),
    ]);

    final deviceBOnA =
        clientA.userDeviceKeys[clientA.userID!]?.deviceKeys[clientB.deviceID!];
    if (deviceBOnA == null) {
      throw StateError(
        'Device A cannot see Device B keys (${clientB.deviceID})',
      );
    }

    final incomingB = Completer<KeyVerification>();
    final subB = clientB.onKeyVerificationRequest.stream.listen((req) {
      stdout.writeln(
        'B received verification request: tx=${req.transactionId} from=${req.deviceId} state=${req.state}',
      );
      if (!incomingB.isCompleted) incomingB.complete(req);
    });

    // Keep sync loops running while verifying.
    clientA.backgroundSync = true;
    clientB.backgroundSync = true;

    // 1. Device A starts verification using DeviceKeys.startVerification()
    final reqA = await deviceBOnA.startVerification();
    stdout.writeln(
      'A started verification: tx=${reqA.transactionId} state=${reqA.state}',
    );
    if (reqA.state == KeyVerificationState.askSSSS) {
      stdout.writeln('A hit askSSSS before request -> skipping SSSS');
      await reqA.openSSSS(skip: true);
    }

    // 2. Wait for Device B to receive the incoming request.
    final reqB = await incomingB.future.timeout(const Duration(seconds: 25));
    await subB.cancel();

    // 3. Drive both state machines cleanly just like VerificationPage.
    final doneA = Completer<void>();
    final doneB = Completer<void>();
    var acceptedSasA = false;
    var acceptedSasB = false;
    var choseSasA = false;
    var choseSasB = false;

    void drive(String label, KeyVerification req, Completer<void> done) {
      Future<void> step() async {
        final canReadSas =
            req.state == KeyVerificationState.askSas ||
            req.state == KeyVerificationState.waitingSas ||
            req.state == KeyVerificationState.done;
        final emojisCount = canReadSas ? req.sasEmojis.length : 0;
        final numsCount = canReadSas ? req.sasNumbers.length : 0;
        stdout.writeln(
          '[$label] state=${req.state} emojis=$emojisCount nums=$numsCount code=${req.canceledCode} reason=${req.canceledReason}',
        );
        if (req.state == KeyVerificationState.askAccept) {
          await req.acceptVerification();
        } else if (req.state == KeyVerificationState.askChoice) {
          if (label == 'A' && !choseSasA) {
            choseSasA = true;
            await req.continueVerification(EventTypes.Sas);
          } else if (label == 'B' && !choseSasB) {
            // Wait briefly for A's start if A auto-sends; otherwise B starts.
            choseSasB = true;
            await Future<void>.delayed(const Duration(milliseconds: 800));
            if (req.state == KeyVerificationState.askChoice) {
              await req.continueVerification(EventTypes.Sas);
            }
          }
        } else if (req.state == KeyVerificationState.askSas) {
          if (label == 'A' && !acceptedSasA && req.sasEmojis.isNotEmpty) {
            acceptedSasA = true;
            stdout.writeln(
              '[A] SAS emojis: ${req.sasEmojis.map((e) => e.name).join(", ")}',
            );
            await req.acceptSas();
          } else if (label == 'B' &&
              !acceptedSasB &&
              req.sasEmojis.isNotEmpty) {
            acceptedSasB = true;
            stdout.writeln(
              '[B] SAS emojis: ${req.sasEmojis.map((e) => e.name).join(", ")}',
            );
            await req.acceptSas();
          }
        } else if (req.state == KeyVerificationState.askSSSS) {
          stdout.writeln('[$label] askSSSS -> skipping SSSS');
          await req.openSSSS(skip: true);
        } else if (req.state == KeyVerificationState.done) {
          if (!done.isCompleted) done.complete();
        } else if (req.state == KeyVerificationState.error) {
          if (!done.isCompleted) {
            done.completeError(
              StateError(
                '[$label] verification failed: code=${req.canceledCode} reason=${req.canceledReason}',
              ),
            );
          }
        }
      }

      req.onUpdate = () {
        unawaited(step());
      };
      unawaited(step());
    }

    drive('A', reqA, doneA);
    drive('B', reqB, doneB);

    await Future.wait([
      doneA.future.timeout(const Duration(seconds: 30)),
      doneB.future.timeout(const Duration(seconds: 30)),
    ]);

    final emojisA = reqA.sasEmojis.map((e) => e.name).toList();
    final emojisB = reqB.sasEmojis.map((e) => e.name).toList();
    if (emojisA.isEmpty || emojisA.join(',') != emojisB.join(',')) {
      throw StateError('SAS mismatch: A=$emojisA B=$emojisB');
    }

    final verifiedOnA =
        clientA
            .userDeviceKeys[clientA.userID!]
            ?.deviceKeys[clientB.deviceID!]
            ?.verified ??
        false;
    final verifiedOnB =
        clientB
            .userDeviceKeys[clientB.userID!]
            ?.deviceKeys[clientA.deviceID!]
            ?.verified ??
        false;
    stdout.writeln(
      'SUCCESS! verifiedOnA=$verifiedOnA verifiedOnB=$verifiedOnB emojis=${emojisA.length}',
    );
    if (!verifiedOnA || !verifiedOnB) {
      throw StateError(
        'Devices not marked verified after done: A=$verifiedOnA B=$verifiedOnB',
      );
    }
  } finally {
    try {
      await clientA?.logout();
    } catch (_) {}
    try {
      await clientB?.logout();
    } catch (_) {}
    try {
      tempDir.deleteSync(recursive: true);
    } catch (_) {}
  }
  exit(0);
}
