import 'package:material_ui/material_ui.dart';

/// Animated, high-contrast rounded X mark rendered inside a Mercy Chart box.
class XMarkWidget extends StatelessWidget {
  const XMarkWidget({
    super.key,
    required this.visible,
    required this.color,
    this.size = 56,
  });

  final bool visible;
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) {
    return AnimatedScale(
      scale: visible ? 1.0 : 0.4,
      duration: const Duration(milliseconds: 280),
      curve: visible ? Curves.easeOutBack : Curves.easeIn,
      child: AnimatedOpacity(
        opacity: visible ? 1.0 : 0.0,
        duration: const Duration(milliseconds: 180),
        child: SizedBox(
          width: size,
          height: size,
          child: CustomPaint(painter: _XMarkPainter(color: color)),
        ),
      ),
    );
  }
}

class _XMarkPainter extends CustomPainter {
  const _XMarkPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final strokeWidth = (size.shortestSide * 0.16).clamp(6.0, 14.0);
    final inset = strokeWidth * 0.65;
    final paint = Paint()
      ..color = color
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;

    canvas.drawLine(
      Offset(inset, inset),
      Offset(size.width - inset, size.height - inset),
      paint,
    );
    canvas.drawLine(
      Offset(size.width - inset, inset),
      Offset(inset, size.height - inset),
      paint,
    );
  }

  @override
  bool shouldRepaint(_XMarkPainter oldDelegate) => oldDelegate.color != color;
}
