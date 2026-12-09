import 'dart:js_interop';

import 'package:media_kit/media_kit.dart';
import 'package:matrix/matrix.dart';
import 'package:web/web.dart' as web;

import 'attachments.dart';
import 'media_prepare_common.dart';

/// Decrypts the attachment (or uses locally primed bytes for just-sent media)
/// into a Blob and plays it from an object URL.
Future<PreparedMedia> prepareMedia(Event event) async {
  final file = await loadAttachmentBytes(event);
  final blob = web.Blob(
    [file.bytes.toJS].toJS,
    web.BlobPropertyBag(type: file.mimeType),
  );
  final url = web.URL.createObjectURL(blob);
  return PreparedMedia(Media(url), () async {
    web.URL.revokeObjectURL(url);
  });
}
