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

  group('AppAvatar thumbnail resolution', () {
    test('resolveAvatarUri rewrites *_avatar.png only when <=128px and has_thumb=1', () {
      final tagged = Uri.parse(
        'https://cdn.example.com/storage/v1/object/public/avatars/uid_avatar.png?t=123&has_thumb=1',
      );
      expect(
        AppAvatar.resolveAvatarUri(tagged, 128).toString(),
        'https://cdn.example.com/storage/v1/object/public/avatars/uid_avatar_thumb.png?t=123&has_thumb=1',
      );
      expect(
        AppAvatar.resolveAvatarUri(tagged, 128.1).toString(),
        tagged.toString(),
      );

      final legacy = Uri.parse(
        'https://cdn.example.com/storage/v1/object/public/avatars/uid_avatar.png?t=123',
      );
      expect(
        AppAvatar.resolveAvatarUri(legacy, 80).toString(),
        legacy.toString(),
      );

      final thumbOff = Uri.parse(
        'https://cdn.example.com/storage/v1/object/public/avatars/uid_avatar.png?t=123&has_thumb=0',
      );
      expect(
        AppAvatar.resolveAvatarUri(thumbOff, 80).toString(),
        thumbOff.toString(),
      );

      final nonAvatar = Uri.parse(
        'https://cdn.example.com/storage/v1/object/public/avatars/custom.png?has_thumb=1',
      );
      expect(
        AppAvatar.resolveAvatarUri(nonAvatar, 80).toString(),
        nonAvatar.toString(),
      );

      final alreadyThumb = Uri.parse(
        'https://cdn.example.com/storage/v1/object/public/avatars/uid_avatar_thumb.png?t=123&has_thumb=1',
      );
      expect(
        AppAvatar.resolveAvatarUri(alreadyThumb, 80).toString(),
        alreadyThumb.toString(),
      );
    });

    testWidgets(
      'AppAvatar switches to _avatar_thumb.png when radius * dpr <= 64 and leaves legacy URLs untouched',
      (tester) async {
        const taggedUrl =
            'https://cdn.example.com/storage/v1/object/public/avatars/uid_avatar.png?t=123&has_thumb=1';
        const legacyUrl =
            'https://cdn.example.com/storage/v1/object/public/avatars/uid_avatar.png?t=123';

        await tester.pumpWidget(
          const MaterialApp(
            home: MediaQuery(
              data: MediaQueryData(devicePixelRatio: 2),
              child: Scaffold(
                body: Column(
                  children: [
                    // radius 32 * dpr 2 = 64 => 128px (exact boundary -> thumb)
                    AppAvatar(name: 'T', radius: 32, imageUrl: taggedUrl),
                    // radius 33 * dpr 2 = 66 => 132px (above boundary -> full)
                    AppAvatar(name: 'F', radius: 33, imageUrl: taggedUrl),
                    // legacy URL without has_thumb=1 -> stays full even at 80px
                    AppAvatar(name: 'L', radius: 20, imageUrl: legacyUrl),
                  ],
                ),
              ),
            ),
          ),
        );

        final avatars = tester
            .widgetList<CircleAvatar>(find.byType(CircleAvatar))
            .toList();
        final thumbProvider =
            (avatars[0].foregroundImage! as ResizeImage).imageProvider
                as NetworkImage;
        final fullProvider =
            (avatars[1].foregroundImage! as ResizeImage).imageProvider
                as NetworkImage;
        final legacyProvider =
            (avatars[2].foregroundImage! as ResizeImage).imageProvider
                as NetworkImage;

        expect(
          thumbProvider.url,
          'https://cdn.example.com/storage/v1/object/public/avatars/uid_avatar_thumb.png?t=123&has_thumb=1',
        );
        expect(fullProvider.url, taggedUrl);
        expect(legacyProvider.url, legacyUrl);
      },
    );
  });
}
