import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr/qr.dart';

import '../l10n/l10n.dart';
import 'adaptive_overlay.dart';
import 'theme.dart';

/// Pure-Dart QR code widget supporting both UTF-8 text (`matrix.to` links) and
/// raw binary payloads (Matrix cross-signing / device verification QR data).
class QrCodeView extends StatelessWidget {
  const QrCodeView.text({
    super.key,
    required String this.data,
    this.size = 216,
    this.errorCorrectLevel = QrErrorCorrectLevel.M,
  }) : bytes = null;

  const QrCodeView.bytes({
    super.key,
    required Uint8List this.bytes,
    this.size = 216,
    this.errorCorrectLevel = QrErrorCorrectLevel.L,
  }) : data = null;

  final String? data;
  final Uint8List? bytes;
  final double size;
  final int errorCorrectLevel;

  QrImage _buildImage() {
    final code = bytes != null
        ? QrCode.fromUint8List(
            data: bytes!,
            errorCorrectLevel: errorCorrectLevel,
          )
        : QrCode.fromData(
            data: data ?? '',
            errorCorrectLevel: errorCorrectLevel,
          );
    return QrImage(code);
  }

  @override
  Widget build(BuildContext context) {
    final qrImage = _buildImage();
    return Container(
      width: size,
      height: size,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: context.det.line),
      ),
      child: CustomPaint(
        painter: _QrPainter(qrImage),
        size: Size.square(size - 28),
      ),
    );
  }
}

class _QrPainter extends CustomPainter {
  const _QrPainter(this.qrImage);

  final QrImage qrImage;

  @override
  void paint(Canvas canvas, Size size) {
    final count = qrImage.moduleCount;
    if (count <= 0) return;
    final paint = Paint()
      ..color = const Color(0xFF0E1116)
      ..style = PaintingStyle.fill;
    final moduleSize = size.width / count;
    for (var y = 0; y < count; y++) {
      for (var x = 0; x < count; x++) {
        if (qrImage.isDark(y, x)) {
          canvas.drawRect(
            Rect.fromLTWH(
              x * moduleSize,
              y * moduleSize,
              moduleSize + 0.25,
              moduleSize + 0.25,
            ),
            paint,
          );
        }
      }
    }
  }

  @override
  bool shouldRepaint(covariant _QrPainter oldDelegate) => false;
}

/// Presents a scannable `matrix.to` QR code sheet for a user profile or room
/// with one-tap copy of the underlying link.
Future<void> showQrCodeSheet({
  required BuildContext context,
  required String title,
  required String subtitle,
  required String link,
  String? copiedMessage,
}) {
  return showAdaptiveSheet<void>(
    context: context,
    desktopMaxWidth: 380,
    showDragHandle: true,
    builder: (sheet) {
      final textTheme = Theme.of(sheet).textTheme;
      return SafeArea(
        top: false,
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            20,
            isDesktopUi(sheet) ? 16 : 4,
            20,
            22,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(title, style: textTheme.titleMedium),
              const SizedBox(height: 4),
              Text(
                subtitle,
                textAlign: TextAlign.center,
                style: textTheme.bodySmall,
              ),
              const SizedBox(height: 18),
              QrCodeView.text(data: link, size: 224),
              const SizedBox(height: 14),
              SelectableText(
                link,
                textAlign: TextAlign.center,
                style: textTheme.labelSmall?.copyWith(fontFamily: 'monospace'),
              ),
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: () async {
                    await Clipboard.setData(ClipboardData(text: link));
                    if (!sheet.mounted) return;
                    Navigator.pop(sheet);
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(copiedMessage ?? context.l10n.copied),
                      ),
                    );
                  },
                  icon: const Icon(Icons.copy, size: 17),
                  label: Text(sheet.l10n.copy),
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}
