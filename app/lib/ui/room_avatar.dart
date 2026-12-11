import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import '../core/network_monitor.dart';
import 'format.dart';

/// Room avatar with a graceful initials fallback. Uses authenticated media.
class RoomAvatar extends StatelessWidget {
  const RoomAvatar({
    super.key,
    required this.room,
    this.size = 44,
    this.radius = 13,
  });

  final Room room;
  final double size;
  final double radius;

  @override
  Widget build(BuildContext context) {
    return MatrixAvatar(
      client: room.client,
      mxc: room.avatar,
      id: room.id,
      label: roomName(room),
      size: size,
      radius: radius,
    );
  }
}

/// User avatar with authenticated Matrix media and deterministic initials
/// fallback.
class UserAvatar extends StatelessWidget {
  const UserAvatar({
    super.key,
    required this.client,
    required this.userId,
    required this.displayName,
    this.avatarUrl,
    this.size = 36,
    this.radius = 11,
  });

  final Client client;
  final String userId;
  final String displayName;
  final Uri? avatarUrl;
  final double size;
  final double radius;

  @override
  Widget build(BuildContext context) {
    return MatrixAvatar(
      client: client,
      mxc: avatarUrl,
      id: userId,
      label: displayName,
      size: size,
      radius: radius,
    );
  }
}

/// Generic authenticated Matrix media avatar with initials fallback.
class MatrixAvatar extends StatefulWidget {
  const MatrixAvatar({
    super.key,
    required this.client,
    required this.id,
    required this.label,
    this.mxc,
    this.size = 44,
    this.radius = 13,
  });

  final Client client;
  final Uri? mxc;
  final String id;
  final String label;
  final double size;
  final double radius;

  @override
  State<MatrixAvatar> createState() => _MatrixAvatarState();
}

class _MatrixAvatarState extends State<MatrixAvatar> {
  Future<Uri>? _future;
  Uri? _lastUri;
  bool _failed = false;
  int _retryAttempt = 0;

  @override
  void initState() {
    super.initState();
    DetNetworkController.instance.reconnectEpoch.addListener(_onReconnect);
    _update();
  }

  @override
  void dispose() {
    DetNetworkController.instance.reconnectEpoch.removeListener(_onReconnect);
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant MatrixAvatar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.mxc != widget.mxc || oldWidget.size != widget.size) {
      _failed = false;
      _update();
    }
  }

  void _onReconnect() {
    if (!mounted || !_failed) return;
    final uri = _lastUri;
    if (uri != null) {
      final token = widget.client.accessToken;
      NetworkImage(
        uri.toString(),
        headers: token == null ? null : {'authorization': 'Bearer $token'},
      ).evict();
    }
    setState(() {
      _failed = false;
      _retryAttempt++;
      _update();
    });
  }

  void _update() {
    final mxc = widget.mxc;
    _future = mxc?.getThumbnailUri(
      widget.client,
      width: (widget.size * 3).round(),
      height: (widget.size * 3).round(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final fallback = InitialAvatar(
      id: widget.id,
      label: widget.label,
      size: widget.size,
      radius: widget.radius,
    );
    final future = _future;
    if (future == null) return fallback;

    final dpr = MediaQuery.devicePixelRatioOf(context);
    final cacheW = (widget.size * dpr).round().clamp(48, 384);

    return FutureBuilder<Uri>(
      future: future,
      builder: (context, snapshot) {
        final uri = snapshot.data;
        if (uri == null) return fallback;
        _lastUri = uri;
        final token = widget.client.accessToken;
        return ClipRRect(
          borderRadius: BorderRadius.circular(widget.radius),
          child: Image.network(
            uri.toString(),
            key: ValueKey('${uri.toString()}#$_retryAttempt'),
            width: widget.size,
            height: widget.size,
            cacheWidth: cacheW,
            fit: BoxFit.cover,
            gaplessPlayback: true,
            headers: token == null ? null : {'authorization': 'Bearer $token'},
            frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
              if (wasSynchronouslyLoaded || frame != null) {
                _failed = false;
                return child;
              }
              return fallback;
            },
            errorBuilder: (context, error, stack) {
              _failed = true;
              return fallback;
            },
          ),
        );
      },
    );
  }
}
