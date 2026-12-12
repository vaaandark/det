import 'dart:io';
import 'dart:typed_data';

import 'package:media_kit/media_kit.dart';
import 'package:matrix/matrix.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'attachments.dart';
import 'media_prepare_common.dart';

import '../../core/error_log.dart';

/// Writes raw media [bytes] to a sanitized temporary file safe on Windows,
/// Linux, and Android and returns a [PreparedMedia] that deletes it on cleanup.
Future<PreparedMedia> prepareMediaBytes(
  Uint8List bytes, {
  required String name,
  required String mimeType,
}) async {
  final directory = await getTemporaryDirectory();
  final mediaDirectory = Directory(p.join(directory.path, 'det_media'));
  await mediaDirectory.create(recursive: true);

  final safeName = name.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_').trim();
  final stamp = DateTime.now().microsecondsSinceEpoch;
  final path = p.join(
    mediaDirectory.path,
    '${stamp}_${safeName.isEmpty ? 'media' : safeName}',
  );
  await File(path).writeAsBytes(bytes, flush: true);

  return PreparedMedia(Media(path), () async {
    try {
      await File(path).delete();
    } on Object catch (e, s) {
      DetErrorLog.debug('media_prepare_io:34', e, s);
      // The cache cleanup is best effort.
    }
  });
}

/// Downloads (and decrypts) the attachment (or reads locally primed bytes for
/// just-sent media), then plays it from a sanitized temp file safe on Windows,
/// Linux, and Android.
Future<PreparedMedia> prepareMedia(Event event) async {
  final file = await loadAttachmentBytes(event);
  final safeId = event.eventId.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
  final safeName = event.body
      .replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_')
      .trim();
  return prepareMediaBytes(
    file.bytes,
    name: '${safeId}_${safeName.isEmpty ? 'media' : safeName}',
    mimeType: file.mimeType,
  );
}
