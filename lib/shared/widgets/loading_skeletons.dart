import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../core/theme/motion.dart';

enum _SkeletonLayout { tickets, rooms, payments }

/// Layout-only placeholders: no invented counts, progress, or status text.
/// Existing shimmer supplies platform accessibility and hidden-ticker policy.
class AppLoadingSkeleton extends StatelessWidget {
  const AppLoadingSkeleton.tickets({super.key})
    : _layout = _SkeletonLayout.tickets;
  const AppLoadingSkeleton.rooms({super.key}) : _layout = _SkeletonLayout.rooms;
  const AppLoadingSkeleton.payments({super.key})
    : _layout = _SkeletonLayout.payments;

  final _SkeletonLayout _layout;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final borderColor = scheme.outlineVariant;
    final fillColor = scheme.surfaceContainerHighest;

    return IgnorePointer(
      child: ExcludeSemantics(
        child: MotionShimmer(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final hasBoundedWidth = constraints.hasBoundedWidth;
              final width = hasBoundedWidth
                  ? constraints.maxWidth
                  : MediaQuery.sizeOf(context).width;
              final content = Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: switch (_layout) {
                  _SkeletonLayout.tickets => [
                    _Line(width: 180, height: 24, color: fillColor),
                    const SizedBox(height: 20),
                    _metrics(borderColor: borderColor, fillColor: fillColor),
                    const SizedBox(height: 20),
                    _Line(height: 48, color: fillColor),
                    const SizedBox(height: 12),
                    _Line(height: 44, color: fillColor),
                    const SizedBox(height: 20),
                    _cards(
                      width,
                      columns: width >= 900 ? 2 : 1,
                      count: 4,
                      borderColor: borderColor,
                      fillColor: fillColor,
                    ),
                  ],
                  _SkeletonLayout.rooms => [
                    _Line(width: 190, height: 24, color: fillColor),
                    const SizedBox(height: 20),
                    _metrics(borderColor: borderColor, fillColor: fillColor),
                    const SizedBox(height: 20),
                    _Line(height: 48, color: fillColor),
                    const SizedBox(height: 20),
                    _cards(
                      width,
                      columns: width >= 900
                          ? 3
                          : width >= 330
                          ? 2
                          : 1,
                      count: 6,
                      rooms: true,
                      borderColor: borderColor,
                      fillColor: fillColor,
                    ),
                  ],
                  _SkeletonLayout.payments => [
                    _Line(height: 48, color: fillColor),
                    const SizedBox(height: 20),
                    _Card(
                      borderColor: borderColor,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _Line(width: 130, color: fillColor),
                          const SizedBox(height: 18),
                          _Line(width: 160, height: 36, color: fillColor),
                          const SizedBox(height: 22),
                          _Line(height: 1, color: fillColor),
                          const SizedBox(height: 16),
                          _Line(width: 180, color: fillColor),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                    _cards(
                      width,
                      columns: width >= 900 ? 2 : 1,
                      count: 2,
                      borderColor: borderColor,
                      fillColor: fillColor,
                    ),
                  ],
                },
              );
              return hasBoundedWidth
                  ? content
                  : SizedBox(width: width, child: content);
            },
          ),
        ),
      ),
    );
  }

  Widget _metrics({required Color borderColor, required Color fillColor}) =>
      Row(
        children: [
          for (var i = 0; i < 3; i++) ...[
            if (i > 0) const SizedBox(width: 10),
            Expanded(
              child: _Card(
                borderColor: borderColor,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _Line(width: 26, height: 22, color: fillColor),
                    const SizedBox(height: 14),
                    _Line(height: 18, color: fillColor),
                    const SizedBox(height: 10),
                    _Line(height: 10, color: fillColor),
                  ],
                ),
              ),
            ),
          ],
        ],
      );

  Widget _cards(
    double width, {
    required int columns,
    required int count,
    required Color borderColor,
    required Color fillColor,
    bool rooms = false,
  }) {
    final cardWidth = math
        .max(0.0, ((width - (columns - 1) * 14) / columns) - 0.5)
        .floorToDouble();
    return Wrap(
      spacing: 14,
      runSpacing: 14,
      children: [
        for (var i = 0; i < count; i++)
          SizedBox(
            width: cardWidth,
            child: _Card(
              borderColor: borderColor,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      _Line(width: 32, height: 32, color: fillColor),
                      const SizedBox(width: 12),
                      Expanded(child: _Line(height: 18, color: fillColor)),
                    ],
                  ),
                  const SizedBox(height: 18),
                  if (rooms) ...[
                    for (var row = 0; row < 2; row++) ...[
                      if (row > 0) const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(child: _Line(height: 35, color: fillColor)),
                          const SizedBox(width: 10),
                          Expanded(child: _Line(height: 35, color: fillColor)),
                        ],
                      ),
                    ],
                  ] else ...[
                    _Line(height: 14, color: fillColor),
                    const SizedBox(height: 10),
                    FractionallySizedBox(
                      widthFactor: 0.7,
                      alignment: AlignmentDirectional.centerStart,
                      child: _Line(height: 12, color: fillColor),
                    ),
                    const SizedBox(height: 20),
                    Row(
                      children: [
                        _Line(width: 28, height: 28, color: fillColor),
                        const SizedBox(width: 10),
                        Expanded(child: _Line(height: 12, color: fillColor)),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({required this.borderColor, required this.child});
  final Color borderColor;
  final Widget child;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      border: Border.all(color: borderColor),
      borderRadius: BorderRadius.circular(16),
    ),
    child: Padding(padding: const EdgeInsets.all(14), child: child),
  );
}

class _Line extends StatelessWidget {
  const _Line({this.width, this.height = 14, required this.color});
  final double? width;
  final double height;
  final Color color;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: width ?? double.infinity,
    height: height,
    child: DecoratedBox(
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(7),
      ),
    ),
  );
}
