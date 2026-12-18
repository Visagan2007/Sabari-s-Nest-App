import 'dart:ui' show Tristate;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/core/theme/app_theme.dart';
import 'package:hostel_admin/features/outpass/outpass_history_card.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'normalizes empty strings and tolerates non-Map profiles without crashing',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(Brightness.light),
          home: const Scaffold(
            body: OutpassHistoryCard(
              outpass: {
                'id': 'abcd1234-5678',
                'leave_type': '   ',
                'destination': '',
                'purpose': '   ',
                'status': '',
                'profiles': ['unexpected', 'list'],
                'departure_time': '2026-10-12T04:30:00Z',
                'return_time': '2026-10-12T12:30:00Z',
              },
            ),
          ),
        ),
      );

      expect(find.text('Day Out'), findsNWidgets(2));
      expect(find.text('Pending'), findsOneWidget);
      expect(find.textContaining('Room '), findsNothing);

      // Expand to verify normalized destination & purpose fallbacks.
      await tester.tap(find.text('Details'));
      await tester.pumpAndSettle();
      expect(find.text('—'), findsOneWidget);
      expect(find.text('Not specified'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'uses scoped AppPalette statusInfo for Approved pill in dark mode',
    (tester) async {
      // Deliberately keep static ThemeColors in light mode while widget subtree is dark.
      final previous = isBlackAndWhiteTheme.value;
      isBlackAndWhiteTheme.value = false;
      addTearDown(() => isBlackAndWhiteTheme.value = previous);

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(Brightness.dark),
          home: const Scaffold(
            body: OutpassHistoryCard(
              outpass: {
                'id': 'pass-approved-1',
                'leave_type': 'Day Out',
                'destination': 'Library',
                'status': 'approved',
                'departure_time': '2026-10-12T04:30:00Z',
                'return_time': '2026-10-12T12:30:00Z',
              },
            ),
          ),
        ),
      );

      final pillText = tester.widget<Text>(find.text('Approved'));
      expect(pillText.style?.color, AppPalette.dark.statusInfo);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'token copy button exposes >=48dp target, semantics, clipboard write, and SnackBar',
    (tester) async {
      String? copiedText;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
            if (call.method == 'Clipboard.setData') {
              final args = call.arguments as Map<dynamic, dynamic>;
              copiedText = args['text'] as String?;
            }
            return null;
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null),
      );

      final semantics = tester.ensureSemantics();
      try {
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(Brightness.light),
            home: const Scaffold(
              body: OutpassHistoryCard(
                outpass: {
                  'id': '12345678-abcd',
                  'leave_type': 'Day Out',
                  'destination': 'City Mall',
                  'status': 'pending',
                },
              ),
            ),
          ),
        );

        final copyFinder = find.bySemanticsLabel(
          'Copy pass token #OUT-12345678',
        );
        expect(copyFinder, findsOneWidget);
        final size = tester.getSize(copyFinder);
        expect(size.width, greaterThanOrEqualTo(48));
        expect(size.height, greaterThanOrEqualTo(48));

        final data = tester.getSemantics(copyFinder).getSemanticsData();
        expect(data.flagsCollection.isButton, isTrue);

        await tester.tap(copyFinder);
        await tester.pump();
        expect(copiedText, '#OUT-12345678');
        expect(find.text('Copied pass token #OUT-12345678'), findsOneWidget);
        expect(tester.takeException(), isNull);
      } finally {
        semantics.dispose();
      }
    },
  );

  testWidgets(
    'exposes expansion semantics and handles narrow 2.0x text scale without overflow',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 900);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final semantics = tester.ensureSemantics();

      var actionTapped = false;
      final errors = <FlutterErrorDetails>[];
      final previousOnError = FlutterError.onError;
      FlutterError.onError = (details) {
        errors.add(details);
        previousOnError?.call(details);
      };
      try {
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(Brightness.light),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: const TextScaler.linear(2.0)),
              child: child!,
            ),
            home: Scaffold(
              body: SingleChildScrollView(
                child: OutpassHistoryCard(
                  outpass: const {
                    'id': 'expand-test-1',
                    'leave_type': 'Late Curfew',
                    'destination': 'Central University Research Library',
                    'purpose': 'Final semester laboratory submission',
                    'status': 'pending',
                    'departure_time': '2026-10-12T04:30:00Z',
                    'return_time': '2026-10-12T17:00:00Z',
                    'profiles': {
                      'name': 'Alexandria Longname Resident',
                      'room_no': 'Block-B-304',
                    },
                  },
                  actions: TextButton(
                    onPressed: () => actionTapped = true,
                    child: const Text('Approve'),
                  ),
                ),
              ),
            ),
          ),
        );

        final collapsedNode = tester.getSemantics(find.text('Details'));
        expect(
          collapsedNode.getSemanticsData().flagsCollection.isExpanded,
          Tristate.isFalse,
        );

        await tester.ensureVisible(find.text('Details'));
        await tester.tap(find.text('Details'));
        await tester.pumpAndSettle();

        final expandedNode = tester.getSemantics(find.text('Less'));
        expect(
          expandedNode.getSemanticsData().flagsCollection.isExpanded,
          Tristate.isTrue,
        );
        expect(find.text('Approve'), findsOneWidget);

        await tester.ensureVisible(find.text('Approve'));
        await tester.tap(find.text('Approve'));
        await tester.pump();
        expect(actionTapped, isTrue);
        expect(errors, isEmpty);
        expect(tester.takeException(), isNull);
      } finally {
        FlutterError.onError = previousOnError;
        semantics.dispose();
      }
    },
  );

  testWidgets(
    'expansion semantics establishes a container boundary isolated from ancestors',
    (tester) async {
      final semantics = tester.ensureSemantics();
      try {
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(Brightness.light),
            home: Scaffold(
              body: Semantics(
                label: 'Outer container',
                child: const OutpassHistoryCard(
                  outpass: {
                    'id': 'boundary-1',
                    'leave_type': 'Day Out',
                    'destination': 'Library',
                    'status': 'pending',
                  },
                ),
              ),
            ),
          ),
        );

        final outerNode = tester.getSemantics(
          find.bySemanticsLabel('Outer container'),
        );
        final cardNode = tester.getSemantics(find.text('Details'));
        expect(cardNode.id, isNot(equals(outerNode.id)));
        expect(
          cardNode.getSemanticsData().flagsCollection.isExpanded,
          Tristate.isFalse,
        );
        expect(
          outerNode.getSemanticsData().flagsCollection.isExpanded,
          Tristate.none,
        );
      } finally {
        semantics.dispose();
      }
    },
  );
}
