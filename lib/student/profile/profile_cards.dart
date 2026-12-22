import 'package:material_ui/material_ui.dart';

import '../../core/network/external_uri.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/motion.dart';
import '../../shared/glass/frosted_glass_card.dart';
import '../../shared/widgets/bouncing_button.dart';

/// Tappable profile photo avatar with edit/upload indicator and safe fallback.
class ProfileAvatarButton extends StatelessWidget {
  const ProfileAvatarButton({
    super.key,
    required this.avatarUrl,
    required this.name,
    required this.isUploading,
    required this.onTap,
  });

  final String? avatarUrl;
  final String name;
  final bool isUploading;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final sanitizedUri = parseHttpsUri(avatarUrl);
    final trimmedName = name.trim();
    final initial = trimmedName.isNotEmpty
        ? trimmedName.characters.first.toUpperCase()
        : 'S';
    final pixels = (64 * MediaQuery.devicePixelRatioOf(context)).ceil().clamp(
      1,
      1024,
    );

    return BouncingButton(
      semanticLabel: 'Profile photo options',
      excludeChildSemantics: true,
      onTap: onTap,
      child: Stack(
        alignment: Alignment.center,
        children: [
          CircleAvatar(
            radius: 32,
            backgroundColor: palette.mint100,
            backgroundImage: sanitizedUri != null
                ? ResizeImage(
                    NetworkImage(sanitizedUri.toString()),
                    width: pixels,
                    height: pixels,
                    policy: ResizeImagePolicy.fit,
                  )
                : null,
            onBackgroundImageError: sanitizedUri == null ? null : (_, _) {},
            child: sanitizedUri == null
                ? FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      initial,
                      style: TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.bold,
                        color: palette.brand700,
                      ),
                    ),
                  )
                : null,
          ),
          if (isUploading)
            MotionProgress(
              child: CircularProgressIndicator(
                color: palette.brand700,
                strokeWidth: 3,
              ),
            )
          else
            PositionedDirectional(
              bottom: 0,
              end: 0,
              child: Container(
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  color: sanitizedUri == null
                      ? palette.brand700
                      : palette.surface0,
                  shape: BoxShape.circle,
                  border: sanitizedUri == null
                      ? null
                      : Border.all(color: palette.surfaceContainer, width: 1.5),
                ),
                child: Icon(
                  sanitizedUri == null ? Icons.camera_alt : Icons.edit,
                  size: 14,
                  color: sanitizedUri == null
                      ? palette.onBrand
                      : palette.ink500,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Reusable frosted section card for profile subsections.
class ProfileSectionCard extends StatelessWidget {
  const ProfileSectionCard({
    super.key,
    required this.title,
    required this.icon,
    required this.badge,
    required this.child,
  });

  final String title;
  final IconData icon;
  final String badge;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return FrostedGlassCard(
      useBlur: false,
      padding: const EdgeInsets.all(16),
      borderRadius: 16,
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
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(icon, color: palette.brand700, size: 20),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        title,
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                          color: palette.ink900,
                        ),
                      ),
                    ),
                  ],
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: palette.mint100,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    badge,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                      color: palette.brand700,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          child,
        ],
      ),
    );
  }
}

/// Labeled key-value row inside profile detail sections.
class ProfileDetailRow extends StatelessWidget {
  const ProfileDetailRow({
    super.key,
    required this.label,
    required this.value,
    this.icon,
    this.iconText,
    this.subtext,
  });

  final String label;
  final String value;
  final IconData? icon;
  final String? iconText;
  final String? subtext;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: palette.surface50,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.start,
        spacing: 8,
        runSpacing: 8,
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 160),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: TextStyle(fontSize: 11, color: palette.ink500),
                ),
                const SizedBox(height: 4),
                Text(
                  value,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: palette.ink900,
                  ),
                ),
                if (subtext != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    subtext!,
                    style: TextStyle(fontSize: 12, color: palette.ink700),
                  ),
                ],
              ],
            ),
          ),
          if (icon != null)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: palette.mint100,
                borderRadius: BorderRadius.circular(6),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, size: 14, color: palette.brand700),
                  const SizedBox(width: 4),
                  Text(
                    iconText ?? '',
                    style: TextStyle(
                      fontSize: 11,
                      color: palette.brand700,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
