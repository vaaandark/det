import 'dart:typed_data';

import 'package:det/features/chat/clipboard_paste.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('inferMimeType recognizes common image, media, and document types', () {
    expect(inferMimeType('screenshot.PNG'), 'image/png');
    expect(inferMimeType('photo.jpeg'), 'image/jpeg');
    expect(inferMimeType('clip.mp4'), 'video/mp4');
    expect(inferMimeType('voice.ogg'), 'audio/ogg');
    expect(inferMimeType('report.pdf'), 'application/pdf');
    expect(inferMimeType('archive.zip'), 'application/zip');
    expect(inferMimeType('README'), 'application/octet-stream');
  });

  test('pastedImageFilename formats deterministic timestamp and extension', () {
    final ts = DateTime(2026, 12, 9, 14, 5, 9);
    expect(
      pastedImageFilename('image/png', now: ts),
      'pasted-20261209-140509.png',
    );
    expect(
      pastedImageFilename('image/jpeg', now: ts),
      'pasted-20261209-140509.jpg',
    );
    expect(
      pastedImageFilename('image/webp', now: ts),
      'pasted-20261209-140509.webp',
    );
  });

  test('PastedAttachment distinguishes images from generic files', () {
    final img = PastedAttachment(
      name: 'a.png',
      bytes: Uint8List.fromList([1, 2, 3]),
      mimeType: 'image/png',
    );
    final pdf = PastedAttachment(
      name: 'doc.pdf',
      bytes: Uint8List.fromList([4, 5]),
      mimeType: 'application/pdf',
    );
    expect(img.isImage, isTrue);
    expect(pdf.isImage, isFalse);
  });
}
