import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'share_receiver_stub.dart' if (dart.library.io) 'share_receiver_io.dart';

class SharedAttachment {
  const SharedAttachment({
    required this.name,
    required this.bytes,
    this.mimeType,
  });

  final String name;
  final Uint8List bytes;
  final String? mimeType;
}

class IncomingShare {
  const IncomingShare({
    this.text,
    this.attachments = const [],
    this.targetRoomId,
  });

  final String? text;
  final List<SharedAttachment> attachments;

  /// Non-null when the user selected a specific conversation via Android
  /// Direct Share (`ShortcutManagerCompat.EXTRA_SHORTCUT_ID`).
  final String? targetRoomId;

  bool get isEmpty =>
      (text == null || text!.trim().isEmpty) && attachments.isEmpty;
}

/// Receives external `ACTION_SEND` / `ACTION_SEND_MULTIPLE` shares from Android
/// and delivers them to the active room list UI.
class ShareReceiver extends ChangeNotifier {
  ShareReceiver._();

  static final ShareReceiver instance = ShareReceiver._();

  static const MethodChannel _channel = MethodChannel(
    'top.vaaandark.det/share_receiver',
  );

  bool _initialized = false;
  IncomingShare? _pending;

  IncomingShare? get pending => _pending;

  void ensureInitialized() {
    if (_initialized) return;
    _initialized = true;
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onShare') {
        await _ingestRaw(call.arguments);
      }
    });
    _channel
        .invokeMethod<Object?>('takePendingShare')
        .then(_ingestRaw)
        .catchError((_) {});
  }

  IncomingShare? takePending() {
    final current = _pending;
    _pending = null;
    return current;
  }

  Future<void> _ingestRaw(Object? raw) async {
    if (raw is! Map) return;
    final text = (raw['text'] as String?)?.trim();
    final rawFiles = raw['files'];
    final attachments = <SharedAttachment>[];
    if (rawFiles is List) {
      for (final item in rawFiles) {
        if (item is! Map) continue;
        final path = item['path'] as String?;
        final name = (item['name'] as String?)?.trim();
        final mimeType = item['mimeType'] as String?;
        if (path == null || path.isEmpty) continue;
        final bytes = await readAndDeleteSharedTempFile(path);
        if (bytes == null || bytes.isEmpty) continue;
        attachments.add(
          SharedAttachment(
            name: (name != null && name.isNotEmpty) ? name : 'shared_file',
            bytes: bytes,
            mimeType: mimeType,
          ),
        );
      }
    }
    final rawTarget = (raw['targetRoomId'] as String?)?.trim();
    final share = IncomingShare(
      text: (text != null && text.isNotEmpty) ? text : null,
      attachments: attachments,
      targetRoomId: (rawTarget != null && rawTarget.isNotEmpty)
          ? rawTarget
          : null,
    );
    if (share.isEmpty) return;
    _pending = share;
    notifyListeners();
  }

  @visibleForTesting
  void injectForTest(IncomingShare share) {
    _pending = share;
    notifyListeners();
  }

  @visibleForTesting
  void resetForTest() {
    _pending = null;
  }
}
