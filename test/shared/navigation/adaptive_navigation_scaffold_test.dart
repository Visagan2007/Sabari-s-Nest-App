import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/shared/navigation/adaptive_navigation_scaffold.dart';
import 'package:hostel_admin/shared/navigation/lazy_indexed_stack.dart';
import 'package:hostel_admin/shared/glass/liquid_glass_navigation_bar.dart';

const _destinations = [
  LiquidGlassDestination(
    icon: Icons.home_outlined,
    selectedIcon: Icons.home,
    label: 'Home',
  ),
  LiquidGlassDestination(
    icon: Icons.hotel_outlined,
    selectedIcon: Icons.hotel,
    label: 'Rooms',
  ),
  LiquidGlassDestination(
    icon: Icons.confirmation_number_outlined,
    selectedIcon: Icons.confirmation_number,
    label: 'Tickets',
  ),
];

class _Body extends StatefulWidget {
  const _Body();

  @override
  State<_Body> createState() => _BodyState();
}

class _BodyState extends State<_Body> {
  int taps = 0;

  @override
  Widget build(BuildContext context) => Center(
    child: FilledButton(
      onPressed: () => setState(() => taps++),
      child: Text('Count $taps'),
    ),
  );
}

void main() {
  testWidgets(
    'reselecting a tab scrolls only its active vertical content to the top',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(400, 800);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final home = ScrollController();
      final rooms = ScrollController();
      final horizontal = ScrollController();
      addTearDown(home.dispose);
      addTearDown(rooms.dispose);
      addTearDown(horizontal.dispose);
      var selected = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: StatefulBuilder(
            builder: (context, setState) => AdaptiveNavigationScaffold(
              currentIndex: selected,
              onDestinationSelected: (index) =>
                  setState(() => selected = index),
              destinations: _destinations,
              body: LazyIndexedStack(
                index: selected,
                children: [
                  SingleChildScrollView(
                    controller: home,
                    child: Column(
                      children: [
                        SizedBox(
                          height: 100,
                          child: SingleChildScrollView(
                            controller: horizontal,
                            scrollDirection: Axis.horizontal,
                            child: const SizedBox(width: 1200, height: 100),
                          ),
                        ),
                        const SizedBox(height: 1600),
                      ],
                    ),
                  ),
                  SingleChildScrollView(
                    controller: rooms,
                    child: const SizedBox(height: 1800),
                  ),
                  const SizedBox.shrink(),
                ],
              ),
            ),
          ),
        ),
      );
      home.jumpTo(500);
      horizontal.jumpTo(200);
      await tester.tap(find.text('Rooms'));
      await tester.pumpAndSettle();
      expect(selected, 1);
      rooms.jumpTo(400);
      await tester.tap(find.text('Rooms'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(rooms.offset, greaterThan(0));
      expect(rooms.offset, lessThan(400));
      await tester.pumpAndSettle();
      expect(rooms.offset, 0);
      expect(home.offset, 500);
      expect(horizontal.offset, 200);

      await tester.tap(find.text('Home'));
      await tester.pumpAndSettle();
      expect(home.offset, 500);
      await tester.tap(find.text('Home'));
      await tester.pumpAndSettle();
      expect(home.offset, 0);
      expect(horizontal.offset, 200);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'reselecting a primary scrollable jumps to the top with reduced motion',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(400, 800);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: true),
            child: child!,
          ),
          home: AdaptiveNavigationScaffold(
            currentIndex: 0,
            onDestinationSelected: (_) =>
                fail('The active tab must not switch'),
            destinations: _destinations,
            body: ListView.builder(
              itemCount: 100,
              itemExtent: 60,
              itemBuilder: (_, index) => Text('Row $index'),
            ),
          ),
        ),
      );
      final scrollable = tester.state<ScrollableState>(find.byType(Scrollable));
      scrollable.position.jumpTo(600);
      await tester.tap(find.text('Home'));
      await tester.pump();
      expect(scrollable.position.pixels, 0);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('reselecting a rail destination scrolls to the top', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 800);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final controller = ScrollController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: AdaptiveNavigationScaffold(
          currentIndex: 0,
          onDestinationSelected: (_) => fail('The active tab must not switch'),
          destinations: _destinations,
          body: SingleChildScrollView(
            controller: controller,
            child: const SizedBox(height: 1800),
          ),
        ),
      ),
    );
    controller.jumpTo(600);
    await tester.tap(find.text('Home'));
    await tester.pumpAndSettle();
    expect(controller.offset, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'resizing navigation preserves content state and selected destination',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1200, 800);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      var selected = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: StatefulBuilder(
            builder: (context, setState) => AdaptiveNavigationScaffold(
              currentIndex: selected,
              onDestinationSelected: (index) =>
                  setState(() => selected = index),
              destinations: _destinations,
              body: const _Body(),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Count 0'));
      await tester.tap(find.text('Tickets'));
      await tester.pumpAndSettle();
      expect(selected, 2);
      expect(find.byType(NavigationRail), findsOneWidget);
      expect(find.text('Count 1'), findsOneWidget);

      tester.view.physicalSize = const Size(400, 800);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byType(NavigationRail), findsNothing);
      expect(
        tester
            .widget<LiquidGlassNavigationBar>(
              find.byType(LiquidGlassNavigationBar),
            )
            .currentIndex,
        2,
      );
      expect(find.text('Count 1'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'wide navigation remains usable with large text and short viewport',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1300, 360);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(2)),
            child: child!,
          ),
          home: AdaptiveNavigationScaffold(
            currentIndex: 0,
            onDestinationSelected: (_) {},
            destinations: _destinations,
            body: const _Body(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(NavigationRail), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'wide navigation uses directional border, RTL safe-area sides, and scaled minExtendedWidth',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1360, 800);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      Future<void> pumpDirection(
        TextDirection direction,
        double textScale,
      ) async {
        await tester.pumpWidget(
          MaterialApp(
            builder: (context, child) => Directionality(
              textDirection: direction,
              child: MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  textScaler: TextScaler.linear(textScale),
                  padding: const EdgeInsets.only(left: 16, right: 24),
                ),
                child: child!,
              ),
            ),
            home: AdaptiveNavigationScaffold(
              currentIndex: 0,
              onDestinationSelected: (_) {},
              destinations: _destinations,
              body: const _Body(),
            ),
          ),
        );
      }

      await pumpDirection(TextDirection.ltr, 2.0);
      final ltrRail = tester.widget<NavigationRail>(
        find.byType(NavigationRail),
      );
      expect(ltrRail.minExtendedWidth, greaterThan(224));
      final ltrSafeArea = tester.widget<SafeArea>(
        find.ancestor(
          of: find.byType(NavigationRail),
          matching: find.byType(SafeArea),
        ),
      );
      expect(ltrSafeArea.left, isTrue);
      expect(ltrSafeArea.right, isFalse);
      final ltrBorderBox = tester.widget<DecoratedBox>(
        find
            .ancestor(
              of: find.byType(SafeArea),
              matching: find.byType(DecoratedBox),
            )
            .first,
      );
      final ltrBorder = (ltrBorderBox.decoration as BoxDecoration).border;
      expect(ltrBorder, isA<BorderDirectional>());
      expect((ltrBorder! as BorderDirectional).end, isNot(BorderSide.none));

      await pumpDirection(TextDirection.rtl, 1.0);
      final rtlSafeArea = tester.widget<SafeArea>(
        find.ancestor(
          of: find.byType(NavigationRail),
          matching: find.byType(SafeArea),
        ),
      );
      expect(rtlSafeArea.left, isFalse);
      expect(rtlSafeArea.right, isTrue);
      final rtlRail = tester.widget<NavigationRail>(
        find.byType(NavigationRail),
      );
      expect(rtlRail.minExtendedWidth, 224);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'reselecting a destination already at top stays idle at minScrollExtent',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(400, 800);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final controller = ScrollController();
      addTearDown(controller.dispose);
      var scrollNotifications = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: AdaptiveNavigationScaffold(
            currentIndex: 0,
            onDestinationSelected: (_) =>
                fail('The active tab must not switch'),
            destinations: _destinations,
            body: NotificationListener<ScrollNotification>(
              onNotification: (_) {
                scrollNotifications++;
                return false;
              },
              child: SingleChildScrollView(
                controller: controller,
                child: const SizedBox(height: 1800),
              ),
            ),
          ),
        ),
      );
      expect(controller.offset, 0);
      await tester.tap(find.text('Home'));
      await tester.pump();
      expect(scrollNotifications, 0);
      expect(controller.offset, 0);
      expect(tester.takeException(), isNull);
    },
  );
}
