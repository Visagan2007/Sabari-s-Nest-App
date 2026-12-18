import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

class DashedLinePainter extends CustomPainter {
  const DashedLinePainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 ||
        size.height < 0 ||
        !size.width.isFinite ||
        !size.height.isFinite) {
      return;
    }

    final paint = Paint()
      ..color = color
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke;

    const dashWidth = 5.0;
    const dashSpace = 3.0;
    var startX = 0.0;
    final y = size.height / 2;

    while (startX < size.width) {
      final endX = math.min(startX + dashWidth, size.width);
      canvas.drawLine(Offset(startX, y), Offset(endX, y), paint);
      startX += dashWidth + dashSpace;
    }
  }

  @override
  bool shouldRepaint(covariant DashedLinePainter oldDelegate) =>
      oldDelegate.color != color;
}

class BarcodeCustomPainter extends CustomPainter {
  const BarcodeCustomPainter({required this.color});

  final Color color;

  // Pattern of relative bar widths and gaps for realistic barcode
  static const List<int> _pattern = [
    3,
    1,
    2,
    2,
    4,
    1,
    2,
    3,
    1,
    4,
    2,
    1,
    3,
    2,
    1,
    2,
    4,
    1,
    2,
    3,
    1,
    2,
    3,
    4,
    1,
    2,
    1,
    3,
    2,
    4,
    1,
    2,
    3,
    1,
    2,
    4,
    2,
    1,
    3,
    2,
    4,
    1,
    2,
    1,
    3,
    2,
    1,
    4,
    2,
    3,
    1,
    2,
    1,
    4,
    3,
    2,
    1,
    2,
    4,
    1,
  ];

  static const int _totalUnits = 132;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty || !size.width.isFinite || !size.height.isFinite) {
      return;
    }

    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.fill;

    final unitWidth = size.width / _totalUnits;
    var currentX = 0.0;
    var isBar = true;

    for (final p in _pattern) {
      final remaining = size.width - currentX;
      if (remaining <= 0) break;
      final w = p * unitWidth;
      if (isBar) {
        final barWidth = math.min(w, remaining);
        if (barWidth > 0) {
          canvas.drawRRect(
            RRect.fromRectAndRadius(
              Rect.fromLTWH(currentX, 0, barWidth, size.height),
              Radius.circular(math.min(0.8, barWidth / 2)),
            ),
            paint,
          );
        }
      }
      currentX += w;
      isBar = !isBar;
    }
  }

  @override
  bool shouldRepaint(covariant BarcodeCustomPainter oldDelegate) =>
      oldDelegate.color != color;
}
