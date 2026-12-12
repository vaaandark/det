import 'dart:async';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

import 'voice_recorder.dart';

import '../../core/error_log.dart';

VoiceRecorder createVoiceRecorder() => _WebVoiceRecorder();

bool get isVoiceRecorderSupported => true;

class _WebVoiceRecorder implements VoiceRecorder {
  web.MediaStream? _stream;
  web.MediaRecorder? _recorder;
  final List<web.Blob> _chunks = [];
  DateTime? _startedAt;
  Completer<void>? _stopCompleter;
  String _mimeType = 'audio/webm';

  @override
  Future<void> start() async {
    try {
      final constraints = web.MediaStreamConstraints(audio: true.toJS);
      final stream = await web.window.navigator.mediaDevices
          .getUserMedia(constraints)
          .toDart;
      _stream = stream;
      _chunks.clear();

      final recorder = web.MediaRecorder(stream);
      _recorder = recorder;
      if (recorder.mimeType.isNotEmpty) {
        _mimeType = recorder.mimeType.split(';').first;
      }

      recorder.addEventListener(
        'dataavailable',
        ((web.Event event) {
          final blob = (event as web.BlobEvent).data;
          if (blob.size > 0) _chunks.add(blob);
        }).toJS,
      );
      recorder.addEventListener(
        'stop',
        ((web.Event _) {
          final c = _stopCompleter;
          if (c != null && !c.isCompleted) c.complete();
        }).toJS,
      );

      _startedAt = DateTime.now();
      recorder.start();
    } catch (error) {
      _cleanupStream();
      final msg = '$error'.toLowerCase();
      if (msg.contains('notallowed') || msg.contains('permission')) {
        throw const MicPermissionDeniedException();
      }
      throw const VoiceRecorderUnavailableException();
    }
  }

  @override
  Future<RecordedVoice?> stop() async {
    final recorder = _recorder;
    if (recorder == null) return null;
    _stopCompleter = Completer<void>();
    if (recorder.state != 'inactive') {
      recorder.stop();
      await _stopCompleter!.future.timeout(
        const Duration(seconds: 3),
        onTimeout: () {},
      );
    }
    _cleanupStream();
    final started = _startedAt;
    _recorder = null;
    _startedAt = null;
    if (_chunks.isEmpty) return null;

    final blob = web.Blob(_chunks.toJS, web.BlobPropertyBag(type: _mimeType));
    _chunks.clear();
    final buffer = (await blob.arrayBuffer().toDart).toDart;
    final bytes = buffer.asUint8List();
    if (bytes.isEmpty) return null;
    final ext = _mimeType.contains('ogg') ? 'ogg' : 'webm';
    final durationMs = started == null
        ? 1000
        : DateTime.now().difference(started).inMilliseconds.clamp(250, 600000);
    return RecordedVoice(
      bytes: bytes,
      name: 'voice.$ext',
      mimeType: _mimeType,
      durationMs: durationMs,
    );
  }

  @override
  Future<void> cancel() async {
    final recorder = _recorder;
    if (recorder != null && recorder.state != 'inactive') {
      try {
        recorder.stop();
      } on Object catch (e, s) {
        DetErrorLog.warn('voice_recorder_web:104', e, s);
      }
    }
    _recorder = null;
    _startedAt = null;
    _chunks.clear();
    _cleanupStream();
  }

  void _cleanupStream() {
    final stream = _stream;
    _stream = null;
    if (stream == null) return;
    final tracks = stream.getTracks().toDart;
    for (final track in tracks) {
      track.stop();
    }
  }
}
