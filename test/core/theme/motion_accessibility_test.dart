import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/core/theme/motion.dart';

void main() {
  testWidgets('iOS Reduce Motion updates mounted custom motion immediately', (
    tester,
  ) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures();
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    var preferenceBuilds = 0;
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => AppMotionPreferences(child: child!),
        home: Scaffold(
          body: Column(
            children: [
              Builder(
                builder: (context) {
                  preferenceBuilds++;
                  return Text('Reduced: ${AppMotion.reducedOf(context)}');
                },
              ),
              const MotionEntrance(
                key: ValueKey('entrance'),
                child: Text('Ready'),
              ),
            ],
          ),
        ),
      ),
    );
    expect(find.text('Reduced: false'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 80));
    final entrance = find.descendant(
      of: find.byKey(const ValueKey('entrance')),
      matching: find.byType(FadeTransition),
    );
    expect(tester.widget<FadeTransition>(entrance).opacity.value, lessThan(1));

    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(reduceMotion: true);
    expect(
      tester.platformDispatcher.accessibilityFeatures.disableAnimations,
      isFalse,
    );
    await tester.pump();
    expect(find.text('Reduced: true'), findsOneWidget);
    expect(tester.widget<FadeTransition>(entrance).opacity.value, 1);

    final buildsBeforeUnrelatedChange = preferenceBuilds;
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(reduceMotion: true, boldText: true);
    await tester.pump();
    expect(preferenceBuilds, buildsBeforeUnrelatedChange);

    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures();
    await tester.pump();
    expect(find.text('Reduced: false'), findsOneWidget);
    // Turning motion back on must not replay an entrance for mounted content.
    expect(tester.widget<FadeTransition>(entrance).opacity.value, 1);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(tester.takeException(), isNull);
  });
}
