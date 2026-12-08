import 'package:material_ui/material_ui.dart';

/// Two vertical bars in a rounded square: the determinant notation, reduced.
class DetMark extends StatelessWidget {
  const DetMark({super.key, this.size = 32, this.color, this.strokeWidth});

  final double size;
  final Color? color;
  final double? strokeWidth;

  @override
  Widget build(BuildContext context) {
    final paint = color ?? Theme.of(context).colorScheme.primary;
    final stroke = strokeWidth ?? (size * 0.07).clamp(1.2, 3.0).toDouble();
    final barWidth = (size * 0.11).clamp(2.0, 6.0).toDouble();
    final barHeight = size * 0.5;

    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        border: Border.all(color: paint, width: stroke),
        borderRadius: BorderRadius.circular(size * 0.22),
      ),
      child: Center(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _bar(barWidth, barHeight, paint),
            SizedBox(width: size * 0.16),
            _bar(barWidth, barHeight, paint),
          ],
        ),
      ),
    );
  }

  Widget _bar(double width, double height, Color color) {
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(width / 2),
      ),
    );
  }
}

/// "det" wordmark with a tighter, heavier feel than the body text.
class DetWordmark extends StatelessWidget {
  const DetWordmark({super.key, this.size = 22, this.color});

  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return Text(
      'det',
      style: TextStyle(
        fontSize: size,
        fontWeight: FontWeight.w700,
        letterSpacing: -size * 0.04,
        height: 1,
        color: color ?? Theme.of(context).textTheme.titleLarge?.color,
      ),
    );
  }
}
