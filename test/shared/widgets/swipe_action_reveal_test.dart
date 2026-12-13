import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/shared/widgets/swipe_action_reveal.dart';

void main() {
  Widget harness(
    VoidCallback action, {
    TextDirection direction = TextDirection.ltr,
  }) => MaterialApp(
    home: Directionality(
      textDirection: direction,
      child: Scaffold(
        body: Center(
          child: SizedBox(
            width: 320,
            child: SwipeActionReveal(
              onAction: action,
              child: const ColoredBox(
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
  );

  testWidgets('swipe only reveals; explicit action tap opens detail', (
    tester,
  ) async {
    var actions = 0;
    await tester.pumpWidget(harness(() => actions++));
    await tester.drag(
      find.byKey(const ValueKey('ticket')),
      const Offset(-140, 0),
    );
    await tester.pumpAndSettle();
    expect(actions, 0);
    expect(find.text('Ticket'), findsOneWidget);
    await tester.tap(find.text('View details'));
    await tester.pumpAndSettle();
    expect(actions, 1);
    expect(find.text('Ticket'), findsOneWidget);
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
  });
}
