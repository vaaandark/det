import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import 'clipboard_paste.dart';

import '../../core/error_log.dart';

const MethodChannel _channel = MethodChannel('top.vaaandark.det/clipboard');

// Ignore single clipboard files larger than 100 MB to avoid locking up the UI.
const int _maxClipboardBytes = 100 * 1024 * 1024;

Future<List<PastedAttachment>> readClipboardAttachments() async {
  if (!Platform.isLinux && !Platform.isWindows) return const [];
  try {
    final raw = await _channel.invokeMapMethod<String, dynamic>(
      'readAttachments',
    );
    if (raw == null || raw.isEmpty) return const [];

    final filePaths = raw['files'];
    if (filePaths is List && filePaths.isNotEmpty) {
      final result = <PastedAttachment>[];
      for (final item in filePaths) {
        if (item is! String || item.isEmpty) continue;
        final file = File(item);
        if (!await file.exists()) continue;
        final stat = await file.stat();
        if (stat.type != FileSystemEntityType.file) continue;
        if (stat.size <= 0 || stat.size > _maxClipboardBytes) continue;
        final bytes = await file.readAsBytes();
        final name = p.basename(item);
        result.add(
          PastedAttachment(
            name: name,
            bytes: bytes,
            mimeType: inferMimeType(name),
          ),
        );
      }
      if (result.isNotEmpty) return result;
    }

    final image = raw['image'];
    if (image is Uint8List && image.isNotEmpty) {
      final rawMime = raw['mimeType'] is String
          ? raw['mimeType'] as String
          : 'image/png';
      final normalized = await normalizeClipboardImage(image, rawMime);
      return [
        PastedAttachment(
          name: pastedImageFilename(normalized.mimeType),
          bytes: normalized.bytes,
          mimeType: normalized.mimeType,
        ),
      ];
    }
  } on MissingPluginException {
    // Platform runner does not expose the clipboard channel (e.g. unit tests).
  } on PlatformException {
    // Clipboard unavailable; caller falls back to standard text paste.
  } on Object catch (e, s) {
    DetErrorLog.warn('clipboard_paste_io:62', e, s);
    // Best effort: never block normal text pasting.
  }
  return const [];
}

final List<void Function(List<PastedAttachment> attachments)> _dropListeners =
    [];
bool _dropHandlerRegistered = false;

Future<List<PastedAttachment>> _readFilePaths(List<dynamic> filePaths) async {
  final result = <PastedAttachment>[];
  for (final item in filePaths) {
    if (item is! String || item.isEmpty) continue;
    final file = File(item);
    if (!await file.exists()) continue;
    final stat = await file.stat();
    if (stat.type != FileSystemEntityType.file) continue;
    if (stat.size <= 0 || stat.size > _maxClipboardBytes) continue;
    final bytes = await file.readAsBytes();
    final name = p.basename(item);
    result.add(
      PastedAttachment(name: name, bytes: bytes, mimeType: inferMimeType(name)),
    );
  }
  return result;
}

void _ensureDropHandler() {
  if (_dropHandlerRegistered) return;
  _dropHandlerRegistered = true;
  _channel.setMethodCallHandler((call) async {
    if (call.method != 'onDropFiles') return;
    final args = call.arguments;
    if (args is! List || args.isEmpty || _dropListeners.isEmpty) return;
    final attachments = await _readFilePaths(args);
    if (attachments.isEmpty || _dropListeners.isEmpty) return;
    // Deliver to the most recently mounted active chat view.
    _dropListeners.last(attachments);
  });
}

void Function() listenWebPaste(
  void Function(List<PastedAttachment> attachments) onPaste,
) {
  if (!Platform.isLinux && !Platform.isWindows) return () {};
  _ensureDropHandler();
  _dropListeners.add(onPaste);
  return () => _dropListeners.remove(onPaste);
}
