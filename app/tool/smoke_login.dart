// Headless check of the same SDK path the app uses: database, well-known
// discovery, password login, one sync round, logout.
//
// Credentials come from the environment so nothing secret lives in the repo:
//
//   DET_HOMESERVER=... DET_USER=... DET_PASSWORD=... dart run tool/smoke_login.dart
import 'dart:io';

import 'package:matrix/matrix.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<void> main() async {
  final server = Platform.environment['DET_HOMESERVER'];
  final user = Platform.environment['DET_USER'];
  final password = Platform.environment['DET_PASSWORD'];

  if (server == null || user == null || password == null) {
    stderr.writeln(
      'missing DET_HOMESERVER / DET_USER / DET_PASSWORD in the environment',
    );
    exit(2);
  }

  sqfliteFfiInit();
  final database = await MatrixSdkDatabase.init(
    'det_smoke',
    database: await databaseFactoryFfi.openDatabase(inMemoryDatabasePath),
  );
  final client = Client('Det Smoke', database: database);
  await client.init();
  stdout.writeln('startup ok');

  await client.checkHomeserver(Uri.parse(server));
  stdout.writeln('discovery ok: ${client.homeserver != null}');

  await client.login(
    LoginType.mLoginPassword,
    identifier: AuthenticationUserIdentifier(user: user),
    password: password,
    initialDeviceDisplayName: 'det-smoke',
  );
  final localpart = client.userID?.split(':').first ?? '?';
  stdout.writeln('login ok: $localpart');

  await client.oneShotSync(timeout: const Duration(seconds: 20));
  stdout.writeln('sync ok: ${client.rooms.length} rooms');

  await client.logout();
  stdout.writeln('logout ok');
  exit(0);
}
