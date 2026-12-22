import 'package:barcode/barcode.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme.dart';
import '../../shared/glass/frosted_glass_card.dart';
import '../../shared/utils/bed_number.dart';
import '../../shared/widgets/barcode_painter.dart';
import '../../shared/widgets/qr_code_dialog.dart';
import '../home/curfew_policy.dart';

/// Resident Digital ID pass card embedded on the profile screen.
class ProfileDigitalIdCard extends StatelessWidget {
  const ProfileDigitalIdCard({
    super.key,
    required this.name,
    required this.userId,
    required this.roomNo,
    required this.bedNo,
    this.signedToken,
  });

  static final Barcode _qrBarcode = Barcode.qrCode();

  final String name;
  final String userId;
  final String? roomNo;
  final String? bedNo;

  /// Optional server-signed `SN2.` digital ID token; falls back to `SN-RES:<uid>`.
  final String? signedToken;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final isDark = palette.isDark;
    final residentId = userId.isEmpty
        ? '—'
        : userId
              .substring(0, userId.length < 8 ? userId.length : 8)
              .toUpperCase();
    final assignmentLabel = switch ((roomNo, bedNo)) {
      (final r?, final b?) => 'Room $r • Bed ${normalizedBedNumber(b)}',
      (final r?, null) => 'Room $r',
      _ => 'Room not assigned',
    };

    return FrostedGlassCard(
      useBlur: false,
      padding: const EdgeInsets.all(16),
      borderRadius: 16,
      gradient: LinearGradient(
        colors: isDark
            ? [palette.cardColor, palette.cardColor]
            : [
                const Color(0xFF3A655B).withValues(alpha: 0.88),
                const Color(0xFF4C786D).withValues(alpha: 0.88),
              ],
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
      ),
      border: Border.all(
        color: isDark
            ? palette.borderCard
            : Colors.white.withValues(alpha: 0.25),
        width: 1.0,
      ),
      boxShadow: [
        BoxShadow(
          color: isDark
              ? Colors.black.withValues(alpha: 0.5)
              : const Color(0xFF3A655B).withValues(alpha: 0.3),
          blurRadius: 16,
          offset: const Offset(0, 6),
        ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: double.infinity,
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              runSpacing: 8,
              children: [
                const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.verified_user, color: Colors.white, size: 16),
                    SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        "SABARI'S NEST RESIDENCE",
                        style: TextStyle(
                          color: Colors.white70,
                          fontSize: 10,
                          letterSpacing: 1,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ],
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Text(
                    'Resident ID',
                    style: TextStyle(color: Colors.white, fontSize: 10),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    Text(
                      'UID: $residentId',
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 13,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      assignmentLabel,
                      style: const TextStyle(color: Colors.white, fontSize: 12),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              () {
                final trimmedSigned = signedToken?.trim() ?? '';
                final trimmedUserId = userId.trim();
                final isSignedQr = trimmedSigned.startsWith('SN2.');
                final qrPayload = isSignedQr
                    ? trimmedSigned
                    : (trimmedUserId.isNotEmpty ? 'SN-RES:$trimmedUserId' : '');
                if (qrPayload.isEmpty) {
                  return Container(
                    padding: const EdgeInsets.all(4),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Icon(
                      Icons.qr_code_2,
                      size: 56,
                      color: Colors.black87,
                    ),
                  );
                }
                final qrDimension = isSignedQr ? 76.0 : 56.0;
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Semantics(
                      button: true,
                      label: 'Enlarge digital ID QR code',
                      child: Tooltip(
                        message: 'Tap to enlarge QR code',
                        child: Material(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(8),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(8),
                            onTap: () => showExpandedQrDialog(
                              context,
                              data: qrPayload,
                              title: 'Digital Resident ID',
                              subtitle: 'UID: $residentId',
                            ),
                            child: Padding(
                              padding: const EdgeInsets.all(4),
                              child: SizedBox.square(
                                dimension: qrDimension,
                                child: CustomPaint(
                                  key: const ValueKey('digital-id-qr-code'),
                                  painter: EncodedBarcodePainter(
                                    data: qrPayload,
                                    barcode: _qrBarcode,
                                    color: isSignedQr
                                        ? Colors.black
                                        : Colors.black87,
                                    padding: EdgeInsets.all(isSignedQr ? 0 : 2),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    if (isSignedQr) ...[
                      const SizedBox(height: 4),
                      const Text(
                        'Tap to enlarge',
                        style: TextStyle(
                          color: Colors.white70,
                          fontSize: 9.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ],
                );
              }(),
            ],
          ),
          const SizedBox(height: 12),
          Divider(color: Colors.white.withValues(alpha: 0.2), height: 1),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              runSpacing: 8,
              children: [
                const Text(
                  StudentCurfew.profileWindowLabel,
                  style: TextStyle(color: Colors.white70, fontSize: 11),
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.fingerprint, color: palette.mint500, size: 12),
                    const SizedBox(width: 4),
                    Flexible(
                      child: Text(
                        'Bio-Verified',
                        style: TextStyle(color: palette.mint500, fontSize: 11),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
