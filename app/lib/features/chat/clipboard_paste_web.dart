import 'dart:js_interop';

import 'package:web/web.dart' as web;

import 'clipboard_paste.dart';

import '../../core/error_log.dart';

Future<List<PastedAttachment>> readClipboardAttachments() async => const [];

void Function() listenWebPaste(
  void Function(List<PastedAttachment> attachments) onPaste,
) {
  final listener = ((web.Event event) {
    final clipboard = (event as web.ClipboardEvent).clipboardData;
    if (clipboard == null) return;

    final files = <web.File>[];
    final items = clipboard.items;
    for (var i = 0; i < items.length; i++) {
      final item = items[i];
      if (item.kind == 'file') {
        final file = item.getAsFile();
        if (file != null) files.add(file);
      }
    }
    if (files.isEmpty) {
      final fileList = clipboard.files;
      for (var i = 0; i < fileList.length; i++) {
        final file = fileList.item(i);
        if (file != null) files.add(file);
      }
    }
    if (files.isEmpty) return;

    event.preventDefault();
    _readWebFiles(files).then((attachments) {
      if (attachments.isNotEmpty) onPaste(attachments);
    });
  }).toJS;

  final dragOverListener = ((web.Event event) {
    final dt = (event as web.DragEvent).dataTransfer;
    if (dt == null) return;
    if (dt.types.toDart.any((t) => t.toDart == 'Files')) {
      event.preventDefault();
    }
  }).toJS;

  final dropListener = ((web.Event event) {
    final dt = (event as web.DragEvent).dataTransfer;
    if (dt == null) return;
    final files = <web.File>[];
    final fileList = dt.files;
    for (var i = 0; i < fileList.length; i++) {
      final file = fileList.item(i);
      if (file != null) files.add(file);
    }
    if (files.isEmpty) return;
    event.preventDefault();
    _readWebFiles(files).then((attachments) {
      if (attachments.isNotEmpty) onPaste(attachments);
    });
  }).toJS;

  web.window.addEventListener('paste', listener);
  web.window.addEventListener('dragover', dragOverListener);
  web.window.addEventListener('drop', dropListener);
  return () {
    web.window.removeEventListener('paste', listener);
    web.window.removeEventListener('dragover', dragOverListener);
    web.window.removeEventListener('drop', dropListener);
  };
}

Future<List<PastedAttachment>> _readWebFiles(List<web.File> files) async {
  final result = <PastedAttachment>[];
  for (final file in files) {
    try {
      final buffer = (await file.arrayBuffer().toDart).toDart;
      final bytes = buffer.asUint8List();
      if (bytes.isEmpty) continue;
      final mime = file.type.isNotEmpty ? file.type : inferMimeType(file.name);
      final name = file.name.trim().isNotEmpty
          ? file.name.trim()
          : pastedImageFilename(mime);
      result.add(PastedAttachment(name: name, bytes: bytes, mimeType: mime));
    } on Object catch (e, s) {
      DetErrorLog.warn('clipboard_paste_web:86', e, s);
      // Skip unreadable entries.
    }
  }
  return result;
}
