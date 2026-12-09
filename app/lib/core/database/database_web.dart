import 'package:sqflite_common/sqflite.dart';

/// The SDK falls back to IndexedDB when no sqflite database is supplied.
Future<Database?> openDetDatabase(String name) async => null;

Future<void> deleteDetDatabase(String name) async {}
