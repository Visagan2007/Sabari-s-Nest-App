import 'package:flutter/material.dart';

/// Builds a tab on its first visit, then preserves its state and scroll position.
/// Hidden tabs do not run animations.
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

  @override
  Widget build(BuildContext context) {
    _visited.add(widget.index);
    return IndexedStack(
      index: widget.index,
      children: List.generate(
        widget.children.length,
        (index) => TickerMode(
          enabled: index == widget.index,
          child: _visited.contains(index)
              ? widget.children[index]
              : const SizedBox.shrink(),
        ),
      ),
    );
  }
}
