import 'package:material_ui/material_ui.dart';

import '../../core/theme/motion.dart';

/// Displays the resident's avatar full-screen with safe-area RTL close controls.
Future<void> showFullscreenAvatarDialog(
  BuildContext context,
  String avatarUrl,
) {
  return showMotionDialog<void>(
    context: context,
    builder: (dialogContext) => Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: EdgeInsets.zero,
      child: SafeArea(
        child: Stack(
          alignment: Alignment.center,
          children: [
            InteractiveViewer(
              child: Image.network(
                avatarUrl,
                frameBuilder: MotionImage.frameBuilder,
                semanticLabel: 'Profile photo',
                errorBuilder: (_, _, _) =>
                    const Icon(Icons.person, size: 80, color: Colors.white),
                fit: BoxFit.contain,
                width: double.infinity,
                height: double.infinity,
              ),
            ),
            PositionedDirectional(
              top: 12,
              end: 16,
              child: MotionPress(
                enabled: true,
                child: IconButton(
                  tooltip: 'Close photo',
                  style: IconButton.styleFrom(
                    backgroundColor: Colors.black.withValues(alpha: 0.6),
                    minimumSize: const Size(48, 48),
                  ),
                  icon: const Icon(Icons.close, color: Colors.white, size: 28),
                  onPressed: () => Navigator.pop(dialogContext),
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
