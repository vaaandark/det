import 'dart:async';

import 'package:flutter/foundation.dart'
    show
        ChangeNotifier,
        TargetPlatform,
        defaultTargetPlatform,
        kIsWeb,
        visibleForTesting;
import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' as webrtc;
import 'package:matrix/matrix.dart';
import 'package:webrtc_interface/webrtc_interface.dart' as webrtc_if;

import 'notifications.dart';

/// Thrown when the user declines microphone or camera permissions for a call.
class CallPermissionDeniedException implements Exception {
  const CallPermissionDeniedException();

  @override
  String toString() => 'CallPermissionDeniedException';
}

/// Thrown when starting a call while another native call is already active.
class CallAlreadyActiveException implements Exception {
  const CallAlreadyActiveException();

  @override
  String toString() => 'CallAlreadyActiveException';
}

/// Manages Matrix native WebRTC calls ([VoIP] / [CallSession]) across the app.
class DetVoip extends ChangeNotifier {
  DetVoip._();

  static final DetVoip instance = DetVoip._();

  static const MethodChannel _permChannel = MethodChannel(
    'top.vaaandark.det/call_permissions',
  );

  static const List<Map<String, dynamic>> _fallbackStunServers = [
    {
      'urls': ['stun:stun.l.google.com:19302', 'stun:stun.cloudflare.com:3478'],
    },
  ];

  Client? _client;
  VoIP? _voip;
  CallSession? _activeCall;
  DateTime? _connectedAt;
  bool _speakerOn = false;
  bool _callUiOpen = false;
  StreamSubscription<CallState>? _stateSub;

  /// Invoked when an incoming (or newly started) call should present [CallPage].
  void Function(CallSession session)? onOpenCall;

  CallSession? get activeCall {
    final call = _activeCall;
    if (call != null && call.callHasEnded) {
      return null;
    }
    return call;
  }

  bool get hasActiveCall => activeCall != null;
  DateTime? get connectedAt => _connectedAt;
  bool get speakerOn => _speakerOn;
  bool get isCallUiOpen => _callUiOpen;

  void setCallUiOpen(bool open) {
    if (_callUiOpen == open) return;
    _callUiOpen = open;
    if (open) {
      unawaited(DetNotifications.cancelIncomingCall());
    }
    notifyListeners();
  }

  /// Attaches Matrix VoIP signaling to [client]. Safe to call repeatedly or
  /// with `null` on logout / account switch.
  void attachClient(Client? client) {
    if (_client == client) return;
    _clearActiveCall(notify: false);
    _voip = null;
    _client = client;
    if (client != null) {
      _voip = VoIP(client, _DetWebRTCDelegate(this));
    }
    notifyListeners();
  }

  /// Requests Android runtime mic (and optionally camera) permissions before
  /// calling `getUserMedia`. Returns `true` on desktop/web or if granted.
  static Future<bool> requestCallPermissions({required bool video}) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      return true;
    }
    try {
      final granted = await _permChannel.invokeMethod<bool>('request', {
        'video': video,
      });
      return granted ?? false;
    } on MissingPluginException {
      return true;
    } on PlatformException {
      return false;
    }
  }

  /// Starts playing the native Android system ringtone for an incoming call.
  static Future<void> startRingtone() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    try {
      await _permChannel.invokeMethod<bool>('startRingtone');
    } catch (_) {}
  }

  /// Stops any active native incoming call ringtone.
  static Future<void> stopRingtone() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    try {
      await _permChannel.invokeMethod<bool>('stopRingtone');
    } catch (_) {}
  }

  /// Starts an outgoing native Matrix WebRTC voice or video call in [room].
  Future<CallSession> startCall(Room room, {required bool video}) async {
    attachClient(room.client);
    final voip = _voip;
    if (voip == null) {
      throw StateError('VoIP is not attached to a Matrix client');
    }
    if (hasActiveCall) {
      throw const CallAlreadyActiveException();
    }

    final permitted = await requestCallPermissions(video: video);
    if (!permitted) {
      throw const CallPermissionDeniedException();
    }

    final targetUserId = resolveTargetUserId(room);
    _speakerOn = video;
    final session = await voip.inviteToCall(
      room,
      video ? CallType.kVideo : CallType.kVoice,
      userId: targetUserId,
    );
    return session;
  }

  /// Resolves the remote peer [UserId] for 1:1 / two-member rooms so our own
  /// other devices do not ring on outgoing calls.
  @visibleForTesting
  static UserId? resolveTargetUserId(Room room) {
    final dm = room.directChatMatrixID;
    if (dm != null && dm.isNotEmpty) return dm;
    final ownId = room.client.userID;
    final others = room
        .getParticipants()
        .where((u) => u.membership == Membership.join && u.id != ownId)
        .toList();
    if (others.length == 1) {
      return others.first.id;
    }
    return null;
  }

  /// Accepts an active incoming call.
  Future<void> acceptActiveCall() async {
    final call = activeCall;
    if (call == null) return;
    final permitted = await requestCallPermissions(
      video: call.type == CallType.kVideo,
    );
    if (!permitted) {
      throw const CallPermissionDeniedException();
    }
    unawaited(DetNotifications.cancelIncomingCall());
    unawaited(stopRingtone());
    await call.answer();
    notifyListeners();
  }

  /// Ends or rejects the active call cleanly.
  Future<void> hangupOrRejectActive() async {
    unawaited(stopRingtone());
    final call = _activeCall;
    if (call == null) return;
    try {
      if (!call.isOutgoing &&
          (call.state == CallState.kRinging ||
              call.state == CallState.kFledgling)) {
        await call.reject();
      } else if (!call.callHasEnded) {
        await call.hangup(reason: CallErrorCode.userHangup);
      }
    } finally {
      if (_activeCall == call && call.callHasEnded) {
        _clearActiveCall(notify: true);
      }
    }
  }

  Future<void> setSpeakerphoneOn(bool enabled) async {
    _speakerOn = enabled;
    notifyListeners();
    if (kIsWeb) return;
    if (defaultTargetPlatform != TargetPlatform.android &&
        defaultTargetPlatform != TargetPlatform.iOS) {
      return;
    }
    try {
      await webrtc.Helper.setSpeakerphoneOn(enabled);
    } catch (_) {
      // Ignore on unsupported audio routes.
    }
  }

  Future<bool> switchCamera() async {
    final stream = activeCall?.localUserMediaStream?.stream;
    final tracks = stream?.getVideoTracks();
    if (tracks == null || tracks.isEmpty) return false;
    try {
      return await webrtc.Helper.switchCamera(tracks.first);
    } catch (_) {
      return false;
    }
  }

  /// Merges Matrix homeserver TURN/STUN servers with public STUN fallbacks so
  /// direct P2P WebRTC works even on homeservers without a TURN service.
  @visibleForTesting
  static Map<String, dynamic> mergeIceConfiguration(
    Map<String, dynamic> configuration,
  ) {
    final merged = Map<String, dynamic>.from(configuration);
    final rawServers = configuration['iceServers'];
    final servers = <Map<String, dynamic>>[];
    if (rawServers is List) {
      for (final entry in rawServers) {
        if (entry is Map) {
          servers.add(Map<String, dynamic>.from(entry));
        }
      }
    }
    final hasStun = servers.any((entry) {
      final urls = entry['urls'];
      if (urls is String) return urls.startsWith('stun:');
      if (urls is List) {
        return urls.any((u) => u is String && u.startsWith('stun:'));
      }
      return false;
    });
    if (!hasStun) {
      servers.addAll(_fallbackStunServers);
    }
    merged['iceServers'] = servers;
    return merged;
  }

  /// Formats a live call duration as `MM:SS` or `HH:MM:SS`.
  static String formatDuration(Duration duration) {
    final totalSec = duration.inSeconds < 0 ? 0 : duration.inSeconds;
    final hours = totalSec ~/ 3600;
    final minutes = (totalSec % 3600) ~/ 60;
    final seconds = totalSec % 60;
    final mm = minutes.toString().padLeft(2, '0');
    final ss = seconds.toString().padLeft(2, '0');
    if (hours > 0) {
      return '${hours.toString().padLeft(2, '0')}:$mm:$ss';
    }
    return '$mm:$ss';
  }

  void _trackCall(CallSession session) {
    _stateSub?.cancel();
    _activeCall = session;
    _connectedAt = null;
    _speakerOn = session.type == CallType.kVideo;
    _stateSub = session.onCallStateChanged.stream.listen((state) {
      if (_activeCall != session) return;
      if (state == CallState.kConnected && _connectedAt == null) {
        _connectedAt = DateTime.now();
      } else if (state == CallState.kEnded) {
        _clearActiveCall(notify: true);
        return;
      }
      notifyListeners();
    });
    notifyListeners();
  }

  void _onNewCall(CallSession session) {
    if (_activeCall != session) {
      _trackCall(session);
    }
    if (!session.isOutgoing && !kIsWeb) {
      HapticFeedback.mediumImpact();
      unawaited(startRingtone());
    }
    if (!session.isOutgoing && !DetNotifications.appInForeground.value) {
      final caller = session.room.getLocalizedDisplayname();
      unawaited(
        DetNotifications.showIncomingCall(
          callerName: caller,
          isVideo: session.type == CallType.kVideo,
        ),
      );
    }
    notifyListeners();
    if (!_callUiOpen) {
      onOpenCall?.call(session);
    }
  }

  void _onCallEnded(CallSession session) {
    if (_activeCall == session) {
      _clearActiveCall(notify: true);
    }
  }

  void _clearActiveCall({required bool notify}) {
    _stateSub?.cancel();
    _stateSub = null;
    _activeCall = null;
    _connectedAt = null;
    _speakerOn = false;
    unawaited(DetNotifications.cancelIncomingCall());
    unawaited(stopRingtone());
    if (notify) {
      notifyListeners();
    }
  }
}

class _DetWebRTCDelegate implements WebRTCDelegate {
  _DetWebRTCDelegate(this.manager);

  final DetVoip manager;
  final _SafeMediaDevices _mediaDevices = _SafeMediaDevices();

  @override
  webrtc_if.MediaDevices get mediaDevices => _mediaDevices;

  @override
  Future<webrtc.RTCPeerConnection> createPeerConnection(
    Map<String, dynamic> configuration, [
    Map<String, dynamic> constraints = const {},
  ]) {
    final merged = DetVoip.mergeIceConfiguration(configuration);
    return webrtc.createPeerConnection(merged, constraints);
  }

  @override
  Future<void> playRingtone() => DetVoip.startRingtone();

  @override
  Future<void> stopRingtone() => DetVoip.stopRingtone();

  @override
  Future<void> registerListeners(CallSession session) async {
    manager._trackCall(session);
  }

  @override
  Future<void> handleNewCall(CallSession session) async {
    manager._onNewCall(session);
  }

  @override
  Future<void> handleCallEnded(CallSession session) async {
    manager._onCallEnded(session);
  }

  @override
  Future<void> handleMissedCall(CallSession session) async {
    manager._onCallEnded(session);
  }

  @override
  Future<void> handleNewGroupCall(GroupCallSession groupCall) async {}

  @override
  Future<void> handleGroupCallEnded(GroupCallSession groupCall) async {}

  @override
  bool get isWeb => kIsWeb;

  @override
  bool get canHandleNewCall => !manager.hasActiveCall;

  @override
  EncryptionKeyProvider? get keyProvider => null;
}

/// Defers touching `flutter_webrtc`'s native `MediaDevices` event channel until
/// media is actually requested, keeping unit/widget tests platform-safe and
/// ensuring Android runtime permissions are requested before `getUserMedia`.
class _SafeMediaDevices extends webrtc_if.MediaDevices {
  Function(dynamic event)? _onDeviceChange;
  bool _deviceChangeBound = false;

  webrtc_if.MediaDevices get _inner {
    final inner = webrtc.navigator.mediaDevices;
    if (!_deviceChangeBound && _onDeviceChange != null) {
      _deviceChangeBound = true;
      inner.ondevicechange = _onDeviceChange;
    }
    return inner;
  }

  @override
  Function(dynamic event)? get ondevicechange => _onDeviceChange;

  @override
  set ondevicechange(Function(dynamic event)? value) {
    _onDeviceChange = value;
    if (_deviceChangeBound) {
      try {
        webrtc.navigator.mediaDevices.ondevicechange = value;
      } catch (_) {}
    }
  }

  @override
  Future<webrtc_if.MediaStream> getUserMedia(
    Map<String, dynamic> mediaConstraints,
  ) async {
    final videoConstraint = mediaConstraints['video'];
    final wantsVideo = videoConstraint != null && videoConstraint != false;
    final permitted = await DetVoip.requestCallPermissions(video: wantsVideo);
    if (!permitted) {
      throw const CallPermissionDeniedException();
    }
    return _inner.getUserMedia(mediaConstraints);
  }

  @override
  Future<webrtc_if.MediaStream> getDisplayMedia(
    Map<String, dynamic> mediaConstraints,
  ) {
    return _inner.getDisplayMedia(mediaConstraints);
  }

  @override
  @Deprecated('use enumerateDevices() instead')
  Future<List<dynamic>> getSources() {
    // ignore: deprecated_member_use
    return _inner.getSources();
  }

  @override
  Future<List<webrtc_if.MediaDeviceInfo>> enumerateDevices() {
    return _inner.enumerateDevices();
  }

  @override
  webrtc_if.MediaTrackSupportedConstraints getSupportedConstraints() {
    return _inner.getSupportedConstraints();
  }

  @override
  Future<webrtc_if.MediaDeviceInfo> selectAudioOutput([
    webrtc_if.AudioOutputOptions? options,
  ]) {
    return _inner.selectAudioOutput(options);
  }
}
