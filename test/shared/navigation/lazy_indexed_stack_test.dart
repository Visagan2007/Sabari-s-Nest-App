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
    },
  );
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
