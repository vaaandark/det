import 'dart:io';

import 'package:media_kit/media_kit.dart';
import 'package:matrix/matrix.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'media_prepare_common.dart';

/// Downloads (and decrypts) the attachment, then plays it from a temp file.
Future<PreparedMedia> prepareMedia(Event event) async {
  final file = await event.downloadAndDecryptAttachment();
  final directory = await getTemporaryDirectory();
  final mediaDirectory = Directory(p.join(directory.path, 'det_media'));
  await mediaDirectory.create(recursive: true);

  final safeName = event.body.replaceAll(RegExp(r'[^\w.\-]'), '_').trim();
  final path = p.join(
    mediaDirectory.path,
    '${event.eventId}_${safeName.isEmpty ? 'media' : safeName}',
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
