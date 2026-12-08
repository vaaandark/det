import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart' as sqflite;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Opens the sqlite file on every native target.
///
/// Desktop builds have no sqflite plugin, so they go through the FFI factory.
Future<Database?> openDetDatabase() async {
  final directory = await getApplicationSupportDirectory();
  final path = p.join(directory.path, 'det.sqlite');

  if (Platform.isLinux || Platform.isWindows) {
    sqfliteFfiInit();
    return databaseFactoryFfi.openDatabase(path);
  }

  return sqflite.openDatabase(path);
}
