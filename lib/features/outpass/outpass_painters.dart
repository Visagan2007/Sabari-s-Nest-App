import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme.dart' show ThemeColors;

class DashedLinePainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final Paint paint = Paint()
      ..color = ThemeColors.borderCard
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke;

    double dashWidth = 5;
    double dashSpace = 3;
    double startX = 0;
    while (startX < size.width) {
      canvas.drawLine(
        Offset(startX, size.height / 2),
        Offset(startX + dashWidth, size.height / 2),
        paint,
      );
      startX += dashWidth + dashSpace;
    }
  }

  @override
  bool shouldRepaint(CustomPainter oldDelegate) => false;
}

class BarcodeCustomPainter extends CustomPainter {
  final Color color;
  const BarcodeCustomPainter({required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.fill;

    // Pattern of relative bar widths and gaps for realistic barcode
    const pattern = [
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

    double totalUnits = 0;
    for (int p in pattern) {
      totalUnits += p;
    }

    final unitWidth = size.width / totalUnits;
    double currentX = 0;
    bool isBar = true;

    for (int p in pattern) {
      final w = p * unitWidth;
      if (isBar) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(currentX, 0, w.clamp(1.0, 10.0), size.height),
            const Radius.circular(0.8),
          ),
          paint,
        );
      }
      currentX += w;
      isBar = !isBar;
    }
  }

  @override
  bool shouldRepaint(covariant BarcodeCustomPainter oldDelegate) =>
      oldDelegate.color != color;
}
