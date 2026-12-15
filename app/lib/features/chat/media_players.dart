import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:matrix/matrix.dart';

import '../../l10n/l10n.dart';
import '../../ui/theme.dart';
import 'media_prepare.dart';
import 'media_prepare_common.dart';
import 'voice_recorder.dart';

import '../../core/error_log.dart';

/// Descriptor for a registered voice message used by sequential auto-play.
class VoiceQueueEntry {
  const VoiceQueueEntry({
    required this.roomId,
    required this.eventId,
    required this.timestamp,
  });

  final String roomId;
  final String eventId;
  final DateTime timestamp;
}

/// Finds the chronologically next voice message in the same room immediately
/// following [completedEventId], or `null` if it is the newest mounted voice
/// message.
String? findNextVoiceEventId(
  List<VoiceQueueEntry> entries,
  String completedEventId,
) {
  VoiceQueueEntry? current;
  for (final entry in entries) {
    if (entry.eventId == completedEventId) {
      current = entry;
      break;
    }
  }
  if (current == null) return null;
  final sameRoom = entries.where((e) => e.roomId == current!.roomId).toList()
    ..sort((a, b) {
      final ts = a.timestamp.compareTo(b.timestamp);
      return ts != 0 ? ts : a.eventId.compareTo(b.eventId);
    });
  final index = sameRoom.indexWhere((e) => e.eventId == completedEventId);
  if (index < 0 || index + 1 >= sameRoom.length) return null;
  return sameRoom[index + 1].eventId;
}

/// Cycles voice/audio playback speed: 1x → 1.5x → 2x → 1x.
double nextPlaybackSpeed(double current) {
  if (current < 1.25) return 1.5;
  if (current < 1.75) return 2.0;
  return 1.0;
}

/// Formats a playback rate as a concise pill label (`1x`, `1.5x`, `2x`).
String formatPlaybackSpeed(double rate) {
  if ((rate - 1.5).abs() < 0.05) return '1.5x';
  if ((rate - 2.0).abs() < 0.05) return '2x';
  return '1x';
}

/// Ensures only one in-chat audio or video player plays at a time so tapping
/// a new voice message pauses any currently playing voice/video cleanly, and
/// shares the chosen voice playback speed across consecutive voice notes.
class ActiveMediaCoordinator {
  static Player? _active;
  static final Map<String, ({VoiceQueueEntry entry, VoidCallback play})>
  _voiceRegistry = {};

  /// Shared voice/audio playback speed (`1.0`, `1.5`, or `2.0`).
  static final ValueNotifier<double> playbackSpeed = ValueNotifier<double>(1.0);

  static void cyclePlaybackSpeed() {
    playbackSpeed.value = nextPlaybackSpeed(playbackSpeed.value);
  }

  static void registerVoicePlayer({
    required String roomId,
    required String eventId,
    required DateTime timestamp,
    required VoidCallback onPlay,
  }) {
    _voiceRegistry[eventId] = (
      entry: VoiceQueueEntry(
        roomId: roomId,
        eventId: eventId,
        timestamp: timestamp,
      ),
      play: onPlay,
    );
  }

  static void unregisterVoicePlayer(String eventId) {
    _voiceRegistry.remove(eventId);
  }

  /// Automatically advances playback to the chronologically next mounted voice
  /// message in the same room after [completedEventId] finishes.
  static void onVoiceCompleted(String completedEventId) {
    final nextId = findNextVoiceEventId(
      _voiceRegistry.values.map((v) => v.entry).toList(),
      completedEventId,
    );
    if (nextId == null) return;
    final next = _voiceRegistry[nextId];
    if (next == null) return;
    Future<void>.delayed(const Duration(milliseconds: 220), () {
      _voiceRegistry[nextId]?.play();
    });
  }

  static void activate(Player player) {
    final previous = _active;
    if (previous != null && !identical(previous, player)) {
      unawaited(previous.pause().catchError((_) {}));
    }
    _active = player;
  }

  static void release(Player? player) {
    if (player != null && identical(_active, player)) {
      _active = null;
    }
  }

  /// Pauses whichever in-chat player is currently playing (e.g. when starting
  /// a voice recording or a VoIP call).
  static void pauseActive() {
    final current = _active;
    if (current != null) {
      unawaited(current.pause().catchError((_) {}));
    }
  }
}

class AttachmentVideo extends StatefulWidget {
  const AttachmentVideo({
    super.key,
    required this.event,
    this.maxWidth = 360,
    this.maxHeight = 300,
  });

  final Event event;
  final double maxWidth;
  final double maxHeight;

  @override
  State<AttachmentVideo> createState() => _AttachmentVideoState();
}

class _AttachmentVideoState extends State<AttachmentVideo> {
  Player? _player;
  VideoController? _controller;
  PreparedMedia? _prepared;
  bool _loading = false;
  Object? _error;

  @override
  void didUpdateWidget(covariant AttachmentVideo oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.event.eventId != widget.event.eventId ||
        (oldWidget.event.status != widget.event.status && _error != null)) {
      _disposePlayer();
    }
  }

  void _disposePlayer() {
    ActiveMediaCoordinator.release(_player);
    _player?.dispose();
    _player = null;
    _controller = null;
    _prepared?.cleanup();
    _prepared = null;
    _loading = false;
    _error = null;
  }

  @override
  void dispose() {
    _disposePlayer();
    super.dispose();
  }

  Future<void> _loadAndPlay() async {
    if (_loading) return;
    final existing = _player;
    if (existing != null) {
      ActiveMediaCoordinator.activate(existing);
      await existing.play();
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final prepared = await prepareMedia(widget.event);
      final player = Player();
      final controller = VideoController(player);
      ActiveMediaCoordinator.activate(player);
      await player.open(prepared.media, play: true);
      if (!mounted) {
        ActiveMediaCoordinator.release(player);
        await player.dispose();
        await prepared.cleanup();
        return;
      }
      setState(() {
        _prepared = prepared;
        _player = player;
        _controller = controller;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error;
        _loading = false;
      });
    }
  }

  String? _formattedMeta() {
    final info = widget.event.infoMap;
    final parts = <String>[];
    final rawDuration = info['duration'];
    final ms = rawDuration is num && rawDuration.isFinite
        ? rawDuration.toInt()
        : null;
    if (ms != null && ms > 0) {
      final d = Duration(milliseconds: ms);
      parts.add(
        '${d.inMinutes}:${(d.inSeconds % 60).toString().padLeft(2, '0')}',
      );
    }
    final rawSize = info['size'];
    final size = rawSize is num && rawSize.isFinite ? rawSize.toInt() : null;
    if (size != null && size > 0) {
      if (size >= 1024 * 1024) {
        parts.add('${(size / (1024 * 1024)).toStringAsFixed(1)} MB');
      } else {
        parts.add('${math.max(1, (size / 1024).round())} KB');
      }
    }
    return parts.isEmpty ? null : parts.join(' · ');
  }

  double get _aspectRatio {
    final info = widget.event.infoMap;
    final rawW = info['w'];
    final rawH = info['h'];
    final width = rawW is num ? rawW.toDouble() : null;
    final height = rawH is num ? rawH.toDouble() : null;
    if (width != null && height != null && width > 0 && height > 0) {
      return (width / height).clamp(0.6, 2.4);
    }
    return 16 / 9;
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth.isFinite
            ? math.min(widget.maxWidth, constraints.maxWidth)
            : widget.maxWidth;
        final minHeight = math.min(140.0, widget.maxHeight);
        final height = (width / _aspectRatio)
            .clamp(minHeight, widget.maxHeight)
            .toDouble();

        if (_error != null) {
          return Container(
            width: width,
            height: 90,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: context.det.surfaceHigh,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: context.det.line),
            ),
            child: TextButton.icon(
              onPressed: _loadAndPlay,
              icon: const Icon(Icons.refresh, size: 16),
              label: Text(context.l10n.retry),
            ),
          );
        }

        final meta = _formattedMeta();
        return ClipRRect(
          borderRadius: BorderRadius.circular(14),
          child: SizedBox(
            width: width,
            height: height,
            child: _loading
                ? ColoredBox(
                    color: context.det.surfaceHigh,
                    child: const Center(
                      child: SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    ),
                  )
                : _controller == null
                ? InkWell(
                    onTap: _loadAndPlay,
                    child: ColoredBox(
                      color: Colors.black.withValues(alpha: 0.86),
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          Center(
                            child: Container(
                              width: 54,
                              height: 54,
                              decoration: BoxDecoration(
                                color: context.det.accent,
                                shape: BoxShape.circle,
                              ),
                              child: Icon(
                                Icons.play_arrow_rounded,
                                size: 30,
                                color: context.det.accentInk,
                              ),
                            ),
                          ),
                          Positioned(
                            left: 10,
                            right: 10,
                            bottom: 8,
                            child: Row(
                              children: [
                                const Icon(
                                  Icons.videocam_outlined,
                                  size: 14,
                                  color: Colors.white70,
                                ),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Text(
                                    widget.event.body.isEmpty
                                        ? 'video'
                                        : widget.event.body,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 12,
                                    ),
                                  ),
                                ),
                                if (meta != null) ...[
                                  const SizedBox(width: 8),
                                  Text(
                                    meta,
                                    style: const TextStyle(
                                      color: Colors.white70,
                                      fontSize: 11,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  )
                : StreamBuilder<bool>(
                    stream: _player!.stream.playing,
                    builder: (context, snapshot) {
                      final playing = snapshot.data ?? false;
                      return Stack(
                        fit: StackFit.expand,
                        children: [
                          Video(
                            controller: _controller!,
                            fill: Colors.black,
                            controls: playing
                                ? AdaptiveVideoControls
                                : NoVideoControls,
                          ),
                          if (!playing)
                            Center(
                              child: IconButton.filled(
                                onPressed: _loadAndPlay,
                                icon: const Icon(Icons.play_arrow, size: 28),
                                style: IconButton.styleFrom(
                                  backgroundColor: context.det.accent,
                                  foregroundColor: context.det.accentInk,
                                  minimumSize: const Size(54, 54),
                                ),
                              ),
                            ),
                        ],
                      );
                    },
                  ),
          ),
        );
      },
    );
  }
}

class AttachmentAudio extends StatefulWidget {
  const AttachmentAudio({super.key, required this.event});

  final Event event;

  @override
  State<AttachmentAudio> createState() => _AttachmentAudioState();
}

class _AttachmentAudioState extends State<AttachmentAudio> {
  Player? _player;
  PreparedMedia? _prepared;
  bool _loading = false;
  Object? _error;
  bool _playing = false;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  final List<StreamSubscription<dynamic>> _subscriptions = [];

  bool get _isVoice =>
      widget.event.content.containsKey('org.matrix.msc3245.voice');

  void _syncVoiceRegistration() {
    if (_isVoice) {
      ActiveMediaCoordinator.registerVoicePlayer(
        roomId: widget.event.roomId ?? '',
        eventId: widget.event.eventId,
        timestamp: widget.event.originServerTs,
        onPlay: () {
          if (mounted && !_playing && !_loading) {
            unawaited(_togglePlay());
          }
        },
      );
    }
  }

  @override
  void initState() {
    super.initState();
    _seedMetadataDuration();
    _syncVoiceRegistration();
    ActiveMediaCoordinator.playbackSpeed.addListener(_onSpeedChanged);
  }

  void _seedMetadataDuration() {
    final rawMetaMs = widget.event.infoMap['duration'];
    final metaMs = rawMetaMs is num && rawMetaMs.isFinite
        ? rawMetaMs.toInt()
        : null;
    if (metaMs != null && metaMs > 0) {
      _duration = Duration(milliseconds: metaMs);
    }
  }

  @override
  void didUpdateWidget(covariant AttachmentAudio oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.event.eventId != widget.event.eventId ||
        (oldWidget.event.status != widget.event.status && _error != null)) {
      ActiveMediaCoordinator.unregisterVoicePlayer(oldWidget.event.eventId);
      _disposePlayer();
      _seedMetadataDuration();
      _syncVoiceRegistration();
    }
  }

  void _disposePlayer() {
    for (final subscription in _subscriptions) {
      subscription.cancel();
    }
    _subscriptions.clear();
    ActiveMediaCoordinator.release(_player);
    _player?.dispose();
    _player = null;
    _prepared?.cleanup();
    _prepared = null;
    _playing = false;
    _loading = false;
    _error = null;
    _position = Duration.zero;
  }

  @override
  void dispose() {
    ActiveMediaCoordinator.unregisterVoicePlayer(widget.event.eventId);
    ActiveMediaCoordinator.playbackSpeed.removeListener(_onSpeedChanged);
    _disposePlayer();
    super.dispose();
  }

  void _onSpeedChanged() {
    final player = _player;
    if (player != null) {
      unawaited(
        player
            .setRate(ActiveMediaCoordinator.playbackSpeed.value)
            .catchError((_) {}),
      );
    }
    if (mounted) setState(() {});
  }

  Future<void> _togglePlay() async {
    if (_loading) return;
    final existing = _player;
    if (existing != null) {
      if (_playing) {
        await existing.pause();
      } else {
        ActiveMediaCoordinator.activate(existing);
        if (_duration > Duration.zero && _position >= _duration) {
          await existing.seek(Duration.zero);
        }
        await existing.play();
      }
      return;
    }
    await _loadAndPlay();
  }

  Future<void> _loadAndPlay() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final prepared = await prepareMedia(widget.event);
      final player = Player();
      _subscriptions.add(
        player.stream.position.listen((position) {
          if (mounted) setState(() => _position = position);
        }),
      );
      _subscriptions.add(
        player.stream.duration.listen((duration) {
          if (mounted && duration > Duration.zero) {
            setState(() => _duration = duration);
          }
        }),
      );
      _subscriptions.add(
        player.stream.playing.listen((playing) {
          if (mounted) setState(() => _playing = playing);
        }),
      );
      _subscriptions.add(
        player.stream.completed.listen((completed) {
          if (completed && mounted) {
            setState(() {
              _playing = false;
              _position = Duration.zero;
            });
            if (_isVoice) {
              ActiveMediaCoordinator.onVoiceCompleted(widget.event.eventId);
            }
          }
        }),
      );
      ActiveMediaCoordinator.activate(player);
      await player.open(prepared.media, play: true);
      final rate = ActiveMediaCoordinator.playbackSpeed.value;
      if ((rate - 1.0).abs() > 0.01) {
        unawaited(player.setRate(rate).catchError((_) {}));
      }
      if (!mounted) {
        ActiveMediaCoordinator.release(player);
        await player.dispose();
        await prepared.cleanup();
        return;
      }
      setState(() {
        _prepared = prepared;
        _player = player;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error;
        _loading = false;
      });
    }
  }

  String _format(Duration duration) {
    final minutes = duration.inMinutes;
    final seconds = duration.inSeconds % 60;
    return '$minutes:${seconds.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final isVoice = widget.event.content.containsKey(
      'org.matrix.msc3245.voice',
    );
    final name = widget.event.body.isEmpty ? 'audio' : widget.event.body;
    final max = _duration.inMilliseconds.toDouble();
    final value = _position.inMilliseconds
        .clamp(0, max <= 0 ? 1 : max)
        .toDouble();
    final audioMeta = widget.event.content['org.matrix.msc1767.audio'];
    final rawWave = audioMeta is Map ? audioMeta['waveform'] : null;
    final waveform = rawWave is List
        ? rawWave.whereType<num>().map((n) => n.toDouble()).toList()
        : const <double>[];

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth.isFinite
            ? math.min(320.0, constraints.maxWidth)
            : 320.0;
        return Container(
          width: width,
          padding: const EdgeInsets.fromLTRB(10, 8, 10, 4),
          decoration: BoxDecoration(
            color: context.det.surfaceHigh,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: context.det.line),
          ),
          child: _error != null
              ? Row(
                  children: [
                    Icon(
                      Icons.error_outline,
                      size: 18,
                      color: context.det.danger,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.bodySmall,
                      ),
                    ),
                    TextButton(
                      onPressed: _loadAndPlay,
                      child: Text(context.l10n.retry),
                    ),
                  ],
                )
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        IconButton.filled(
                          onPressed: _loading ? null : _togglePlay,
                          icon: _loading
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : Icon(
                                  _playing ? Icons.pause : Icons.play_arrow,
                                  size: 20,
                                ),
                          style: IconButton.styleFrom(
                            backgroundColor: context.det.accent,
                            foregroundColor: context.det.accentInk,
                            disabledBackgroundColor: context.det.line,
                            minimumSize: const Size(38, 38),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              if (isVoice && waveform.isNotEmpty)
                                SizedBox(
                                  height: 22,
                                  child: Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.center,
                                    children: [
                                      for (
                                        var i = 0;
                                        i < math.min(waveform.length, 32);
                                        i++
                                      )
                                        Expanded(
                                          child: Padding(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 1,
                                            ),
                                            child: Container(
                                              height:
                                                  (waveform[i] / 1024.0 * 18.0)
                                                      .clamp(3.0, 20.0),
                                              decoration: BoxDecoration(
                                                color:
                                                    (max > 0 &&
                                                        i /
                                                                math.min(
                                                                  waveform
                                                                      .length,
                                                                  32,
                                                                ) <=
                                                            value / max)
                                                    ? context.det.accent
                                                    : context.det.textDim
                                                          .withValues(
                                                            alpha: 0.35,
                                                          ),
                                                borderRadius:
                                                    BorderRadius.circular(2),
                                              ),
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                )
                              else
                                Row(
                                  children: [
                                    if (isVoice) ...[
                                      Icon(
                                        Icons.mic_none,
                                        size: 14,
                                        color: context.det.accent,
                                      ),
                                      const SizedBox(width: 4),
                                    ],
                                    Expanded(
                                      child: Text(
                                        name,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: textTheme.bodySmall,
                                      ),
                                    ),
                                  ],
                                ),
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      '${_format(_position)} / ${_format(_duration)}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: textTheme.labelSmall,
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  InkWell(
                                    onTap: ActiveMediaCoordinator
                                        .cyclePlaybackSpeed,
                                    borderRadius: BorderRadius.circular(8),
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 6,
                                        vertical: 1.5,
                                      ),
                                      decoration: BoxDecoration(
                                        color:
                                            ActiveMediaCoordinator
                                                    .playbackSpeed
                                                    .value >
                                                1.05
                                            ? context.det.accent.withValues(
                                                alpha: 0.18,
                                              )
                                            : context.det.surface,
                                        borderRadius: BorderRadius.circular(8),
                                        border: Border.all(
                                          color:
                                              ActiveMediaCoordinator
                                                      .playbackSpeed
                                                      .value >
                                                  1.05
                                              ? context.det.accent.withValues(
                                                  alpha: 0.5,
                                                )
                                              : context.det.line,
                                        ),
                                      ),
                                      child: Text(
                                        formatPlaybackSpeed(
                                          ActiveMediaCoordinator
                                              .playbackSpeed
                                              .value,
                                        ),
                                        style: textTheme.labelSmall?.copyWith(
                                          fontSize: 10.5,
                                          fontWeight: FontWeight.w600,
                                          color:
                                              ActiveMediaCoordinator
                                                      .playbackSpeed
                                                      .value >
                                                  1.05
                                              ? context.det.accent
                                              : context.det.textDim,
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    SliderTheme(
                      data: SliderTheme.of(context).copyWith(
                        trackHeight: 2,
                        thumbShape: const RoundSliderThumbShape(
                          enabledThumbRadius: 5,
                        ),
                        overlayShape: const RoundSliderOverlayShape(
                          overlayRadius: 10,
                        ),
                      ),
                      child: Slider(
                        value: value,
                        max: max <= 0 ? 1 : max,
                        onChanged: max <= 0
                            ? null
                            : (position) => _player?.seek(
                                Duration(milliseconds: position.round()),
                              ),
                      ),
                    ),
                  ],
                ),
        );
      },
    );
  }
}

/// Interactive composer bar for previewing a recorded voice note before
/// sending or discarding it.
class VoicePreviewBar extends StatefulWidget {
  const VoicePreviewBar({
    super.key,
    required this.voice,
    required this.onDiscard,
    required this.onSend,
    this.sending = false,
  });

  final RecordedVoice voice;
  final VoidCallback onDiscard;
  final VoidCallback onSend;
  final bool sending;

  @override
  State<VoicePreviewBar> createState() => _VoicePreviewBarState();
}

class _VoicePreviewBarState extends State<VoicePreviewBar> {
  Player? _player;
  PreparedMedia? _prepared;
  bool _loading = false;
  bool _playing = false;
  Duration _position = Duration.zero;
  late Duration _duration = Duration(milliseconds: widget.voice.durationMs);
  final List<StreamSubscription<dynamic>> _subs = [];

  @override
  void dispose() {
    for (final sub in _subs) {
      sub.cancel();
    }
    ActiveMediaCoordinator.release(_player);
    _player?.dispose();
    _prepared?.cleanup();
    super.dispose();
  }

  Future<void> _togglePlay() async {
    if (_loading) return;
    final existing = _player;
    if (existing != null) {
      if (_playing) {
        await existing.pause();
      } else {
        ActiveMediaCoordinator.activate(existing);
        if (_duration > Duration.zero && _position >= _duration) {
          await existing.seek(Duration.zero);
        }
        await existing.play();
      }
      return;
    }
    setState(() => _loading = true);
    try {
      final prepared = await prepareMediaBytes(
        widget.voice.bytes,
        name: widget.voice.name,
        mimeType: widget.voice.mimeType,
      );
      final player = Player();
      _subs.add(
        player.stream.position.listen((pos) {
          if (mounted) setState(() => _position = pos);
        }),
      );
      _subs.add(
        player.stream.duration.listen((dur) {
          if (mounted && dur > Duration.zero) setState(() => _duration = dur);
        }),
      );
      _subs.add(
        player.stream.playing.listen((playing) {
          if (mounted) setState(() => _playing = playing);
        }),
      );
      _subs.add(
        player.stream.completed.listen((completed) {
          if (completed && mounted) {
            setState(() {
              _playing = false;
              _position = Duration.zero;
            });
          }
        }),
      );
      ActiveMediaCoordinator.activate(player);
      await player.open(prepared.media, play: true);
      if (!mounted) {
        ActiveMediaCoordinator.release(player);
        await player.dispose();
        await prepared.cleanup();
        return;
      }
      setState(() {
        _prepared = prepared;
        _player = player;
        _loading = false;
      });
    } on Object catch (e, s) {
      DetErrorLog.warn('media_players:945', e, s);
      if (mounted) setState(() => _loading = false);
    }
  }

  String _fmt(Duration d) {
    final m = d.inMinutes;
    final s = d.inSeconds % 60;
    return '$m:${s.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.det;
    final maxMs = math.max(1, _duration.inMilliseconds).toDouble();
    final progress = (_position.inMilliseconds / maxMs).clamp(0.0, 1.0);
    final bars = widget.voice.waveform.isNotEmpty
        ? widget.voice.waveform
        : List<int>.filled(24, 320);

    return Row(
      children: [
        Expanded(
          child: Container(
            height: 44,
            padding: const EdgeInsets.symmetric(horizontal: 6),
            decoration: BoxDecoration(
              color: palette.accent.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: palette.accent.withValues(alpha: 0.35)),
            ),
            child: Row(
              children: [
                IconButton(
                  tooltip: context.l10n.cancel,
                  onPressed: widget.sending ? null : widget.onDiscard,
                  icon: Icon(
                    Icons.delete_outline,
                    size: 19,
                    color: palette.danger,
                  ),
                  visualDensity: VisualDensity.compact,
                ),
                IconButton(
                  onPressed: _loading ? null : _togglePlay,
                  icon: _loading
                      ? SizedBox(
                          width: 15,
                          height: 15,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: palette.accent,
                          ),
                        )
                      : Icon(
                          _playing
                              ? Icons.pause_rounded
                              : Icons.play_arrow_rounded,
                          size: 22,
                          color: palette.accent,
                        ),
                  visualDensity: VisualDensity.compact,
                ),
                Expanded(
                  child: SizedBox(
                    height: 22,
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        final count = math.min(
                          bars.length,
                          math.max(12, (constraints.maxWidth / 5).floor()),
                        );
                        return Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: List.generate(count, (i) {
                            final sample = bars[(i * bars.length) ~/ count]
                                .clamp(100, 1024);
                            final h = 4.0 + (sample / 1024.0) * 16.0;
                            final played = (i / count) <= progress;
                            return Container(
                              width: 2.5,
                              height: h,
                              decoration: BoxDecoration(
                                color: played
                                    ? palette.accent
                                    : palette.textDim.withValues(alpha: 0.35),
                                borderRadius: BorderRadius.circular(2),
                              ),
                            );
                          }),
                        );
                      },
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  _fmt(_playing ? _position : _duration),
                  style: Theme.of(context).textTheme.labelSmall
                      ?.copyWith(fontFamily: 'monospace', color: palette.text),
                ),
                const SizedBox(width: 6),
              ],
            ),
          ),
        ),
        const SizedBox(width: 8),
        IconButton.filled(
          onPressed: widget.sending ? null : widget.onSend,
          tooltip: context.l10n.send,
          icon: widget.sending
              ? SizedBox(
                  width: 17,
                  height: 17,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: palette.accentInk,
                  ),
                )
              : const Icon(Icons.arrow_upward, size: 20),
          style: IconButton.styleFrom(
            backgroundColor: palette.accent,
            foregroundColor: palette.accentInk,
            minimumSize: const Size(44, 44),
            maximumSize: const Size(44, 44),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
          ),
        ),
      ],
    );
  }
}
