import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'error_log.dart';

const List<String> _staleTopLevelPrefixes = <String>[
  'det_pick_',
  'det_share_',
  'det_voice_',
  'det_save_',
];

const List<String> _staleSubdirectories = <String>['det_media', 'updates'];

Future<int> pruneStaleTempFilesImpl({required Duration maxAge}) async {
  try {
    final tempDir = await getTemporaryDirectory();
    return await pruneStaleTempFilesInDir(tempDir, maxAge: maxAge);
  } on Object catch (e, s) {
    DetErrorLog.warn('temp_cleanup_io:19', e, s);
    return 0;
  }
}

/// Deletes stale `det`-owned temp files inside [tempDir] whose last-modified
/// time is older than [maxAge] relative to [now]. Returns the count deleted.
Future<int> pruneStaleTempFilesInDir(
  Directory tempDir, {
  Duration maxAge = const Duration(hours: 24),
  DateTime? now,
}) async {
  if (!await tempDir.exists()) return 0;
  final cutoff = (now ?? DateTime.now()).subtract(maxAge);
  var deleted = 0;

  try {
    await for (final entity in tempDir.list(followLinks: false)) {
      if (entity is! File) continue;
      final name = p.basename(entity.path);
      final owned = _staleTopLevelPrefixes.any(name.startsWith);
      if (!owned) continue;
      if (await _deleteIfOlder(entity, cutoff)) {
        deleted++;
      }
    }
  } on Object catch (e, s) {
    DetErrorLog.warn('temp_cleanup_io:45', e, s);
    // Best-effort sweep.
  }

  for (final subName in _staleSubdirectories) {
    final subDir = Directory(p.join(tempDir.path, subName));
    if (!await subDir.exists()) continue;
    try {
      await for (final entity in subDir.list(followLinks: false)) {
        if (entity is File) {
          if (await _deleteIfOlder(entity, cutoff)) {
            deleted++;
          }
        } else if (entity is Directory) {
          final stat = await entity.stat();
          if (stat.modified.isBefore(cutoff)) {
            try {
              await entity.delete(recursive: true);
              deleted++;
            } on Object catch (e, s) {
              DetErrorLog.debug('temp_cleanup_io:64', e, s);
            }
          }
        }
      }
    } on Object catch (e, s) {
      DetErrorLog.warn('temp_cleanup_io:68', e, s);
      // Best-effort sweep.
    }
  }

  return deleted;
}

Future<bool> _deleteIfOlder(File file, DateTime cutoff) async {
  try {
    final stat = await file.stat();
    if (!stat.modified.isBefore(cutoff)) return false;
    await file.delete();
    return true;
  } on Object catch (e, s) {
    DetErrorLog.debug('temp_cleanup_io:82', e, s);
    return false;
  }
}
