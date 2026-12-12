import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart' as sqflite;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../error_log.dart';

/// Opens an isolated sqlite file named `<name>.sqlite` on every native target.
///
/// Desktop builds have no sqflite plugin, so they go through the FFI factory.
Future<Database?> openDetDatabase(String name) async {
  final directory = await getApplicationSupportDirectory();
  final path = p.join(directory.path, '$name.sqlite');

  if (Platform.isLinux || Platform.isWindows) {
    sqfliteFfiInit();
    return databaseFactoryFfi.openDatabase(path);
  }

  return sqflite.openDatabase(path);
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
