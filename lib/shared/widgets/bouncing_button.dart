import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../../core/theme/motion.dart';

/// Preserves the existing gesture, keyboard and semantic contract while sharing
/// a continuous spring response with other interactive surfaces.
class BouncingButton extends StatelessWidget {
  const BouncingButton({
    super.key,
    required this.child,
    this.onTap,
    this.scaleFactor = 0.95,
  });

  final Widget child;
  final VoidCallback? onTap;
  final double scaleFactor;

  @override
  Widget build(BuildContext context) => MergeSemantics(
    child: Semantics(
      button: true,
      enabled: onTap != null,
      onTap: onTap,
      child: FocusableActionDetector(
        enabled: onTap != null,
        mouseCursor: onTap == null
            ? SystemMouseCursors.basic
            : SystemMouseCursors.click,
        shortcuts: const {
          SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
          SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
        },
        actions: {
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              onTap?.call();
              return null;
            },
          ),
        },
        child: MotionPress(
          enabled: onTap != null,
          scaleFactor: scaleFactor,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            excludeFromSemantics: true,
            onTapDown: onTap == null ? null : (_) {},
            onTapUp: onTap == null ? null : (_) => onTap!(),
            onTapCancel: onTap == null ? null : () {},
            child: child,
          ),
        ),
      ),
    ),
  );
}
