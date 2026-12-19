import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/features/outpass/outpass_painters.dart';
import 'package:material_ui/material_ui.dart';

class _RecordingCanvas implements Canvas {
  final List<(Offset p1, Offset p2)> lines = [];
  final List<RRect> rrects = [];

  @override
  void drawLine(Offset p1, Offset p2, Paint paint) {
    lines.add((p1, p2));
  }

  @override
  void drawRRect(RRect rrect, Paint paint) {
    rrects.add(rrect);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  group('DashedLinePainter', () {
    test('returns immediately when width is non-positive', () {
      const painter = DashedLinePainter(color: Colors.grey);
      for (final size in const [Size.zero, Size(0, 10), Size(-5, 4)]) {
        final canvas = _RecordingCanvas();
        painter.paint(canvas, size);
        expect(canvas.lines, isEmpty, reason: 'Expected no draw for $size');
      }
    });

    test('clamps final dash endX to size.width', () {
      const painter = DashedLinePainter(color: Colors.grey);
      const size = Size(10, 4); // dashes: [0..5], [8..10] (clamped from 13)
      final canvas = _RecordingCanvas();

      painter.paint(canvas, size);

      expect(canvas.lines, hasLength(2));
      expect(canvas.lines[0].$1, const Offset(0, 2));
      expect(canvas.lines[0].$2, const Offset(5, 2));
      expect(canvas.lines[1].$1, const Offset(8, 2));
      expect(canvas.lines[1].$2, const Offset(10, 2));
      for (final (p1, p2) in canvas.lines) {
        expect(p1.dx, greaterThanOrEqualTo(0));
        expect(p2.dx, lessThanOrEqualTo(size.width));
      }
    });

    test('shouldRepaint reflects color changes', () {
      const first = DashedLinePainter(color: Colors.grey);
      const same = DashedLinePainter(color: Colors.grey);
      const changed = DashedLinePainter(color: Colors.blue);

      expect(first.shouldRepaint(same), isFalse);
      expect(first.shouldRepaint(changed), isTrue);
    });
  });

  group('BarcodeCustomPainter', () {
    test('returns immediately for empty sizes without drawing', () {
      const painter = BarcodeCustomPainter(color: Colors.black);
      for (final size in const [
        Size.zero,
        Size(0, 38),
        Size(120, 0),
        Size(-10, 20),
      ]) {
        final canvas = _RecordingCanvas();
        painter.paint(canvas, size);
        expect(canvas.rrects, isEmpty, reason: 'Expected no draw for $size');
      }
    });

    test('clamps narrow bar widths without overlapping gaps or bounds', () {
      const painter = BarcodeCustomPainter(color: Colors.black);
      const size = Size(66, 38); // unitWidth = 0.5
      final canvas = _RecordingCanvas();

      painter.paint(canvas, size);

      expect(canvas.rrects, isNotEmpty);
      var previousRight = 0.0;
      for (final rrect in canvas.rrects) {
        expect(rrect.left, greaterThanOrEqualTo(previousRight - 1e-6));
        expect(rrect.right, lessThanOrEqualTo(size.width + 1e-6));
        expect(rrect.width, lessThanOrEqualTo(2.0 + 1e-6));
        previousRight = rrect.right;
      }
    });

    test('scales bars proportionally on wide viewports within bounds', () {
      const painter = BarcodeCustomPainter(color: Colors.black);
      const size = Size(1320, 38); // unitWidth = 10.0, max bar p=4 -> 40.0
      final canvas = _RecordingCanvas();

      painter.paint(canvas, size);

      expect(canvas.rrects.any((r) => r.width > 10.0), isTrue);
      for (final rrect in canvas.rrects) {
        expect(rrect.left, greaterThanOrEqualTo(0));
        expect(rrect.right, lessThanOrEqualTo(size.width + 1e-6));
      }
    });

    test('shouldRepaint reflects color and data changes', () {
      const first = BarcodeCustomPainter(color: Colors.black, data: '#OUT-1');
      const same = BarcodeCustomPainter(color: Colors.black, data: '#OUT-1');
      const otherColor = BarcodeCustomPainter(
        color: Colors.white,
        data: '#OUT-1',
      );
      const otherData = BarcodeCustomPainter(
        color: Colors.black,
        data: '#OUT-2',
      );

      expect(first.shouldRepaint(same), isFalse);
      expect(first.shouldRepaint(otherColor), isTrue);
      expect(first.shouldRepaint(otherData), isTrue);
    });

    test('encodes distinct Code 128 bars when data is supplied', () {
      const painterA = BarcodeCustomPainter(
        color: Colors.black,
        data: '#OUT-AAA111',
      );
      const painterB = BarcodeCustomPainter(
        color: Colors.black,
        data: '#OUT-ZZZ999',
      );
      final canvasA = _RecordingCanvas();
      final canvasB = _RecordingCanvas();

      painterA.paint(canvasA, const Size(240, 38));
      painterB.paint(canvasB, const Size(240, 38));

      expect(canvasA.rrects, isNotEmpty);
      expect(canvasB.rrects, isNotEmpty);
      expect(canvasA.rrects, isNot(equals(canvasB.rrects)));
    });
  });
}
