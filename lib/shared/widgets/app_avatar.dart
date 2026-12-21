import 'package:material_ui/material_ui.dart';

import '../../core/network/external_uri.dart';

/// A fixed-size avatar with a bounded decode and a persistent initial fallback.
///
/// Decode dimensions are physical pixels (logical diameter times DPR). When
/// the URL advertises `has_thumb=1` and the target size fits within 128px,
/// [resolveAvatarUri] automatically fetches the sibling `*_avatar_thumb.png`
/// object to keep list scrolling bandwidth and memory small.
class AppAvatar extends StatelessWidget {
  const AppAvatar({
    super.key,
    this.imageUrl,
    this.name = '',
    this.radius = 20,
    this.backgroundColor,
    this.foregroundColor,
    this.fontSize,
    this.fallback = '?',
    this.fallbackIcon,
    this.semanticLabel,
  }) : assert(radius > 0);

  /// Rewrites `*_avatar.png` to `*_avatar_thumb.png` strictly when
  /// [targetPixels] fits inside the 128px thumbnail and [uri] carries
  /// `has_thumb=1`.
  static Uri resolveAvatarUri(Uri uri, double targetPixels) {
    if (targetPixels > 128 || uri.queryParameters['has_thumb'] != '1') {
      return uri;
    }
    const suffix = '_avatar.png';
    if (!uri.path.endsWith(suffix)) {
      return uri;
    }
    final thumbPath =
        '${uri.path.substring(0, uri.path.length - suffix.length)}_avatar_thumb.png';
    return uri.replace(path: thumbPath);
  }

  final String? imageUrl;
  final String name;
  final double radius;
  final Color? backgroundColor;
  final Color? foregroundColor;
  final double? fontSize;
  final String fallback;
  final IconData? fallbackIcon;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final rawUri = parseHttpsUri(imageUrl);
    final pixels = (radius * 2 * MediaQuery.devicePixelRatioOf(context))
        .ceil()
        .clamp(1, 1024);
    final uri = rawUri == null
        ? null
        : resolveAvatarUri(rawUri, pixels.toDouble());
    final trimmed = name.trim();
    final initial = trimmed.isEmpty
        ? fallback
        : trimmed.characters.first.toUpperCase();
    final avatar = CircleAvatar(
      radius: radius,
      backgroundColor: backgroundColor,
      foregroundColor: foregroundColor,
      foregroundImage: uri == null
          ? null
          : ResizeImage(
              NetworkImage(uri.toString()),
              width: pixels,
              height: pixels,
              policy: ResizeImagePolicy.fit,
            ),
      onForegroundImageError: uri == null ? null : (error, stack) {},
      child: trimmed.isEmpty && fallbackIcon != null
          ? Icon(fallbackIcon, size: radius * 1.25)
          : FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                initial,
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: fontSize,
                ),
              ),
            ),
    );
    final label = semanticLabel?.trim();
    if (label != null && label.isNotEmpty) {
      return Semantics(
        label: label,
        image: true,
        child: ExcludeSemantics(child: avatar),
      );
    }
    return ExcludeSemantics(child: avatar);
  }
}
