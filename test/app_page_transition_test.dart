import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:meow_client/theme/app_theme.dart';

void main() {
  for (final commit in [false, true]) {
    testWidgets('Android back gesture uses centered fade, commit=$commit', (
      tester,
    ) async {
      final navigator = GlobalKey<NavigatorState>();
      const marker = ValueKey('gesture-page');
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: navigator,
          theme: buildAppTheme(
            Brightness.light,
          ).copyWith(platform: TargetPlatform.android),
          home: const SizedBox.expand(),
        ),
      );
      navigator.currentState!.push<void>(
        MaterialPageRoute(
          builder: (_) =>
              const Center(child: SizedBox.square(key: marker, dimension: 48)),
        ),
      );
      await tester.pumpAndSettle();

      Future<void> sendGesture(
        String method, [
        double? progress,
        double? x,
      ]) async {
        final channel = SystemChannels.backGesture;
        await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
          channel.name,
          channel.codec.encodeMethodCall(
            MethodCall(
              method,
              progress == null
                  ? null
                  : {
                      'progress': progress,
                      'swipeEdge': 0,
                      'touchOffset': [x, 240.0],
                    },
            ),
          ),
          (_) {},
        );
      }

      await sendGesture('startBackGesture', 0, 1);
      expect(navigator.currentState!.userGestureInProgress, isTrue);
      await sendGesture('updateBackGestureProgress', .55, 190);
      await tester.pump();

      final page = find.byKey(marker);
      final fade = find.ancestor(
        of: page,
        matching: find.byType(FadeTransition),
      );
      expect(fade, findsOneWidget);
      expect(
        tester.widget<FadeTransition>(fade).opacity.value,
        inExclusiveRange(0, 1),
      );
      expect(tester.getCenter(page).dx, 400);

      await sendGesture(commit ? 'commitBackGesture' : 'cancelBackGesture');
      await tester.pumpAndSettle();
      expect(page, commit ? findsNothing : findsOneWidget);
      expect(navigator.currentState!.userGestureInProgress, isFalse);
    });
  }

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
