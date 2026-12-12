import 'dart:typed_data';
import 'dart:ui' show Offset;

import 'package:matrix/matrix.dart';

import '../../core/message_outbox.dart';
import 'attachments.dart';
import 'voice_recorder_web.dart'
    if (dart.library.io) 'voice_recorder_io.dart'
    as impl;

/// Drag gesture intent while holding the mobile voice-record button.
enum VoiceDragIntent { none, cancel, lock }

/// Classifies a pointer offset delta relative to where a voice hold began:
/// sliding left (`dx <= -80`) cancels, sliding up (`dy <= -60`) locks hands-free.
VoiceDragIntent classifyVoiceDrag(Offset delta) {
  if (delta.dx <= -80) return VoiceDragIntent.cancel;
  if (delta.dy <= -60) return VoiceDragIntent.lock;
  return VoiceDragIntent.none;
}

/// Exception thrown when microphone permission was denied.
class MicPermissionDeniedException implements Exception {
  const MicPermissionDeniedException();
}

/// Exception thrown when no audio capture backend is available on this device.
class VoiceRecorderUnavailableException implements Exception {
  const VoiceRecorderUnavailableException();
}

/// Captured voice note ready to upload as a Matrix MSC3245 voice message.
class RecordedVoice {
  const RecordedVoice({
    required this.bytes,
    required this.name,
    required this.mimeType,
    required this.durationMs,
    this.waveform = const [],
  });

  final Uint8List bytes;
  final String name;
  final String mimeType;
  final int durationMs;
  final List<int> waveform;
}

/// Cross-platform voice message recorder (Android native `MediaRecorder`,
/// Web `MediaRecorder` API, and Linux system audio capture).
abstract class VoiceRecorder {
  factory VoiceRecorder() => impl.createVoiceRecorder();

  static bool get isSupported => impl.isVoiceRecorderSupported;

  Future<void> start();
  Future<RecordedVoice?> stop();
  Future<void> cancel();
}

/// Sends a recorded voice message to [room] using standard Matrix MSC3245 /
/// MSC1767 metadata so it renders as a native voice note in det, Cinny, and
/// Element.
Future<void> sendVoiceMessage(Room room, RecordedVoice voice) async {
  final file = MatrixAudioFile(
    bytes: voice.bytes,
    name: voice.name,
    mimeType: voice.mimeType,
    duration: voice.durationMs,
  );
  final fp = MessageOutbox.fingerprintFor('file', [
    file.name,
    '${file.bytes.length}',
    file.mimeType,
  ]);
  final txid = await MessageOutbox.instance.acquireTxid(
    roomId: room.id,
    fingerprint: fp,
  );
  primeAttachmentCache(txid, file);
  final eventId = await MessageOutbox.instance.sendFile(
    room,
    file,
    txid: txid,
    extraContent: {
      'org.matrix.msc3245.voice': <String, Object?>{},
      'org.matrix.msc1767.audio': {
        'duration': voice.durationMs,
        if (voice.waveform.isNotEmpty) 'waveform': voice.waveform,
      },
    },
  );
  if (eventId != null) {
    primeAttachmentCache(eventId, file);
  }
}
