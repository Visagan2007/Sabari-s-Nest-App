import 'dart:isolate';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/core/theme/app_theme.dart';
import 'package:material_ui/material_ui.dart';

double _contrastRatio(Color foreground, Color background) {
  final l1 = foreground.computeLuminance();
  final l2 = background.computeLuminance();
  final lighter = math.max(l1, l2);
  final darker = math.min(l1, l2);
  return (lighter + 0.05) / (darker + 0.05);
}

void main() {
  test(
    'top-level theme state and ThemeColors do not require initialized binding',
    () async {
      final result = await Isolate.run(() {
        final uninitialized = BindingBase.debugBindingType() == null;
        final mode = appThemeMode.value;
        final isDark = isBlackAndWhiteTheme.value;
        final surface = ThemeColors.surface;
        final danger = ThemeColors.statusDanger;
        final lightTheme = buildAppTheme(Brightness.light);
        final darkTheme = buildAppTheme(Brightness.dark);
        return (
          uninitialized,
          mode == ThemeMode.system,
          isDark,
          surface.toARGB32(),
          danger.toARGB32(),
          lightTheme.brightness == Brightness.light,
          darkTheme.brightness == Brightness.dark,
        );
      });
      expect(result.$1, isTrue);
      expect(result.$2, isTrue);
      expect(result.$3, isFalse);
      expect(result.$6, isTrue);
      expect(result.$7, isTrue);
    },
  );

  group('Dark mode contrast and surface hierarchy', () {
    test('dark surfaces are differentiated and WCAG AA contrasts pass', () {
      final previous = isBlackAndWhiteTheme.value;
      isBlackAndWhiteTheme.value = true;
      addTearDown(() => isBlackAndWhiteTheme.value = previous);

      final surfaces = <String, Color>{
        'surface': ThemeColors.surface,
        'surface0': ThemeColors.surface0,
        'cardColor': ThemeColors.cardColor,
        'surface50': ThemeColors.surface50,
        'surface100': ThemeColors.surface100,
        'surfaceContainer': ThemeColors.surfaceContainer,
      };
      expect(
        surfaces.values.toSet(),
        hasLength(surfaces.length),
        reason: 'All dark surface elevation tokens must be distinct.',
      );
      expect(ThemeColors.brand100, isNot(equals(ThemeColors.surface)));
      expect(ThemeColors.mint100, isNot(equals(ThemeColors.surface)));

      expect(
        _contrastRatio(ThemeColors.statusDanger, ThemeColors.pink100),
        greaterThan(4.5),
      );
      expect(
        _contrastRatio(ThemeColors.statusWarning, ThemeColors.warningBg),
        greaterThan(4.5),
      );
      expect(
        _contrastRatio(ThemeColors.brand700, ThemeColors.brand100),
        greaterThan(4.5),
      );
      expect(
        _contrastRatio(ThemeColors.onBrand, ThemeColors.brand700),
        greaterThan(4.5),
      );
      expect(
        _contrastRatio(ThemeColors.statusInfo, ThemeColors.cardColor),
        greaterThan(4.5),
      );

      for (final entry in surfaces.entries) {
        for (final ink in <String, Color>{
          'ink300': ThemeColors.ink300,
          'ink500': ThemeColors.ink500,
          'ink700': ThemeColors.ink700,
          'ink900': ThemeColors.ink900,
          'statusDanger': ThemeColors.statusDanger,
        }.entries) {
          expect(
            _contrastRatio(ink.value, entry.value),
            greaterThan(4.5),
            reason: '${ink.key} on dark ${entry.key} must meet WCAG AA 4.5:1.',
          );
        }
      }

      final darkTheme = buildAppTheme(Brightness.dark);
      final scheme = darkTheme.colorScheme;
      expect(scheme.surfaceContainerLowest, AppPalette.dark.cardColor);
      expect(scheme.onSurfaceVariant, AppPalette.dark.ink500);
      expect(
        _contrastRatio(scheme.onSurfaceVariant, scheme.surfaceContainerLowest),
        greaterThan(4.5),
      );
      expect(
        _contrastRatio(scheme.onSurfaceVariant, scheme.surfaceContainerHighest),
        greaterThan(4.5),
      );
      expect(
        _contrastRatio(scheme.onSurface, scheme.surface),
        greaterThan(4.5),
      );
    });
  });

  group('AppPalette ThemeExtension', () {
    test(
      'buildAppTheme attaches AppPalette and supports copyWith and lerp',
      () {
        final lightTheme = buildAppTheme(Brightness.light);
        final darkTheme = buildAppTheme(Brightness.dark);
        expect(lightTheme.extension<AppPalette>(), equals(AppPalette.light));
        expect(darkTheme.extension<AppPalette>(), equals(AppPalette.dark));

        final modified = AppPalette.light.copyWith(statusDanger: Colors.orange);
        expect(modified.statusDanger, Colors.orange);
        expect(modified.surface, AppPalette.light.surface);

        final mid = AppPalette.light.lerp(AppPalette.dark, 0.5);
        expect(
          mid.surface,
          Color.lerp(AppPalette.light.surface, AppPalette.dark.surface, 0.5),
        );
        expect(
          mid.statusDanger,
          Color.lerp(
            AppPalette.light.statusDanger,
            AppPalette.dark.statusDanger,
            0.5,
          ),
        );
        expect(AppPalette.light.lerp(null, 0.5), AppPalette.light);
      },
    );

    testWidgets(
      'AppPalette.of provides safe fallback when ThemeExtension is absent',
      (tester) async {
        late AppPalette resolvedLight;
        late AppPalette resolvedDark;

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.light(),
            home: Builder(
              builder: (context) {
                resolvedLight = AppPalette.of(context);
                return const SizedBox.shrink();
              },
            ),
          ),
        );
        expect(resolvedLight, equals(AppPalette.light));

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.dark(),
            themeAnimationDuration: Duration.zero,
            home: Builder(
              builder: (context) {
                resolvedDark = AppPalette.of(context);
                return const SizedBox.shrink();
              },
            ),
          ),
        );
        expect(resolvedDark, equals(AppPalette.dark));
      },
    );

    testWidgets(
      'AnimatedTheme interpolates AppPalette smoothly across switches',
      (tester) async {
        final mode = ValueNotifier(ThemeMode.light);
        addTearDown(mode.dispose);
        late AppPalette observed;

        await tester.pumpWidget(
          ValueListenableBuilder<ThemeMode>(
            valueListenable: mode,
            builder: (context, currentMode, _) => MaterialApp(
              themeMode: currentMode,
              theme: buildAppTheme(Brightness.light),
              darkTheme: buildAppTheme(Brightness.dark),
              themeAnimationDuration: const Duration(milliseconds: 200),
              home: Builder(
                builder: (context) {
                  observed = AppPalette.of(context);
                  return const SizedBox.shrink();
                },
              ),
            ),
          ),
        );
        expect(observed.cardColor, AppPalette.light.cardColor);

        mode.value = ThemeMode.dark;
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        expect(observed.cardColor, isNot(AppPalette.light.cardColor));
        expect(observed.cardColor, isNot(AppPalette.dark.cardColor));

        await tester.pumpAndSettle();
        expect(observed.cardColor, AppPalette.dark.cardColor);
      },
    );
  });
}
