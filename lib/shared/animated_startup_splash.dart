import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/motion.dart';

class AnimatedStartupSplash extends StatefulWidget {
  const AnimatedStartupSplash({super.key, this.slow = false});

  final bool slow;

  static const background = Color(0xFFF1F7F4);

  @override
  State<AnimatedStartupSplash> createState() => _AnimatedStartupSplashState();
}

class _AnimatedStartupSplashState extends State<AnimatedStartupSplash>
    with SingleTickerProviderStateMixin {
  late final AnimationController _animation = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2400),
  );
  bool _reduced = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduced =
        AppMotion.reducedOf(context) ||
        MediaQuery.accessibleNavigationOf(context);
    if (_reduced || !TickerMode.valuesOf(context).enabled) {
      _animation.stop();
    } else if (!_animation.isAnimating) {
      _animation.repeat();
    }
  }

  @override
  void dispose() {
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
        body: SafeArea(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final illustrationSize = math.min(
                224.0,
                math.min(
                  constraints.maxWidth - 48,
                  math.max(144.0, constraints.maxHeight * 0.3),
                ),
              );
              return SingleChildScrollView(
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    minWidth: constraints.maxWidth,
                    minHeight: constraints.maxHeight,
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 28,
                      vertical: 32,
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        ExcludeSemantics(
                          child: RepaintBoundary(
                            child: CustomPaint(
                              size: Size.square(illustrationSize),
                              painter: _NestPainter(
                                animation: _animation,
                                reduced: _reduced,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 20),
                        const Text(
                          "Sabari's Nest",
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontFamily: 'Roboto',
                            fontSize: 30,
                            fontWeight: FontWeight.w600,
                            letterSpacing: -1,
                            height: 1.15,
                            color: ink,
                          ),
                        ),
                        const SizedBox(height: 12),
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
                        const SizedBox(height: 44),
                        ExcludeSemantics(
                          child: RepaintBoundary(
                            child: CustomPaint(
                              size: const Size(36, 12),
                              painter: _LoadingDotsPainter(
                                animation: _animation,
                                reduced: _reduced,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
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
                          const SizedBox(height: 20),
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
    );
  }
}

class _NestPainter extends CustomPainter {
  _NestPainter({required this.animation, required this.reduced})
    : super(repaint: animation);

  final Animation<double> animation;
  final bool reduced;
  final Paint _paint = Paint()..isAntiAlias = true;

  static const green = Color(0xFF3A655B);
  static const softGreen = Color(0xFF88AD9C);
  static const pink = Color(0xFFE7ADA9);

  static final _bowl = Path()
    ..moveTo(43, 147)
    ..cubicTo(62, 200, 173, 205, 199, 147)
    ..cubicTo(155, 167, 88, 169, 43, 147)
    ..close();
  static final _tail = Path()
    ..moveTo(136, 126)
    ..quadraticBezierTo(153, 146, 164, 184)
    ..quadraticBezierTo(143, 172, 126, 146)
    ..close();
  static final _bird = Path()
    ..moveTo(111, 150)
    ..cubicTo(93, 134, 98, 111, 103, 98)
    ..cubicTo(99, 77, 110, 62, 126, 63)
    ..cubicTo(142, 64, 149, 77, 145, 91)
    ..cubicTo(158, 108, 158, 137, 144, 157)
    ..quadraticBezierTo(127, 162, 111, 150)
    ..close();
  static final _wing = Path()
    ..moveTo(131, 102)
    ..cubicTo(151, 105, 160, 133, 145, 151)
    ..cubicTo(132, 141, 123, 119, 131, 102)
    ..close();
  static final _beak = Path()
    ..moveTo(143, 77)
    ..quadraticBezierTo(159, 79, 154, 99)
    ..lineTo(142, 89)
    ..close();
  static final _nestStrands = <Path>[
    Path()
      ..moveTo(43, 147)
      ..cubicTo(79, 171, 162, 174, 199, 147),
    Path()
      ..moveTo(46, 158)
      ..cubicTo(88, 186, 159, 183, 192, 159),
    Path()
      ..moveTo(59, 174)
      ..cubicTo(94, 193, 148, 195, 178, 176),
    Path()
      ..moveTo(62, 144)
      ..cubicTo(73, 133, 100, 132, 110, 135),
    Path()
      ..moveTo(153, 137)
      ..quadraticBezierTo(180, 135, 189, 145),
  ];
  static final _leaf = Path()
    ..moveTo(68, 107)
    ..quadraticBezierTo(43, 106, 45, 86)
    ..quadraticBezierTo(68, 86, 68, 107)
    ..close();

  void _fill(Canvas canvas, Path path, Color color) {
    _paint
      ..style = PaintingStyle.fill
      ..color = color;
    canvas.drawPath(path, _paint);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final phase = reduced ? 0.0 : animation.value * math.pi * 2;
    final breath = math.sin(phase);
    canvas.save();
    canvas.scale(size.width / 240, size.height / 240);

    _fill(canvas, _bowl, const Color(0xFFDCE9E1));
    _paint
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round
      ..color = softGreen;
    canvas.drawArc(
      const Rect.fromLTWH(43, 132, 156, 37),
      3.3,
      2.8,
      false,
      _paint,
    );

    canvas.save();
    canvas.translate(0, breath * -2.5);
    canvas.translate(128, 148);
    canvas.rotate(breath * 0.018);
    canvas.translate(-128, -148);
    _fill(canvas, _tail, green);
    _fill(canvas, _bird, pink);
    _fill(canvas, _wing, green);
    _paint
      ..style = PaintingStyle.fill
      ..color = const Color(0xFFFCF9F6);
    canvas.drawOval(const Rect.fromLTWH(123, 74, 20, 23), _paint);
    _paint.color = const Color(0xFF253F36);
    canvas.drawCircle(const Offset(135, 82), 3.1, _paint);
    _fill(canvas, _beak, const Color(0xFFD3A757));
    _paint
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.4
      ..strokeCap = StrokeCap.round
      ..color = const Color(0xFF83BBAE);
    canvas.drawLine(const Offset(136, 119), const Offset(146, 141), _paint);
    canvas.restore();

    _paint
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round;
    for (var index = 0; index < _nestStrands.length; index++) {
      final glow = reduced ? 0.0 : (math.sin(phase - index * 0.65) + 1) / 2;
      _paint.color = Color.lerp(softGreen, green, glow)!;
      canvas.drawPath(_nestStrands[index], _paint);
    }

    canvas.save();
    canvas.translate(68, 107);
    canvas.rotate(breath * -0.06);
    canvas.translate(-68, -107);
    _fill(canvas, _leaf, const Color(0xFFAAC6B3));
    _paint
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round
      ..color = softGreen;
    canvas.drawLine(const Offset(55, 97), const Offset(75, 116), _paint);
    canvas.restore();
    canvas.restore();
  }

  @override
  bool shouldRepaint(_NestPainter oldDelegate) =>
      oldDelegate.animation != animation || oldDelegate.reduced != reduced;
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
