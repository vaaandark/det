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
  bool _loading = true;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant AttachmentVideo oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.event.eventId != widget.event.eventId ||
        (oldWidget.event.status != widget.event.status && _error != null)) {
      _disposePlayer();
      _load();
    }
  }

  void _disposePlayer() {
    _player?.dispose();
    _player = null;
    _controller = null;
    _prepared?.cleanup();
    _prepared = null;
  }

  @override
  void dispose() {
    _disposePlayer();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final prepared = await prepareMedia(widget.event);
      final player = Player();
      final controller = VideoController(player);
      await player.open(prepared.media, play: false);
      if (!mounted) {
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

  double get _aspectRatio {
    final info = widget.event.infoMap;
    final width = (info['w'] as num?)?.toDouble();
    final height = (info['h'] as num?)?.toDouble();
    if (width != null && height != null && height > 0) {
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
        final height = (width / _aspectRatio)
            .clamp(140.0, widget.maxHeight)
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
              onPressed: _load,
              icon: const Icon(Icons.refresh, size: 16),
              label: Text(context.l10n.retry),
            ),
          );
        }

        return ClipRRect(
          borderRadius: BorderRadius.circular(14),
          child: SizedBox(
            width: width,
            height: height,
            child: _loading || _controller == null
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
                                onPressed: () => _player!.play(),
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
  bool _loading = true;
  Object? _error;
  bool _playing = false;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  final List<StreamSubscription<dynamic>> _subscriptions = [];

  @override
  void initState() {
    super.initState();
    final metaMs = (widget.event.infoMap['duration'] as num?)?.toInt();
    if (metaMs != null && metaMs > 0) {
      _duration = Duration(milliseconds: metaMs);
    }
    _load();
  }

  @override
  void didUpdateWidget(covariant AttachmentAudio oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.event.eventId != widget.event.eventId ||
        (oldWidget.event.status != widget.event.status && _error != null)) {
      _disposePlayer();
      _load();
    }
  }

  void _disposePlayer() {
    for (final subscription in _subscriptions) {
      subscription.cancel();
    }
    _subscriptions.clear();
    _player?.dispose();
    _player = null;
    _prepared?.cleanup();
    _prepared = null;
  }

  @override
  void dispose() {
    _disposePlayer();
    super.dispose();
  }

  Future<void> _load() async {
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
          if (mounted) setState(() => _duration = duration);
        }),
      );
      _subscriptions.add(
        player.stream.playing.listen((playing) {
          if (mounted) setState(() => _playing = playing);
        }),
      );
      await player.open(prepared.media, play: false);
      if (!mounted) {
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
                      onPressed: _load,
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
                          onPressed: _loading || _player == null
                              ? null
                              : () => _playing
                                    ? _player!.pause()
                                    : _player!.play(),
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
                              Text(
                                '${_format(_position)} / ${_format(_duration)}',
                                style: textTheme.labelSmall,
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
