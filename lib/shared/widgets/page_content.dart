import 'package:material_ui/material_ui.dart';

/// Keeps sparse forms and detail views readable beside desktop navigation.
class PageContent extends StatelessWidget {
  const PageContent({super.key, required this.child, this.maxWidth = 960});

  final Widget child;
  final double maxWidth;

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.topCenter,
    child: ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxWidth),
      child: child,
    ),
  );
}
