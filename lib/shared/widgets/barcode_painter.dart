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

  static final Paint _paint = Paint()
    ..isAntiAlias = false
    ..style = PaintingStyle.fill;

  static final Map<(Size, String, String, EdgeInsets), List<Rect>> _rectCache =
      <(Size, String, String, EdgeInsets), List<Rect>>{};

  List<Rect> _rectsFor(Size size, Rect drawRect, String trimmed) {
    final key = (size, trimmed, barcode.name, padding);
    final cached = _rectCache[key];
    if (cached != null) return cached;

    final rects = <Rect>[];
    try {
      for (final element in barcode.make(
        trimmed,
        width: drawRect.width,
        height: drawRect.height,
        drawText: false,
      )) {
        if (element is BarcodeBar && element.black && element.width > 0) {
          rects.add(
            Rect.fromLTWH(
              drawRect.left + element.left,
              drawRect.top + element.top,
              element.width,
              element.height,
            ),
          );
        }
      }
    } on BarcodeException {
      return const <Rect>[];
    }

    if (_rectCache.length >= 16) {
      _rectCache.remove(_rectCache.keys.first);
    }
    return _rectCache[key] = List<Rect>.unmodifiable(rects);
  }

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

    final rects = _rectsFor(size, drawRect, trimmed);
    if (rects.isEmpty) return;

    _paint.color = color;
    for (final rect in rects) {
      canvas.drawRect(rect, _paint);
    }
  }

  @override
  bool shouldRepaint(covariant EncodedBarcodePainter oldDelegate) =>
      oldDelegate.data != data ||
      oldDelegate.barcode.name != barcode.name ||
      oldDelegate.color != color ||
      oldDelegate.padding != padding;
}
