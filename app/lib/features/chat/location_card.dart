import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb;
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../l10n/l10n.dart';
import '../../ui/theme.dart';
import '../../ui/toast.dart';

import '../../core/error_log.dart';

typedef SharedLocation = ({
  double latitude,
  double longitude,
  String? description,
  Duration? liveDuration,
});

/// Dialog for sharing a coordinate. On platforms with a location provider the
/// current GPS position can be filled in; manual coordinates work everywhere.
Future<SharedLocation?> showShareLocationDialog(BuildContext context) {
  return showDialog<SharedLocation>(
    context: context,
    builder: (_) => const _ShareLocationDialog(),
  );
}

class _ShareLocationDialog extends StatefulWidget {
  const _ShareLocationDialog();

  @override
  State<_ShareLocationDialog> createState() => _ShareLocationDialogState();
}

class _ShareLocationDialogState extends State<_ShareLocationDialog> {
  final _latitude = TextEditingController();
  final _longitude = TextEditingController();
  final _description = TextEditingController();
  String? _error;
  bool _locating = false;
  Duration? _liveDuration;

  bool get _supportsGps =>
      kIsWeb ||
      defaultTargetPlatform == TargetPlatform.android ||
      defaultTargetPlatform == TargetPlatform.iOS ||
      defaultTargetPlatform == TargetPlatform.macOS ||
      defaultTargetPlatform == TargetPlatform.windows;

  Future<void> _useCurrentLocation() async {
    if (_locating) return;
    final l10n = context.l10n;
    setState(() {
      _locating = true;
      _error = null;
    });
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        throw Exception(l10n.locationServiceDisabled);
      }
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        throw Exception(l10n.locationPermissionDenied);
      }
      Position position;
      try {
        position = await Geolocator.getCurrentPosition(
          locationSettings: const LocationSettings(
            accuracy: LocationAccuracy.high,
            timeLimit: Duration(seconds: 12),
          ),
        );
      } on Object catch (e, s) {
        DetErrorLog.warn('location_card:77', e, s);
        final fallback = await Geolocator.getLastKnownPosition();
        if (fallback == null) rethrow;
        position = fallback;
      }
      if (!mounted) return;
      _latitude.text = position.latitude.toStringAsFixed(6);
      _longitude.text = position.longitude.toStringAsFixed(6);
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = l10n.actionFailed('$error'));
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  @override
  void dispose() {
    _latitude.dispose();
    _longitude.dispose();
    _description.dispose();
    super.dispose();
  }

  void _submit() {
    final latitude = double.tryParse(_latitude.text.trim());
    final longitude = double.tryParse(_longitude.text.trim());
    if (latitude == null ||
        longitude == null ||
        latitude < -90 ||
        latitude > 90 ||
        longitude < -180 ||
        longitude > 180) {
      setState(() => _error = context.l10n.locationInvalid);
      return;
    }
    final description = _description.text.trim();
    Navigator.pop<SharedLocation>(context, (
      latitude: latitude,
      longitude: longitude,
      description: description.isEmpty ? null : description,
      liveDuration: _liveDuration,
    ));
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(context.l10n.shareLocation),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _latitude,
                    autofocus: true,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                      signed: true,
                    ),
                    decoration: InputDecoration(
                      labelText: context.l10n.latitude,
                      hintText: '37.7749',
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    controller: _longitude,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                      signed: true,
                    ),
                    decoration: InputDecoration(
                      labelText: context.l10n.longitude,
                      hintText: '-122.4194',
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _description,
              decoration: InputDecoration(
                labelText: context.l10n.locationDescription,
              ),
            ),
            if (_supportsGps) ...[
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: _locating ? null : _useCurrentLocation,
                  icon: _locating
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.my_location, size: 18),
                  label: Text(context.l10n.useCurrentLocation),
                ),
              ),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerLeft,
                child: Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    ChoiceChip(
                      label: Text(context.l10n.liveLocationOnce),
                      selected: _liveDuration == null,
                      onSelected: (_) => setState(() => _liveDuration = null),
                    ),
                    ChoiceChip(
                      label: Text(context.l10n.liveLocation15m),
                      selected: _liveDuration == const Duration(minutes: 15),
                      onSelected: (_) => setState(
                        () => _liveDuration = const Duration(minutes: 15),
                      ),
                    ),
                    ChoiceChip(
                      label: Text(context.l10n.liveLocation1h),
                      selected: _liveDuration == const Duration(hours: 1),
                      onSelected: (_) => setState(
                        () => _liveDuration = const Duration(hours: 1),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  _error!,
                  style: TextStyle(color: context.det.danger, fontSize: 12),
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(context.l10n.cancel),
        ),
        FilledButton(
          onPressed: _submit,
          child: Text(context.l10n.shareLocation),
        ),
      ],
    );
  }
}

class LocationCard extends StatelessWidget {
  const LocationCard({super.key, required this.event});

  final Event event;

  ({double latitude, double longitude})? get _coordinates {
    final location = event.content['org.matrix.msc3488.location'];
    final raw = location is Map && location['uri'] is String
        ? location['uri'] as String
        : event.content['geo_uri'];
    if (raw is! String || !raw.startsWith('geo:')) return null;
    final coords = raw.substring(4).split(';').first.split(',');
    if (coords.length < 2) return null;
    final latitude = double.tryParse(coords[0]);
    final longitude = double.tryParse(coords[1]);
    if (latitude == null || longitude == null) return null;
    return (latitude: latitude, longitude: longitude);
  }

  Future<void> _open(BuildContext context) async {
    final coords = _coordinates;
    if (coords == null) return;
    final lat = coords.latitude.toString();
    final lon = coords.longitude.toString();
    final label = event.body.trim();

    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      final query = label.isNotEmpty ? '$lat,$lon($label)' : '$lat,$lon';
      final geoUri = Uri(
        scheme: 'geo',
        path: '$lat,$lon',
        queryParameters: {'q': query},
      );
      try {
        if (await launchUrl(geoUri, mode: LaunchMode.externalApplication)) {
          return;
        }
      } on Object catch (e, s) {
        DetErrorLog.warn('location_card:278', e, s);
      }
    }

    final uri = Uri.https('www.openstreetmap.org', '/', {
      'mlat': lat,
      'mlon': lon,
    });
    try {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } on Object catch (e, s) {
      DetErrorLog.warn('location_card:287', e, s);
      // No URL handler available.
    }
  }

  Future<void> _copyCoordinates(BuildContext context, String text) async {
    HapticFeedback.selectionClick();
    await Clipboard.setData(ClipboardData(text: text));
    if (!context.mounted) return;
    DetToast.show(context, context.l10n.copied);
  }

  @override
  Widget build(BuildContext context) {
    final coords = _coordinates;
    final isBeacon = event.type == 'org.matrix.msc3672.beacon';
    final rawBody = event.content['body'];
    final locationObj = event.content['org.matrix.msc3488.location'];
    final locDesc = locationObj is Map && locationObj['description'] is String
        ? (locationObj['description'] as String).trim()
        : '';
    final description = locDesc.isNotEmpty
        ? locDesc
        : (rawBody is String ? rawBody.trim() : '');
    final coordinateText = coords == null
        ? null
        : '${coords.latitude.toStringAsFixed(5)}, '
              '${coords.longitude.toStringAsFixed(5)}';
    final showDescription =
        description.isNotEmpty && description != coordinateText;
    return Container(
      constraints: const BoxConstraints(maxWidth: 340),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: context.det.surfaceHigh,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: context.det.line),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: 118,
            child: Stack(
              fit: StackFit.expand,
              children: [
                CustomPaint(
                  painter: _MapPainter(
                    line: context.det.line,
                    road: context.det.textDim.withValues(alpha: 0.35),
                  ),
                ),
                Center(
                  child: Icon(
                    isBeacon ? Icons.my_location_rounded : Icons.location_on,
                    size: 38,
                    color: context.det.accent,
                  ),
                ),
                if (isBeacon)
                  Positioned(
                    top: 8,
                    left: 8,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: context.det.accent,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        context.l10n.location,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (showDescription)
                  Text(
                    description,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                if (coordinateText != null)
                  GestureDetector(
                    onLongPress: () =>
                        _copyCoordinates(context, coordinateText),
                    child: Text(
                      coordinateText,
                      style: Theme.of(context).textTheme.labelSmall,
                    ),
                  ),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton.icon(
                    onPressed: coords == null ? null : () => _open(context),
                    icon: const Icon(Icons.open_in_new, size: 15),
                    label: Text(context.l10n.openInMaps),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _MapPainter extends CustomPainter {
  const _MapPainter({required this.line, required this.road});

  final Color line;
  final Color road;

  @override
  void paint(Canvas canvas, Size size) {
    final grid = Paint()
      ..color = line
      ..strokeWidth = 1;
    for (var x = 0.0; x < size.width; x += 26) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), grid);
    }
    for (var y = 0.0; y < size.height; y += 26) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), grid);
    }
    final roads = Paint()
      ..color = road
      ..strokeWidth = 7
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(
      Offset(-20, size.height * 0.72),
      Offset(size.width + 20, size.height * 0.28),
      roads,
    );
    canvas.drawLine(
      Offset(size.width * 0.28, -20),
      Offset(size.width * 0.58, size.height + 20),
      roads,
    );
  }

  @override
  bool shouldRepaint(covariant _MapPainter oldDelegate) =>
      oldDelegate.line != line || oldDelegate.road != road;
}
