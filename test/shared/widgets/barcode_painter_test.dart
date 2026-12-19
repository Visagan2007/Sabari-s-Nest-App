import 'package:barcode/barcode.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/shared/widgets/barcode_painter.dart';
import 'package:material_ui/material_ui.dart';

class _RecordingCanvas implements Canvas {
  final List<Rect> rects = [];

  @override
  void drawRect(Rect rect, Paint paint) {
    rects.add(rect);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  group('EncodedBarcodePainter', () {
    test('skips painting for empty, whitespace, or invalid sizes', () {
      final painter = EncodedBarcodePainter(
        data: '   ',
        barcode: Barcode.code128(),
        color: Colors.black,
      );
      final canvas = _RecordingCanvas();
      painter.paint(canvas, const Size(200, 40));
      expect(canvas.rects, isEmpty);

      final validPainter = EncodedBarcodePainter(
        data: '#OUT-1234',
        barcode: Barcode.qrCode(),
        color: Colors.black,
      );
      for (final size in const [
        Size.zero,
        Size(0, 56),
        Size(56, 0),
        Size(-10, 56),
        Size(double.infinity, 56),
      ]) {
        final badCanvas = _RecordingCanvas();
        validPainter.paint(badCanvas, size);
        expect(badCanvas.rects, isEmpty, reason: 'Expected no draw for $size');
      }
    });

    test('renders distinct Code 128 bar geometries for distinct tokens', () {
      final canvasA = _RecordingCanvas();
      final canvasB = _RecordingCanvas();

      EncodedBarcodePainter(
        data: '#OUT-AAAAAAAA',
        barcode: Barcode.code128(),
        color: Colors.black,
      ).paint(canvasA, const Size(240, 38));

      EncodedBarcodePainter(
        data: '#OUT-ZZZZZZZZ',
        barcode: Barcode.code128(),
        color: Colors.black,
      ).paint(canvasB, const Size(240, 38));

      expect(canvasA.rects, isNotEmpty);
      expect(canvasB.rects, isNotEmpty);
      expect(canvasA.rects, isNot(equals(canvasB.rects)));

      for (final rect in [...canvasA.rects, ...canvasB.rects]) {
        expect(rect.left, greaterThanOrEqualTo(-1e-6));
        expect(rect.right, lessThanOrEqualTo(240 + 1e-6));
        expect(rect.top, greaterThanOrEqualTo(-1e-6));
        expect(rect.bottom, lessThanOrEqualTo(38 + 1e-6));
      }
    });

    test('renders distinct QR matrices for distinct resident IDs', () {
      final canvasA = _RecordingCanvas();
      final canvasB = _RecordingCanvas();

      EncodedBarcodePainter(
        data: 'SN-RES:resident-alpha',
        barcode: Barcode.qrCode(),
        color: Colors.black,
        padding: const EdgeInsets.all(2),
      ).paint(canvasA, const Size(56, 56));

      EncodedBarcodePainter(
        data: 'SN-RES:resident-omega',
        barcode: Barcode.qrCode(),
        color: Colors.black,
        padding: const EdgeInsets.all(2),
      ).paint(canvasB, const Size(56, 56));

      expect(canvasA.rects, isNotEmpty);
      expect(canvasB.rects, isNotEmpty);
      expect(canvasA.rects, isNot(equals(canvasB.rects)));
      for (final rect in canvasA.rects) {
        expect(rect.left, greaterThanOrEqualTo(2 - 1e-6));
        expect(rect.right, lessThanOrEqualTo(54 + 1e-6));
        expect(rect.top, greaterThanOrEqualTo(2 - 1e-6));
        expect(rect.bottom, lessThanOrEqualTo(54 + 1e-6));
      }
    });

    test('handles unencodable characters without throwing', () {
      final canvas = _RecordingCanvas();
      EncodedBarcodePainter(
        data: 'emoji-\u{1F600}',
        barcode: Barcode.code128(),
        color: Colors.black,
      ).paint(canvas, const Size(200, 38));
      expect(canvas.rects, isEmpty);
    });

    test('shouldRepaint compares data, barcode type, color, and padding', () {
      final base = EncodedBarcodePainter(
        data: 'A',
        barcode: Barcode.code128(),
        color: Colors.black,
      );
      final same = EncodedBarcodePainter(
        data: 'A',
        barcode: Barcode.code128(),
        color: Colors.black,
      );
      final diffData = EncodedBarcodePainter(
        data: 'B',
        barcode: Barcode.code128(),
        color: Colors.black,
      );
      final diffType = EncodedBarcodePainter(
        data: 'A',
        barcode: Barcode.qrCode(),
        color: Colors.black,
      );
      final diffColor = EncodedBarcodePainter(
        data: 'A',
        barcode: Barcode.code128(),
        color: Colors.white,
      );

      expect(base.shouldRepaint(same), isFalse);
      expect(base.shouldRepaint(diffData), isTrue);
      expect(base.shouldRepaint(diffType), isTrue);
      expect(base.shouldRepaint(diffColor), isTrue);
    });
  });
}
