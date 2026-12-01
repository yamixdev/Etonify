import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:meow_client/features/legal/legal_consent_page.dart';
import 'package:meow_client/features/settings/settings_about_page.dart';
import 'package:meow_client/features/settings/settings_documentation_page.dart';
import 'package:meow_client/l10n/app_localizations.dart';

Widget _documentationApp(Locale locale) {
  return MaterialApp(
    key: ValueKey(locale.languageCode),
    locale: locale,
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: appLocalizationsDelegates,
    home: const SettingsDocumentationPage(),
  );
}

void main() {
  testWidgets('help index and articles are localized and versioned', (
    tester,
  ) async {
    await tester.pumpWidget(_documentationApp(const Locale('ru')));
    expect(find.text('Справка'), findsOneWidget);
    expect(find.text('Что изменилось в 0.4.1'), findsOneWidget);
    expect(find.text('Если правила профиля несовместимы'), findsNothing);

    await tester.tap(find.text('Группы серверов Xray'));
    await tester.pumpAndSettle();
    expect(find.text('Обновлено в 0.4.1'), findsOneWidget);
    expect(find.text('Если правила профиля несовместимы'), findsOneWidget);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(find.text('Серверы по типу сети'), 200);
    await tester.tap(find.text('Серверы по типу сети'));
    await tester.pumpAndSettle();
    expect(find.text('Исключения для Wi-Fi с 0.4.0'), findsOneWidget);

    await tester.pumpWidget(_documentationApp(const Locale('en')));
    await tester.pumpAndSettle();
    expect(find.text('Help'), findsOneWidget);
    expect(find.text('What changed in 0.4.1'), findsOneWidget);
    await tester.tap(find.text('Import a profile'));
    await tester.pumpAndSettle();
    expect(find.text('Link or file'), findsOneWidget);
    expect(find.text('Profile'), findsOneWidget);
    expect(find.text('Servers in Proxies'), findsOneWidget);
  });

  testWidgets('about page opens the embedded documentation', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: appLocalizationsDelegates,
        home: SettingsAboutPage(versionLabel: '0.3.0', onShowOnboarding: () {}),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('yamixdev/etonify-core'), findsNothing);
    expect(find.text('Terms of Use'), findsNothing);
    expect(find.text('Privacy Policy'), findsNothing);
    expect(find.text('@etonify'), findsOneWidget);

    final updatesTop = tester.getTopLeft(find.text('Updates')).dy;
    final documentationTop = tester.getTopLeft(find.text('Help')).dy;
    final diagnosticsTop = tester
        .getTopLeft(find.text('Resources & diagnostics'))
        .dy;
    expect(updatesTop, lessThan(documentationTop));
    expect(documentationTop, lessThan(diagnosticsTop));

    await tester.ensureVisible(find.text('Help'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Help'));
    await tester.pumpAndSettle();

    expect(find.byType(SettingsDocumentationPage), findsOneWidget);
    expect(find.text('Help'), findsOneWidget);

    final list = find.descendant(
      of: find.byType(SettingsDocumentationPage),
      matching: find.byType(Scrollable),
    );
    await tester.scrollUntilVisible(
      find.text('Terms of Use'),
      240,
      scrollable: list,
    );
    await tester.pumpAndSettle();
    expect(find.text('Documents'), findsOneWidget);
    expect(find.text('Privacy Policy'), findsOneWidget);
    await tester.tap(find.text('Terms of Use'));
    await tester.pumpAndSettle();

    expect(find.byType(LegalDocumentPage), findsOneWidget);
    expect(find.text('Terms of Use'), findsWidgets);
  });

  testWidgets('about overview stays readable on a narrow phone', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 760);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 1.4;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    await tester.pumpWidget(
      MaterialApp(
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: appLocalizationsDelegates,
        home: SettingsAboutPage(
          versionLabel: '0.3.1-rc.1',
          onShowOnboarding: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('0.3.1-rc.1'), findsOneWidget);
    expect(find.text('@etonify'), findsOneWidget);
    expect(find.text('MeowTeam'), findsNothing);
    expect(find.text('Contributors'), findsOneWidget);

    expect(find.byKey(const ValueKey('about-logo')), findsOneWidget);
    expect(find.text('yamixdev'), findsOneWidget);
    expect(find.text('Etonify client and releases'), findsOneWidget);
    expect(find.text('dudosxdev'), findsOneWidget);
  });

  testWidgets('about page follows the compact reference hierarchy in Russian', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('ru'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: appLocalizationsDelegates,
        home: SettingsAboutPage(versionLabel: '0.3.1', onShowOnboarding: () {}),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('О приложении'), findsOneWidget);
    expect(find.text('0.3.1'), findsOneWidget);
    expect(find.text('Контрибьюторы'), findsOneWidget);
    expect(find.text('Телеграм-канал'), findsOneWidget);
    expect(find.text('Telegram Etonify'), findsNothing);
    expect(find.text('Обновления'), findsOneWidget);

    final brand = find.byKey(const ValueKey('about-brand'));
    final contributors = find.byKey(const ValueKey('about-contributors'));
    expect(brand, findsOneWidget);
    expect(contributors, findsOneWidget);
    expect(
      tester.getBottomLeft(brand).dy,
      lessThan(tester.getTopLeft(contributors).dy),
    );
    expect(
      tester.getTopLeft(find.text('Обновления')).dy,
      lessThan(tester.getTopLeft(contributors).dy),
    );
    expect(tester.takeException(), isNull);
  });
}
