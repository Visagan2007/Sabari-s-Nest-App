import 'package:material_ui/material_ui.dart';

import '../../core/theme/motion.dart';
import '../../core/state/tab_activity_scope.dart';

/// Builds each tab once, preserves its state, and retargets overlapping body
/// motion from the current frame. The navigation bar remains independent.
class LazyIndexedStack extends StatefulWidget {
  const LazyIndexedStack({
    super.key,
    required this.index,
    required this.children,
  }) : assert(index >= 0 && index < children.length);
  final int index;
  final List<Widget> children;

  @override
  State<LazyIndexedStack> createState() => _LazyIndexedStackState();
}

class _LazyIndexedStackState extends State<LazyIndexedStack> {
  final Set<int> _visited = {};
  final Set<int> _visible = {};

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (AppMotion.reducedOf(context)) {
      _visible
        ..clear()
        ..add(widget.index);
    }
  }

  @override
  Widget build(BuildContext context) {
    _visited.add(widget.index);
    _visible.add(widget.index);
    if (AppMotion.reducedOf(context)) {
      _visible
        ..clear()
        ..add(widget.index);
    }
    return Stack(
      alignment: AlignmentDirectional.topStart,
      children: List.generate(widget.children.length, (index) {
        final active = index == widget.index;
        return Offstage(
          offstage: !_visible.contains(index),
          child: AnimatedOpacity(
            opacity: active ? 1 : 0,
            duration: AppMotion.durationOf(context, AppMotion.standard),
            curve: AppMotion.enter,
            onEnd: () {
              if (mounted &&
                  index != widget.index &&
                  _visible.contains(index)) {
                setState(() => _visible.remove(index));
              }
            },
            child: TweenAnimationBuilder<Offset>(
              tween: Tween<Offset>(
                end: active
                    ? Offset.zero
                    : Offset(index < widget.index ? -12 : 12, 0),
              ),
              duration: AppMotion.durationOf(context, AppMotion.standard),
              curve: AppMotion.move,
              builder: (context, offset, child) =>
                  Transform.translate(offset: offset, child: child),
              child: TickerMode(
                enabled: active,
                child: IgnorePointer(
                  ignoring: !active,
                  child: ExcludeSemantics(
                    excluding: !active,
                    child: ExcludeFocus(
                      excluding: !active,
                      child: TabActivityScope(
                        active: active,
                        child: _visited.contains(index)
                            ? widget.children[index]
                            : const SizedBox.shrink(),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      }),
    );
  }
}
