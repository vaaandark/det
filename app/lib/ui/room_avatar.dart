import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import 'format.dart';

/// Room avatar with a graceful initials fallback. Uses authenticated media.
class RoomAvatar extends StatefulWidget {
  const RoomAvatar({
    super.key,
    required this.room,
    this.size = 46,
    this.radius = 15,
  });

  final Room room;
  final double size;
  final double radius;

  @override
  State<RoomAvatar> createState() => _RoomAvatarState();
}

class _RoomAvatarState extends State<RoomAvatar> {
  Future<Uri>? _future;

  @override
  void initState() {
    super.initState();
    _update();
  }

  @override
  void didUpdateWidget(covariant RoomAvatar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.room.avatar != widget.room.avatar) _update();
  }

  void _update() {
    final mxc = widget.room.avatar;
    _future = mxc?.getThumbnailUri(
      widget.room.client,
      width: (widget.size * 2).round(),
      height: (widget.size * 2).round(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final fallback = InitialAvatar(
      id: widget.room.id,
      label: roomName(widget.room),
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
            headers: {
              'authorization': 'Bearer ${widget.room.client.accessToken}',
            },
            errorBuilder: (context, error, stack) => fallback,
          ),
        );
      },
    );
  }
}
