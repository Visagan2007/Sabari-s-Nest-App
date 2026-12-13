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
  Widget build(BuildContext context) => IgnorePointer(
    child: ExcludeSemantics(
      child: MotionShimmer(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: switch (_layout) {
                _SkeletonLayout.tickets => [
                  const _Line(width: 180, height: 24),
                  const SizedBox(height: 20),
                  _metrics(),
                  const SizedBox(height: 20),
                  const _Line(height: 48),
                  const SizedBox(height: 12),
                  const _Line(height: 44),
                  const SizedBox(height: 20),
                  _cards(width, columns: width >= 900 ? 2 : 1, count: 4),
                ],
                _SkeletonLayout.rooms => [
                  const _Line(width: 190, height: 24),
                  const SizedBox(height: 20),
                  _metrics(),
                  const SizedBox(height: 20),
                  const _Line(height: 48),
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
                  ),
                ],
                _SkeletonLayout.payments => [
                  const _Line(height: 48),
                  const SizedBox(height: 20),
                  const _Card(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _Line(width: 130),
                        SizedBox(height: 18),
                        _Line(width: 160, height: 36),
                        SizedBox(height: 22),
                        _Line(height: 1),
                        SizedBox(height: 16),
                        _Line(width: 180),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  _cards(width, columns: width >= 900 ? 2 : 1, count: 2),
                ],
              },
            );
          },
        ),
      ),
    ),
  );

  Widget _metrics() => Row(
    children: [
      for (var i = 0; i < 3; i++) ...[
        if (i > 0) const SizedBox(width: 10),
        const Expanded(
          child: _Card(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _Line(width: 26, height: 22),
                SizedBox(height: 14),
                _Line(height: 18),
                SizedBox(height: 10),
                _Line(height: 10),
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
    bool rooms = false,
  }) => Wrap(
    spacing: 14,
    runSpacing: 14,
    children: [
      for (var i = 0; i < count; i++)
        SizedBox(
          width: (width - (columns - 1) * 14) / columns,
          child: _Card(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Row(
                  children: [
                    _Line(width: 32, height: 32),
                    SizedBox(width: 12),
                    Expanded(child: _Line(height: 18)),
                  ],
                ),
                const SizedBox(height: 18),
                if (rooms) ...[
                  for (var row = 0; row < 2; row++) ...[
                    if (row > 0) const SizedBox(height: 10),
                    const Row(
                      children: [
                        Expanded(child: _Line(height: 35)),
                        SizedBox(width: 10),
                        Expanded(child: _Line(height: 35)),
                      ],
                    ),
                  ],
                ] else ...[
                  const _Line(height: 14),
                  const SizedBox(height: 10),
                  const FractionallySizedBox(
                    widthFactor: 0.7,
                    alignment: Alignment.centerLeft,
                    child: _Line(height: 12),
                  ),
                  const SizedBox(height: 20),
                  const Row(
                    children: [
                      _Line(width: 28, height: 28),
                      SizedBox(width: 10),
                      Expanded(child: _Line(height: 12)),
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

class _Card extends StatelessWidget {
  const _Card({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
      borderRadius: BorderRadius.circular(16),
    ),
    child: Padding(padding: const EdgeInsets.all(14), child: child),
  );
}

class _Line extends StatelessWidget {
  const _Line({this.width, this.height = 14});
  final double? width;
  final double height;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: width ?? double.infinity,
    height: height,
    child: DecoratedBox(
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(7),
      ),
    ),
  );
}
