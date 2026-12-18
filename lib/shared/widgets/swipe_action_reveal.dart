import 'package:flutter/semantics.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/motion.dart';

/// Reveals an explicitly labelled action. Swiping never invokes the action or
/// dismisses the row; callers retain a visible equivalent in the card/menu.
class SwipeActionReveal extends StatefulWidget {
  const SwipeActionReveal({
    super.key,
    required this.child,
    required this.onAction,
    this.label = 'View details',
    this.icon = Icons.open_in_new_rounded,
    this.borderRadius = 16,
  });

  final Widget child;
  final VoidCallback onAction;
  final String label;
  final IconData icon;
  final double borderRadius;

  @override
  State<SwipeActionReveal> createState() => _SwipeActionRevealState();
}

class _SwipeActionRevealState extends State<SwipeActionReveal>
    with SingleTickerProviderStateMixin {
  static const _baseExtent = 112.0;

  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: AppMotion.micro,
  );
  final FocusNode _actionFocusNode = FocusNode();
  bool _open = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _controller.duration = AppMotion.durationOf(context, AppMotion.micro);
  }

  @override
  void dispose() {
    _actionFocusNode.dispose();
    _controller.dispose();
    super.dispose();
  }

  double _extentFor(BuildContext context) {
    final textScale = MediaQuery.textScalerOf(context).scale(14) / 14;
    return (_baseExtent * textScale.clamp(1.0, 1.75)).clamp(_baseExtent, 196.0);
  }

  void _settle(bool open) {
    if (!open && _actionFocusNode.hasFocus) {
      _actionFocusNode.unfocus();
    }
    if (_open != open) {
      setState(() => _open = open);
    }
    final target = open ? 1.0 : 0.0;
    if (AppMotion.reducedOf(context, listen: false)) {
      _controller.value = target;
    } else {
      _controller.animateTo(
        target,
        duration: AppMotion.durationOf(context, AppMotion.micro, listen: false),
        curve: AppMotion.enter,
      );
    }
  }

  void _triggerAction() {
    if (_open) _settle(false);
    widget.onAction();
  }

  @override
  Widget build(BuildContext context) {
    final direction = Directionality.of(context) == TextDirection.ltr ? 1 : -1;
    final colorScheme = Theme.of(context).colorScheme;
    final extent = _extentFor(context);

    return Semantics(
      customSemanticsActions: {
        CustomSemanticsAction(label: widget.label): _triggerAction,
      },
      child: ClipRRect(
        borderRadius: BorderRadius.circular(widget.borderRadius),
        child: GestureDetector(
          onHorizontalDragStart: (_) => _controller.stop(),
          onHorizontalDragUpdate: (details) {
            _controller.value =
                (_controller.value - details.delta.dx * direction / extent)
                    .clamp(0.0, 1.0);
          },
          onHorizontalDragEnd: (details) {
            final velocity = (details.primaryVelocity ?? 0) * direction;
            final shouldOpen = velocity < -350
                ? true
                : velocity > 350
                ? false
                : _controller.value >= 0.45;
            _settle(shouldOpen);
          },
          onHorizontalDragCancel: () => _settle(_open),
          child: AnimatedBuilder(
            animation: _controller,
            child: widget.child,
            builder: (context, child) {
              final distance = _controller.value * extent;
              final showBackground = distance > 0 || _open;
              return Stack(
                alignment: direction == 1
                    ? Alignment.centerRight
                    : Alignment.centerLeft,
                children: [
                  if (showBackground)
                    Positioned.fill(
                      child: ColoredBox(
                        color: colorScheme.primaryContainer,
                        child: Align(
                          alignment: direction == 1
                              ? Alignment.centerRight
                              : Alignment.centerLeft,
                          child: SizedBox(
                            width: extent,
                            height: double.infinity,
                            child: ExcludeSemantics(
                              excluding: !_open,
                              child: ExcludeFocus(
                                excluding: !_open,
                                child: IgnorePointer(
                                  ignoring: !_open,
                                  child: TextButton(
                                    focusNode: _actionFocusNode,
                                    style: TextButton.styleFrom(
                                      foregroundColor:
                                          colorScheme.onPrimaryContainer,
                                      padding: const EdgeInsets.all(8),
                                    ),
                                    onPressed: _triggerAction,
                                    child: FittedBox(
                                      fit: BoxFit.scaleDown,
                                      child: Column(
                                        mainAxisAlignment:
                                            MainAxisAlignment.center,
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Icon(widget.icon),
                                          const SizedBox(height: 6),
                                          ConstrainedBox(
                                            constraints: BoxConstraints(
                                              maxWidth: extent - 16,
                                            ),
                                            child: Text(
                                              widget.label,
                                              textAlign: TextAlign.center,
                                              maxLines: 2,
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  Transform.translate(
                    offset: Offset(-distance * direction, 0),
                    child: child,
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}
