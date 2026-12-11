import 'dart:js_interop';
import 'dart:typed_data';

import 'package:media_kit/media_kit.dart';
import 'package:matrix/matrix.dart';
import 'package:web/web.dart' as web;

import 'attachments.dart';
import 'media_prepare_common.dart';

/// Wraps raw media [bytes] into a browser Blob URL and revokes it on cleanup.
Future<PreparedMedia> prepareMediaBytes(
  Uint8List bytes, {
  required String name,
  required String mimeType,
}) async {
  final blob = web.Blob([bytes.toJS].toJS, web.BlobPropertyBag(type: mimeType));
  final url = web.URL.createObjectURL(blob);
  return PreparedMedia(Media(url), () async {
    web.URL.revokeObjectURL(url);
  });
}

/// Decrypts the attachment (or uses locally primed bytes for just-sent media)
/// into a Blob and plays it from an object URL.
Future<PreparedMedia> prepareMedia(Event event) async {
  final file = await loadAttachmentBytes(event);
  return prepareMediaBytes(
    file.bytes,
    name: event.body,
    mimeType: file.mimeType,
  );
}
