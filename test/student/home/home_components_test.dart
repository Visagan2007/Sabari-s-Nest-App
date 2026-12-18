import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/core/network/app_connectivity.dart';
import 'package:hostel_admin/core/network/app_failure.dart';
import 'package:hostel_admin/core/services/time_service.dart';
import 'package:hostel_admin/core/state/load_state.dart';
import 'package:hostel_admin/core/theme/app_theme.dart';
import 'package:hostel_admin/student/home/curfew_policy.dart';
import 'package:hostel_admin/student/home/home_cards.dart';
import 'package:hostel_admin/student/home/warden_emergency_sheet.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  tearDown(TimeService.resetForTesting);

  group('HomeCurfewBadgeData', () {
    test(
      'computes boundary labels and palette colors across curfew phases',
      () {
        final light = AppPalette.light;
        final dark = AppPalette.dark;

        final early = HomeCurfewBadgeData.forTime(
          TimeService.istWallClock(2026, 10, 15, 19, 29),
          light,
        );
        expect(early.label, 'Curfew: 9:30 PM');
        expect(early.icon, Icons.nightlight_round);
        expect(early.foregroundColor, light.ink700);

        final underTwoHours = HomeCurfewBadgeData.forTime(
          TimeService.istWallClock(2026, 10, 15, 19, 31),
          light,
        );
        expect(underTwoHours.label, 'Curfew in 1h 59m');
        expect(underTwoHours.icon, Icons.warning_amber_rounded);
        expect(underTwoHours.foregroundColor, light.statusWarning);

        final underOneHour = HomeCurfewBadgeData.forTime(
          TimeService.istWallClock(2026, 10, 15, 20, 45),
          dark,
        );
        expect(underOneHour.label, 'Curfew in 45m');
        expect(underOneHour.foregroundColor, dark.statusWarning);

        final exactCurfew = HomeCurfewBadgeData.forTime(
          TimeService.istWallClock(2026, 10, 15, 21, 30),
          light,
        );
        expect(exactCurfew.label, 'Curfew in 0m');

        final afterCurfew = HomeCurfewBadgeData.forTime(
          TimeService.istWallClock(2026, 10, 15, 21, 31),
          dark,
        );
        expect(afterCurfew.label, 'Curfew Active (9:30 PM)');
        expect(afterCurfew.icon, Icons.lock_clock);
        expect(afterCurfew.foregroundColor, dark.statusDanger);
      },
    );
  });

  group('Home cards', () {
    testWidgets(
      'HomeSectionStatus covers loading, slow, offline, retryable and non-retryable errors',
      (tester) async {
        final load = LoadStateController(
          slowAfter: const Duration(milliseconds: 20),
        );
        addTearDown(load.dispose);

        final connectivity = AppConnectivity(
          check: () async => [ConnectivityResult.none],
          changes: const Stream.empty(),
        );
        addTearDown(connectivity.dispose);

        var retries = 0;

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(Brightness.light),
            home: Scaffold(
              body: ListenableBuilder(
                listenable: load,
                builder: (_, _) => HomeSectionStatus(
                  state: load,
                  loading: 'Fetching dues…',
                  onRetry: () async => retries++,
                ),
              ),
            ),
          ),
        );
        expect(find.text('Fetching dues…'), findsOneWidget);

        load.begin();
        await tester.pump(const Duration(milliseconds: 25));
        expect(
          find.text('Still loading. Check your connection.'),
          findsOneWidget,
        );

        // Retryable timeout failure shows Retry button.
        load.fail(TimeoutException('timed out'));
        await tester.pump();
        expect(find.text('Retry'), findsOneWidget);
        await tester.tap(find.text('Retry'));
        expect(retries, 1);

        // Permission failure hides Retry button.
        load.fail(const AppPermissionDeniedException());
        await tester.pump();
        expect(find.text('Retry'), findsNothing);

        // Offline AppConnectivityScope overrides loading copy.
        final offlineLoad = LoadStateController();
        addTearDown(offlineLoad.dispose);
        await connectivity.recheck();
        await tester.pumpWidget(
          MaterialApp(
            home: AppConnectivityScope(
              connectivity: connectivity,
              child: Scaffold(
                body: HomeSectionStatus(
                  state: offlineLoad,
                  loading: 'Fetching dues…',
                  onRetry: () async {},
                ),
              ),
            ),
          ),
        );
        expect(find.text('Connect to load this information.'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'HomeRentSummaryCard, HomeMessMealCard, HomeMicroBadge, and HomeSupportDeskCard render all states cleanly',
      (tester) async {
        tester.view.physicalSize = const Size(220, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final unloadedRent = LoadStateController();
        final loadedRent = LoadStateController()..succeed();
        final loadedMeal = LoadStateController()..succeed();
        addTearDown(unloadedRent.dispose);
        addTearDown(loadedRent.dispose);
        addTearDown(loadedMeal.dispose);

        var openPayments = 0;
        var openMess = 0;
        var refreshMeals = 0;
        var openSupport = 0;

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(Brightness.dark),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: const TextScaler.linear(2.0)),
              child: child!,
            ),
            home: Scaffold(
              body: SingleChildScrollView(
                child: Column(
                  children: [
                    const HomeMicroBadge(
                      text: 'Active',
                      backgroundColor: Colors.green,
                      textColor: Colors.white,
                      icon: Icons.check,
                      iconColor: Colors.white,
                    ),
                    HomeRentSummaryCard(
                      rentLoad: unloadedRent,
                      amountDue: null,
                      billingLabel: null,
                      dueDateStr: null,
                      isPaid: false,
                      onRetry: () async {},
                      onOpenPayments: () {},
                    ),
                    HomeRentSummaryCard(
                      rentLoad: loadedRent,
                      amountDue: null,
                      billingLabel: null,
                      dueDateStr: null,
                      isPaid: false,
                      onRetry: () async {},
                      onOpenPayments: () {},
                    ),
                    HomeRentSummaryCard(
                      rentLoad: loadedRent,
                      amountDue: 8500,
                      billingLabel: '   ',
                      dueDateStr: null,
                      isPaid: false,
                      onRetry: () async {},
                      onOpenPayments: () => openPayments++,
                    ),
                    HomeRentSummaryCard(
                      rentLoad: loadedRent,
                      amountDue: 8500,
                      billingLabel: 'October 2026',
                      dueDateStr: null,
                      isPaid: true,
                      onRetry: () async {},
                      onOpenPayments: () => openPayments++,
                    ),
                    HomeMessMealCard(
                      currentMeal: 'Lunch',
                      mealLoad: loadedMeal,
                      attendingMeals: const {'breakfast', 'dinner'},
                      isTodayLoaded: false,
                      onOpenMessPlan: () => openMess++,
                      onRefreshMeals: () async => refreshMeals++,
                    ),
                    HomeMessMealCard(
                      currentMeal: 'Dinner',
                      mealLoad: loadedMeal,
                      attendingMeals: const {'dinner'},
                      isTodayLoaded: true,
                      onOpenMessPlan: () => openMess++,
                      onRefreshMeals: () async {},
                    ),
                    HomeSupportDeskCard(onTap: () => openSupport++),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Loading rent summary…'), findsOneWidget);
        expect(find.text('Monthly Rent'), findsOneWidget);
        expect(find.text('Due Soon'), findsOneWidget);
        expect(find.text('PAID'), findsOneWidget);
        expect(find.text('Payment Complete • View Ledger'), findsOneWidget);
        expect(find.text('Refresh meal choices'), findsOneWidget);

        await tester.ensureVisible(find.text('Pay via UPI / GPay'));
        await tester.tap(find.text('Pay via UPI / GPay'));
        await tester.ensureVisible(find.text('Refresh meal choices'));
        await tester.tap(find.text('Refresh meal choices'));
        await tester.ensureVisible(find.text('Campus Support Desk'));
        await tester.tap(find.text('Campus Support Desk'));

        expect(openPayments, 1);
        expect(refreshMeals, 1);
        expect(openSupport, 1);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'HomeMessMealCard keeps all 3 meal chips on one row at fractional card widths',
      (tester) async {
        final loadedMeal = LoadStateController()..succeed();
        addTearDown(loadedMeal.dispose);

        for (final width in [314.0, 315.7, 337.3]) {
          await tester.pumpWidget(
            MaterialApp(
              theme: buildAppTheme(Brightness.light),
              home: Scaffold(
                body: Center(
                  child: SizedBox(
                    width: width,
                    child: HomeMessMealCard(
                      currentMeal: 'Lunch',
                      mealLoad: loadedMeal,
                      attendingMeals: const {'breakfast', 'lunch', 'dinner'},
                      isTodayLoaded: true,
                      onOpenMessPlan: () {},
                      onRefreshMeals: () async {},
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pump();
          final breakfastY = tester.getTopLeft(find.text('Breakfast')).dy;
          final lunchY = tester.getTopLeft(find.text('Lunch')).dy;
          final dinnerY = tester.getTopLeft(find.text('Dinner')).dy;
          expect(lunchY, breakfastY, reason: 'width=$width');
          expect(dinnerY, breakfastY, reason: 'width=$width');
        }
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('showWardenEmergencySheet', () {
    testWidgets(
      'launches tel: URI when supported and falls back to clipboard copy when launcher fails',
      (tester) async {
        const urlChannel = MethodChannel('plugins.flutter.io/url_launcher');
        final launchedUrls = <String>[];
        var shouldLaunchFail = false;
        var launchReturnsFalse = false;
        String? copiedPhone;

        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(urlChannel, (call) async {
              if (call.method == 'launch' || call.method == 'launchUrl') {
                final url = (call.arguments as Map)['url'] as String;
                launchedUrls.add(url);
                if (shouldLaunchFail) {
                  throw PlatformException(code: 'UNAVAILABLE');
                }
                return !launchReturnsFalse;
              }
              return true;
            });
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, (call) async {
              if (call.method == 'Clipboard.setData') {
                copiedPhone = (call.arguments as Map)['text'] as String?;
              }
              return null;
            });
        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(urlChannel, null);
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(SystemChannels.platform, null);
        });

        late BuildContext rootContext;
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(Brightness.light),
            home: Scaffold(
              body: Builder(
                builder: (context) {
                  rootContext = context;
                  return const SizedBox.shrink();
                },
              ),
            ),
          ),
        );

        final sheetFuture = showWardenEmergencySheet(rootContext);
        await tester.pumpAndSettle();

        final semantics = tester.ensureSemantics();
        try {
          // 1) Successful tel: launch does not copy to clipboard.
          await tester.ensureVisible(
            find.bySemanticsLabel('Call Resident Warden Office'),
          );
          await tester.tap(
            find.bySemanticsLabel('Call Resident Warden Office'),
          );
          await tester.pumpAndSettle();
          expect(launchedUrls, ['tel:+919442210002']);
          expect(copiedPhone, isNull);

          // 2) Launcher returning false (e.g. desktop without dialer) shows inline liveRegion copy confirmation.
          launchReturnsFalse = true;
          await tester.ensureVisible(
            find.bySemanticsLabel('Call Resident Warden Office'),
          );
          await tester.tap(
            find.bySemanticsLabel('Call Resident Warden Office'),
          );
          await tester.pumpAndSettle();
          expect(copiedPhone, '+91 94422 10002');
          expect(find.byType(SnackBar), findsNothing);
          expect(
            find.text('Phone number copied: +91 94422 10002'),
            findsOneWidget,
          );
          expect(
            tester
                .getSemantics(find.text('Phone number copied: +91 94422 10002'))
                .getSemanticsData()
                .flagsCollection
                .isLiveRegion,
            isTrue,
          );

          // 3) Launcher exception also falls back to inline liveRegion copy confirmation.
          shouldLaunchFail = true;
          await tester.ensureVisible(
            find.bySemanticsLabel('Call Hostel Gate 1 Security'),
          );
          await tester.tap(
            find.bySemanticsLabel('Call Hostel Gate 1 Security'),
          );
          await tester.pumpAndSettle();
          expect(copiedPhone, '+91 94422 10001');
          expect(find.byType(SnackBar), findsNothing);
          expect(
            find.text('Phone number copied: +91 94422 10001'),
            findsOneWidget,
          );

          await tester.tapAt(const Offset(10, 10));
          await tester.pumpAndSettle();
          await sheetFuture;
          expect(tester.takeException(), isNull);
        } finally {
          semantics.dispose();
        }
      },
    );
  });
}
