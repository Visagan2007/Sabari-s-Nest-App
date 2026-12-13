import 'package:flutter/widgets.dart';

/// Whether a retained tab is the selected destination. Data subscriptions can
/// remain joined while their refresh work is deferred until the tab is shown.
class TabActivityScope extends InheritedWidget {
  const TabActivityScope({
    super.key,
    required this.active,
    required super.child,
  });

  final bool active;

  static bool isActiveOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<TabActivityScope>()?.active ??
      true;

  @override
  bool updateShouldNotify(TabActivityScope oldWidget) =>
      active != oldWidget.active;
}
