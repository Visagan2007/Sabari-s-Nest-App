import 'package:flutter/semantics.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/shared/widgets/swipe_action_reveal.dart';

void main() {
  Widget harness(
    VoidCallback action, {
    TextDirection direction = TextDirection.ltr,
    double textScale = 1,
    Widget? child,
  }) => MaterialApp(
    home: Directionality(
      textDirection: direction,
      child: MediaQuery(
        data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
        child: Scaffold(
          body: Center(
            child: SizedBox(
              width: 320,
              child: SwipeActionReveal(
                onAction: action,
                child:
                    child ??
                    const ColoredBox(
                      key: ValueKey('ticket'),
                      color: Colors.white,
                      child: SizedBox(
                        height: 160,
                        child: Center(child: Text('Ticket')),
                      ),
                    ),
              ),
            ),
          ),
        ),
      ),
    ),
  );

  testWidgets('swipe only reveals; explicit action tap opens detail', (
    tester,
  ) async {
    var actions = 0;
    await tester.pumpWidget(harness(() => actions++));
    expect(
      find.descendant(
        of: find.byType(SwipeActionReveal),
        matching: find.byType(ColoredBox),
      ),
      findsOneWidget, // Only the ticket's white ColoredBox when closed
    );
    await tester.drag(
      find.byKey(const ValueKey('ticket')),
      const Offset(-140, 0),
    );
    await tester.pumpAndSettle();
    expect(actions, 0);
    expect(find.text('Ticket'), findsOneWidget);
    final button = tester.widget<TextButton>(find.byType(TextButton));
    final scheme = Theme.of(tester.element(find.byType(SwipeActionReveal)))
        .colorScheme;
    expect(
      button.style?.foregroundColor?.resolve({}),
      scheme.onPrimaryContainer,
    );
    await tester.tap(find.text('View details'));
    await tester.pumpAndSettle();
    expect(actions, 1);
    expect(find.text('Ticket'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('RTL reveals in the opposite direction without executing', (
    tester,
  ) async {
    var actions = 0;
    await tester.pumpWidget(
      harness(() => actions++, direction: TextDirection.rtl),
    );
    await tester.drag(
      find.byKey(const ValueKey('ticket')),
      const Offset(140, 0),
    );
    await tester.pumpAndSettle();
    expect(actions, 0);
    await tester.tap(find.text('View details'));
    await tester.pumpAndSettle();
    expect(actions, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('partial drag snaps back closed in LTR and RTL', (tester) async {
    var actions = 0;
    await tester.pumpWidget(harness(() => actions++));
    await tester.drag(
      find.byKey(const ValueKey('ticket')),
      const Offset(-25, 0),
    );
    await tester.pumpAndSettle();
    expect(actions, 0);
    expect(find.text('View details'), findsNothing);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(
      harness(() => actions++, direction: TextDirection.rtl),
    );
    await tester.drag(
      find.byKey(const ValueKey('ticket')),
      const Offset(25, 0),
    );
    await tester.pumpAndSettle();
    expect(actions, 0);
    expect(find.text('View details'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'drag does not rebuild child, scales at 2x text, unfocuses on close, and exposes custom semantics action',
    (tester) async {
      var actions = 0;
      var childBuilds = 0;
      final handle = tester.ensureSemantics();
      try {
        await tester.pumpWidget(
          harness(
            () => actions++,
            textScale: 2.0,
            child: Builder(
              builder: (context) {
                childBuilds++;
                return const ColoredBox(
                  key: ValueKey('ticket'),
                  color: Colors.white,
                  child: SizedBox(
                    height: 160,
                    child: Center(child: Text('Ticket')),
                  ),
                );
              },
            ),
          ),
        );
        expect(childBuilds, 1);

        final node = tester.getSemantics(find.byType(SwipeActionReveal));
        final actionId = CustomSemanticsAction.getIdentifier(
          const CustomSemanticsAction(label: 'View details'),
        );
        expect(
          node.getSemanticsData().customSemanticsActionIds,
          contains(actionId),
        );
        node.owner!.performAction(
          node.id,
          SemanticsAction.customAction,
          actionId,
        );
        await tester.pump();
        expect(actions, 1);

        final gesture = await tester.startGesture(
          tester.getCenter(find.byKey(const ValueKey('ticket'))),
        );
        await gesture.moveBy(const Offset(-60, 0));
        await tester.pump();
        await gesture.moveBy(const Offset(-80, 0));
        await tester.pump();
        await gesture.up();
        await tester.pumpAndSettle();
        expect(childBuilds, 1);
        expect(tester.takeException(), isNull);

        final actionBtnFocus = Focus.of(
          tester.element(find.text('View details')),
        );
        actionBtnFocus.requestFocus();
        await tester.pump();
        expect(actionBtnFocus.hasFocus, isTrue);

        final visibleCardPoint =
            tester.getTopLeft(find.byType(SwipeActionReveal)) +
            const Offset(40, 80);
        await tester.dragFrom(visibleCardPoint, const Offset(160, 0));
        await tester.pumpAndSettle();
        expect(actionBtnFocus.hasFocus, isFalse);
        expect(tester.takeException(), isNull);
      } finally {
        handle.dispose();
      }
    },
  );
}
