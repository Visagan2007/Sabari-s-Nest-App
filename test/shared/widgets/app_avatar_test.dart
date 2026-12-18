import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/shared/widgets/app_avatar.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('renders trimmed initial, custom fallback, or fallbackIcon', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              AppAvatar(name: '  sabari '),
              AppAvatar(name: '', fallback: 'U'),
              AppAvatar(name: '', fallbackIcon: Icons.person),
            ],
          ),
        ),
      ),
    );

    expect(find.text('S'), findsOneWidget);
    expect(find.text('U'), findsOneWidget);
    expect(find.byIcon(Icons.person), findsOneWidget);
  });

  testWidgets(
    'excludes fallback initials by default and exposes explicit semanticLabel',
    (tester) async {
      final handle = tester.ensureSemantics();
      try {
        await tester.pumpWidget(
          const MaterialApp(
            home: Scaffold(
              body: Column(
                children: [
                  Row(
                    children: [
                      AppAvatar(name: 'Sabari'),
                      Text('Sabari'),
                    ],
                  ),
                  AppAvatar(
                    imageUrl: 'https://example.com/avatar.png',
                    name: 'Anu',
                  ),
                  AppAvatar(
                    imageUrl: 'https://example.com/avatar2.png',
                    name: 'Karthik',
                    semanticLabel: 'Karthik profile photo',
                  ),
                ],
              ),
            ),
          ),
        );

        final nodes = tester.semantics
            .simulatedAccessibilityTraversal()
            .map((n) => n.label)
            .where((l) => l.isNotEmpty)
            .toList();

        expect(nodes, isNot(contains('S')));
        expect(nodes, isNot(contains('A')));
        expect(nodes, isNot(contains('K')));
        expect(nodes, isNot(contains('?')));
        expect(nodes, contains('Sabari'));
        expect(nodes, contains('Karthik profile photo'));
      } finally {
        handle.dispose();
      }
    },
  );

  testWidgets(
    'scales fallback initial with FittedBox and rejects non-HTTPS URLs',
    (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(
              devicePixelRatio: 2,
              textScaler: TextScaler.linear(3),
            ),
            child: Scaffold(
              body: Column(
                children: [
                  AppAvatar(
                    name: 'W',
                    radius: 14,
                    imageUrl: 'http://insecure.example.com/a.png',
                  ),
                  AppAvatar(
                    name: 'R',
                    radius: 20,
                    imageUrl: 'https://cdn.example.com/r.png',
                  ),
                ],
              ),
            ),
          ),
        ),
      );

      final avatars = tester
          .widgetList<CircleAvatar>(find.byType(CircleAvatar))
          .toList();
      expect(avatars[0].foregroundImage, isNull);
      expect(avatars[1].foregroundImage, isA<ResizeImage>());
      final resized = avatars[1].foregroundImage! as ResizeImage;
      expect(resized.width, 80);
      expect(resized.height, 80);
      expect(find.byType(FittedBox), findsNWidgets(2));
      expect(tester.takeException(), isNull);
    },
  );
}
