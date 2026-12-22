import 'dart:typed_data';

import 'package:cupertino_ui/cupertino_ui.dart'
    show CupertinoPageTransitionsBuilder;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/rendering.dart';

/// One rhythm for the application. Navigation-bar motion is intentionally
/// independent and never uses these primitives.
abstract final class AppMotion {
  static const micro = Duration(milliseconds: 150);
  static const standard = Duration(milliseconds: 300);
  static const emphasized = Duration(milliseconds: 450);
  static const page = Duration(milliseconds: 500);
  static const stagger = Duration(milliseconds: 50);

  static const Curve enter = Curves.easeOutCubic;
  static const Curve exit = Curves.easeInCubic;
  static const Curve move = Curves.easeInOutCubicEmphasized;
  static const pressSpring = SpringDescription(
    mass: 1,
    stiffness: 500,
    damping: 32,
  );

  static bool reducedOf(BuildContext context, {bool listen = true}) {
    if (!listen) {
      final media = context.getInheritedWidgetOfExactType<MediaQuery>()?.data;
      return (media?.disableAnimations ?? false) ||
          (media?.reduceMotion ?? false) ||
          _platformReduced;
    }
    context.dependOnInheritedWidgetOfExactType<_MotionPreferences>();
    final disableAnimations =
        MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final reduceMotion = MediaQuery.maybeReduceMotionOf(context) ?? false;
    return disableAnimations || reduceMotion || _platformReduced;
  }

  // iOS Reduce Motion is a separate engine flag from disableAnimations.
  static bool get _platformReduced {
    final features =
        WidgetsBinding.instance.platformDispatcher.accessibilityFeatures;
    return features.disableAnimations || features.reduceMotion;
  }

  static Duration durationOf(
    BuildContext context,
    Duration duration, {
    bool listen = true,
  }) => reducedOf(context, listen: listen) ? Duration.zero : duration;

  /// Four offsets keep the entire entrance within the 500 ms page envelope.
  static Duration staggerDelay(int index) => stagger * index.clamp(0, 4);

  static const pageTransitions = PageTransitionsTheme(
    builders: {
      TargetPlatform.android: MotionPageTransitionsBuilder(),
      TargetPlatform.iOS: MotionPageTransitionsBuilder(),
      TargetPlatform.macOS: MotionPageTransitionsBuilder(),
      TargetPlatform.windows: MotionPageTransitionsBuilder(),
      TargetPlatform.linux: MotionPageTransitionsBuilder(),
      TargetPlatform.fuchsia: MotionPageTransitionsBuilder(),
    },
  );
}

/// Keeps custom animation preferences in sync with runtime platform changes.
///
/// Place this above the application's routes. MediaQuery does not expose the
/// separate iOS Reduce Motion flag, so that signal needs its own dependency.
class AppMotionPreferences extends StatefulWidget {
  const AppMotionPreferences({super.key, required this.child});

  final Widget child;

  @override
  State<AppMotionPreferences> createState() => _AppMotionPreferencesState();
}

class _AppMotionPreferencesState extends State<AppMotionPreferences>
    with WidgetsBindingObserver {
  late bool _platformReduced = AppMotion._platformReduced;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAccessibilityFeatures() {
    final reduced = AppMotion._platformReduced;
    if (_platformReduced != reduced) {
      setState(() => _platformReduced = reduced);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _MotionPreferences(
    platformReduced: _platformReduced,
    child: widget.child,
  );
}

class _MotionPreferences extends InheritedWidget {
  const _MotionPreferences({
    required this.platformReduced,
    required super.child,
  });

  final bool platformReduced;

  @override
  bool updateShouldNotify(_MotionPreferences oldWidget) =>
      platformReduced != oldWidget.platformReduced;
}

/// An entrance belongs to a mounted item, not every refresh or parent rebuild.
/// The child subtree is cached while only its composited transform changes.
class MotionEntrance extends StatefulWidget {
  const MotionEntrance({super.key, required this.child, this.index = 0});

  final Widget child;
  final int index;

  @override
  State<MotionEntrance> createState() => _MotionEntranceState();
}

class _MotionEntranceState extends State<MotionEntrance>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: AppMotion.page,
  );
  late Animation<double> _progress;
  bool _started = false;

  void _configure() {
    final start =
        AppMotion.staggerDelay(widget.index).inMicroseconds /
        AppMotion.page.inMicroseconds;
    _progress = _controller.drive(
      CurveTween(
        curve: Interval(
          start,
          start +
              AppMotion.standard.inMicroseconds / AppMotion.page.inMicroseconds,
          curve: AppMotion.enter,
        ),
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    _configure();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (AppMotion.reducedOf(context)) {
      _controller.value = 1;
      _started = true;
    } else if (!_started && TickerMode.valuesOf(context).enabled) {
      _started = true;
      _controller.forward();
    }
  }

  @override
  void didUpdateWidget(MotionEntrance oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.index != oldWidget.index) _configure();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(
    opacity: _progress,
    child: AnimatedBuilder(
      animation: _progress,
      child: widget.child,
      builder: (context, child) => Transform.translate(
        offset: Offset(0, 10 * (1 - _progress.value)),
        child: Transform.scale(
          scale: 0.985 + 0.015 * _progress.value,
          alignment: Alignment.topCenter,
          child: child,
        ),
      ),
    ),
  );
}

/// Outgoing visuals cannot accept input, focus, semantics, or run tickers.
/// Set retainOutgoing to false for forms or data that must disappear immediately.
class MotionSwitcher extends StatefulWidget {
  const MotionSwitcher({
    super.key,
    required this.child,
    this.animateSize = false,
    this.retainOutgoing = true,
  });

  final Widget child;
  final bool animateSize;
  final bool retainOutgoing;

  @override
  State<MotionSwitcher> createState() => _MotionSwitcherState();
}

class _MotionSwitcherState extends State<MotionSwitcher> {
  final GlobalKey _switcherKey = GlobalKey();

  static Widget _retainLayoutBuilder(Widget? current, List<Widget> previous) =>
      Stack(
        alignment: Alignment.center,
        children: [
          for (final old in previous)
            IgnorePointer(
              key: old.key,
              child: ExcludeSemantics(
                child: _MotionFocusBlock(
                  child: TickerMode(enabled: false, child: old),
                ),
              ),
            ),
          ?current,
        ],
      );

  static Widget _dropOutgoingLayoutBuilder(
    Widget? current,
    List<Widget> previous,
  ) => Stack(alignment: Alignment.center, children: [?current]);

  static Widget _transitionBuilder(Widget child, Animation<double> animation) =>
      FadeTransition(
        opacity: animation,
        child: ScaleTransition(
          scale: animation.drive(Tween<double>(begin: 0.985, end: 1)),
          child: child,
        ),
      );

  @override
  Widget build(BuildContext context) {
    final reduced = AppMotion.reducedOf(context);
    final switcher = AnimatedSwitcher(
      key: _switcherKey,
      duration: reduced ? Duration.zero : AppMotion.standard,
      reverseDuration: reduced ? Duration.zero : AppMotion.micro,
      switchInCurve: AppMotion.enter,
      switchOutCurve: AppMotion.exit,
      layoutBuilder: widget.retainOutgoing
          ? _retainLayoutBuilder
          : _dropOutgoingLayoutBuilder,
      transitionBuilder: _transitionBuilder,
      child: widget.child,
    );
    return widget.animateSize && !reduced
        ? AnimatedSize(
            duration: AppMotion.standard,
            curve: AppMotion.move,
            alignment: Alignment.topCenter,
            child: switcher,
          )
        : switcher;
  }
}

/// Zero-duration AnimatedSize can dirty its own layout when constraints change.
/// Reduced motion uses the child's immediate size; normal size motion is kept.
class MotionSize extends StatefulWidget {
  const MotionSize({
    super.key,
    required this.child,
    required this.duration,
    this.reverseDuration,
    this.curve = Curves.linear,
    this.alignment = Alignment.center,
  });

  final Widget child;
  final Duration duration;
  final Duration? reverseDuration;
  final Curve curve;
  final AlignmentGeometry alignment;

  @override
  State<MotionSize> createState() => _MotionSizeState();
}

class _MotionSizeState extends State<MotionSize> {
  final GlobalKey _childKey = GlobalKey();

  @override
  Widget build(BuildContext context) {
    final child = KeyedSubtree(key: _childKey, child: widget.child);
    return AppMotion.reducedOf(context)
        ? child
        : AnimatedSize(
            duration: widget.duration,
            reverseDuration: widget.reverseDuration,
            curve: widget.curve,
            alignment: widget.alignment,
            child: child,
          );
  }
}

/// Reparented outgoing controls may already hold focus before exclusion is
/// installed. Release that focus after attachment, then prevent requests.
class _MotionFocusBlock extends StatefulWidget {
  const _MotionFocusBlock({required this.child});
  final Widget child;

  @override
  State<_MotionFocusBlock> createState() => _MotionFocusBlockState();
}

class _MotionFocusBlockState extends State<_MotionFocusBlock> {
  final _boundary = FocusNode(
    canRequestFocus: false,
    descendantsAreFocusable: false,
    descendantsAreTraversable: false,
  );
  bool _unfocusScheduled = false;

  void _scheduleUnfocus() {
    if (_unfocusScheduled) return;
    _unfocusScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _unfocusScheduled = false;
      if (mounted && _boundary.hasFocus) _boundary.unfocus();
    });
  }

  void _onFocusChanged() {
    if (_boundary.hasFocus) _scheduleUnfocus();
  }

  @override
  void initState() {
    super.initState();
    _boundary.addListener(_onFocusChanged);
    _scheduleUnfocus();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_boundary.hasFocus) _scheduleUnfocus();
  }

  @override
  Widget build(BuildContext context) =>
      Focus.withExternalFocusNode(focusNode: _boundary, child: widget.child);

  @override
  void dispose() {
    _boundary.removeListener(_onFocusChanged);
    _boundary.dispose();
    super.dispose();
  }
}

class MotionPageTransitionsBuilder extends PageTransitionsBuilder {
  const MotionPageTransitionsBuilder();

  @override
  Duration get transitionDuration => AppMotion.page;

  @override
  Duration get reverseTransitionDuration => AppMotion.emphasized;

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    final reduced = AppMotion.reducedOf(context);
    final platform = Theme.of(context).platform;
    if (platform == TargetPlatform.iOS || platform == TargetPlatform.macOS) {
      // Cupertino owns the interactive edge-back gesture as well as painting.
      return const CupertinoPageTransitionsBuilder().buildTransitions<T>(
        route,
        context,
        reduced ? const AlwaysStoppedAnimation(1.0) : animation,
        reduced ? const AlwaysStoppedAnimation(0.0) : secondaryAnimation,
        child,
      );
    }
    if (reduced) return child;
    return _MotionHorizontalAxisTransition(
      animation: animation,
      secondaryAnimation: secondaryAnimation,
      fillColor: Theme.of(context).scaffoldBackgroundColor,
      child: child,
    );
  }
}

class _MotionHorizontalAxisTransition extends StatelessWidget {
  const _MotionHorizontalAxisTransition({
    required this.animation,
    required this.secondaryAnimation,
    required this.fillColor,
    required this.child,
  });

  final Animation<double> animation;
  final Animation<double> secondaryAnimation;
  final Color fillColor;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return DualTransitionBuilder(
      animation: animation,
      forwardBuilder: (context, anim, child) =>
          _HorizontalAxisEnterTransition(animation: anim, child: child!),
      reverseBuilder: (context, anim, child) => _HorizontalAxisExitTransition(
        animation: anim,
        reverse: true,
        fillColor: fillColor,
        child: child!,
      ),
      child: DualTransitionBuilder(
        animation: ReverseAnimation(secondaryAnimation),
        forwardBuilder: (context, anim, child) =>
            _HorizontalAxisEnterTransition(
              animation: anim,
              reverse: true,
              child: child!,
            ),
        reverseBuilder: (context, anim, child) => _HorizontalAxisExitTransition(
          animation: anim,
          fillColor: fillColor,
          child: child!,
        ),
        child: child,
      ),
    );
  }
}

class _HorizontalAxisEnterTransition extends StatelessWidget {
  const _HorizontalAxisEnterTransition({
    required this.animation,
    this.reverse = false,
    required this.child,
  });

  final Animation<double> animation;
  final bool reverse;
  final Widget child;

  static final Animatable<double> _fadeIn = CurveTween(
    curve: Easing.legacyDecelerate,
  ).chain(CurveTween(curve: const Interval(0.3, 1.0)));

  static final Animatable<Offset> _slideInForward = Tween<Offset>(
    begin: const Offset(0.08, 0),
    end: Offset.zero,
  ).chain(CurveTween(curve: Easing.legacy));

  static final Animatable<Offset> _slideInReverse = Tween<Offset>(
    begin: const Offset(-0.08, 0),
    end: Offset.zero,
  ).chain(CurveTween(curve: Easing.legacy));

  @override
  Widget build(BuildContext context) {
    final slideIn = reverse ? _slideInReverse : _slideInForward;

    return FadeTransition(
      opacity: _fadeIn.animate(animation),
      child: SlideTransition(
        position: slideIn.animate(animation),
        child: child,
      ),
    );
  }
}

class _HorizontalAxisExitTransition extends StatelessWidget {
  const _HorizontalAxisExitTransition({
    required this.animation,
    this.reverse = false,
    required this.fillColor,
    required this.child,
  });

  final Animation<double> animation;
  final bool reverse;
  final Color fillColor;
  final Widget child;

  static final Animatable<double> _fadeOut = Tween<double>(begin: 1.0, end: 0.0)
      .chain(
        CurveTween(
          curve: const Interval(0.0, 0.3, curve: Easing.legacyAccelerate),
        ),
      );

  static final Animatable<Offset> _slideOutForward = Tween<Offset>(
    begin: Offset.zero,
    end: const Offset(-0.08, 0),
  ).chain(CurveTween(curve: Easing.legacy));

  static final Animatable<Offset> _slideOutReverse = Tween<Offset>(
    begin: Offset.zero,
    end: const Offset(0.08, 0),
  ).chain(CurveTween(curve: Easing.legacy));

  @override
  Widget build(BuildContext context) {
    final slideOut = reverse ? _slideOutReverse : _slideOutForward;

    return FadeTransition(
      opacity: _fadeOut.animate(animation),
      child: ColoredBox(
        color: fillColor,
        child: SlideTransition(
          position: slideOut.animate(animation),
          child: child,
        ),
      ),
    );
  }
}

/// Keeps Navigator, route results, back handling, and existing page lifetimes.
class MotionPageRoute<T> extends MaterialPageRoute<T> {
  MotionPageRoute({
    required super.builder,
    super.settings,
    super.fullscreenDialog,
    super.maintainState,
  });

  bool _reducedSettleScheduled = false;

  @override
  Duration get transitionDuration {
    final context = navigator?.context;
    if (context != null && AppMotion.reducedOf(context, listen: false)) {
      return Duration.zero;
    }
    return AppMotion.page;
  }

  @override
  Duration get reverseTransitionDuration {
    final context = navigator?.context;
    if (context != null && AppMotion.reducedOf(context, listen: false)) {
      return Duration.zero;
    }
    return AppMotion.emphasized;
  }

  void _syncDurations() {
    controller?.duration = transitionDuration;
    controller?.reverseDuration = reverseTransitionDuration;
  }

  void _scheduleReducedSettle() {
    if (_reducedSettleScheduled) return;
    _reducedSettleScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _reducedSettleScheduled = false;
      final nav = navigator;
      final ctrl = controller;
      if (nav == null || ctrl == null || !ctrl.isAnimating) return;
      if (nav.userGestureInProgress) return;
      if (!AppMotion.reducedOf(nav.context, listen: false)) return;
      _syncDurations();
      if (ctrl.status == AnimationStatus.reverse) {
        ctrl.reverse();
      } else if (ctrl.status == AnimationStatus.forward) {
        ctrl.forward();
      }
    });
  }

  @override
  TickerFuture didPush() {
    _syncDurations();
    return super.didPush();
  }

  @override
  bool didPop(T? result) {
    // Sync before TransitionRoute.didPop reverses the controller, but leave
    // local-history pops untouched when LocalHistoryRoute consumes the pop.
    if (!willHandlePopInternally) {
      _syncDurations();
    }
    return super.didPop(result);
  }

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (AppMotion.reducedOf(context) &&
        (controller?.isAnimating ?? false) &&
        !(navigator?.userGestureInProgress ?? false)) {
      _scheduleReducedSettle();
    }
    return const MotionPageTransitionsBuilder().buildTransitions<T>(
      this,
      context,
      animation,
      secondaryAnimation,
      child,
    );
  }
}

/// A real DialogRoute preserves controller disposal after route.completed.
class MotionDialogRoute<T> extends DialogRoute<T> {
  MotionDialogRoute({
    required super.context,
    required super.builder,
    super.themes,
    super.barrierColor,
    super.barrierDismissible,
    super.barrierLabel,
    super.useSafeArea,
    super.settings,
    super.requestFocus,
    super.anchorPoint,
    super.traversalEdgeBehavior,
    super.fullscreenDialog,
  }) : _initialReduced = AppMotion.reducedOf(context, listen: false),
       super(
         animationStyle: const AnimationStyle(
           curve: AppMotion.enter,
           reverseCurve: AppMotion.exit,
         ),
       );

  final bool _initialReduced;

  bool get _isReduced {
    final routeContext = navigator?.context;
    if (routeContext != null &&
        AppMotion.reducedOf(routeContext, listen: false)) {
      return true;
    }
    return _initialReduced;
  }

  @override
  Duration get transitionDuration =>
      _isReduced ? Duration.zero : AppMotion.standard;

  @override
  Duration get reverseTransitionDuration =>
      _isReduced ? Duration.zero : AppMotion.micro;

  @override
  TickerFuture didPush() {
    controller?.duration = transitionDuration;
    return super.didPush();
  }

  @override
  bool didPop(T? result) {
    controller?.reverseDuration = reverseTransitionDuration;
    return super.didPop(result);
  }

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (AppMotion.reducedOf(context)) return child;
    return _MotionDialogTransition(animation: animation, child: child);
  }
}

class _MotionDialogTransition extends StatefulWidget {
  const _MotionDialogTransition({required this.animation, required this.child});
  final Animation<double> animation;
  final Widget child;

  @override
  State<_MotionDialogTransition> createState() =>
      _MotionDialogTransitionState();
}

class _MotionDialogTransitionState extends State<_MotionDialogTransition> {
  late CurvedAnimation _progress;

  void _bindAnimation() {
    _progress = CurvedAnimation(
      parent: widget.animation,
      curve: AppMotion.enter,
      reverseCurve: AppMotion.exit,
    );
  }

  @override
  void initState() {
    super.initState();
    _bindAnimation();
  }

  @override
  void didUpdateWidget(_MotionDialogTransition oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.animation != oldWidget.animation) {
      _progress.dispose();
      _bindAnimation();
    }
  }

  @override
  void dispose() {
    _progress.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(
    opacity: _progress,
    child: ScaleTransition(
      scale: _progress.drive(Tween<double>(begin: 0.96, end: 1)),
      child: widget.child,
    ),
  );
}

Future<T?> showMotionDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool barrierDismissible = true,
  Color? barrierColor,
  String? barrierLabel,
  bool useSafeArea = true,
  bool useRootNavigator = true,
  RouteSettings? routeSettings,
  Offset? anchorPoint,
  TraversalEdgeBehavior? traversalEdgeBehavior,
  bool? requestFocus,
}) {
  final navigator = Navigator.of(context, rootNavigator: useRootNavigator);
  final callerDirectionality = context
      .getInheritedWidgetOfExactType<Directionality>();
  final callerMedia = context.getInheritedWidgetOfExactType<MediaQuery>();
  final navigatorMedia = navigator.context
      .getInheritedWidgetOfExactType<MediaQuery>();
  final scopedMedia =
      callerMedia != null && !identical(callerMedia, navigatorMedia)
      ? callerMedia.data
      : null;
  return navigator.push<T>(
    MotionDialogRoute<T>(
      context: context,
      builder: (dialogContext) {
        Widget result = Builder(builder: builder);
        if (scopedMedia != null) {
          result = MediaQuery(data: scopedMedia, child: result);
        }
        if (callerDirectionality != null) {
          result = Directionality(
            textDirection: callerDirectionality.textDirection,
            child: result,
          );
        }
        return result;
      },
      themes: InheritedTheme.capture(from: context, to: navigator.context),
      barrierDismissible: barrierDismissible,
      barrierColor:
          barrierColor ??
          DialogTheme.of(context).barrierColor ??
          Theme.of(context).dialogTheme.barrierColor ??
          Colors.black54,
      barrierLabel: barrierLabel,
      useSafeArea: useSafeArea,
      settings: routeSettings,
      anchorPoint: anchorPoint,
      traversalEdgeBehavior:
          traversalEdgeBehavior ?? TraversalEdgeBehavior.closedLoop,
      requestFocus: requestFocus,
    ),
  );
}

Future<T?> showMotionBottomSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  Color? backgroundColor,
  String? barrierLabel,
  double? elevation,
  ShapeBorder? shape,
  Clip? clipBehavior,
  BoxConstraints? constraints,
  Color? barrierColor,
  bool isScrollControlled = false,
  double scrollControlDisabledMaxHeightRatio = 9 / 16,
  bool useRootNavigator = false,
  bool isDismissible = true,
  bool enableDrag = true,
  bool? showDragHandle,
  bool useSafeArea = false,
  RouteSettings? routeSettings,
  AnimationController? transitionAnimationController,
  Offset? anchorPoint,
  bool? requestFocus,
}) => showModalBottomSheet<T>(
  context: context,
  builder: builder,
  backgroundColor: backgroundColor,
  barrierLabel: barrierLabel,
  elevation: elevation,
  shape: shape,
  clipBehavior: clipBehavior,
  constraints: constraints,
  barrierColor: barrierColor,
  isScrollControlled: isScrollControlled,
  scrollControlDisabledMaxHeightRatio: scrollControlDisabledMaxHeightRatio,
  useRootNavigator: useRootNavigator,
  isDismissible: isDismissible,
  enableDrag: enableDrag,
  showDragHandle: showDragHandle,
  useSafeArea: useSafeArea,
  routeSettings: routeSettings,
  transitionAnimationController: transitionAnimationController,
  anchorPoint: anchorPoint,
  requestFocus: requestFocus,
  sheetAnimationStyle: AnimationStyle(
    duration: AppMotion.durationOf(
      context,
      AppMotion.emphasized,
      listen: false,
    ),
    reverseDuration: AppMotion.durationOf(
      context,
      AppMotion.standard,
      listen: false,
    ),
    curve: AppMotion.enter,
    reverseCurve: AppMotion.exit,
  ),
);

/// Passive pointer observation preserves the child's gesture and callback.
class MotionPress extends StatefulWidget {
  const MotionPress({
    super.key,
    required this.child,
    this.enabled = true,
    this.scaleFactor = 0.98,
  });
  final Widget child;
  final bool enabled;
  final double scaleFactor;

  @override
  State<MotionPress> createState() => _MotionPressState();
}

class _MotionPressState extends State<MotionPress>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pressure = AnimationController.unbounded(
    vsync: this,
    value: 0,
  );
  final Set<int> _pointers = {};
  bool _hovered = false;

  bool get _enabled {
    if (!widget.enabled) return false;
    final child = widget.child;
    if (child is ButtonStyleButton) {
      return child.onPressed != null || child.onLongPress != null;
    }
    if (child is IconButton) {
      return child.onPressed != null || child.onLongPress != null;
    }
    return true;
  }

  void _settle() {
    if (!mounted) return;
    if (!_enabled ||
        AppMotion.reducedOf(context) ||
        !TickerMode.valuesOf(context).enabled) {
      _pointers.clear();
      _hovered = false;
      _pressure.value = 0;
      return;
    }
    final target = _pointers.isNotEmpty ? 1.0 : (_hovered ? 0.15 : 0.0);
    _pressure.animateWith(
      SpringSimulation(
        AppMotion.pressSpring,
        _pressure.value,
        target,
        _pressure.velocity,
      ),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (AppMotion.reducedOf(context) || !TickerMode.valuesOf(context).enabled) {
      _pointers.clear();
      _hovered = false;
      _pressure.value = 0;
    }
  }

  @override
  void didUpdateWidget(MotionPress oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_enabled) {
      _pointers.clear();
      _hovered = false;
      _pressure.value = 0;
    }
  }

  @override
  void dispose() {
    _pressure.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MouseRegion(
    onEnter: (_) {
      _hovered = true;
      _settle();
    },
    onExit: (_) {
      _hovered = false;
      _settle();
    },
    child: Listener(
      onPointerDown: (event) {
        _pointers.add(event.pointer);
        _settle();
      },
      onPointerUp: (event) {
        _pointers.remove(event.pointer);
        _settle();
      },
      onPointerCancel: (event) {
        _pointers.remove(event.pointer);
        _settle();
      },
      child: AnimatedBuilder(
        animation: _pressure,
        child: widget.child,
        builder: (context, child) => Transform.scale(
          scale: 1 - (1 - widget.scaleFactor) * _pressure.value,
          child: child,
        ),
      ),
    ),
  );
}

abstract final class MotionImage {
  static Widget frameBuilder(
    BuildContext context,
    Widget child,
    int? frame,
    bool wasSynchronouslyLoaded,
  ) => wasSynchronouslyLoaded
      ? child
      : AnimatedOpacity(
          duration: AppMotion.durationOf(context, AppMotion.standard),
          curve: AppMotion.enter,
          opacity: frame == null ? 0 : 1,
          child: child,
        );
}

/// Keeps indeterminate progress still when motion is disabled, and preserves
/// offstage ticker suppression inherited from the containing screen.
class MotionProgress extends StatefulWidget {
  const MotionProgress({super.key, required this.child});
  final Widget child;

  @override
  State<MotionProgress> createState() => _MotionProgressState();
}

class _MotionProgressState extends State<MotionProgress>
    with SingleTickerProviderStateMixin {
  late final AnimationController _still = AnimationController(
    vsync: this,
    duration: AppMotion.page,
    value: 0.45,
  );

  Widget _indicator(BuildContext context) {
    final child = widget.child;
    if (!AppMotion.reducedOf(context)) return child;
    // A stopped indeterminate indicator at its default zero phase is invisible.
    // Keep a visible fixed phase while retaining indeterminate semantics.
    if (child is CircularProgressIndicator && child.value == null) {
      return CircularProgressIndicator(
        key: child.key,
        controller: _still,
        backgroundColor: child.backgroundColor,
        color: child.color,
        valueColor: child.valueColor,
        strokeWidth: child.strokeWidth,
        strokeAlign: child.strokeAlign,
        strokeCap: child.strokeCap,
        constraints: child.constraints,
        trackGap: child.trackGap,
        padding: child.padding,
        semanticsLabel: child.semanticsLabel,
        semanticsValue: child.semanticsValue,
      );
    }
    if (child is LinearProgressIndicator && child.value == null) {
      return LinearProgressIndicator(
        key: child.key,
        controller: _still,
        backgroundColor: child.backgroundColor,
        color: child.color,
        valueColor: child.valueColor,
        minHeight: child.minHeight,
        borderRadius: child.borderRadius,
        stopIndicatorColor: child.stopIndicatorColor,
        stopIndicatorRadius: child.stopIndicatorRadius,
        trackGap: child.trackGap,
        semanticsLabel: child.semanticsLabel,
        semanticsValue: child.semanticsValue,
      );
    }
    return child;
  }

  @override
  void dispose() {
    _still.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TickerMode(
    enabled:
        !AppMotion.reducedOf(context) && TickerMode.valuesOf(context).enabled,
    child: _indicator(context),
  );
}

/// Reconciles presentation rows by identity without delaying data changes.
/// Lazy sliver layout is retained; removed rows are inert during their exit.
class MotionSliverList<T> extends StatefulWidget {
  const MotionSliverList({
    super.key,
    required this.items,
    required this.itemKey,
    required this.itemBuilder,
  });

  final List<T> items;
  final Object Function(T item) itemKey;
  final Widget Function(BuildContext context, T item, int index) itemBuilder;

  @override
  State<MotionSliverList<T>> createState() => _MotionSliverListState<T>();
}

class _MotionSliverListState<T> extends State<MotionSliverList<T>> {
  final _listKey = GlobalKey<SliverAnimatedListState>();
  late final List<T> _visible = List<T>.of(widget.items);
  final Map<Object, double> _heights = {};

  bool _debugAssertUniqueKeys() {
    assert(() {
      final seen = <Object>{};
      for (final item in widget.items) {
        final key = widget.itemKey(item);
        if (!seen.add(key)) {
          throw FlutterError(
            'MotionSliverList requires unique itemKey values; duplicate: $key',
          );
        }
      }
      return true;
    }());
    return true;
  }

  @override
  void initState() {
    super.initState();
    assert(_debugAssertUniqueKeys());
  }

  void _removeItemAt(
    int index,
    T item,
    Object oldKey,
    MotionSliverList<T> previous, {
    required Duration duration,
    bool relocating = false,
  }) {
    // A moved row keeps its keyed live element. Only its old layout space exits;
    // rebuilding the row here would mount a second editor/stateful card.
    final removed = relocating
        ? SizedBox(height: _heights[oldKey] ?? 0)
        : previous.itemBuilder(context, item, index);
    if (!relocating) _heights.remove(oldKey);
    _listKey.currentState?.removeItem(
      index,
      (context, animation) => IgnorePointer(
        child: ExcludeSemantics(
          child: ExcludeFocus(
            child: TickerMode(
              enabled: false,
              child: _rowTransition(animation, removed),
            ),
          ),
        ),
      ),
      duration: duration,
    );
  }

  @override
  void didUpdateWidget(MotionSliverList<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    assert(_debugAssertUniqueKeys());
    final wanted = widget.items.map(widget.itemKey).toSet();
    if (_listKey.currentState == null) {
      _visible
        ..clear()
        ..addAll(widget.items);
      _heights.removeWhere((key, _) => !wanted.contains(key));
      return;
    }
    final duration = AppMotion.durationOf(context, AppMotion.standard);
    final retained = <T>[];
    for (var index = _visible.length - 1; index >= 0; index--) {
      final item = _visible[index];
      final oldKey = oldWidget.itemKey(item);
      if (!wanted.contains(oldKey)) {
        _removeItemAt(index, item, oldKey, oldWidget, duration: duration);
      } else {
        retained.add(item);
      }
    }
    for (
      var left = 0, right = retained.length - 1;
      left < right;
      left++, right--
    ) {
      final tmp = retained[left];
      retained[left] = retained[right];
      retained[right] = tmp;
    }

    final m = retained.length;
    final retainedPos = <Object, int>{};
    for (var slot = 0; slot < m; slot++) {
      retainedPos.putIfAbsent(widget.itemKey(retained[slot]), () => slot);
    }

    // Fenwick tree over [1..m] tracks active retained offsets in O(log M)
    // so relocations preserve exact SliverAnimatedList order without O(N^2) scans.
    final bit = Int32List(m + 1);
    for (var i = 1; i <= m; i++) {
      bit[i] += 1;
      final parent = i + (i & -i);
      if (parent <= m) bit[parent] += bit[i];
    }
    final consumed = Uint8List(m);
    var firstActive = 0;
    final listState = _listKey.currentState!;

    for (var index = 0; index < widget.items.length; index++) {
      final item = widget.items[index];
      final identity = widget.itemKey(item);
      final slot = retainedPos[identity];
      if (slot != null && consumed[slot] == 0) {
        if (slot != firstActive) {
          var activeBefore = 0;
          for (var i = slot; i > 0; i -= i & -i) {
            activeBefore += bit[i];
          }
          final existing = index + activeBefore;
          final movedItem = retained[slot];
          _removeItemAt(
            existing,
            movedItem,
            oldWidget.itemKey(movedItem),
            oldWidget,
            duration: duration,
            relocating: true,
          );
          listState.insertItem(index, duration: duration);
        }
        consumed[slot] = 1;
        for (var i = slot + 1; i <= m; i += i & -i) {
          bit[i] -= 1;
        }
        while (firstActive < m && consumed[firstActive] != 0) {
          firstActive++;
        }
      } else {
        listState.insertItem(index, duration: duration);
      }
    }
    _visible
      ..clear()
      ..addAll(widget.items);
    _heights.removeWhere((key, _) => !wanted.contains(key));
  }

  Widget _rowTransition(Animation<double> animation, Widget child) {
    final progress = animation.drive(CurveTween(curve: AppMotion.enter));
    return SizeTransition(
      sizeFactor: progress,
      alignment: Alignment.topCenter,
      child: FadeTransition(opacity: progress, child: child),
    );
  }

  @override
  Widget build(BuildContext context) {
    final indices = <Key, int>{
      for (var index = 0; index < _visible.length; index++)
        ValueKey(widget.itemKey(_visible[index])): index,
    };
    return SliverAnimatedList(
      key: _listKey,
      initialItemCount: _visible.length,
      findChildIndexCallback: (key) => indices[key],
      itemBuilder: (context, index, animation) {
        final item = _visible[index];
        return KeyedSubtree(
          key: ValueKey(widget.itemKey(item)),
          child: _rowTransition(
            animation,
            MotionEntrance(
              index: index,
              child: _MotionMeasure(
                onSize: (size) => _heights[widget.itemKey(item)] = size.height,
                child: widget.itemBuilder(context, item, index),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _MotionMeasure extends SingleChildRenderObjectWidget {
  const _MotionMeasure({required this.onSize, required super.child});
  final ValueChanged<Size> onSize;

  @override
  RenderObject createRenderObject(BuildContext context) => _MeasureBox(onSize);

  @override
  void updateRenderObject(
    BuildContext context,
    covariant _MeasureBox renderObject,
  ) {
    renderObject.onSize = onSize;
  }
}

class _MeasureBox extends RenderProxyBox {
  _MeasureBox(this.onSize);
  ValueChanged<Size> onSize;

  @override
  void performLayout() {
    super.performLayout();
    onSize(size);
  }
}

/// Paint-only highlight for existing skeletons: no masks, blur, or saveLayer.
class MotionShimmer extends StatefulWidget {
  const MotionShimmer({super.key, required this.child});
  final Widget child;

  @override
  State<MotionShimmer> createState() => _MotionShimmerState();
}

class _MotionShimmerState extends State<MotionShimmer>
    with SingleTickerProviderStateMixin {
  late final AnimationController _phase = AnimationController(
    vsync: this,
    duration: AppMotion.page,
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (AppMotion.reducedOf(context) || !TickerMode.valuesOf(context).enabled) {
      _phase.stop();
      _phase.value = 0;
    } else if (!_phase.isAnimating) {
      _phase.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _phase.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: CustomPaint(
      foregroundPainter: _ShimmerPainter(
        _phase,
        brightness: Theme.of(context).brightness,
      ),
      child: widget.child,
    ),
  );
}

class _ShimmerPainter extends CustomPainter {
  _ShimmerPainter(this.phase, {this.brightness = Brightness.dark})
    : super(repaint: phase);
  final Animation<double> phase;
  final Brightness brightness;

  static final Paint _paint = Paint();
  static const List<Color> _darkColors = [
    Colors.transparent,
    Color(0x14FFFFFF),
    Colors.transparent,
  ];
  static const List<Color> _lightColors = [
    Colors.transparent,
    Color(0x14000000),
    Colors.transparent,
  ];
  static const List<double> _stops = [0.0, 0.5, 1.0];

  @override
  void paint(Canvas canvas, Size size) {
    if (phase.value == 0 || size.isEmpty) return;
    final offset = AppMotion.move.transform(phase.value) * 3 - 1.5;
    final bounds = Offset.zero & size;
    _paint.shader = LinearGradient(
      begin: Alignment(offset - 0.5, -1),
      end: Alignment(offset + 0.5, 1),
      colors: brightness == Brightness.dark ? _darkColors : _lightColors,
      stops: _stops,
    ).createShader(bounds);
    try {
      canvas.drawRect(bounds, _paint);
    } finally {
      _paint.shader = null;
    }
  }

  @override
  bool shouldRepaint(_ShimmerPainter oldDelegate) =>
      oldDelegate.phase != phase || oldDelegate.brightness != brightness;
}
