import 'dart:async';

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' as webrtc;
import 'package:livekit_client/livekit_client.dart' as lk;
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/error_log.dart';
import '../../core/matrix_rtc_livekit.dart';
import '../../core/voip_manager.dart';
import '../../l10n/l10n.dart';
import '../../ui/format.dart';
import '../../ui/room_avatar.dart';
import '../../ui/toast.dart';

/// Full-screen MatrixRTC group voice/video call surface supporting multi-party
/// participant grid, screen share stage, mute/camera/speaker controls, and
/// minimize-to-chat floating bar.
class GroupCallPage extends StatefulWidget {
  const GroupCallPage({super.key, required this.session});

  final GroupCallSession session;

  @override
  State<GroupCallPage> createState() => _GroupCallPageState();
}

class _GroupCallPageState extends State<GroupCallPage> {
  final Map<String, webrtc.RTCVideoRenderer> _renderers = {};
  Timer? _clockTimer;
  bool _busy = false;
  bool _closing = false;

  GroupCallSession get _session => widget.session;

  @override
  void initState() {
    super.initState();
    DetVoip.instance.setGroupCallUiOpen(true);
    DetVoip.instance.addListener(_onVoipChanged);
    _clockTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
    unawaited(_syncRenderers());
  }

  @override
  void dispose() {
    _clockTimer?.cancel();
    DetVoip.instance.removeListener(_onVoipChanged);
    DetVoip.instance.setGroupCallUiOpen(false);
    for (final renderer in _renderers.values) {
      renderer.srcObject = null;
      unawaited(renderer.dispose().catchError((_) {}));
    }
    _renderers.clear();
    super.dispose();
  }

  void _onVoipChanged() {
    if (!mounted) return;
    if (_session.state == GroupCallState.ended ||
        DetVoip.instance.activeGroupCall == null) {
      if (!_closing) {
        _closing = true;
        Navigator.of(context).maybePop();
      }
      return;
    }
    unawaited(_syncRenderers());
    setState(() {});
  }

  List<WrappedMediaStream> _allStreams() {
    final backend = _session.backend;
    final list = <WrappedMediaStream>[];
    final local = backend.localUserMediaStream;
    if (local != null) list.add(local);
    for (final stream in backend.userMediaStreams) {
      if (local != null && identical(stream, local)) continue;
      list.add(stream);
    }
    return list;
  }

  String _streamKey(WrappedMediaStream s) =>
      '${s.participant.userId}:${s.participant.deviceId}:${s.purpose}';

  Future<void> _syncRenderers() async {
    final desired = <String, WrappedMediaStream>{};
    for (final s in _allStreams()) {
      desired[_streamKey(s)] = s;
    }
    for (final s in _session.backend.screenShareStreams) {
      desired[_streamKey(s)] = s;
    }
    final localScreen = _session.backend.localScreenshareStream;
    if (localScreen != null) {
      desired[_streamKey(localScreen)] = localScreen;
    }

    final stale = _renderers.keys
        .where((k) => !desired.containsKey(k))
        .toList();
    for (final key in stale) {
      final r = _renderers.remove(key);
      if (r != null) {
        r.srcObject = null;
        unawaited(r.dispose().catchError((_) {}));
      }
    }

    var changed = stale.isNotEmpty;
    for (final entry in desired.entries) {
      final stream = entry.value.stream;
      if (stream == null) continue;
      var renderer = _renderers[entry.key];
      if (renderer == null) {
        renderer = webrtc.RTCVideoRenderer();
        await renderer.initialize();
        _renderers[entry.key] = renderer;
        changed = true;
      }
      if (renderer.srcObject?.id != stream.id) {
        renderer.srcObject = stream;
        changed = true;
      }
    }
    if (changed && mounted) setState(() {});
  }

  bool _hasActiveVideo(WrappedMediaStream s) {
    if (s.videoMuted) return false;
    final tracks = s.stream?.getVideoTracks();
    return tracks != null && tracks.any((t) => t.enabled);
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } catch (error) {
      if (!mounted) return;
      final message = error is CallPermissionDeniedException
          ? context.l10n.callPermissionDenied
          : context.l10n.callFailed('$error');
      DetToast.show(context, message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final room = _session.room;
    final backend = _session.backend;
    final isMobile =
        !kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.android ||
            defaultTargetPlatform == TargetPlatform.iOS);
    final canScreenShare =
        kIsWeb ||
        defaultTargetPlatform == TargetPlatform.linux ||
        defaultTargetPlatform == TargetPlatform.windows ||
        defaultTargetPlatform == TargetPlatform.macOS;

    final connectedAt = DetVoip.instance.groupCallConnectedAt;
    final durationLabel = connectedAt == null
        ? l10n.callConnecting
        : DetVoip.formatDuration(DateTime.now().difference(connectedAt));

    final streams = _allStreams();
    final participantCount = _session.participants.isNotEmpty
        ? _session.participants.length
        : streams.length.clamp(1, 999);
    final screenShares = [
      if (backend.localScreenshareStream != null)
        backend.localScreenshareStream!,
      ...backend.screenShareStreams,
    ];

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        backgroundColor: const Color(0xFF10130E),
        body: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
                child: Row(
                  children: [
                    IconButton(
                      tooltip: l10n.callMinimize,
                      onPressed: () => Navigator.of(context).maybePop(),
                      icon: const Icon(
                        Icons.keyboard_arrow_down_rounded,
                        color: Colors.white,
                        size: 28,
                      ),
                    ),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            roomName(room),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${l10n.groupCallParticipants(participantCount)} · $durationLabel',
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.72),
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (isMobile)
                      IconButton(
                        tooltip: DetVoip.instance.speakerOn
                            ? l10n.callEarpiece
                            : l10n.callSpeaker,
                        onPressed: () => DetVoip.instance.setSpeakerphoneOn(
                          !DetVoip.instance.speakerOn,
                        ),
                        icon: Icon(
                          DetVoip.instance.speakerOn
                              ? Icons.volume_up_rounded
                              : Icons.hearing_rounded,
                          color: Colors.white,
                        ),
                      ),
                  ],
                ),
              ),
              if (screenShares.isNotEmpty) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
                  child: AspectRatio(
                    aspectRatio: 16 / 9,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(16),
                      child: ColoredBox(
                        color: Colors.black,
                        child:
                            _renderers[_streamKey(screenShares.first)] != null
                            ? webrtc.RTCVideoView(
                                _renderers[_streamKey(screenShares.first)]!,
                                objectFit: webrtc
                                    .RTCVideoViewObjectFit
                                    .RTCVideoViewObjectFitContain,
                              )
                            : const Center(
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              ),
                      ),
                    ),
                  ),
                ),
              ],
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final count = streams.isEmpty ? 1 : streams.length;
                      final cols = count <= 1
                          ? 1
                          : (constraints.maxWidth > 720 && count >= 5 ? 3 : 2);
                      if (streams.isEmpty) {
                        return Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              RoomAvatar(room: room, size: 88, radius: 44),
                              const SizedBox(height: 16),
                              Text(
                                l10n.groupCallTitle,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 18,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        );
                      }
                      return GridView.builder(
                        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: cols,
                          mainAxisSpacing: 10,
                          crossAxisSpacing: 10,
                          childAspectRatio: count <= 2 ? 0.95 : 1.05,
                        ),
                        itemCount: streams.length,
                        itemBuilder: (context, index) {
                          final s = streams[index];
                          final key = _streamKey(s);
                          final renderer = _renderers[key];
                          final hasVideo =
                              renderer != null && _hasActiveVideo(s);
                          final isLocal = identical(
                            s,
                            backend.localUserMediaStream,
                          );
                          final user = room.unsafeGetUserFromMemoryOrFallback(
                            s.participant.userId,
                          );
                          final displayName = user.calcDisplayname();
                          return ClipRRect(
                            borderRadius: BorderRadius.circular(18),
                            child: Container(
                              decoration: BoxDecoration(
                                color: const Color(0xFF1B2118),
                                borderRadius: BorderRadius.circular(18),
                                border: Border.all(
                                  color: Colors.white.withValues(alpha: 0.1),
                                ),
                              ),
                              child: Stack(
                                fit: StackFit.expand,
                                children: [
                                  if (hasVideo)
                                    webrtc.RTCVideoView(
                                      renderer,
                                      mirror: isLocal,
                                      objectFit: webrtc
                                          .RTCVideoViewObjectFit
                                          .RTCVideoViewObjectFitCover,
                                    )
                                  else
                                    Center(
                                      child: UserAvatar(
                                        client: room.client,
                                        userId: s.participant.userId,
                                        displayName: displayName,
                                        avatarUrl: user.avatarUrl,
                                        size: 64,
                                        radius: 32,
                                      ),
                                    ),
                                  Positioned(
                                    left: 10,
                                    right: 10,
                                    bottom: 10,
                                    child: Row(
                                      children: [
                                        Flexible(
                                          child: Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 8,
                                              vertical: 4,
                                            ),
                                            decoration: BoxDecoration(
                                              color: Colors.black.withValues(
                                                alpha: 0.55,
                                              ),
                                              borderRadius:
                                                  BorderRadius.circular(10),
                                            ),
                                            child: Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                if (s.audioMuted) ...[
                                                  const Icon(
                                                    Icons.mic_off_rounded,
                                                    size: 13,
                                                    color: Color(0xFFFF8A80),
                                                  ),
                                                  const SizedBox(width: 4),
                                                ],
                                                Flexible(
                                                  child: Text(
                                                    displayName,
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: const TextStyle(
                                                      color: Colors.white,
                                                      fontSize: 12,
                                                      fontWeight:
                                                          FontWeight.w500,
                                                    ),
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      );
                    },
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
                child: Wrap(
                  spacing: 14,
                  runSpacing: 12,
                  alignment: WrapAlignment.center,
                  children: [
                    _GroupControlButton(
                      icon: backend.isMicrophoneMuted
                          ? Icons.mic_off_rounded
                          : Icons.mic_rounded,
                      label: backend.isMicrophoneMuted
                          ? l10n.callUnmute
                          : l10n.callMute,
                      active: !backend.isMicrophoneMuted,
                      onPressed: _busy
                          ? null
                          : () => _run(DetVoip.instance.toggleGroupMicrophone),
                    ),
                    _GroupControlButton(
                      icon: backend.isLocalVideoMuted
                          ? Icons.videocam_off_rounded
                          : Icons.videocam_rounded,
                      label: backend.isLocalVideoMuted
                          ? l10n.callCameraOn
                          : l10n.callCameraOff,
                      active: !backend.isLocalVideoMuted,
                      onPressed: _busy
                          ? null
                          : () => _run(DetVoip.instance.toggleGroupCamera),
                    ),
                    if (canScreenShare)
                      _GroupControlButton(
                        icon: DetVoip.instance.isGroupScreenSharing
                            ? Icons.stop_screen_share_rounded
                            : Icons.screen_share_rounded,
                        label: DetVoip.instance.isGroupScreenSharing
                            ? l10n.groupCallStopScreenShare
                            : l10n.groupCallScreenShare,
                        active: DetVoip.instance.isGroupScreenSharing,
                        onPressed: _busy
                            ? null
                            : () =>
                                  _run(DetVoip.instance.toggleGroupScreenShare),
                      ),
                    if (isMobile && !backend.isLocalVideoMuted)
                      _GroupControlButton(
                        icon: Icons.cameraswitch_rounded,
                        label: l10n.callSwitchCamera,
                        active: false,
                        onPressed: _busy
                            ? null
                            : () => _run(DetVoip.instance.switchGroupCamera),
                      ),
                    _GroupControlButton(
                      icon: Icons.call_end_rounded,
                      label: l10n.groupCallLeave,
                      danger: true,
                      onPressed: _busy
                          ? null
                          : () => _run(DetVoip.instance.leaveActiveGroupCall),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _GroupControlButton extends StatelessWidget {
  const _GroupControlButton({
    required this.icon,
    required this.label,
    required this.onPressed,
    this.active = false,
    this.danger = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  final bool active;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final bg = danger
        ? const Color(0xFFD9383A)
        : (active ? const Color(0xFF4C6B00) : const Color(0xFF262D23));
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Material(
          color: bg,
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onPressed,
            child: SizedBox(
              width: 54,
              height: 54,
              child: Icon(icon, color: Colors.white, size: 24),
            ),
          ),
        ),
        const SizedBox(height: 6),
        Text(
          label,
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.8),
            fontSize: 11,
          ),
        ),
      ],
    );
  }
}

/// Compact floating bar shown in the room list / chat when a MatrixRTC group
/// call is minimized in the background.
class ActiveGroupCallBar extends StatelessWidget {
  const ActiveGroupCallBar({super.key, required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: DetVoip.instance,
      builder: (context, _) {
        final call = DetVoip.instance.activeGroupCall;
        if (call == null || DetVoip.instance.isGroupCallUiOpen) {
          return const SizedBox.shrink();
        }
        return Material(
          color: const Color(0xFF3E5900),
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              child: Row(
                children: [
                  const Icon(
                    Icons.groups_rounded,
                    size: 16,
                    color: Colors.white,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '${roomName(call.room)} · ${context.l10n.groupCallReturnBanner}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  InkWell(
                    onTap: () => unawaited(
                      DetVoip.instance.leaveActiveGroupCall().catchError(
                        (_) {},
                      ),
                    ),
                    borderRadius: BorderRadius.circular(12),
                    child: const Padding(
                      padding: EdgeInsets.all(4),
                      child: Icon(
                        Icons.call_end_rounded,
                        size: 16,
                        color: Color(0xFFFFB4AB),
                      ),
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

/// Returns the active, unmuted camera [lk.VideoTrack] (either
/// [lk.LocalVideoTrack] or [lk.RemoteVideoTrack]) published by [participant],
/// or `null` when video is off or not subscribed.
lk.VideoTrack? activeLiveKitCameraTrack(lk.Participant participant) {
  for (final pub in participant.videoTrackPublications) {
    if (pub.source == lk.TrackSource.screenShareVideo) continue;
    final track = pub.track;
    if (track is lk.VideoTrack &&
        !pub.muted &&
        (pub.subscribed || track is lk.LocalVideoTrack)) {
      return track;
    }
  }
  return null;
}

/// Collects every active screen-share [lk.VideoTrack] in [room] (local first,
/// followed by remote participants).
List<({lk.Participant participant, lk.VideoTrack track})>
activeLiveKitScreenShares(lk.Room room) {
  final shares = <({lk.Participant participant, lk.VideoTrack track})>[];
  void collect(lk.Participant participant) {
    for (final pub in participant.videoTrackPublications) {
      if (pub.source != lk.TrackSource.screenShareVideo) continue;
      final track = pub.track;
      if (track is lk.VideoTrack &&
          !pub.muted &&
          (pub.subscribed || track is lk.LocalVideoTrack)) {
        shares.add((participant: participant, track: track));
      }
    }
  }

  final local = room.localParticipant;
  if (local != null) collect(local);
  for (final remote in room.remoteParticipants.values) {
    collect(remote);
  }
  return shares;
}

/// Native in-app MatrixRTC / LiveKit SFU group voice & video call screen
/// powered by `livekit_client` (`lk.Room` + `lk.VideoTrackRenderer`).
class LiveKitGroupCallPage extends StatefulWidget {
  const LiveKitGroupCallPage({
    super.key,
    required this.room,
    required this.focus,
    required this.credentials,
    this.audioOnly = false,
    this.autoConnect = true,
  });

  final Room room;
  final LiveKitFocus focus;
  final LiveKitSfuCredentials credentials;
  final bool audioOnly;
  final bool autoConnect;

  @override
  State<LiveKitGroupCallPage> createState() => _LiveKitGroupCallPageState();
}

class _LiveKitGroupCallPageState extends State<LiveKitGroupCallPage> {
  lk.Room? _lkRoom;
  lk.EventsListener<lk.RoomEvent>? _listener;
  Timer? _clockTimer;
  DateTime _startedAt = DateTime.now();
  bool _connecting = true;
  bool _busy = false;
  bool _leaving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _clockTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
    if (widget.autoConnect) {
      unawaited(_connect());
    } else {
      _connecting = false;
    }
  }

  @override
  void dispose() {
    _clockTimer?.cancel();
    unawaited(_listener?.dispose().catchError((_) => false));
    final room = _lkRoom;
    if (room != null) {
      unawaited(room.dispose().catchError((_) => false));
    }
    super.dispose();
  }

  Future<void> _connect() async {
    try {
      final lkRoom = lk.Room(
        roomOptions: const lk.RoomOptions(
          adaptiveStream: true,
          dynacast: true,
          defaultAudioPublishOptions: lk.AudioPublishOptions(dtx: true),
        ),
      );
      _lkRoom = lkRoom;
      _listener = lkRoom.createListener()
        ..on<lk.RoomEvent>((_) {
          if (mounted) setState(() {});
        });
      await lkRoom.connect(
        widget.credentials.url.toString(),
        widget.credentials.jwt,
      );
      _startedAt = DateTime.now();
      final local = lkRoom.localParticipant;
      if (local != null) {
        await local.setMicrophoneEnabled(true);
        if (!widget.audioOnly) {
          await local.setCameraEnabled(true);
        }
      }
      if (mounted) {
        setState(() {
          _connecting = false;
          _error = null;
        });
      }
    } on Object catch (e, s) {
      DetErrorLog.warn('LiveKitGroupCallPage.connect', e, s);
      if (mounted) {
        setState(() {
          _connecting = false;
          _error = '$e';
        });
      }
    }
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } catch (error) {
      if (mounted) {
        DetToast.show(
          context,
          context.l10n.callFailed('$error'),
          isError: true,
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _leave() async {
    if (_leaving) return;
    _leaving = true;
    final lkRoom = _lkRoom;
    if (lkRoom != null) {
      await _run(() async {
        await lkRoom.disconnect();
      });
    }
    if (mounted) Navigator.of(context).maybePop();
  }

  Future<void> _openElementCallFallback() async {
    final uri = buildElementCallLaunchUrl(
      roomId: widget.room.id,
      livekitServiceUrl: widget.focus.serviceUrl.toString(),
    );
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  List<lk.Participant> _participants() {
    final lkRoom = _lkRoom;
    if (lkRoom == null) return const [];
    final list = <lk.Participant>[];
    final local = lkRoom.localParticipant;
    if (local != null) list.add(local);
    list.addAll(lkRoom.remoteParticipants.values);
    return list;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final lkRoom = _lkRoom;
    final local = lkRoom?.localParticipant;
    final participants = _participants();
    final screenShares = lkRoom == null
        ? const <({lk.Participant participant, lk.VideoTrack track})>[]
        : activeLiveKitScreenShares(lkRoom);
    final micOn = local?.isMicrophoneEnabled() ?? false;
    final camOn = local?.isCameraEnabled() ?? false;
    final screenOn = local?.isScreenShareEnabled() ?? false;
    final canScreenShare =
        kIsWeb ||
        defaultTargetPlatform == TargetPlatform.linux ||
        defaultTargetPlatform == TargetPlatform.windows ||
        defaultTargetPlatform == TargetPlatform.macOS;
    final durationLabel = _connecting
        ? l10n.callConnecting
        : DetVoip.formatDuration(DateTime.now().difference(_startedAt));

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        backgroundColor: const Color(0xFF10130F),
        body: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
                child: Row(
                  children: [
                    IconButton(
                      tooltip: l10n.close,
                      onPressed: _leave,
                      icon: const Icon(
                        Icons.keyboard_arrow_down_rounded,
                        color: Colors.white,
                        size: 28,
                      ),
                    ),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            roomName(widget.room),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${l10n.groupCallParticipants(participants.isEmpty ? 1 : participants.length)} · $durationLabel · MatrixRTC',
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.72),
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: 'Element Call',
                      onPressed: _openElementCallFallback,
                      icon: const Icon(
                        Icons.open_in_new_rounded,
                        color: Colors.white70,
                        size: 20,
                      ),
                    ),
                  ],
                ),
              ),
              if (screenShares.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
                  child: AspectRatio(
                    aspectRatio: 16 / 9,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(16),
                      child: ColoredBox(
                        color: Colors.black,
                        child: lk.VideoTrackRenderer(
                          screenShares.first.track,
                          fit: lk.VideoViewFit.contain,
                        ),
                      ),
                    ),
                  ),
                ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  child: _error != null
                      ? Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(
                                Icons.error_outline,
                                color: Color(0xFFFFB4AB),
                                size: 36,
                              ),
                              const SizedBox(height: 10),
                              Text(
                                _error!,
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  color: Colors.white70,
                                  fontSize: 13,
                                ),
                              ),
                              const SizedBox(height: 14),
                              FilledButton.icon(
                                onPressed: _openElementCallFallback,
                                icon: const Icon(Icons.open_in_new, size: 16),
                                label: const Text('Element Call'),
                              ),
                            ],
                          ),
                        )
                      : participants.isEmpty
                      ? Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              RoomAvatar(
                                room: widget.room,
                                size: 88,
                                radius: 44,
                              ),
                              const SizedBox(height: 16),
                              Text(
                                l10n.groupCallTitle,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 18,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              if (_connecting) ...[
                                const SizedBox(height: 12),
                                const SizedBox(
                                  width: 22,
                                  height: 22,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white70,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        )
                      : LayoutBuilder(
                          builder: (context, constraints) {
                            final count = participants.length;
                            final cols = count <= 1
                                ? 1
                                : (constraints.maxWidth > 720 && count >= 5
                                      ? 3
                                      : 2);
                            return GridView.builder(
                              gridDelegate:
                                  SliverGridDelegateWithFixedCrossAxisCount(
                                    crossAxisCount: cols,
                                    mainAxisSpacing: 10,
                                    crossAxisSpacing: 10,
                                    childAspectRatio: count <= 2 ? 0.95 : 1.05,
                                  ),
                              itemCount: count,
                              itemBuilder: (context, index) {
                                final p = participants[index];
                                final track = activeLiveKitCameraTrack(p);
                                final isLocal = p is lk.LocalParticipant;
                                final identity = p.identity.isNotEmpty
                                    ? p.identity
                                    : (widget.room.client.userID ?? '');
                                final fallbackName =
                                    isLocal && widget.room.client.userID != null
                                    ? widget.room
                                          .unsafeGetUserFromMemoryOrFallback(
                                            widget.room.client.userID!,
                                          )
                                          .calcDisplayname()
                                    : identity;
                                final label = p.name.isNotEmpty
                                    ? p.name
                                    : fallbackName;
                                final speaking = p.isSpeaking;
                                final muted = !p.isMicrophoneEnabled();
                                return Container(
                                  decoration: BoxDecoration(
                                    color: const Color(0xFF1A1F18),
                                    borderRadius: BorderRadius.circular(18),
                                    border: Border.all(
                                      color: speaking
                                          ? const Color(0xFFA6D440)
                                          : Colors.white.withValues(
                                              alpha: 0.08,
                                            ),
                                      width: speaking ? 2.2 : 1,
                                    ),
                                  ),
                                  clipBehavior: Clip.antiAlias,
                                  child: Stack(
                                    fit: StackFit.expand,
                                    children: [
                                      if (track != null)
                                        lk.VideoTrackRenderer(
                                          track,
                                          fit: lk.VideoViewFit.cover,
                                          mirrorMode: isLocal
                                              ? lk.VideoViewMirrorMode.mirror
                                              : lk.VideoViewMirrorMode.off,
                                        )
                                      else
                                        Center(
                                          child: InitialAvatar(
                                            id: identity,
                                            label: label,
                                            size: 64,
                                            radius: 32,
                                          ),
                                        ),
                                      Positioned(
                                        left: 10,
                                        right: 10,
                                        bottom: 10,
                                        child: Row(
                                          children: [
                                            Flexible(
                                              child: Container(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                      horizontal: 10,
                                                      vertical: 4,
                                                    ),
                                                decoration: BoxDecoration(
                                                  color: Colors.black
                                                      .withValues(alpha: 0.55),
                                                  borderRadius:
                                                      BorderRadius.circular(12),
                                                ),
                                                child: Row(
                                                  mainAxisSize:
                                                      MainAxisSize.min,
                                                  children: [
                                                    if (muted) ...[
                                                      const Icon(
                                                        Icons.mic_off_rounded,
                                                        size: 13,
                                                        color: Color(
                                                          0xFFFFB4AB,
                                                        ),
                                                      ),
                                                      const SizedBox(width: 5),
                                                    ],
                                                    Flexible(
                                                      child: Text(
                                                        label,
                                                        maxLines: 1,
                                                        overflow: TextOverflow
                                                            .ellipsis,
                                                        style: const TextStyle(
                                                          color: Colors.white,
                                                          fontSize: 12,
                                                          fontWeight:
                                                              FontWeight.w500,
                                                        ),
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                );
                              },
                            );
                          },
                        ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 20),
                child: Wrap(
                  spacing: 18,
                  runSpacing: 12,
                  alignment: WrapAlignment.center,
                  children: [
                    _GroupControlButton(
                      icon: micOn ? Icons.mic_rounded : Icons.mic_off_rounded,
                      label: micOn ? l10n.callMute : l10n.callUnmute,
                      active: !micOn,
                      onPressed: (_busy || local == null)
                          ? null
                          : () => _run(() async {
                              await local.setMicrophoneEnabled(!micOn);
                            }),
                    ),
                    _GroupControlButton(
                      icon: camOn
                          ? Icons.videocam_rounded
                          : Icons.videocam_off_rounded,
                      label: camOn ? l10n.callCameraOff : l10n.callCameraOn,
                      active: !camOn,
                      onPressed: (_busy || local == null)
                          ? null
                          : () => _run(() async {
                              await local.setCameraEnabled(!camOn);
                            }),
                    ),
                    if (canScreenShare)
                      _GroupControlButton(
                        icon: screenOn
                            ? Icons.stop_screen_share_rounded
                            : Icons.screen_share_rounded,
                        label: screenOn
                            ? l10n.groupCallStopScreenShare
                            : l10n.groupCallScreenShare,
                        active: screenOn,
                        onPressed: (_busy || local == null)
                            ? null
                            : () => _run(() async {
                                await local.setScreenShareEnabled(!screenOn);
                              }),
                      ),
                    _GroupControlButton(
                      icon: Icons.call_end_rounded,
                      label: l10n.groupCallLeave,
                      danger: true,
                      onPressed: _busy ? null : _leave,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
