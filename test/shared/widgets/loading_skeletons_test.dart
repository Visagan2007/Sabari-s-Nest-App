import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/shared/widgets/app_state_widgets.dart';
import 'package:hostel_admin/core/state/load_state.dart';
import 'package:hostel_admin/shared/widgets/loading_skeletons.dart';

void main() {
  testWidgets('shaped loading retains slow feedback and cached content', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 480));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    for (final skeleton in const [
      AppLoadingSkeleton.tickets(),
      AppLoadingSkeleton.rooms(),
      AppLoadingSkeleton.payments(),
    ]) {
      final state = LoadStateController(
        slowAfter: const Duration(milliseconds: 20),
      );
      try {
        state.begin();
        await tester.pumpWidget(
          MaterialApp(
            home: MediaQuery(
              data: const MediaQueryData(
                size: Size(320, 480),
                textScaler: TextScaler.linear(2.5),
                disableAnimations: true,
              ),
              child: Scaffold(
                body: LoadStateView(
                  state: state,
                  onRetry: () async {},
                  loadingLabel: 'Loading your information',
                  loadingSkeleton: skeleton,
                  child: const Text('Saved information'),
                ),
              ),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 30));
        expect(find.text('Loading your information'), findsOneWidget);
        expect(
          find.textContaining('taking longer than expected'),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);

        state.succeed();
        await tester.pump(const Duration(milliseconds: 600));
        state.begin();
        await tester.pump(const Duration(milliseconds: 600));
        expect(find.text('Saved information'), findsOneWidget);
        expect(find.byType(AppLoadingSkeleton), findsNothing);
        expect(tester.takeException(), isNull);

        await tester.pumpWidget(const SizedBox.shrink());
      } finally {
        state.dispose();
      }
    }
  });

  testWidgets(
    'rooms skeleton keeps 3 columns on one row at 900px and aligns directionally in RTL',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(900, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        const MaterialApp(
          home: Directionality(
            textDirection: TextDirection.rtl,
            child: Scaffold(
              body: SingleChildScrollView(child: AppLoadingSkeleton.rooms()),
            ),
          ),
        ),
      );

      final wrap = tester.widget<Wrap>(find.byType(Wrap));
      final cardRects = find
          .descendant(
            of: find.byWidget(wrap),
            matching: find.byWidgetPredicate(
              (w) =>
                  w is SizedBox &&
                  w.width != null &&
                  w.width!.isFinite &&
                  w.width! > 100 &&
                  w.height == null,
            ),
          )
          .evaluate()
          .take(3)
          .map(
            (element) =>
                (element.renderObject! as RenderBox).localToGlobal(Offset.zero),
          )
          .toList();
      expect(cardRects, hasLength(3));
      expect(cardRects[0].dy, cardRects[1].dy);
      expect(cardRects[1].dy, cardRects[2].dy);

      await tester.pumpWidget(
        const MaterialApp(
          home: Directionality(
            textDirection: TextDirection.rtl,
            child: Scaffold(
              body: SingleChildScrollView(child: AppLoadingSkeleton.tickets()),
            ),
          ),
        ),
      );
      final boxes = tester.widgetList<FractionallySizedBox>(
        find.byType(FractionallySizedBox),
      );
      for (final box in boxes) {
        expect(box.alignment, AlignmentDirectional.centerStart);
      }
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'active shimmer animates when disableAnimations is false and disposes cleanly',
    (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(disableAnimations: false),
            child: Scaffold(
              body: SingleChildScrollView(child: AppLoadingSkeleton.tickets()),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(AppLoadingSkeleton), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('skeleton handles unbounded width constraints cleanly', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: AppLoadingSkeleton.payments(),
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
  });
}
