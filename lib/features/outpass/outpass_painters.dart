import 'dart:math' as math;

import 'package:barcode/barcode.dart';
import 'package:material_ui/material_ui.dart';

class DashedLinePainter extends CustomPainter {
  const DashedLinePainter({required this.color});

  final Color color;

  static final Paint _paint = Paint()
    ..strokeWidth = 2
    ..style = PaintingStyle.stroke;

  static final Map<Size, List<(Offset, Offset)>> _segmentCache =
      <Size, List<(Offset, Offset)>>{};

  static List<(Offset, Offset)> _segmentsFor(Size size) {
    final cached = _segmentCache[size];
    if (cached != null) return cached;

    const dashWidth = 5.0;
    const dashSpace = 3.0;
    var startX = 0.0;
    final y = size.height / 2;
    final segments = <(Offset, Offset)>[];

    while (startX < size.width) {
      final endX = math.min(startX + dashWidth, size.width);
      segments.add((Offset(startX, y), Offset(endX, y)));
      startX += dashWidth + dashSpace;
    }

    if (_segmentCache.length >= 8) {
      _segmentCache.remove(_segmentCache.keys.first);
    }
    return _segmentCache[size] = List<(Offset, Offset)>.unmodifiable(segments);
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 ||
        size.height < 0 ||
        !size.width.isFinite ||
        !size.height.isFinite) {
      return;
    }

    _paint.color = color;
    for (final (p1, p2) in _segmentsFor(size)) {
      canvas.drawLine(p1, p2, _paint);
    }
  }

  @override
  bool shouldRepaint(covariant DashedLinePainter oldDelegate) =>
      oldDelegate.color != color;
}

class BarcodeCustomPainter extends CustomPainter {
  const BarcodeCustomPainter({required this.color, this.data});

  final Color color;
  final String? data;

  static final Barcode _code128 = Barcode.code128();
  static final Paint _paint = Paint()..style = PaintingStyle.fill;
  static final Map<(Size, String), List<RRect>> _barCache =
      <(Size, String), List<RRect>>{};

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

  static List<RRect> _barsFor(Size size, String payload) {
    final key = (size, payload);
    final cached = _barCache[key];
    if (cached != null) return cached;

    List<RRect>? bars;
    if (payload.isNotEmpty) {
      try {
        final encoded = <RRect>[];
        for (final element in _code128.make(
          payload,
          width: size.width,
          height: size.height,
          drawText: false,
        )) {
          if (element is BarcodeBar && element.black && element.width > 0) {
            final left = element.left.clamp(0.0, size.width);
            final maxW = size.width - left;
            if (maxW <= 0) continue;
            final barWidth = math.min(element.width, maxW);
            encoded.add(
              RRect.fromRectAndRadius(
                Rect.fromLTWH(left, element.top, barWidth, element.height),
                Radius.circular(math.min(0.8, barWidth / 2)),
              ),
            );
          }
        }
        if (encoded.isNotEmpty) {
          bars = List<RRect>.unmodifiable(encoded);
        }
      } on BarcodeException {
        // Fall back to decorative pattern if unencodable text is supplied.
      }
    }

    if (bars == null) {
      final fallback = <RRect>[];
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
            fallback.add(
              RRect.fromRectAndRadius(
                Rect.fromLTWH(currentX, 0, barWidth, size.height),
                Radius.circular(math.min(0.8, barWidth / 2)),
              ),
            );
          }
        }
        currentX += w;
        isBar = !isBar;
      }
      bars = List<RRect>.unmodifiable(fallback);
    }

    if (_barCache.length >= 16) {
      _barCache.remove(_barCache.keys.first);
    }
    return _barCache[key] = bars;
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty || !size.width.isFinite || !size.height.isFinite) {
      return;
    }

    _paint.color = color;
    final payload = data?.trim() ?? '';
    for (final rrect in _barsFor(size, payload)) {
      canvas.drawRRect(rrect, _paint);
    }
  }

  @override
  bool shouldRepaint(covariant BarcodeCustomPainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.data != data;
}
