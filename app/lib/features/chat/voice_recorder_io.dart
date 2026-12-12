import 'dart:io';

import 'package:flutter/services.dart';

import 'voice_recorder.dart';

import '../../core/error_log.dart';

const _channel = MethodChannel('top.vaaandark.det/voice_recorder');

VoiceRecorder createVoiceRecorder() => _IoVoiceRecorder();

bool get isVoiceRecorderSupported => Platform.isAndroid || Platform.isLinux;

class _IoVoiceRecorder implements VoiceRecorder {
  Process? _linuxProc;
  File? _linuxFile;
  DateTime? _startedAt;
  String _linuxMime = 'audio/ogg';
  String _linuxName = 'voice.ogg';

  @override
  Future<void> start() async {
    if (Platform.isAndroid) {
      try {
        await _channel.invokeMethod<dynamic>('start');
        return;
      } on PlatformException catch (error) {
        if (error.code == 'PERMISSION_DENIED') {
          throw const MicPermissionDeniedException();
        }
        rethrow;
      } on MissingPluginException {
        throw const VoiceRecorderUnavailableException();
      }
    }

    if (Platform.isLinux) {
      await _startLinux();
      return;
    }

    throw const VoiceRecorderUnavailableException();
  }

  Future<void> _startLinux() async {
    final stamp = DateTime.now().millisecondsSinceEpoch;
    final dir = Directory.systemTemp;

    if (await _hasCmd('parecord')) {
      final file = File('${dir.path}/det_voice_$stamp.ogg');
      _linuxFile = file;
      _linuxMime = 'audio/ogg';
      _linuxName = 'voice.ogg';
      _linuxProc = await Process.start('parecord', [
        '--file-format=ogg',
        file.path,
      ]);
      _startedAt = DateTime.now();
      return;
    }

    if (await _hasCmd('arecord')) {
      final file = File('${dir.path}/det_voice_$stamp.wav');
      _linuxFile = file;
      _linuxMime = 'audio/wav';
      _linuxName = 'voice.wav';
      _linuxProc = await Process.start('arecord', [
        '-f',
        'cd',
        '-t',
        'wav',
        '-q',
        file.path,
      ]);
      _startedAt = DateTime.now();
      return;
    }

    throw const VoiceRecorderUnavailableException();
  }

  Future<bool> _hasCmd(String cmd) async {
    try {
      final res = await Process.run('which', [cmd]);
      return res.exitCode == 0;
    } on Object catch (e, s) {
      DetErrorLog.warn('voice_recorder_io:85', e, s);
      return false;
    }
  }

  @override
  Future<RecordedVoice?> stop() async {
    if (Platform.isAndroid) {
      final raw = await _channel.invokeMapMethod<String, dynamic>('stop');
      if (raw == null) return null;
      final path = raw['path'] as String?;
      if (path == null || path.isEmpty) return null;
      final file = File(path);
      try {
        if (!await file.exists()) return null;
        final bytes = await file.readAsBytes();
        if (bytes.isEmpty) return null;
        final rawWave = raw['waveform'];
        final waveform = rawWave is List
            ? rawWave.whereType<num>().map((n) => n.toInt()).toList()
            : const <int>[];
        return RecordedVoice(
          bytes: bytes,
          name: (raw['name'] as String?) ?? 'voice.m4a',
          mimeType: (raw['mimeType'] as String?) ?? 'audio/mp4',
          durationMs: (raw['durationMs'] as num?)?.toInt() ?? 1000,
          waveform: waveform,
        );
      } finally {
        file.delete().catchError((_) => file);
      }
    }

    final proc = _linuxProc;
    final file = _linuxFile;
    final started = _startedAt;
    _linuxProc = null;
    _linuxFile = null;
    _startedAt = null;
    if (proc == null || file == null) return null;

    proc.kill(ProcessSignal.sigint);
    await proc.exitCode.timeout(
      const Duration(seconds: 2),
      onTimeout: () {
        proc.kill(ProcessSignal.sigkill);
        return -1;
      },
    );
    try {
      if (!await file.exists()) return null;
      final bytes = await file.readAsBytes();
      if (bytes.isEmpty) return null;
      final durationMs = started == null
          ? 1000
          : DateTime.now()
                .difference(started)
                .inMilliseconds
                .clamp(250, 600000);
      return RecordedVoice(
        bytes: bytes,
        name: _linuxName,
        mimeType: _linuxMime,
        durationMs: durationMs,
      );
    } finally {
      file.delete().catchError((_) => file);
    }
  }

  @override
  Future<void> cancel() async {
    if (Platform.isAndroid) {
      try {
        await _channel.invokeMethod<dynamic>('cancel');
      } on Object catch (e, s) {
        DetErrorLog.debug('voice_recorder_io:160', e, s);
      }
      return;
    }
    final proc = _linuxProc;
    final file = _linuxFile;
    _linuxProc = null;
    _linuxFile = null;
    _startedAt = null;
    if (proc != null) {
      proc.kill(ProcessSignal.sigkill);
    }
    if (file != null) {
      file.delete().catchError((_) => file);
    }
  }
}
