import 'dart:math' as math;

import 'package:barcode/barcode.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/motion.dart';
import 'barcode_painter.dart';

final Barcode _qrBarcode = Barcode.qrCode();

/// Displays a high-contrast, full-screen scannable QR code modal.
///
/// Renders pure `#000000` modules on a `#FFFFFF` card with a generous quiet
/// zone and targets `280x280` logical pixels on standard phones while scaling
/// safely down on very narrow viewports.
Future<void> showExpandedQrDialog(
  BuildContext context, {
  required String data,
  required String title,
  String? subtitle,
}) {
  return showMotionDialog<void>(
    context: context,
    builder: (dialogContext) => Dialog(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.transparent,
      insetPadding: const EdgeInsets.all(16),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final maxWidth = constraints.maxWidth.isFinite
                ? constraints.maxWidth
                : MediaQuery.sizeOf(context).width - 32;
            final maxHeight = constraints.maxHeight.isFinite
                ? constraints.maxHeight
                : MediaQuery.sizeOf(context).height - 32;
            final qrDimension = math.min(
              280.0,
              math.max(180.0, math.min(maxWidth - 56.0, maxHeight - 180.0)),
            );

            return SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              title,
                              style: const TextStyle(
                                color: Color(0xFF111816),
                                fontSize: 18,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            if (subtitle != null && subtitle.trim().isNotEmpty)
                              Text(
                                subtitle,
                                style: const TextStyle(
                                  color: Color(0xFF3E4C46),
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                          ],
                        ),
                      ),
                      MotionPress(
                        enabled: true,
                        child: IconButton(
                          tooltip: 'Close QR code',
                          style: IconButton.styleFrom(
                            backgroundColor: const Color(0xFFEEF2F0),
                            minimumSize: const Size(48, 48),
                          ),
                          icon: const Icon(
                            Icons.close,
                            color: Color(0xFF111816),
                            size: 24,
                          ),
                          onPressed: () => Navigator.pop(dialogContext),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: const Color(0xFFD9E1DD)),
                    ),
                    child: SizedBox.square(
                      dimension: qrDimension,
                      child: CustomPaint(
                        key: const ValueKey('expanded-qr-code'),
                        painter: EncodedBarcodePainter(
                          data: data,
                          barcode: _qrBarcode,
                          color: Colors.black,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  const Text(
                    'Present this screen to the gate scanner',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Color(0xFF3E4C46), fontSize: 12),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    ),
  );
}
