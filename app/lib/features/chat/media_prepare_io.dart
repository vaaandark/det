import 'dart:io';

import 'package:media_kit/media_kit.dart';
import 'package:matrix/matrix.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'attachments.dart';
import 'media_prepare_common.dart';

/// Downloads (and decrypts) the attachment (or reads locally primed bytes for
/// just-sent media), then plays it from a sanitized temp file safe on Windows,
/// Linux, and Android.
Future<PreparedMedia> prepareMedia(Event event) async {
  final file = await loadAttachmentBytes(event);
  final directory = await getTemporaryDirectory();
  final mediaDirectory = Directory(p.join(directory.path, 'det_media'));
  await mediaDirectory.create(recursive: true);

  final safeId = event.eventId.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
  final safeName = event.body
      .replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_')
      .trim();
  final path = p.join(
    mediaDirectory.path,
    '${safeId}_${safeName.isEmpty ? 'media' : safeName}',
  );
  await File(path).writeAsBytes(file.bytes, flush: true);

  return PreparedMedia(Media(path), () async {
    try {
      await File(path).delete();
    } catch (_) {
      // The cache cleanup is best effort.
    }
  });
}
