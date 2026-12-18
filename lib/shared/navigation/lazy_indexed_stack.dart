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
  void didUpdateWidget(LazyIndexedStack oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.children.length < oldWidget.children.length) {
      _visited.removeWhere((index) => index >= widget.children.length);
      _visible.removeWhere((index) => index >= widget.children.length);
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
    final rtl = Directionality.of(context) == TextDirection.rtl;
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
                    : Offset(
                        (index < widget.index ? -12.0 : 12.0) * (rtl ? -1 : 1),
                        0,
                      ),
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
                    child: _TabFocusScope(
                      active: active,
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

class _TabFocusScope extends StatefulWidget {
  const _TabFocusScope({required this.active, required this.child});
  final bool active;
  final Widget child;

  @override
  State<_TabFocusScope> createState() => _TabFocusScopeState();
}

class _TabFocusScopeState extends State<_TabFocusScope> {
  BuildContext? _scopeContext;

  void _syncTraversalEdgeBehavior() {
    final ctx = _scopeContext;
    if (ctx == null || !ctx.mounted) return;
    FocusScope.of(ctx, createDependency: false).traversalEdgeBehavior =
        TraversalEdgeBehavior.parentScope;
  }

  @override
  void didUpdateWidget(_TabFocusScope oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.active && !widget.active) {
      final ctx = _scopeContext;
      if (ctx != null && ctx.mounted) {
        final scope = FocusScope.of(ctx, createDependency: false);
        if (scope.hasFocus) {
          scope.focusedChild?.unfocus();
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) => FocusScope(
    canRequestFocus: widget.active,
    descendantsAreFocusable: widget.active,
    descendantsAreTraversable: widget.active,
    skipTraversal: !widget.active,
    child: Builder(
      builder: (scopeContext) {
        _scopeContext = scopeContext;
        _syncTraversalEdgeBehavior();
        return widget.child;
      },
    ),
  );
}
