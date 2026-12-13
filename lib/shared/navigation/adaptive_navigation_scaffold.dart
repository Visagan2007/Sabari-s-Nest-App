import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../../core/theme/motion.dart';
import '../glass/liquid_glass_capture.dart';
import '../glass/liquid_glass_navigation_bar.dart';
import '../../core/state/tab_activity_scope.dart';

/// Keeps the content in the same element position when navigation changes size.
/// Resizing a desktop window must not recreate tabs or their entered values.
class AdaptiveNavigationScaffold extends StatefulWidget {
  const AdaptiveNavigationScaffold({
    super.key,
    required this.currentIndex,
    required this.onDestinationSelected,
    required this.destinations,
    required this.body,
    this.appBar,
    this.backgroundColor,
    this.extendBody = true,
  });

  final int currentIndex;
  final ValueChanged<int> onDestinationSelected;
  final List<LiquidGlassDestination> destinations;
  final Widget body;
  final PreferredSizeWidget? appBar;
  final Color? backgroundColor;
  final bool extendBody;

  @override
  State<AdaptiveNavigationScaffold> createState() =>
      _AdaptiveNavigationScaffoldState();
}

class _AdaptiveNavigationScaffoldState
    extends State<AdaptiveNavigationScaffold> {
  final _bodyKey = GlobalKey();
  final _captureKey = GlobalKey();

  Future<LiquidGlassSnapshot?> _captureBackdrop(Rect globalBounds) async {
    if (!mounted || globalBounds.isEmpty || !globalBounds.isFinite) return null;
    var boundary = _captureKey.currentContext?.findRenderObject();
    if (boundary is! RenderLiquidGlassCaptureBoundary) return null;
    if (boundary.debugNeedsPaint) {
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return null;
      boundary = _captureKey.currentContext?.findRenderObject();
      if (boundary is! RenderLiquidGlassCaptureBoundary ||
          boundary.debugNeedsPaint) {
        return null;
      }
    }
    final localBounds = Rect.fromPoints(
      boundary.globalToLocal(globalBounds.topLeft),
      boundary.globalToLocal(globalBounds.bottomRight),
    );
    final pixelRatio = MediaQuery.devicePixelRatioOf(context).clamp(1.0, 2.0);
    final background =
        widget.backgroundColor ?? Theme.of(context).colorScheme.surface;
    final captured = await boundary.capture(
      localBounds,
      pixelRatio: pixelRatio,
    );
    ui.Picture? picture;
    ui.Image? composite;
    try {
      if (!mounted) return null;
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      canvas.drawColor(background, BlendMode.src);
      canvas.drawImage(captured, Offset.zero, Paint());
      picture = recorder.endRecording();
      composite = await picture.toImage(captured.width, captured.height);
      if (!mounted) return null;
      final snapshot = LiquidGlassSnapshot(
        image: composite,
        bounds: globalBounds,
        pixelRatio: pixelRatio,
      );
      composite = null;
      return snapshot;
    } finally {
      captured.dispose();
      picture?.dispose();
      composite?.dispose();
    }
  }

  void _scrollToTop() {
    final positions = <ScrollPosition>{};
    void visit(Element element) {
      final child = element.widget;
      if ((child is TabActivityScope && !child.active) ||
          (child is Offstage && child.offstage) ||
          (child is TickerMode && !child.enabled)) {
        return;
      }
      if (element is StatefulElement && element.state is ScrollableState) {
        final scrollable = element.state as ScrollableState;
        if (axisDirectionToAxis(scrollable.widget.axisDirection) ==
            Axis.vertical) {
          positions.add(scrollable.position);
        }
      }
      element.visitChildren(visit);
    }

    final bodyContext = _bodyKey.currentContext;
    if (bodyContext is! Element) return;
    visit(bodyContext);
    final reduced =
        AppMotion.reducedOf(context) ||
        MediaQuery.accessibleNavigationOf(context);
    for (final position in positions) {
      if (!position.hasPixels || !position.hasContentDimensions) continue;
      if (reduced) {
        position.jumpTo(position.minScrollExtent);
      } else {
        position.animateTo(
          position.minScrollExtent,
          duration: AppMotion.standard,
          curve: AppMotion.enter,
        );
      }
    }
  }

  void _selectDestination(int index) {
    if (index == widget.currentIndex) {
      _scrollToTop();
    } else {
      widget.onDestinationSelected(index);
    }
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final wide = constraints.maxWidth >= 1000;
      final extended = constraints.maxWidth >= 1280;
      final scheme = Theme.of(context).colorScheme;
      return Scaffold(
        appBar: widget.appBar,
        backgroundColor: widget.backgroundColor,
        extendBody: widget.extendBody && !wide,
        body: LiquidGlassCaptureBoundary(
          key: _captureKey,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (wide)
                DecoratedBox(
                  decoration: BoxDecoration(
                    border: Border(
                      right: BorderSide(color: scheme.outlineVariant),
                    ),
                  ),
                  child: SafeArea(
                    right: false,
                    child: NavigationRail(
                      key: const ValueKey('app-navigation-rail'),
                      selectedIndex: widget.currentIndex,
                      onDestinationSelected: _selectDestination,
                      backgroundColor: widget.backgroundColor,
                      extended: extended,
                      scrollable: true,
                      minWidth: MediaQuery.textScalerOf(context)
                          .scale(96)
                          .clamp(96, 160),
                      minExtendedWidth: 224,
                      groupAlignment: -1,
                      labelType: extended
                          ? NavigationRailLabelType.none
                          : NavigationRailLabelType.all,
                      destinations: [
                        for (final destination in widget.destinations)
                          NavigationRailDestination(
                            icon: Icon(destination.icon),
                            selectedIcon: Icon(destination.selectedIcon),
                            label: Text(destination.label),
                          ),
                      ],
                    ),
                  ),
                )
              else
                const SizedBox.shrink(),
              Expanded(
                child: KeyedSubtree(key: _bodyKey, child: widget.body),
              ),
            ],
          ),
        ),
        bottomNavigationBar: wide
            ? null
            : LiquidGlassNavigationBar(
                currentIndex: widget.currentIndex,
                onTap: widget.onDestinationSelected,
                onReselect: _scrollToTop,
                destinations: widget.destinations,
                captureBackdrop: _captureBackdrop,
              ),
      );
    },
  );
}
