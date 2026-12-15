import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Result returned from the native FOSS ZXing camera QR scanner on Android.
class QrScanResult {
  const QrScanResult({this.text, this.rawBytes});

  final String? text;
  final Uint8List? rawBytes;

  bool get hasBinaryPayload => rawBytes != null && rawBytes!.isNotEmpty;
}

/// Parses a `matrix.to` or `matrix:` QR link into a clean Matrix identifier
/// (`@user:domain`, `#room:domain`, or `!room:domain`), returning `null` if
/// unrecognized.
String? parseMatrixToQrTarget(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return null;
  if (trimmed.startsWith('@') ||
      trimmed.startsWith('#') ||
      trimmed.startsWith('!')) {
    return trimmed;
  }
  final uri = Uri.tryParse(trimmed);
  if (uri == null) return null;
  if (uri.host.toLowerCase() == 'matrix.to' && uri.fragment.isNotEmpty) {
    String frag;
    try {
      frag = Uri.decodeComponent(uri.fragment);
    } on ArgumentError {
      return null;
    } on FormatException {
      return null;
    }
    final stripped = frag.startsWith('/') ? frag.substring(1) : frag;
    final clean = stripped.split('?').first.trim();
    if (clean.startsWith('@') ||
        clean.startsWith('#') ||
        clean.startsWith('!')) {
      return clean;
    }
  }
  return null;
}

/// Thin bridge to Android's native ZXing camera QR scanner.
abstract final class QrScanner {
  static const MethodChannel _channel = MethodChannel(
    'top.vaaandark.det/qr_scanner',
  );

  static bool get isSupported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static Future<QrScanResult?> scan() async {
    if (!isSupported) return null;
    final raw = await _channel.invokeMethod<Object?>('scan');
    if (raw is! Map) return null;
    final rawText = raw['text'];
    final rawBytes = raw['rawBytes'];
    final text = rawText is String ? rawText : null;
    final bytes = rawBytes is Uint8List ? rawBytes : null;
    if ((text == null || text.isEmpty) && (bytes == null || bytes.isEmpty)) {
      return null;
    }
    return QrScanResult(text: text, rawBytes: bytes);
  }
}
