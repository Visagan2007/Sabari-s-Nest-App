import 'package:barcode/barcode.dart';
import 'package:material_ui/material_ui.dart';

/// Paints a deterministic 1D or 2D barcode from [data] onto a [Canvas].
class EncodedBarcodePainter extends CustomPainter {
  const EncodedBarcodePainter({
    required this.data,
    required this.barcode,
    required this.color,
    this.padding = EdgeInsets.zero,
  });

  final String data;
  final Barcode barcode;
  final Color color;
  final EdgeInsets padding;

  @override
  void paint(Canvas canvas, Size size) {
    final trimmed = data.trim();
    if (trimmed.isEmpty ||
        size.isEmpty ||
        !size.width.isFinite ||
        !size.height.isFinite) {
      return;
    }

    final drawRect = padding.deflateRect(Offset.zero & size);
    if (drawRect.isEmpty ||
        !drawRect.width.isFinite ||
        !drawRect.height.isFinite) {
      return;
    }

    late final Iterable<BarcodeElement> elements;
    try {
      elements = barcode
          .make(
            trimmed,
            width: drawRect.width,
            height: drawRect.height,
            drawText: false,
          )
          .toList(growable: false);
    } on BarcodeException {
      return;
    }

    final paint = Paint()
      ..color = color
      ..isAntiAlias = false
      ..style = PaintingStyle.fill;

    for (final element in elements) {
      if (element is BarcodeBar && element.black && element.width > 0) {
        canvas.drawRect(
          Rect.fromLTWH(
            drawRect.left + element.left,
            drawRect.top + element.top,
            element.width,
            element.height,
          ),
          paint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant EncodedBarcodePainter oldDelegate) =>
      oldDelegate.data != data ||
      oldDelegate.barcode.name != barcode.name ||
      oldDelegate.color != color ||
      oldDelegate.padding != padding;
}
