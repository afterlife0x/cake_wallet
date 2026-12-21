import "dart:math" as math;

import "package:flutter/widgets.dart";
import "package:nearby_protocol/nearby_protocol.dart";

// The verification code alphabet: 16 monoline shapes in 4 colors, the
// [nearbySymbolCount] symbols of the code. Each symbol carries 6 bits
// (shape = index % 16, color = index ~/ 16), so 5 symbols carry 30 bits.
// Every symbol can also be said aloud, for example "blue diamond".

/// Names of the 16 shapes, in the order of [NearbySymbol.index] % 16.
const nearbyShapeNames = <String>[
  "circle", "square", "triangle", "diamond", "hexagon", "star", "target", "cross", //
  "moon", "drop", "heart", "bolt", "arrow", "waves", "leaf", "dome",
];

/// The 4 colors, in the order of [NearbySymbol.index] ~/ 16.
const nearbySymbolColors = <Color>[
  Color(0xFFFFB52E), // amber
  Color(0xFF45AEFF), // blue
  Color(0xFFFF6A1A), // orange
  Color(0xFFF1ECF7), // white
];

const nearbySymbolColorNames = <String>["amber", "blue", "orange", "white"];

/// The spoken name of a symbol, for screen readers.
String nearbySymbolName(int index) {
  final i = index % nearbySymbolCount;
  return "${nearbySymbolColorNames[i ~/ 16]} ${nearbyShapeNames[i % 16]}";
}

/// One symbol of the verification code, drawn as a vector monoline icon.
class NearbySymbol extends StatelessWidget {
  const NearbySymbol({required this.index, this.size = 40, super.key});

  final int index;
  final double size;

  @override
  Widget build(BuildContext context) => Semantics(
        label: nearbySymbolName(index),
        child: CustomPaint(
          size: Size.square(size),
          painter: _SymbolPainter(index % nearbySymbolCount),
        ),
      );
}

class _SymbolPainter extends CustomPainter {
  _SymbolPainter(this.index);
  final int index;

  @override
  void paint(Canvas canvas, Size size) {
    final color = nearbySymbolColors[index ~/ 16];
    canvas.scale(size.width / 24, size.height / 24);
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round
      ..isAntiAlias = true;
    final shape = index % 16;
    if (shape == 6) {
      canvas.drawCircle(const Offset(12, 12), 8, stroke);
      canvas.drawCircle(const Offset(12, 12), 2.6, Paint()..color = color);
      return;
    }
    canvas.drawPath(_shape(shape), stroke);
  }

  static Path _polygon(
    int sides,
    double radius,
    double rotation, {
    Offset center = const Offset(12, 12),
    double? inner,
  }) {
    final points = inner == null ? sides : sides * 2;
    final path = Path();
    for (var i = 0; i < points; i++) {
      final angle = rotation + i * math.pi * 2 / points;
      final r = inner != null && i.isOdd ? inner : radius;
      final p = center + Offset(r * math.cos(angle), r * math.sin(angle));
      i == 0 ? path.moveTo(p.dx, p.dy) : path.lineTo(p.dx, p.dy);
    }
    return path..close();
  }

  static Path _shape(int shape) {
    switch (shape) {
      case 0:
        return Path()..addOval(Rect.fromCircle(center: const Offset(12, 12), radius: 8.4));
      case 1:
        return Path()..addRRect(RRect.fromLTRBR(4.4, 4.4, 19.6, 19.6, const Radius.circular(3.2)));
      case 2:
        return Path()
          ..moveTo(12, 4.4)
          ..lineTo(20.4, 19)
          ..lineTo(3.6, 19)
          ..close();
      case 3:
        return Path()
          ..moveTo(12, 3)
          ..lineTo(21, 12)
          ..lineTo(12, 21)
          ..lineTo(3, 12)
          ..close();
      case 4:
        return _polygon(6, 9, math.pi / 6);
      case 5:
        return _polygon(5, 9.6, -math.pi / 2, center: const Offset(12, 12.8), inner: 4.2);
      case 7:
        return Path()
          ..moveTo(9.6, 3.6)
          ..lineTo(14.4, 3.6)
          ..lineTo(14.4, 9.6)
          ..lineTo(20.4, 9.6)
          ..lineTo(20.4, 14.4)
          ..lineTo(14.4, 14.4)
          ..lineTo(14.4, 20.4)
          ..lineTo(9.6, 20.4)
          ..lineTo(9.6, 14.4)
          ..lineTo(3.6, 14.4)
          ..lineTo(3.6, 9.6)
          ..lineTo(9.6, 9.6)
          ..close();
      case 8:
        return Path()
          ..moveTo(15.2, 3.4)
          ..arcToPoint(
            const Offset(20.6, 15.4),
            radius: const Radius.circular(8.8),
            largeArc: true,
            clockwise: false,
          )
          ..arcToPoint(const Offset(15.2, 3.4), radius: const Radius.circular(7))
          ..close();
      case 9:
        return Path()
          ..moveTo(12, 2.8)
          ..cubicTo(12, 2.8, 5.2, 10.4, 5.2, 14.6)
          ..arcToPoint(
            const Offset(18.8, 14.6),
            radius: const Radius.circular(6.8),
            clockwise: false,
          )
          ..cubicTo(18.8, 10.4, 12, 2.8, 12, 2.8)
          ..close();
      case 10:
        return Path()
          ..moveTo(12, 20.4)
          ..cubicTo(12, 20.4, 3.4, 15, 3.4, 9.2)
          ..arcToPoint(const Offset(12, 6.8), radius: const Radius.circular(4.6))
          ..arcToPoint(const Offset(20.6, 9.2), radius: const Radius.circular(4.6))
          ..cubicTo(20.6, 15, 12, 20.4, 12, 20.4)
          ..close();
      case 11:
        return Path()
          ..moveTo(13.8, 2.6)
          ..lineTo(5, 13.6)
          ..lineTo(11.4, 13.6)
          ..lineTo(9.8, 21.4)
          ..lineTo(19, 10.2)
          ..lineTo(12.4, 10.2)
          ..close();
      case 12:
        return Path()
          ..moveTo(12, 3.2)
          ..lineTo(20.6, 11.8)
          ..lineTo(15.2, 11.8)
          ..lineTo(15.2, 20.8)
          ..lineTo(8.8, 20.8)
          ..lineTo(8.8, 11.8)
          ..lineTo(3.4, 11.8)
          ..close();
      case 13:
        final path = Path();
        for (final y in [9.6, 15.6]) {
          path
            ..moveTo(3.4, y)
            ..cubicTo(6.3, y - 4, 9.1, y - 4, 12, y)
            ..cubicTo(14.9, y + 4, 17.7, y + 4, 20.6, y);
        }
        return path;
      case 14:
        return Path()
          ..moveTo(4.4, 19.6)
          ..cubicTo(4.4, 10, 10.2, 4.4, 19.6, 4.4)
          ..cubicTo(19.6, 14, 14, 19.6, 4.4, 19.6)
          ..close();
      default:
        return Path()
          ..moveTo(3.4, 17.2)
          ..arcToPoint(const Offset(20.6, 17.2), radius: const Radius.circular(8.6))
          ..close();
    }
  }

  @override
  bool shouldRepaint(_SymbolPainter oldDelegate) => oldDelegate.index != index;
}
