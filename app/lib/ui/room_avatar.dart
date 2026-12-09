import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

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

  @override
  void initState() {
    super.initState();
    _update();
  }

  @override
  void didUpdateWidget(covariant MatrixAvatar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.mxc != widget.mxc || oldWidget.size != widget.size) {
      _update();
    }
  }

  void _update() {
    final mxc = widget.mxc;
    _future = mxc?.getThumbnailUri(
      widget.client,
      width: (widget.size * 2).round(),
      height: (widget.size * 2).round(),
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

    return FutureBuilder<Uri>(
      future: future,
      builder: (context, snapshot) {
        final uri = snapshot.data;
        if (uri == null) return fallback;
        return ClipRRect(
          borderRadius: BorderRadius.circular(widget.radius),
          child: Image.network(
            uri.toString(),
            width: widget.size,
            height: widget.size,
            fit: BoxFit.cover,
            headers: {'authorization': 'Bearer ${widget.client.accessToken}'},
            frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
              if (wasSynchronouslyLoaded || frame != null) return child;
              return fallback;
            },
            errorBuilder: (context, error, stack) => fallback,
          ),
        );
      },
    );
  }
}
