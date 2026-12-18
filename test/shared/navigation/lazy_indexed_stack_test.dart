import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/shared/navigation/lazy_indexed_stack.dart';

void main() {
  testWidgets(
    'tabs initialize only on visit and keep state with hidden tickers off',
    (tester) async {
      final starts = <String>[];
      Widget stack(int index) => MaterialApp(
        home: LazyIndexedStack(
          index: index,
          children: [
            _Probe('home', starts),
            _Probe('room', starts),
            _Probe('payments', starts),
          ],
        ),
      );
      await tester.pumpWidget(stack(0));
      expect(starts, ['home']);
      await tester.tap(find.text('home:0'));
      await tester.pump();
      expect(find.text('home:1'), findsOneWidget);
      await tester.pumpWidget(stack(1));
      expect(starts, ['home', 'room']);
      final hiddenHome = tester.element(
        find.text('home:1', skipOffstage: false),
      );
      expect(TickerMode.valuesOf(hiddenHome).enabled, isFalse);
      await tester.pumpWidget(stack(0));
      expect(starts, ['home', 'room']);
      expect(find.text('home:1'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('RTL reverses horizontal slide offset between tabs', (
    tester,
  ) async {
    Widget stack(int index, TextDirection direction) => MaterialApp(
      home: Directionality(
        textDirection: direction,
        child: LazyIndexedStack(
          index: index,
          children: const [Text('Tab 0'), Text('Tab 1')],
        ),
      ),
    );

    await tester.pumpWidget(stack(1, TextDirection.ltr));
    final ltrTween = tester
        .widgetList<TweenAnimationBuilder<Offset>>(
          find.byType(TweenAnimationBuilder<Offset>, skipOffstage: false),
        )
        .first;
    expect(ltrTween.tween.end, const Offset(-12, 0));

    await tester.pumpWidget(stack(1, TextDirection.rtl));
    final rtlTween = tester
        .widgetList<TweenAnimationBuilder<Offset>>(
          find.byType(TweenAnimationBuilder<Offset>, skipOffstage: false),
        )
        .first;
    expect(rtlTween.tween.end, const Offset(12, 0));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'switching tabs releases focus inside inactive tab without stealing outside focus',
    (tester) async {
      final tab0Focus = FocusNode();
      final outsideFocus = FocusNode();
      addTearDown(tab0Focus.dispose);
      addTearDown(outsideFocus.dispose);

      Widget harness(int index) => MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              TextButton(
                focusNode: outsideFocus,
                onPressed: () {},
                child: const Text('Outside'),
              ),
              Expanded(
                child: LazyIndexedStack(
                  index: index,
                  children: [
                    TextField(focusNode: tab0Focus),
                    const Text('Tab 1'),
                  ],
                ),
              ),
            ],
          ),
        ),
      );

      await tester.pumpWidget(harness(0));
      tab0Focus.requestFocus();
      await tester.pump();
      expect(tab0Focus.hasFocus, isTrue);

      await tester.pumpWidget(harness(1));
      await tester.pump();
      expect(tab0Focus.hasFocus, isFalse);

      outsideFocus.requestFocus();
      await tester.pump();
      expect(outsideFocus.hasFocus, isTrue);

      await tester.pumpWidget(harness(0));
      await tester.pump();
      expect(outsideFocus.hasFocus, isTrue);
      expect(tab0Focus.hasFocus, isFalse);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('shrinking children prunes stale visited and visible indices', (
    tester,
  ) async {
    final starts = <String>[];
    Widget harness(int index, List<Widget> children) => MaterialApp(
      home: LazyIndexedStack(index: index, children: children),
    );

    await tester.pumpWidget(
      harness(1, [
        _Probe('a0', starts),
        _Probe('a1', starts),
        _Probe('a2', starts),
      ]),
    );
    expect(starts, ['a1']);

    await tester.pumpWidget(harness(0, [_Probe('a0', starts)]));
    expect(starts, ['a1', 'a0']);

    await tester.pumpWidget(
      harness(0, [_Probe('a0', starts), _Probe('b1', starts)]),
    );
    expect(starts, ['a1', 'a0']);
    expect(find.text('b1:0', skipOffstage: false), findsNothing);
    expect(tester.takeException(), isNull);
  });
}

class _Probe extends StatefulWidget {
  const _Probe(this.label, this.starts);
  final String label;
  final List<String> starts;
  @override
  State<_Probe> createState() => _ProbeState();
}

class _ProbeState extends State<_Probe> {
  var count = 0;
  @override
  void initState() {
    super.initState();
    widget.starts.add(widget.label);
  }

  @override
  Widget build(BuildContext context) => TextButton(
    onPressed: () => setState(() => count++),
    child: Text('${widget.label}:$count'),
  );
}
