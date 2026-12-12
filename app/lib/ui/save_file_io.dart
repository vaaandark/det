import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../core/error_log.dart';

const _mediaChannel = MethodChannel('top.vaaandark.det/media_picker');

/// Infers a MIME type from [name] for public Android MediaStore placement
/// (`Pictures/det`, `Movies/det`, or `Download/det`).
String inferSaveMimeType(String name) {
  switch (p.extension(name).toLowerCase()) {
    case '.jpg':
    case '.jpeg':
      return 'image/jpeg';
    case '.png':
      return 'image/png';
    case '.gif':
      return 'image/gif';
    case '.webp':
      return 'image/webp';
    case '.heic':
      return 'image/heic';
    case '.heif':
      return 'image/heif';
    case '.avif':
      return 'image/avif';
    case '.mp4':
    case '.m4v':
      return 'video/mp4';
    case '.mov':
      return 'video/quicktime';
    case '.webm':
      return 'video/webm';
    case '.mkv':
      return 'video/x-matroska';
    case '.mp3':
      return 'audio/mpeg';
    case '.m4a':
      return 'audio/mp4';
    case '.ogg':
    case '.opus':
      return 'audio/ogg';
    case '.wav':
      return 'audio/wav';
    case '.pdf':
      return 'application/pdf';
    case '.txt':
      return 'text/plain';
    case '.json':
      return 'application/json';
    case '.zip':
      return 'application/zip';
    default:
      return 'application/octet-stream';
  }
}

/// Writes the attachment into a user-visible location:
/// - On Android 10+, streams through MediaStore into `Pictures/det`,
///   `Movies/det`, or `Download/det` so saved photos appear immediately in the
///   system Gallery and downloaded files appear in the Files app.
/// - On desktop and older Android, writes into `Downloads/det` (or app docs).
Future<String> saveAttachment(String name, Uint8List bytes) async {
  final safeName = _sanitize(name);
  if (Platform.isAndroid) {
    final publicPath = await _trySaveAndroidPublic(safeName, bytes);
    if (publicPath != null && publicPath.isNotEmpty) {
      return publicPath;
    }
  }

  final base =
      await getDownloadsDirectory() ?? await getApplicationDocumentsDirectory();
  final directory = Directory(p.join(base.path, 'det'));
  await directory.create(recursive: true);

  final path = _uniquePath(directory, safeName);
  await File(path).writeAsBytes(bytes, flush: true);
  return path;
}

Future<String?> _trySaveAndroidPublic(String safeName, Uint8List bytes) async {
  File? tempFile;
  try {
    final tempDir = await getTemporaryDirectory();
    tempFile = File(
      p.join(
        tempDir.path,
        'det_save_${DateTime.now().microsecondsSinceEpoch}_$safeName',
      ),
    );
    await tempFile.writeAsBytes(bytes, flush: true);
    return await _mediaChannel.invokeMethod<String>('saveToPublicStorage', {
      'sourcePath': tempFile.path,
      'name': safeName,
      'mimeType': inferSaveMimeType(safeName),
    });
  } on Object catch (e, s) {
    DetErrorLog.warn('save_file_io:99', e, s);
    return null;
  } finally {
    if (tempFile != null) {
      try {
        if (await tempFile.exists()) await tempFile.delete();
      } on Object catch (e, s) {
        DetErrorLog.debug('save_file_io:105', e, s);
      }
    }
  }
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
