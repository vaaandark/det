// Creates a small unencrypted room with a text, an image and a reaction so the
// UI can be tested against real data.
//
//   DET_HOMESERVER=... DET_USER=... DET_PASSWORD=... \
//   DET_VODOZEMAC_LIB=build/linux/x64/debug/bundle/lib/ \
//   dart run tool/seed_demo.dart
import 'dart:io';

import 'package:matrix/matrix.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:vodozemac/vodozemac.dart' as vod;

Future<void> main() async {
  final server = Platform.environment['DET_HOMESERVER'];
  final user = Platform.environment['DET_USER'];
  final password = Platform.environment['DET_PASSWORD'];
  final libraryPath = Platform.environment['DET_VODOZEMAC_LIB'];
  final imagePath = Platform.environment['DET_IMAGE'] ?? '';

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

  sqfliteFfiInit();
  final database = await MatrixSdkDatabase.init(
    'det_seed',
    database: await databaseFactoryFfi.openDatabase(inMemoryDatabasePath),
  );
  final client = Client('Det Seed', database: database);
  await client.init();
  await client.checkHomeserver(Uri.parse(server));
  await client.login(
    LoginType.mLoginPassword,
    identifier: AuthenticationUserIdentifier(user: user),
    password: password,
    initialDeviceDisplayName: 'det-seed',
  );
  await client.oneShotSync(timeout: const Duration(seconds: 20));

  Room? room;
  for (final candidate in client.rooms) {
    if (candidate.getLocalizedDisplayname() == 'det 调试') {
      room = candidate;
      break;
    }
  }

  room ??= client.getRoomById(
    await client.createGroupChat(
      groupName: 'det 调试',
      enableEncryption: false,
      preset: CreateRoomPreset.privateChat,
    ),
  );
  if (room == null) {
    stderr.writeln('room not available after creation');
    exit(1);
  }

  final textId = await room.sendTextEvent('你好，det！\n这是一条用于验证排版、字体和主题的测试消息。🎉');
  await room.sendTextEvent('ABC abc 0123 — 中英混排，看看行高和标点。');

  if (imagePath.isNotEmpty && File(imagePath).existsSync()) {
    final bytes = await File(imagePath).readAsBytes();
    await room.sendFileEvent(
      await MatrixImageFile.create(
        bytes: bytes,
        name: 'det-card.png',
        mimeType: 'image/png',
      ),
    );
  }

  if (textId != null) {
    await room.sendReaction(EventId(textId), '🎉');
  }

  stdout.writeln('seeded room ${room.id}');
  await client.logout();
  exit(0);
}
