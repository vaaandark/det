import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart' as sqflite;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../error_log.dart';

/// Applies safe, high-throughput SQLite PRAGMAs (WAL + NORMAL sync + 16 MB
/// page cache + busy timeout) across Android, Linux, and Windows.
///
/// Uses `rawQuery` for PRAGMAs that return result rows (`journal_mode`) because
/// Android `sqflite` throws if `execute()` receives a result cursor.
Future<void> configureDetDatabasePragmas(Database db) async {
  try {
    await db.rawQuery('PRAGMA journal_mode = WAL');
    await db.execute('PRAGMA synchronous = NORMAL');
    await db.execute('PRAGMA temp_store = MEMORY');
    await db.execute('PRAGMA cache_size = -16000');
    await db.execute('PRAGMA busy_timeout = 5000');
  } on Object catch (e, s) {
    DetErrorLog.warn('DatabaseIO.configureDetDatabasePragmas', e, s);
  }
}

/// Opens an isolated sqlite file named `<name>.sqlite` on every native target.
///
/// Desktop builds have no sqflite plugin, so they go through the FFI factory.
Future<Database?> openDetDatabase(String name) async {
  final directory = await getApplicationSupportDirectory();
  final path = p.join(directory.path, '$name.sqlite');

  final Database db;
  if (Platform.isLinux || Platform.isWindows) {
    sqfliteFfiInit();
    db = await databaseFactoryFfi.openDatabase(path);
  } else {
    db = await sqflite.openDatabase(path);
  }
  await configureDetDatabasePragmas(db);
  return db;
}

/// Removes an unused per-account sqlite file (best effort).
Future<void> deleteDetDatabase(String name) async {
  try {
    final directory = await getApplicationSupportDirectory();
    final path = p.join(directory.path, '$name.sqlite');
    if (Platform.isLinux || Platform.isWindows) {
      sqfliteFfiInit();
      await databaseFactoryFfi.deleteDatabase(path);
    } else {
      await sqflite.deleteDatabase(path);
    }
  } on Object catch (e, s) {
    DetErrorLog.warn('DatabaseIO.deleteDetDatabase($name)', e, s);
  }
}
