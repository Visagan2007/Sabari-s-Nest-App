import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../core/theme/motion.dart';

class AnimatedStartupSplash extends StatefulWidget {
  const AnimatedStartupSplash({super.key, this.slow = false});

  final bool slow;

  static const background = Color(0xFFF1F7F4);

  @override
  State<AnimatedStartupSplash> createState() => _AnimatedStartupSplashState();
}

class _AnimatedStartupSplashState extends State<AnimatedStartupSplash>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final AnimationController _animation = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2400),
  );
  bool _animate = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _animate =
        !AppMotion.reducedOf(context) &&
        !MediaQuery.accessibleNavigationOf(context) &&
        TickerMode.valuesOf(context).enabled;
    _updateAnimation();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _updateAnimation(state);
  }

  void _updateAnimation([AppLifecycleState? lifecycle]) {
    final state = lifecycle ?? WidgetsBinding.instance.lifecycleState;
    if (!_animate || (state != null && state != AppLifecycleState.resumed)) {
      _animation.stop();
    } else if (!_animation.isAnimating) {
      _animation.repeat();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _animation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const ink = Color(0xFF294F45);
    const muted = Color(0xFF526B61);
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.dark,
        statusBarBrightness: Brightness.light,
        systemNavigationBarColor: AnimatedStartupSplash.background,
        systemNavigationBarIconBrightness: Brightness.dark,
      ),
      child: Scaffold(
        backgroundColor: AnimatedStartupSplash.background,
        body: DecoratedBox(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                Colors.white,
                Colors.white,
                AnimatedStartupSplash.background,
              ],
              stops: [0, 0.68, 1],
            ),
          ),
          child: SafeArea(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final compact =
                    constraints.maxWidth < 360 || constraints.maxHeight < 540;
                final padding = compact ? 24.0 : 28.0;
                final largeText =
                    MediaQuery.textScalerOf(context).scale(15) >= 24;
                final illustrationSize = math.min(
                  compact && largeText ? 176.0 : 284.0,
                  math.min(
                    math.max(0.0, constraints.maxWidth - padding * 2),
                    math.max(136.0, constraints.maxHeight * 0.39),
                  ),
                );
                return SingleChildScrollView(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      minWidth: constraints.maxWidth,
                      minHeight: constraints.maxHeight,
                    ),
                    child: Padding(
                      padding: EdgeInsets.symmetric(
                        horizontal: padding,
                        vertical: compact ? 24 : 32,
                      ),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          if (illustrationSize > 0) ...[
                            ExcludeSemantics(
                              child: SizedBox.square(
                                dimension: illustrationSize,
                                child: _StartupLogo(
                                  animate: _animate,
                                  size: illustrationSize,
                                ),
                              ),
                            ),
                            SizedBox(height: compact ? 16 : 20),
                          ],
                          Text(
                            "Sabari's Nest",
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontFamily: 'Roboto',
                              fontSize: compact ? 25 : 30,
                              fontWeight: FontWeight.w600,
                              letterSpacing: -1,
                              height: 1.15,
                              color: ink,
                            ),
                          ),
                          SizedBox(height: compact ? 8 : 12),
                          const Text(
                            'A little closer to home.',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontFamily: 'Roboto',
                              fontSize: 15,
                              height: 1.5,
                              color: muted,
                            ),
                          ),
                          SizedBox(height: compact ? 24 : 36),
                          ExcludeSemantics(
                            child: RepaintBoundary(
                              child: CustomPaint(
                                size: const Size(36, 12),
                                painter: _LoadingDotsPainter(
                                  animation: _animation,
                                  reduced: !_animate,
                                ),
                              ),
                            ),
                          ),
                          SizedBox(height: compact ? 8 : 12),
                          Semantics(
                            liveRegion: true,
                            child: const Text(
                              'Opening your account…',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontFamily: 'Roboto',
                                fontSize: 13,
                                height: 1.5,
                                color: muted,
                              ),
                            ),
                          ),
                          if (widget.slow) ...[
                            SizedBox(height: compact ? 14 : 20),
                            Semantics(
                              liveRegion: true,
                              child: const Text(
                                'This is taking longer than expected. Check your connection while we keep trying.',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontFamily: 'Roboto',
                                  fontSize: 14,
                                  height: 1.5,
                                  color: muted,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _StartupLogo extends StatefulWidget {
  const _StartupLogo({required this.animate, required this.size});

  final bool animate;
  final double size;

  @override
  State<_StartupLogo> createState() => _StartupLogoState();
}

class _StartupLogoState extends State<_StartupLogo>
    with SingleTickerProviderStateMixin {
  static const _cropScale = 500 / 340;
  late final _entrance = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1450),
    value: widget.animate ? 0 : 1,
  );
  bool _scheduled = false;

  @override
  void didUpdateWidget(covariant _StartupLogo oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.animate) _entrance.value = 1;
  }

  @override
  void dispose() {
    _entrance.dispose();
    super.dispose();
  }

  Widget _crop(Widget image) => ClipRect(
    child: FractionallySizedBox(
      widthFactor: _cropScale,
      heightFactor: _cropScale,
      child: image,
    ),
  );

  Widget _startWhenDecoded(
    BuildContext context,
    Widget image,
    int? frame,
    bool wasSynchronouslyLoaded,
  ) {
    if (frame != null && !_scheduled) {
      _scheduled = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && widget.animate) _entrance.forward();
      });
    }
    return image;
  }

  Widget _handleArtworkError(
    BuildContext context,
    Object error,
    StackTrace? stackTrace,
  ) {
    if (!_scheduled && _entrance.value < 1) {
      _scheduled = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _entrance.value = 1;
      });
    }
    return const SizedBox.shrink();
  }

  @override
  Widget build(BuildContext context) {
    final cacheWidth = math.max(
      1,
      (widget.size * _cropScale * MediaQuery.devicePixelRatioOf(context))
          .round(),
    );
    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: _entrance,
        child: _crop(
          Image.asset(
            'assets/images/startup_logo.png',
            key: const ValueKey('startup-logo'),
            cacheWidth: cacheWidth,
            filterQuality: FilterQuality.medium,
            excludeFromSemantics: true,
            errorBuilder: (context, error, stackTrace) => Icon(
              Icons.home_work_rounded,
              size: widget.size * 0.48,
              color: const Color(0xFF294F45),
            ),
          ),
        ),
        builder: (context, crest) {
          final t = _entrance.value;
          if (t == 1) return crest!;

          final lift = const Interval(
            0,
            0.76,
            curve: Curves.easeInOutCubic,
          ).transform(t);
          final lettering = const Interval(
            0.63,
            1,
            curve: Curves.easeInOutCubic,
          ).transform(t);
          final settle = Curves.easeOutCubic.transform(t);

          return Transform.translate(
            offset: Offset(0, 12 * (1 - settle)),
            child: Transform.scale(
              scale: lerpDouble(0.94, 1, settle),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  ShaderMask(
                    blendMode: BlendMode.dstIn,
                    shaderCallback: (bounds) => RadialGradient(
                      center: Alignment(0, lerpDouble(0.36, -0.03, lift)!),
                      radius: lerpDouble(0.19, 0.76, lift)!,
                      colors: [
                        Colors.white,
                        Colors.white.withValues(
                          alpha: lerpDouble(0.62, 1, settle),
                        ),
                        Colors.white.withValues(
                          alpha: lerpDouble(0.16, 1, lift),
                        ),
                      ],
                      stops: const [0, 0.5, 1],
                    ).createShader(bounds),
                    child: _crop(
                      Image.asset(
                        'assets/images/startup_logo_artwork.png',
                        cacheWidth: cacheWidth,
                        frameBuilder: _startWhenDecoded,
                        errorBuilder: _handleArtworkError,
                        filterQuality: FilterQuality.medium,
                        excludeFromSemantics: true,
                      ),
                    ),
                  ),
                  Opacity(opacity: lettering, child: crest),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _LoadingDotsPainter extends CustomPainter {
  _LoadingDotsPainter({required this.animation, required this.reduced})
    : super(repaint: animation);

  final Animation<double> animation;
  final bool reduced;
  final Paint _paint = Paint()..isAntiAlias = true;

  @override
  void paint(Canvas canvas, Size size) {
    for (var index = 0; index < 3; index++) {
      final pulse = reduced
          ? 0.7
          : 0.3 +
                0.7 *
                    (math.sin(animation.value * math.pi * 2 - index * 0.9) +
                        1) /
                    2;
      _paint.color = const Color(0xFF3A655B).withValues(alpha: pulse);
      canvas.drawCircle(Offset(6 + index * 12, size.height / 2), 2.5, _paint);
    }
  }

  @override
  bool shouldRepaint(_LoadingDotsPainter oldDelegate) =>
      oldDelegate.animation != animation || oldDelegate.reduced != reduced;
}
