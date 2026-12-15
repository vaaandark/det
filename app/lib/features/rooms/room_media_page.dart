import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import '../../core/network_monitor.dart';
import '../../core/sliding_sync.dart';
import '../../l10n/l10n.dart';
import '../../ui/format.dart';
import '../../ui/theme.dart';
import '../../ui/toast.dart';
import '../chat/attachments.dart';
import '../chat/media_players.dart';

import '../../core/error_log.dart';

/// Filterable gallery of photos, videos, files, and audio clips shared in a
/// room. Uses the Matrix `Timeline` so both unencrypted and E2EE encrypted
/// rooms decrypt and paginate identically.
class RoomMediaPage extends StatefulWidget {
  const RoomMediaPage({super.key, required this.room});

  final Room room;

  @override
  State<RoomMediaPage> createState() => _RoomMediaPageState();
}

class _RoomMediaPageState extends State<RoomMediaPage> {
  Timeline? _timeline;
  bool _loading = true;
  bool _loadingMore = false;
  Object? _error;

  @override
  void initState() {
    super.initState();
    DetNetworkController.instance.reconnectEpoch.addListener(_onReconnected);
    _init();
  }

  @override
  void dispose() {
    DetNetworkController.instance.reconnectEpoch.removeListener(_onReconnected);
    _timeline?.cancelSubscriptions();
    _timeline = null;
    super.dispose();
  }

  void _onReconnected() {
    if (!mounted || _loading || _error == null) return;
    _init();
  }

  Future<void> _init() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final timeline = await widget.room.getTimeline(
        onUpdate: _refresh,
        onNewEvent: _refresh,
        onChange: (_) => _refresh(),
      );
      if (!mounted) {
        timeline.cancelSubscriptions();
        return;
      }
      final previous = _timeline;
      if (previous != null && !identical(previous, timeline)) {
        previous.cancelSubscriptions();
      }
      setState(() {
        _timeline = timeline;
        _loading = false;
      });
      // Pull a couple of older pages automatically when the recent cache has
      // very few media items so the gallery feels populated immediately.
      for (var round = 0; round < 2; round++) {
        if (!mounted || !timeline.canRequestHistory) break;
        if (_allMedia(timeline).length >= 12) break;
        await _loadMore();
      }
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error;
        _loading = false;
      });
    }
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  Future<void> _loadMore() async {
    final timeline = _timeline;
    if (timeline == null || _loadingMore || !timeline.canRequestHistory) return;
    setState(() => _loadingMore = true);
    try {
      await timeline.requestHistory(historyCount: 60);
    } catch (error) {
      if (mounted) {
        DetToast.show(context, context.l10n.historyLoadFailed('$error'));
      }
    } finally {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  Future<void> _refreshGallery() async {
    try {
      await SlidingSyncController.syncOnce(
        widget.room.client,
        timeout: const Duration(seconds: 10),
      );
    } on Object catch (e, s) {
      DetErrorLog.warn('room_media_page:115', e, s);
    }
    if (!mounted) return;
    if (_timeline == null) {
      await _init();
    } else {
      setState(() {});
    }
  }

  List<Event> _allMedia(Timeline timeline) {
    return timeline.events
        .where(
          (e) =>
              e.type == EventTypes.Message &&
              !e.redacted &&
              !e.isUnableToDecrypt &&
              (e.messageType == MessageTypes.Image ||
                  e.messageType == MessageTypes.Video ||
                  e.messageType == MessageTypes.File ||
                  e.messageType == MessageTypes.Audio),
        )
        .toList();
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.det;
    final timeline = _timeline;
    final media = timeline == null ? const <Event>[] : _allMedia(timeline);
    final visuals = media
        .where(
          (e) =>
              e.messageType == MessageTypes.Image ||
              e.messageType == MessageTypes.Video,
        )
        .toList();
    final files = media
        .where((e) => e.messageType == MessageTypes.File)
        .toList();
    final audios = media
        .where((e) => e.messageType == MessageTypes.Audio)
        .toList();
    final canMore = timeline?.canRequestHistory ?? false;

    return DefaultTabController(
      length: 3,
      child: Scaffold(
        backgroundColor: palette.ink,
        appBar: AppBar(
          title: Text(context.l10n.mediaGallery),
          bottom: TabBar(
            dividerColor: palette.line,
            indicatorColor: palette.accent,
            labelColor: palette.accent,
            unselectedLabelColor: palette.textDim,
            tabs: [
              Tab(text: '${context.l10n.mediaTabImages} (${visuals.length})'),
              Tab(text: '${context.l10n.mediaTabFiles} (${files.length})'),
              Tab(text: '${context.l10n.mediaTabAudio} (${audios.length})'),
            ],
          ),
        ),
        body: _loading
            ? const Center(
                child: SizedBox(
                  width: 24,
                  height: 24,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              )
            : _error != null
            ? Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '$_error',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: palette.danger),
                      ),
                      const SizedBox(height: 12),
                      FilledButton.tonal(
                        onPressed: _init,
                        child: Text(context.l10n.retry),
                      ),
                    ],
                  ),
                ),
              )
            : Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 860),
                  child: TabBarView(
                    children: [
                      _VisualsTab(
                        events: visuals,
                        canLoadMore: canMore,
                        loadingMore: _loadingMore,
                        onLoadMore: _loadMore,
                        onRefresh: _refreshGallery,
                      ),
                      _FilesTab(
                        events: files,
                        canLoadMore: canMore,
                        loadingMore: _loadingMore,
                        onLoadMore: _loadMore,
                        onRefresh: _refreshGallery,
                      ),
                      _AudioTab(
                        events: audios,
                        canLoadMore: canMore,
                        loadingMore: _loadingMore,
                        onLoadMore: _loadMore,
                        onRefresh: _refreshGallery,
                      ),
                    ],
                  ),
                ),
              ),
      ),
    );
  }
}

class _VisualsTab extends StatelessWidget {
  const _VisualsTab({
    required this.events,
    required this.canLoadMore,
    required this.loadingMore,
    required this.onLoadMore,
    required this.onRefresh,
  });

  final List<Event> events;
  final bool canLoadMore;
  final bool loadingMore;
  final VoidCallback onLoadMore;
  final Future<void> Function() onRefresh;

  @override
  Widget build(BuildContext context) {
    if (events.isEmpty) {
      return RefreshIndicator(
        onRefresh: onRefresh,
        child: _EmptyMediaView(
          canLoadMore: canLoadMore,
          loadingMore: loadingMore,
          onLoadMore: onLoadMore,
        ),
      );
    }
    final imageEvents = events
        .where((e) => e.messageType == MessageTypes.Image)
        .toList();
    return RefreshIndicator(
      onRefresh: onRefresh,
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.all(14),
            sliver: SliverGrid(
              delegate: SliverChildBuilderDelegate((context, index) {
                final event = events[index];
                if (event.messageType == MessageTypes.Video) {
                  return _VideoGridTile(event: event);
                }
                return Container(
                  decoration: BoxDecoration(
                    color: context.det.surface,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: context.det.line),
                  ),
                  clipBehavior: Clip.antiAlias,
                  alignment: Alignment.center,
                  child: AttachmentImage(
                    event: event,
                    maxWidth: 220,
                    maxHeight: 220,
                    galleryEvents: imageEvents,
                  ),
                );
              }, childCount: events.length),
              gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: 170,
                mainAxisSpacing: 10,
                crossAxisSpacing: 10,
                childAspectRatio: 1,
              ),
            ),
          ),
          if (canLoadMore)
            SliverToBoxAdapter(
              child: _LoadMoreFooter(
                loading: loadingMore,
                onPressed: onLoadMore,
              ),
            ),
        ],
      ),
    );
  }
}

class _VideoGridTile extends StatelessWidget {
  const _VideoGridTile({required this.event});

  final Event event;

  @override
  Widget build(BuildContext context) {
    final palette = context.det;
    return Material(
      color: palette.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: palette.line),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => showDialog<void>(
          context: context,
          builder: (dialogContext) => Dialog(
            backgroundColor: palette.surface,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AttachmentVideo(event: event),
                  const SizedBox(height: 8),
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      onPressed: () => Navigator.pop(dialogContext),
                      child: Text(dialogContext.l10n.close),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.play_circle_outline, size: 36, color: palette.accent),
              const SizedBox(height: 8),
              Text(
                event.body.isEmpty ? context.l10n.attachment : event.body,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.labelSmall,
              ),
              if (_videoMeta(event) case final meta?) ...[
                const SizedBox(height: 4),
                Text(
                  meta,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelSmall
                      ?.copyWith(fontSize: 10.5, color: palette.textDim),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  static String? _videoMeta(Event event) {
    final info = event.infoMap;
    final rawDur = info['duration'];
    final rawSize = info['size'];
    final durMs = rawDur is num && rawDur.isFinite ? rawDur.toInt() : null;
    final size = rawSize is num && rawSize.isFinite ? rawSize.toInt() : null;
    final parts = <String>[];
    if (durMs != null && durMs > 0) {
      final totalSec = durMs ~/ 1000;
      parts.add(
        '${totalSec ~/ 60}:${(totalSec % 60).toString().padLeft(2, '0')}',
      );
    }
    if (size != null && size > 0) {
      if (size >= 1024 * 1024) {
        parts.add('${(size / (1024 * 1024)).toStringAsFixed(1)} MB');
      } else {
        parts.add('${(size / 1024).round()} KB');
      }
    }
    return parts.isEmpty ? null : parts.join(' · ');
  }
}

class _FilesTab extends StatelessWidget {
  const _FilesTab({
    required this.events,
    required this.canLoadMore,
    required this.loadingMore,
    required this.onLoadMore,
    required this.onRefresh,
  });

  final List<Event> events;
  final bool canLoadMore;
  final bool loadingMore;
  final VoidCallback onLoadMore;
  final Future<void> Function() onRefresh;

  @override
  Widget build(BuildContext context) {
    if (events.isEmpty) {
      return RefreshIndicator(
        onRefresh: onRefresh,
        child: _EmptyMediaView(
          canLoadMore: canLoadMore,
          loadingMore: loadingMore,
          onLoadMore: onLoadMore,
        ),
      );
    }
    final locale = Localizations.localeOf(context).toString();
    return RefreshIndicator(
      onRefresh: onRefresh,
      child: ListView.separated(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 28),
        itemCount: events.length + (canLoadMore ? 1 : 0),
        separatorBuilder: (_, _) => const SizedBox(height: 10),
        itemBuilder: (context, index) {
          if (index == events.length) {
            return _LoadMoreFooter(loading: loadingMore, onPressed: onLoadMore);
          }
          final event = events[index];
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(left: 4, bottom: 4),
                child: Text(
                  '${eventSenderName(event)} · ${formatStamp(event.originServerTs, locale)}',
                  style: Theme.of(context).textTheme.labelSmall,
                ),
              ),
              AttachmentFileCard(event: event),
            ],
          );
        },
      ),
    );
  }
}

class _AudioTab extends StatelessWidget {
  const _AudioTab({
    required this.events,
    required this.canLoadMore,
    required this.loadingMore,
    required this.onLoadMore,
    required this.onRefresh,
  });

  final List<Event> events;
  final bool canLoadMore;
  final bool loadingMore;
  final VoidCallback onLoadMore;
  final Future<void> Function() onRefresh;

  @override
  Widget build(BuildContext context) {
    if (events.isEmpty) {
      return RefreshIndicator(
        onRefresh: onRefresh,
        child: _EmptyMediaView(
          canLoadMore: canLoadMore,
          loadingMore: loadingMore,
          onLoadMore: onLoadMore,
        ),
      );
    }
    final locale = Localizations.localeOf(context).toString();
    return RefreshIndicator(
      onRefresh: onRefresh,
      child: ListView.separated(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 28),
        itemCount: events.length + (canLoadMore ? 1 : 0),
        separatorBuilder: (_, _) => const SizedBox(height: 10),
        itemBuilder: (context, index) {
          if (index == events.length) {
            return _LoadMoreFooter(loading: loadingMore, onPressed: onLoadMore);
          }
          final event = events[index];
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(left: 4, bottom: 4),
                child: Text(
                  '${eventSenderName(event)} · ${formatStamp(event.originServerTs, locale)}',
                  style: Theme.of(context).textTheme.labelSmall,
                ),
              ),
              AttachmentAudio(event: event),
            ],
          );
        },
      ),
    );
  }
}

class _EmptyMediaView extends StatelessWidget {
  const _EmptyMediaView({
    required this.canLoadMore,
    required this.loadingMore,
    required this.onLoadMore,
  });

  final bool canLoadMore;
  final bool loadingMore;
  final VoidCallback onLoadMore;

  @override
  Widget build(BuildContext context) {
    return CustomScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      slivers: [
        SliverFillRemaining(
          hasScrollBody: false,
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.perm_media_outlined,
                  size: 38,
                  color: context.det.textDim.withValues(alpha: 0.5),
                ),
                const SizedBox(height: 10),
                Text(
                  context.l10n.noMediaFound,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                if (canLoadMore) ...[
                  const SizedBox(height: 12),
                  _LoadMoreFooter(loading: loadingMore, onPressed: onLoadMore),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _LoadMoreFooter extends StatelessWidget {
  const _LoadMoreFooter({required this.loading, required this.onPressed});

  final bool loading;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 14),
      child: Center(
        child: loading
            ? const SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : OutlinedButton(
                onPressed: onPressed,
                child: Text(context.l10n.loadMore),
              ),
      ),
    );
  }
}
