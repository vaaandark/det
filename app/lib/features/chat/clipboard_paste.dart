import 'dart:typed_data';
import 'dart:ui' as ui;

import 'clipboard_paste_stub.dart'
    if (dart.library.io) 'clipboard_paste_io.dart'
    if (dart.library.js_interop) 'clipboard_paste_web.dart'
    as impl;

import '../../core/error_log.dart';

/// A single image or file read from the system clipboard.
class PastedAttachment {
  const PastedAttachment({
    required this.name,
    required this.bytes,
    required this.mimeType,
  });

  final String name;
  final Uint8List bytes;
  final String mimeType;

  bool get isImage => mimeType.startsWith('image/');
}

/// Reads images or files from the native desktop clipboard (Linux / Windows).
/// Returns an empty list if the clipboard only contains text or is unsupported.
Future<List<PastedAttachment>> readClipboardAttachments() =>
    impl.readClipboardAttachments();

/// Attaches a DOM `paste` listener on Web to capture pasted images and files.
/// Returns a disposer callback; no-op on non-Web platforms.
void Function() listenWebPaste(
  void Function(List<PastedAttachment> attachments) onPaste,
) => impl.listenWebPaste(onPaste);

/// Generates a clean filename for an unnamed clipboard image.
String pastedImageFilename(String mimeType, {DateTime? now}) {
  final ts = (now ?? DateTime.now()).toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  final stamp =
      '${ts.year}${two(ts.month)}${two(ts.day)}-${two(ts.hour)}${two(ts.minute)}${two(ts.second)}';
  final ext = switch (mimeType.toLowerCase()) {
    'image/jpeg' || 'image/jpg' => 'jpg',
    'image/gif' => 'gif',
    'image/webp' => 'webp',
    _ => 'png',
  };
  return 'pasted-$stamp.$ext';
}

/// Converts BMP bytes (such as Windows CF_DIB screenshots) to PNG via Flutter's
/// image codec so every Matrix client renders the image cleanly.
Future<({Uint8List bytes, String mimeType})> normalizeClipboardImage(
  Uint8List bytes,
  String mimeType,
) async {
  if (mimeType.toLowerCase() != 'image/bmp') {
    return (bytes: bytes, mimeType: mimeType);
  }
  try {
    final codec = await ui.instantiateImageCodec(bytes);
    final frame = await codec.getNextFrame();
    final encoded = await frame.image.toByteData(
      format: ui.ImageByteFormat.png,
    );
    frame.image.dispose();
    codec.dispose();
    if (encoded != null) {
      return (
        bytes: encoded.buffer.asUint8List(
          encoded.offsetInBytes,
          encoded.lengthInBytes,
        ),
        mimeType: 'image/png',
      );
    }
  } on Object catch (e, s) {
    DetErrorLog.warn('clipboard_paste:76', e, s);
    // Fall back to the original bytes if decoding fails.
  }
  return (bytes: bytes, mimeType: mimeType);
}

/// Infers a MIME type from a filename extension for clipboard-copied files.
String inferMimeType(String filename) {
  final dot = filename.lastIndexOf('.');
  if (dot < 0 || dot == filename.length - 1) {
    return 'application/octet-stream';
  }
  return switch (filename.substring(dot + 1).toLowerCase()) {
    'png' => 'image/png',
    'jpg' || 'jpeg' => 'image/jpeg',
    'gif' => 'image/gif',
    'webp' => 'image/webp',
    'bmp' => 'image/bmp',
    'svg' => 'image/svg+xml',
    'mp4' || 'm4v' => 'video/mp4',
    'webm' => 'video/webm',
    'mov' => 'video/quicktime',
    'mkv' => 'video/x-matroska',
    'mp3' => 'audio/mpeg',
    'ogg' || 'oga' || 'opus' => 'audio/ogg',
    'wav' => 'audio/wav',
    'flac' => 'audio/flac',
    'm4a' => 'audio/mp4',
    'pdf' => 'application/pdf',
    'txt' || 'log' => 'text/plain',
    'md' || 'markdown' => 'text/markdown',
    'json' => 'application/json',
    'csv' => 'text/csv',
    'zip' => 'application/zip',
    'gz' || 'tgz' => 'application/gzip',
    'tar' => 'application/x-tar',
    '7z' => 'application/x-7z-compressed',
    _ => 'application/octet-stream',
  };
}
