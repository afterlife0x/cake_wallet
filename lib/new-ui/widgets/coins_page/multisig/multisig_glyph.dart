import "package:flutter/material.dart";

/// The multisig mark: three signers joined to one another.
class MultisigGlyph extends StatelessWidget {
  const MultisigGlyph({required this.color, super.key, this.size = 24});

  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) => CustomPaint(
        size: Size.square(size),
        painter: _MultisigGlyphPainter(color),
      );
}

class _MultisigGlyphPainter extends CustomPainter {
  _MultisigGlyphPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width;
    final points = [
      Offset(s * 0.5, s * 0.2),
      Offset(s * 0.2, s * 0.75),
      Offset(s * 0.8, s * 0.75),
    ];
    final line = Paint()
      ..color = color
      ..strokeWidth = s * 0.08
      ..strokeCap = StrokeCap.round;
    for (var i = 0; i < points.length; i++) {
      canvas.drawLine(points[i], points[(i + 1) % points.length], line);
    }
    final dot = Paint()..color = color;
    for (final point in points) {
      canvas.drawCircle(point, s * 0.15, dot);
    }
  }

  @override
  bool shouldRepaint(_MultisigGlyphPainter old) => old.color != color;
}
