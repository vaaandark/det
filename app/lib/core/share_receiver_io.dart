import 'dart:io';
import 'dart:typed_data';

import 'error_log.dart';

Future<Uint8List?> readAndDeleteSharedTempFile(String path) async {
  final file = File(path);
  try {
    if (!await file.exists()) return null;
    final bytes = await file.readAsBytes();
    try {
      await file.delete();
    } on Object catch (e, s) {
      DetErrorLog.debug('share_receiver_io:11', e, s);
    }
    return bytes;
  } on Object catch (e, s) {
    DetErrorLog.debug('share_receiver_io:13', e, s);
    return null;
  }
}
