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

class _SwipeActionRevealState extends State<SwipeActionReveal> {
  static const _extent = 112.0;
  double _distance = 0;
  bool _open = false;
  bool _dragging = false;

  void _settle(bool open) => setState(() {
    _dragging = false;
    _open = open;
    _distance = open ? _extent : 0;
  });

  @override
  Widget build(BuildContext context) {
    final direction = Directionality.of(context) == TextDirection.ltr ? 1 : -1;
    final color = Theme.of(context).colorScheme.primaryContainer;
    return ClipRRect(
      borderRadius: BorderRadius.circular(widget.borderRadius),
      child: GestureDetector(
        onHorizontalDragStart: (_) => setState(() => _dragging = true),
        onHorizontalDragUpdate: (details) => setState(() {
          _distance = (_distance - details.delta.dx * direction).clamp(
            0,
            _extent,
          );
        }),
        onHorizontalDragEnd: (details) => _settle(
          _distance >= _extent * 0.45 ||
              (details.primaryVelocity ?? 0) * direction < -350,
        ),
        onHorizontalDragCancel: () => _settle(_open),
        child: Stack(
          alignment: direction == 1
              ? Alignment.centerRight
              : Alignment.centerLeft,
          children: [
            Positioned.fill(
              child: ColoredBox(
                color: color,
                child: Align(
                  alignment: direction == 1
                      ? Alignment.centerRight
                      : Alignment.centerLeft,
                  child: SizedBox(
                    width: _extent,
                    height: double.infinity,
                    child: ExcludeSemantics(
                      excluding: !_open,
                      child: ExcludeFocus(
                        excluding: !_open,
                        child: IgnorePointer(
                          ignoring: !_open,
                          child: TextButton(
                            onPressed: () {
                              _settle(false);
                              widget.onAction();
                            },
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(widget.icon),
                                const SizedBox(height: 6),
                                Text(widget.label, textAlign: TextAlign.center),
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
            AnimatedContainer(
              duration: _dragging
                  ? Duration.zero
                  : AppMotion.durationOf(context, AppMotion.micro),
              curve: AppMotion.enter,
              transform: Matrix4.translationValues(
                -_distance * direction,
                0,
                0,
              ),
              child: widget.child,
            ),
          ],
        ),
      ),
    );
  }
}
