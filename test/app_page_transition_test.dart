import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:meow_client/theme/app_theme.dart';

void main() {
  for (final reducedMotion in [false, true]) {
    testWidgets('Android pages fade in with reduced motion=$reducedMotion', (
      tester,
    ) async {
      final navigator = GlobalKey<NavigatorState>();
      const marker = ValueKey('transition-page');
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: navigator,
          theme: buildAppTheme(
            Brightness.light,
          ).copyWith(platform: TargetPlatform.android),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(disableAnimations: reducedMotion),
            child: child!,
          ),
          home: const SizedBox.expand(),
        ),
      );

      navigator.currentState!.push<void>(
        MaterialPageRoute(
          builder: (_) =>
              const Center(child: SizedBox.square(key: marker, dimension: 48)),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      final page = find.byKey(marker);
      final fade = find.ancestor(
        of: page,
        matching: find.byType(FadeTransition),
      );
      if (reducedMotion) {
        expect(fade, findsNothing);
      } else {
        expect(fade, findsOneWidget);
        expect(
          tester.widget<FadeTransition>(fade).opacity.value,
          inExclusiveRange(0, 1),
        );
      }
      expect(
        find.ancestor(of: page, matching: find.byType(SlideTransition)),
        findsNothing,
      );
      expect(tester.getCenter(page).dx, 400);
      await tester.pumpAndSettle();
      navigator.currentState!.pop();
      await tester.pumpAndSettle();
      expect(page, findsNothing);
    });
  }
}
