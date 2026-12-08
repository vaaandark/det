import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Writes the attachment into `Downloads/det` (or the app documents dir when
/// the platform has no downloads folder) and returns the final path.
Future<String> saveAttachment(String name, Uint8List bytes) async {
  final base =
      await getDownloadsDirectory() ?? await getApplicationDocumentsDirectory();
  final directory = Directory(p.join(base.path, 'det'));
  await directory.create(recursive: true);

  final path = _uniquePath(directory, _sanitize(name));
  await File(path).writeAsBytes(bytes, flush: true);
  return path;
}

String _sanitize(String name) {
  final cleaned = name.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_').trim();
  return cleaned.isEmpty ? 'attachment' : cleaned;
}

String _uniquePath(Directory directory, String name) {
  var candidate = p.join(directory.path, name);
  if (!File(candidate).existsSync()) return candidate;

  final stem = p.basenameWithoutExtension(name);
  final extension = p.extension(name);
  for (var index = 1; index < 1000; index++) {
    candidate = p.join(directory.path, '$stem ($index)$extension');
    if (!File(candidate).existsSync()) return candidate;
  }
  return p.join(
    directory.path,
    '$stem-${DateTime.now().millisecondsSinceEpoch}$extension',
  );
}
