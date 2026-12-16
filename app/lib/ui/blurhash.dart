import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import 'theme.dart';

const String _kBase83Chars =
    r'0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz#$%*+,-.:;=?@[]^_{|}~';

final List<int> _kBase83Lookup = _buildBase83Lookup();

List<int> _buildBase83Lookup() {
  final table = List<int>.filled(128, -1);
  for (var i = 0; i < _kBase83Chars.length; i++) {
    table[_kBase83Chars.codeUnitAt(i)] = i;
  }
  return table;
}

int _decode83(String str, int start, int end) {
  var value = 0;
  for (var i = start; i < end; i++) {
    final code = str.codeUnitAt(i);
    if (code >= 128) return -1;
    final digit = _kBase83Lookup[code];
    if (digit < 0) return -1;
    value = value * 83 + digit;
  }
  return value;
}

double _srgbToLinear(int value) {
  final v = value / 255.0;
  if (v <= 0.04045) return v / 12.92;
  return math.pow((v + 0.055) / 1.055, 2.4).toDouble();
}

int _linearToSrgb(double value) {
  final v = value.clamp(0.0, 1.0);
  if (v <= 0.0031308) {
    return (v * 12.92 * 255.0 + 0.5).floor().clamp(0, 255);
  }
  return ((1.055 * math.pow(v, 1.0 / 2.4) - 0.055) * 255.0 + 0.5).floor().clamp(
    0,
    255,
  );
}

double _signPow(double value, double exp) =>
    math.pow(value.abs(), exp).toDouble() * (value < 0 ? -1.0 : 1.0);

/// Decodes a standard BlurHash string (`xyz.amorgan.blurhash` in Matrix image
/// `info`) into a compact RGBA8888 pixel buffer of [width] × [height].
///
/// Returns `null` when [hash] is malformed or dimensions are invalid.
Uint8List? decodeBlurHashRgba(
  String hash, {
  int width = 32,
  int height = 32,
  double punch = 1.0,
}) {
  if (hash.length < 6 || width <= 0 || height <= 0) return null;

  final sizeFlag = _decode83(hash, 0, 1);
  if (sizeFlag < 0) return null;
  final numY = (sizeFlag ~/ 9) + 1;
  final numX = (sizeFlag % 9) + 1;
  if (hash.length != 4 + 2 * numX * numY) return null;

  final quantisedMax = _decode83(hash, 1, 2);
  if (quantisedMax < 0) return null;
  final maxValue = ((quantisedMax + 1) / 166.0) * punch;

  final count = numX * numY;
  final rComp = Float64List(count);
  final gComp = Float64List(count);
  final bComp = Float64List(count);

  final dc = _decode83(hash, 2, 6);
  if (dc < 0) return null;
  rComp[0] = _srgbToLinear(dc >> 16);
  gComp[0] = _srgbToLinear((dc >> 8) & 255);
  bComp[0] = _srgbToLinear(dc & 255);

  for (var i = 1; i < count; i++) {
    final ac = _decode83(hash, 4 + i * 2, 6 + i * 2);
    if (ac < 0) return null;
    final quantR = ac ~/ (19 * 19);
    final quantG = (ac ~/ 19) % 19;
    final quantB = ac % 19;
    rComp[i] = _signPow((quantR - 9) / 9.0, 2.0) * maxValue;
    gComp[i] = _signPow((quantG - 9) / 9.0, 2.0) * maxValue;
    bComp[i] = _signPow((quantB - 9) / 9.0, 2.0) * maxValue;
  }

  // Precompute cosine tables so inner loop is pure multiply-accumulate.
  final cosX = Float64List(width * numX);
  for (var x = 0; x < width; x++) {
    final base = x * numX;
    for (var i = 0; i < numX; i++) {
      cosX[base + i] = math.cos(math.pi * x * i / width);
    }
  }
  final cosY = Float64List(height * numY);
  for (var y = 0; y < height; y++) {
    final base = y * numY;
    for (var j = 0; j < numY; j++) {
      cosY[base + j] = math.cos(math.pi * y * j / height);
    }
  }

  final pixels = Uint8List(width * height * 4);
  var offset = 0;
  for (var y = 0; y < height; y++) {
    final yBase = y * numY;
    for (var x = 0; x < width; x++) {
      final xBase = x * numX;
      var r = 0.0;
      var g = 0.0;
      var b = 0.0;
      for (var j = 0; j < numY; j++) {
        final cy = cosY[yBase + j];
        final row = j * numX;
        for (var i = 0; i < numX; i++) {
          final basis = cosX[xBase + i] * cy;
          final idx = row + i;
          r += rComp[idx] * basis;
          g += gComp[idx] * basis;
          b += bComp[idx] * basis;
        }
      }
      pixels[offset++] = _linearToSrgb(r);
      pixels[offset++] = _linearToSrgb(g);
      pixels[offset++] = _linearToSrgb(b);
      pixels[offset++] = 255;
    }
  }
  return pixels;
}

const int _kMaxCachedBlurHashes = 64;
final Map<String, ui.Image> _blurHashCache = <String, ui.Image>{};
final Map<String, Future<ui.Image?>> _blurHashInFlight =
    <String, Future<ui.Image?>>{};

/// Clears cached decoded BlurHash textures (used in tests or memory cleanup).
void clearBlurHashCache() {
  for (final image in _blurHashCache.values) {
    image.dispose();
  }
  _blurHashCache.clear();
  _blurHashInFlight.clear();
}

Future<ui.Image?> _decodeBlurHashImage(String hash, int width, int height) {
  final key = '$hash|$width|$height';
  final cached = _blurHashCache.remove(key);
  if (cached != null) {
    _blurHashCache[key] = cached;
    return Future<ui.Image?>.value(cached);
  }
  final pending = _blurHashInFlight[key];
  if (pending != null) return pending;

  final rgba = decodeBlurHashRgba(hash, width: width, height: height);
  if (rgba == null) return Future<ui.Image?>.value(null);

  final completer = Completer<ui.Image?>();
  ui.decodeImageFromPixels(rgba, width, height, ui.PixelFormat.rgba8888, (
    ui.Image image,
  ) {
    _blurHashInFlight.remove(key);
    _blurHashCache[key] = image;
    while (_blurHashCache.length > _kMaxCachedBlurHashes) {
      final oldestKey = _blurHashCache.keys.first;
      _blurHashCache.remove(oldestKey)?.dispose();
    }
    if (!completer.isCompleted) completer.complete(image);
  });
  _blurHashInFlight[key] = completer.future;
  return completer.future;
}

/// Renders a soft progressive BlurHash placeholder while an image downloads.
class BlurHashPlaceholder extends StatefulWidget {
  const BlurHashPlaceholder({
    super.key,
    required this.hash,
    this.width,
    this.height,
    this.child,
  });

  final String? hash;
  final double? width;
  final double? height;
  final Widget? child;

  @override
  State<BlurHashPlaceholder> createState() => _BlurHashPlaceholderState();
}

class _BlurHashPlaceholderState extends State<BlurHashPlaceholder> {
  ui.Image? _image;

  int get _decodeW => 24;

  int get _decodeH {
    final w = widget.width;
    final h = widget.height;
    if (w != null && h != null && w > 0 && h > 0) {
      return (24 * h / w).round().clamp(12, 36);
    }
    return 24;
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant BlurHashPlaceholder oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.hash != widget.hash) {
      _image = null;
      _load();
    }
  }

  void _load() {
    final hash = widget.hash?.trim();
    if (hash == null || hash.length < 6) return;
    final key = '$hash|$_decodeW|$_decodeH';
    final cached = _blurHashCache[key];
    if (cached != null) {
      _image = cached;
      return;
    }
    _decodeBlurHashImage(hash, _decodeW, _decodeH).then((img) {
      if (!mounted || img == null) return;
      if (widget.hash?.trim() == hash) {
        setState(() => _image = img);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final img = _image;
    return SizedBox(
      width: widget.width,
      height: widget.height,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (img != null)
            RawImage(
              image: img,
              fit: BoxFit.cover,
              filterQuality: FilterQuality.low,
            )
          else
            ColoredBox(color: context.det.surfaceHigh),
          if (widget.child != null) widget.child!,
        ],
      ),
    );
  }
}
