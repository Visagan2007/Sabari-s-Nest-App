import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/shared/widgets/app_state_widgets.dart';
import 'package:hostel_admin/core/state/load_state.dart';
import 'package:hostel_admin/shared/widgets/loading_skeletons.dart';

void main() {
  testWidgets('shaped loading retains slow feedback and cached content', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 480));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    for (final skeleton in const [
      AppLoadingSkeleton.tickets(),
      AppLoadingSkeleton.rooms(),
      AppLoadingSkeleton.payments(),
    ]) {
      final state = LoadStateController(
        slowAfter: const Duration(milliseconds: 20),
      );
      state.begin();
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(
              size: Size(320, 480),
              textScaler: TextScaler.linear(2.5),
              disableAnimations: true,
            ),
            child: Scaffold(
              body: LoadStateView(
                state: state,
                onRetry: () async {},
                loadingLabel: 'Loading your information',
                loadingSkeleton: skeleton,
                child: const Text('Saved information'),
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 30));
      expect(find.text('Loading your information'), findsOneWidget);
      expect(
        find.textContaining('taking longer than expected'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);

      state.succeed();
      await tester.pump(const Duration(milliseconds: 600));
      state.begin();
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.text('Saved information'), findsOneWidget);
      expect(find.byType(AppLoadingSkeleton), findsNothing);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      state.dispose();
    }
  });
}
