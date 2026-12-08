import 'package:sqflite_common/sqflite.dart';

/// Platforms we cannot detect keep the SDK's own in-memory fallback.
Future<Database?> openDetDatabase() async => null;
