import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import '../../core/sliding_sync.dart';
import '../../l10n/l10n.dart';
import '../../ui/room_avatar.dart';
import '../../ui/theme.dart';

/// Opens a dialog to search the user directory or enter a Matrix ID and start
/// (or jump to an existing) direct message room. Returns the resulting room ID.
Future<String?> showStartDmDialog({
  required BuildContext context,
  required Client client,
}) {
  return showDialog<String>(
    context: context,
    builder: (_) => _StartDmDialog(client: client),
  );
}

class _StartDmDialog extends StatefulWidget {
  const _StartDmDialog({required this.client});

  final Client client;

  @override
  State<_StartDmDialog> createState() => _StartDmDialogState();
}

class _StartDmDialogState extends State<_StartDmDialog> {
  final _controller = TextEditingController();
  Timer? _debounce;
  List<Profile> _results = const [];
  bool _searching = false;
  bool _starting = false;
  String? _error;

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _onChanged(String value) {
    _debounce?.cancel();
    final term = value.trim();
    if (term.isEmpty) {
      setState(() {
        _results = const [];
        _searching = false;
        _error = null;
      });
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 280), () => _search(term));
  }

  Future<void> _search(String term) async {
    if (!mounted) return;
    setState(() {
      _searching = true;
      _error = null;
    });
    try {
      final response = await widget.client.searchUserDirectory(term, limit: 15);
      if (!mounted) return;
      final selfId = widget.client.userID;
      setState(() {
        _results = response.results
            .where((profile) => profile.userId != selfId)
            .toList();
        _searching = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _results = const [];
        _searching = false;
      });
    }
  }

  String? _directCandidate() {
    final raw = _controller.text.trim();
    if (raw.isEmpty) return null;
    if (raw.startsWith('@') && raw.contains(':')) return raw;
    if (!raw.contains(' ') && !raw.contains(':')) {
      final domain = widget.client.userID?.domain;
      if (domain != null && domain.isNotEmpty) return '@$raw:$domain';
    }
    return null;
  }

  Future<void> _start(String userId) async {
    if (_starting) return;
    setState(() {
      _starting = true;
      _error = null;
    });
    try {
      final roomId = await widget.client.startDirectChat(UserId(userId));
      if (widget.client.getRoomById(roomId) == null) {
        try {
          await widget.client
              .waitForRoomInSync(roomId, join: true)
              .timeout(const Duration(seconds: 6));
        } catch (_) {
          await SlidingSyncController.syncOnce(widget.client)
              .catchError((_) {});
        }
      }
      if (!mounted) return;
      Navigator.pop(context, roomId.toString());
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _starting = false;
        _error = '$error';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.det;
    final textTheme = Theme.of(context).textTheme;
    final candidate = _directCandidate();
    final showCandidate =
        candidate != null &&
        candidate != widget.client.userID &&
        !_results.any((p) => p.userId == candidate);

    final availableH =
        MediaQuery.sizeOf(context).height -
        MediaQuery.viewInsetsOf(context).bottom;
    final listMaxHeight = (availableH * 0.34).clamp(110.0, 280.0);

    return AlertDialog(
      title: Text(context.l10n.startDirectChat),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _controller,
              autofocus: true,
              enabled: !_starting,
              textInputAction: TextInputAction.search,
              onChanged: _onChanged,
              onSubmitted: (_) {
                if (_results.isNotEmpty) {
                  _start(_results.first.userId);
                } else if (candidate != null) {
                  _start(candidate);
                }
              },
              decoration: InputDecoration(
                isDense: true,
                hintText: context.l10n.startDirectChatHint,
                prefixIcon: const Icon(Icons.person_search_outlined, size: 20),
                suffixIcon: _searching || _starting
                    ? const Padding(
                        padding: EdgeInsets.all(12),
                        child: SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                      )
                    : _controller.text.isNotEmpty
                    ? IconButton(
                        tooltip: context.l10n.clearSearch,
                        onPressed: () {
                          _controller.clear();
                          _onChanged('');
                        },
                        icon: const Icon(Icons.close, size: 17),
                      )
                    : null,
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 10),
              Text(
                _error!,
                style: textTheme.bodySmall?.copyWith(color: palette.danger),
              ),
            ],
            const SizedBox(height: 10),
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: listMaxHeight),
              child: ListView(
                shrinkWrap: true,
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                children: [
                  if (showCandidate)
                    ListTile(
                      contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                      leading: UserAvatar(
                        client: widget.client,
                        userId: candidate,
                        displayName: candidate.replaceFirst('@', ''),
                        size: 36,
                        radius: 10,
                      ),
                      title: Text(
                        candidate,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(context.l10n.startDirectChat),
                      trailing: Icon(
                        Icons.arrow_forward,
                        size: 18,
                        color: palette.accent,
                      ),
                      onTap: _starting ? null : () => _start(candidate),
                    ),
                  for (final profile in _results)
                    ListTile(
                      contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                      leading: UserAvatar(
                        client: widget.client,
                        userId: profile.userId,
                        displayName:
                            profile.displayName?.trim().isNotEmpty == true
                            ? profile.displayName!
                            : profile.userId,
                        avatarUrl: profile.avatarUrl,
                        size: 36,
                        radius: 10,
                      ),
                      title: Text(
                        profile.displayName?.trim().isNotEmpty == true
                            ? profile.displayName!
                            : profile.userId,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(
                        profile.userId,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      onTap: _starting ? null : () => _start(profile.userId),
                    ),
                  if (!_searching &&
                      _controller.text.trim().isNotEmpty &&
                      _results.isEmpty &&
                      !showCandidate)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 16),
                      child: Center(
                        child: Text(
                          context.l10n.noUsersFound,
                          style: textTheme.bodySmall,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _starting ? null : () => Navigator.pop(context),
          child: Text(context.l10n.cancel),
        ),
      ],
    );
  }
}
