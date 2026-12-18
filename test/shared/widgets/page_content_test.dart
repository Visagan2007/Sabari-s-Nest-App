import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/shared/widgets/page_content.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets(
    'PageContent constrains wide viewports to maxWidth at topCenter',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1400, 800);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: PageContent(
              child: SizedBox(
                key: ValueKey('content'),
                width: double.infinity,
                height: 120,
              ),
            ),
          ),
        ),
      );

      final rect = tester.getRect(find.byKey(const ValueKey('content')));
      expect(rect.width, 960);
      expect(rect.top, 0);
      expect(rect.center.dx, closeTo(700, 0.1));
    },
  );

  testWidgets('PageContent supports custom maxWidth and narrow viewports', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: PageContent(
            maxWidth: 640,
            child: SizedBox(
              key: ValueKey('content'),
              width: double.infinity,
              height: 80,
            ),
          ),
        ),
      ),
    );

    expect(tester.getSize(find.byKey(const ValueKey('content'))).width, 360);
  });
}
