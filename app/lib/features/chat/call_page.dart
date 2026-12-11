import 'dart:async';

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' as webrtc;
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import '../../core/voip_manager.dart';
import '../../l10n/l10n.dart';
import '../../ui/format.dart';
import '../../ui/room_avatar.dart';
import '../../ui/theme.dart';

/// Full-screen native in-app WebRTC voice & video call screen.
class CallPage extends StatefulWidget {
  const CallPage({super.key, required this.session});

  final CallSession session;

  @override
  State<CallPage> createState() => _CallPageState();
}

class _CallPageState extends State<CallPage> {
  final webrtc.RTCVideoRenderer _localRenderer = webrtc.RTCVideoRenderer();
  final webrtc.RTCVideoRenderer _remoteRenderer = webrtc.RTCVideoRenderer();

  bool _renderersReady = false;
  bool _frontCamera = true;
  bool _busyAction = false;
  bool _autoPopped = false;
  Alignment _pipAlignment = Alignment.topRight;
  Offset _pipDragOffset = Offset.zero;
  bool _draggingPip = false;

  StreamSubscription<CallState>? _stateSub;
  StreamSubscription<CallSession>? _streamsSub;
  StreamSubscription<CallStateChange>? _eventSub;
  StreamSubscription<WrappedMediaStream>? _streamAddSub;
  StreamSubscription<WrappedMediaStream>? _streamRemoveSub;
  StreamSubscription<webrtc.MediaStream>? _localStreamChangeSub;
  StreamSubscription<webrtc.MediaStream>? _remoteStreamChangeSub;
  Timer? _clockTimer;

  CallSession get _session => widget.session;

  bool get _isMobile =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  @override
  void initState() {
    super.initState();
    DetVoip.instance.setCallUiOpen(true);
    _initRenderers();
    _attachSessionListeners();
    _clockTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && _session.state == CallState.kConnected) {
        setState(() {});
      }
    });
  }

  Future<void> _initRenderers() async {
    try {
      await _localRenderer.initialize();
      await _remoteRenderer.initialize();
      if (!mounted) return;
      _renderersReady = true;
      _syncStreams();
      setState(() {});
    } catch (_) {
      // Allow UI to stay functional even if video renderer init fails.
    }
  }

  void _attachSessionListeners() {
    _stateSub = _session.onCallStateChanged.stream.listen((state) {
      if (!mounted) return;
      _syncStreams();
      setState(() {});
      if (state == CallState.kEnded) {
        _scheduleAutoPop();
      }
    });
    _streamsSub = _session.onCallStreamsChanged.stream.listen((_) {
      if (!mounted) return;
      _syncStreams();
      setState(() {});
    });
    _eventSub = _session.onCallEventChanged.stream.listen((_) {
      if (!mounted) return;
      _syncStreams();
      setState(() {});
    });
    _streamAddSub = _session.onStreamAdd.stream.listen((_) {
      if (!mounted) return;
      _syncStreams();
      setState(() {});
    });
    _streamRemoveSub = _session.onStreamRemoved.stream.listen((_) {
      if (!mounted) return;
      _syncStreams();
      setState(() {});
    });
  }

  void _syncStreams() {
    if (!_renderersReady) return;
    final localWrapped = _session.localUserMediaStream;
    final remoteWrapped = _session.remoteUserMediaStream;

    final localStream = localWrapped?.stream;
    final remoteStream = remoteWrapped?.stream;

    if (_localRenderer.srcObject?.id != localStream?.id) {
      _localRenderer.srcObject = localStream;
    }
    if (_remoteRenderer.srcObject?.id != remoteStream?.id) {
      _remoteRenderer.srcObject = remoteStream;
    }

    _localStreamChangeSub?.cancel();
    _localStreamChangeSub = localWrapped?.onStreamChanged.stream.listen((s) {
      if (!mounted || !_renderersReady) return;
      _localRenderer.srcObject = s;
      setState(() {});
    });

    _remoteStreamChangeSub?.cancel();
    _remoteStreamChangeSub = remoteWrapped?.onStreamChanged.stream.listen((s) {
      if (!mounted || !_renderersReady) return;
      _remoteRenderer.srcObject = s;
      setState(() {});
    });
  }

  void _scheduleAutoPop() {
    if (_autoPopped) return;
    _autoPopped = true;
    Future<void>.delayed(const Duration(milliseconds: 900), () {
      if (!mounted) return;
      if (Navigator.of(context).canPop()) {
        Navigator.of(context).pop();
      }
    });
  }

  @override
  void dispose() {
    DetVoip.instance.setCallUiOpen(false);
    _clockTimer?.cancel();
    _stateSub?.cancel();
    _streamsSub?.cancel();
    _eventSub?.cancel();
    _streamAddSub?.cancel();
    _streamRemoveSub?.cancel();
    _localStreamChangeSub?.cancel();
    _remoteStreamChangeSub?.cancel();
    _localRenderer.srcObject = null;
    _remoteRenderer.srcObject = null;
    _localRenderer.dispose();
    _remoteRenderer.dispose();
    super.dispose();
  }

  bool get _isIncomingRinging =>
      !_session.isOutgoing &&
      (_session.state == CallState.kRinging ||
          _session.state == CallState.kFledgling);

  bool get _hasRemoteVideo {
    final wrapped = _session.remoteUserMediaStream;
    final stream = wrapped?.stream;
    if (stream == null || (wrapped?.videoMuted ?? false)) return false;
    return stream.getVideoTracks().isNotEmpty;
  }

  bool get _hasLocalVideo {
    final wrapped = _session.localUserMediaStream;
    final stream = wrapped?.stream;
    if (stream == null || _session.isLocalVideoMuted) return false;
    return stream.getVideoTracks().isNotEmpty;
  }

  String _peerTitle() {
    final remote = _session.remoteUser;
    if (remote != null) {
      final name = remote.calcDisplayname().trim();
      if (name.isNotEmpty) return name;
    }
    return roomName(_session.room);
  }

  String _statusLabel(BuildContext context) {
    final l10n = context.l10n;
    switch (_session.state) {
      case CallState.kConnected:
        final connectedAt = DetVoip.instance.connectedAt;
        if (connectedAt != null) {
          return DetVoip.formatDuration(DateTime.now().difference(connectedAt));
        }
        return l10n.callConnecting;
      case CallState.kConnecting:
      case CallState.kCreateAnswer:
      case CallState.kCreateOffer:
      case CallState.kWaitLocalMedia:
        return _session.isOutgoing ? l10n.callCalling : l10n.callConnecting;
      case CallState.kInviteSent:
        return l10n.callRinging;
      case CallState.kRinging:
      case CallState.kFledgling:
        if (_session.isOutgoing) return l10n.callCalling;
        return _session.type == CallType.kVideo
            ? l10n.callIncomingVideo
            : l10n.callIncomingVoice;
      case CallState.kEnding:
      case CallState.kEnded:
        return l10n.callEnded;
    }
  }

  Future<void> _accept() async {
    if (_busyAction) return;
    if (_isMobile) HapticFeedback.mediumImpact();
    setState(() => _busyAction = true);
    try {
      await DetVoip.instance.acceptActiveCall();
    } on CallPermissionDeniedException {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.callPermissionDenied)),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.callFailed('$error'))),
      );
    } finally {
      if (mounted) setState(() => _busyAction = false);
    }
  }

  Future<void> _declineOrHangup() async {
    if (_busyAction) return;
    if (_isMobile) HapticFeedback.mediumImpact();
    setState(() => _busyAction = true);
    try {
      await DetVoip.instance.hangupOrRejectActive();
    } catch (_) {
      // Fall through and close UI.
    } finally {
      if (mounted) {
        setState(() => _busyAction = false);
        if (Navigator.of(context).canPop()) {
          Navigator.of(context).pop();
        }
      }
    }
  }

  Future<void> _toggleMic() async {
    if (_isMobile) HapticFeedback.selectionClick();
    try {
      await _session.setMicrophoneMuted(!_session.isMicrophoneMuted);
      if (mounted) setState(() {});
    } catch (_) {}
  }

  Future<void> _toggleCamera() async {
    if (_isMobile) HapticFeedback.selectionClick();
    try {
      final currentlyOff = !_hasLocalVideo;
      if (currentlyOff) {
        final ok = await DetVoip.requestCallPermissions(video: true);
        if (!ok) {
          if (!mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(context.l10n.callPermissionDenied)),
          );
          return;
        }
      }
      await _session.setLocalVideoMuted(!currentlyOff);
      _syncStreams();
      if (mounted) setState(() {});
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.callFailed('$error'))),
      );
    }
  }

  Future<void> _switchCamera() async {
    if (_isMobile) HapticFeedback.selectionClick();
    final isFront = await DetVoip.instance.switchCamera();
    if (mounted) setState(() => _frontCamera = isFront);
  }

  Future<void> _toggleSpeaker() async {
    if (_isMobile) HapticFeedback.selectionClick();
    await DetVoip.instance.setSpeakerphoneOn(!DetVoip.instance.speakerOn);
    if (mounted) setState(() {});
  }

  Future<void> _toggleScreenShare() async {
    try {
      final currentlySharing = _session.localScreenSharingStream != null;
      await _session.setScreensharingEnabled(!currentlySharing);
      if (mounted) {
        _syncStreams();
        setState(() {});
      }
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.callFailed('$error'))),
      );
    }
  }

  void _snapPipCorner(Offset globalPosition, Size screenSize) {
    final onLeft = globalPosition.dx < screenSize.width / 2;
    final onTop = globalPosition.dy < screenSize.height / 2;
    setState(() {
      _draggingPip = false;
      _pipDragOffset = Offset.zero;
      _pipAlignment = Alignment(onLeft ? -1.0 : 1.0, onTop ? -1.0 : 1.0);
    });
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.det;
    final showRemoteVideo = _renderersReady && _hasRemoteVideo;
    final showLocalPip = _renderersReady && _hasLocalVideo;
    final peerTitle = _peerTitle();
    final status = _statusLabel(context);

    const callBars = SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.light,
      statusBarBrightness: Brightness.dark,
      systemNavigationBarColor: Color(0xFF0E1210),
      systemNavigationBarIconBrightness: Brightness.light,
      systemNavigationBarDividerColor: Colors.transparent,
    );

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: callBars,
      child: Scaffold(
        backgroundColor: const Color(0xFF0E1210),
        body: Stack(
          fit: StackFit.expand,
          children: [
            if (showRemoteVideo)
              webrtc.RTCVideoView(
                _remoteRenderer,
                objectFit:
                    webrtc.RTCVideoViewObjectFit.RTCVideoViewObjectFitCover,
              )
            else
              _VoiceCallBackdrop(
                room: _session.room,
                title: peerTitle,
                status: status,
                accent: palette.accent,
              ),
            if (showRemoteVideo)
              IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Colors.black.withValues(alpha: 0.62),
                        Colors.transparent,
                        Colors.transparent,
                        Colors.black.withValues(alpha: 0.72),
                      ],
                      stops: const [0.0, 0.24, 0.68, 1.0],
                    ),
                  ),
                ),
              ),
            if (showLocalPip)
              Positioned.fill(
                child: SafeArea(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 64, 16, 128),
                    child: AnimatedAlign(
                      alignment: _pipAlignment,
                      duration: _draggingPip
                          ? Duration.zero
                          : const Duration(milliseconds: 220),
                      curve: Curves.easeOutCubic,
                      child: Transform.translate(
                        offset: _pipDragOffset,
                        child: GestureDetector(
                          onPanStart: (_) =>
                              setState(() => _draggingPip = true),
                          onPanUpdate: (details) {
                            setState(() => _pipDragOffset += details.delta);
                          },
                          onPanEnd: (details) => _snapPipCorner(
                            details.globalPosition,
                            MediaQuery.sizeOf(context),
                          ),
                          onPanCancel: () => setState(() {
                            _draggingPip = false;
                            _pipDragOffset = Offset.zero;
                          }),
                          child: Container(
                            width: 112,
                            height: 158,
                            decoration: BoxDecoration(
                              color: Colors.black,
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                color: Colors.white.withValues(alpha: 0.28),
                                width: 1.5,
                              ),
                              boxShadow: const [
                                BoxShadow(
                                  color: Color(0x66000000),
                                  blurRadius: 16,
                                  offset: Offset(0, 6),
                                ),
                              ],
                            ),
                            clipBehavior: Clip.antiAlias,
                            child: webrtc.RTCVideoView(
                              _localRenderer,
                              mirror: _frontCamera,
                              objectFit: webrtc
                                  .RTCVideoViewObjectFit
                                  .RTCVideoViewObjectFitCover,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            SafeArea(
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    child: Row(
                      children: [
                        IconButton(
                          tooltip: context.l10n.callMinimize,
                          onPressed: () {
                            if (Navigator.of(context).canPop()) {
                              Navigator.of(context).pop();
                            }
                          },
                          style: IconButton.styleFrom(
                            backgroundColor: Colors.white.withValues(
                              alpha: 0.12,
                            ),
                            foregroundColor: Colors.white,
                          ),
                          icon: const Icon(Icons.keyboard_arrow_down, size: 24),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: showRemoteVideo
                              ? Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      peerTitle,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 16,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    Text(
                                      status,
                                      style: TextStyle(
                                        color: Colors.white.withValues(
                                          alpha: 0.78,
                                        ),
                                        fontSize: 12.5,
                                      ),
                                    ),
                                  ],
                                )
                              : const SizedBox.shrink(),
                        ),
                        if (showLocalPip && _isMobile)
                          IconButton(
                            tooltip: context.l10n.callSwitchCamera,
                            onPressed: _switchCamera,
                            style: IconButton.styleFrom(
                              backgroundColor: Colors.white.withValues(
                                alpha: 0.12,
                              ),
                              foregroundColor: Colors.white,
                            ),
                            icon: const Icon(
                              Icons.cameraswitch_outlined,
                              size: 21,
                            ),
                          ),
                      ],
                    ),
                  ),
                  const Spacer(),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
                    child: _isIncomingRinging
                        ? _IncomingControls(
                            isVideo: _session.type == CallType.kVideo,
                            busy: _busyAction,
                            onAccept: _accept,
                            onDecline: _declineOrHangup,
                          )
                        : _ActiveControls(
                            micMuted: _session.isMicrophoneMuted,
                            cameraOn: _hasLocalVideo,
                            speakerOn: DetVoip.instance.speakerOn,
                            showSpeaker: _isMobile,
                            screenSharing:
                                _session.localScreenSharingStream != null,
                            showScreenShare: !_isMobile,
                            ended: _session.callHasEnded,
                            onToggleMic: _toggleMic,
                            onToggleCamera: _toggleCamera,
                            onToggleSpeaker: _toggleSpeaker,
                            onToggleScreenShare: _toggleScreenShare,
                            onHangup: _declineOrHangup,
                          ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _VoiceCallBackdrop extends StatelessWidget {
  const _VoiceCallBackdrop({
    required this.room,
    required this.title,
    required this.status,
    required this.accent,
  });

  final Room room;
  final String title;
  final String status;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        gradient: RadialGradient(
          center: const Alignment(0, -0.25),
          radius: 1.0,
          colors: [accent.withValues(alpha: 0.24), const Color(0xFF0E1210)],
        ),
      ),
      child: Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: accent.withValues(alpha: 0.45),
                    width: 2,
                  ),
                ),
                child: RoomAvatar(room: room, size: 92, radius: 46),
              ),
              const SizedBox(height: 20),
              Text(
                title,
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 22,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                status,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.72),
                  fontSize: 14.5,
                ),
              ),
              const SizedBox(height: 64),
            ],
          ),
        ),
      ),
    );
  }
}

class _IncomingControls extends StatelessWidget {
  const _IncomingControls({
    required this.isVideo,
    required this.busy,
    required this.onAccept,
    required this.onDecline,
  });

  final bool isVideo;
  final bool busy;
  final VoidCallback onAccept;
  final VoidCallback onDecline;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: [
        _CallActionButton(
          icon: Icons.call_end,
          label: l10n.callDecline,
          background: const Color(0xFFD93B3B),
          foreground: Colors.white,
          size: 64,
          onPressed: busy ? null : onDecline,
        ),
        _CallActionButton(
          icon: isVideo ? Icons.videocam : Icons.call,
          label: l10n.callAccept,
          background: const Color(0xFF2D9C56),
          foreground: Colors.white,
          size: 64,
          onPressed: busy ? null : onAccept,
        ),
      ],
    );
  }
}

class _ActiveControls extends StatelessWidget {
  const _ActiveControls({
    required this.micMuted,
    required this.cameraOn,
    required this.speakerOn,
    required this.showSpeaker,
    required this.screenSharing,
    required this.showScreenShare,
    required this.ended,
    required this.onToggleMic,
    required this.onToggleCamera,
    required this.onToggleSpeaker,
    required this.onToggleScreenShare,
    required this.onHangup,
  });

  final bool micMuted;
  final bool cameraOn;
  final bool speakerOn;
  final bool showSpeaker;
  final bool screenSharing;
  final bool showScreenShare;
  final bool ended;
  final VoidCallback onToggleMic;
  final VoidCallback onToggleCamera;
  final VoidCallback onToggleSpeaker;
  final VoidCallback onToggleScreenShare;
  final VoidCallback onHangup;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Wrap(
      alignment: WrapAlignment.center,
      spacing: 22,
      runSpacing: 16,
      children: [
        _CallActionButton(
          icon: micMuted ? Icons.mic_off : Icons.mic,
          label: micMuted ? l10n.callUnmute : l10n.callMute,
          background: micMuted
              ? Colors.white
              : Colors.white.withValues(alpha: 0.16),
          foreground: micMuted ? Colors.black : Colors.white,
          onPressed: ended ? null : onToggleMic,
        ),
        _CallActionButton(
          icon: cameraOn ? Icons.videocam : Icons.videocam_off,
          label: cameraOn ? l10n.callCameraOff : l10n.callCameraOn,
          background: cameraOn
              ? Colors.white
              : Colors.white.withValues(alpha: 0.16),
          foreground: cameraOn ? Colors.black : Colors.white,
          onPressed: ended ? null : onToggleCamera,
        ),
        if (showScreenShare)
          _CallActionButton(
            icon: screenSharing
                ? Icons.stop_screen_share_rounded
                : Icons.screen_share_rounded,
            label: screenSharing
                ? l10n.groupCallStopScreenShare
                : l10n.groupCallScreenShare,
            background: screenSharing
                ? Colors.white
                : Colors.white.withValues(alpha: 0.16),
            foreground: screenSharing ? Colors.black : Colors.white,
            onPressed: ended ? null : onToggleScreenShare,
          ),
        if (showSpeaker)
          _CallActionButton(
            icon: speakerOn ? Icons.volume_up : Icons.hearing,
            label: speakerOn ? l10n.callSpeaker : l10n.callEarpiece,
            background: speakerOn
                ? Colors.white
                : Colors.white.withValues(alpha: 0.16),
            foreground: speakerOn ? Colors.black : Colors.white,
            onPressed: ended ? null : onToggleSpeaker,
          ),
        _CallActionButton(
          icon: Icons.call_end,
          label: l10n.callHangup,
          background: const Color(0xFFD93B3B),
          foreground: Colors.white,
          onPressed: onHangup,
        ),
      ],
    );
  }
}

class _CallActionButton extends StatelessWidget {
  const _CallActionButton({
    required this.icon,
    required this.label,
    required this.background,
    required this.foreground,
    required this.onPressed,
    this.size = 56,
  });

  final IconData icon;
  final String label;
  final Color background;
  final Color foreground;
  final VoidCallback? onPressed;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Material(
          color: background,
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onPressed,
            child: SizedBox(
              width: size,
              height: size,
              child: Icon(icon, color: foreground, size: size * 0.44),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          label,
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.85),
            fontSize: 12,
          ),
        ),
      ],
    );
  }
}

/// Compact clickable banner shown in chat/room views when a native call is
/// active in the background (after tapping "Return to chat").
class ActiveNativeCallBar extends StatefulWidget {
  const ActiveNativeCallBar({super.key});

  @override
  State<ActiveNativeCallBar> createState() => _ActiveNativeCallBarState();
}

class _ActiveNativeCallBarState extends State<ActiveNativeCallBar> {
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    DetVoip.instance.addListener(_syncTimer);
    _syncTimer();
  }

  void _syncTimer() {
    final shouldTick =
        DetVoip.instance.connectedAt != null &&
        DetVoip.instance.activeCall != null &&
        !DetVoip.instance.isCallUiOpen;
    if (shouldTick && _tick == null) {
      _tick = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() {});
      });
    } else if (!shouldTick && _tick != null) {
      _tick?.cancel();
      _tick = null;
    }
  }

  @override
  void dispose() {
    DetVoip.instance.removeListener(_syncTimer);
    _tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: DetVoip.instance,
      builder: (context, _) {
        final call = DetVoip.instance.activeCall;
        if (call == null || DetVoip.instance.isCallUiOpen) {
          return const SizedBox.shrink();
        }
        final connectedAt = DetVoip.instance.connectedAt;
        final elapsed = connectedAt == null
            ? ''
            : ' · ${DetVoip.formatDuration(DateTime.now().difference(connectedAt))}';
        final label = '${context.l10n.callReturnToActive}$elapsed';
        return Material(
          color: const Color(0xFF2D9C56),
          child: InkWell(
            onTap: () {
              Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => CallPage(session: call),
                ),
              );
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Row(
                children: [
                  Icon(
                    call.type == CallType.kVideo ? Icons.videocam : Icons.call,
                    size: 16,
                    color: Colors.white,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '$label · ${roomName(call.room)}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: context.l10n.callHangup,
                    onPressed: () => DetVoip.instance.hangupOrRejectActive(),
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(
                      minWidth: 32,
                      minHeight: 32,
                    ),
                    icon: const Icon(
                      Icons.call_end,
                      size: 18,
                      color: Colors.white,
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
