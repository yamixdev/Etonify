import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:meow_client/core/formatting.dart';
import 'package:meow_client/data/local/app_settings_store.dart';
import 'package:meow_client/data/update/app_update_service.dart';
import 'package:meow_client/features/settings/app_update_prompt.dart';
import 'package:meow_client/l10n/app_localizations.dart';

AppUpdateInfo _info({
  required String version,
  required String apkName,
  int sizeBytes = 25165824,
}) => AppUpdateInfo(
  version: version,
  tagName: version,
  title: 'Etonify $version',
  body: List.generate(
    48,
    (index) => '- Release change ${index + 1}',
  ).join('\n'),
  htmlUrl: 'https://example.com/releases',
  publishedAt: null,
  asset: AppUpdateAsset(
    name: apkName,
    downloadUrl: 'https://example.com/update.apk',
    sizeBytes: sizeBytes,
  ),
);

void main() {
  for (final (token, label, description) in const [
    ('arm64-v8a', 'ARMv8 (64-bit)', 'For devices with a 64-bit ARM processor.'),
    (
      'armeabi-v7a',
      'ARMv7 (32-bit)',
      'For devices with a 32-bit ARM processor.',
    ),
    (
      'universal',
      'Universal',
      'Includes several architectures, so it works on more devices. The file is usually larger.',
    ),
  ]) {
    testWidgets('package help describes $token without showing the filename', (
      tester,
    ) async {
      final filename = 'Etonify-$token.apk';
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: AppUpdateOfferSheet(
              info: _info(version: '0.4.1', apkName: filename),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(label), findsOneWidget);
      expect(find.text(filename), findsNothing);

      await tester.tap(find.byKey(const ValueKey('update-package-help')));
      await tester.pumpAndSettle();
      expect(find.text(description), findsOneWidget);
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
    });
  }

  testWidgets('beta sheet scrolls the changelog above fixed actions', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(380, 600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: AppUpdateOfferSheet(
            info: _info(
              version: '0.4.1-beta.1',
              apkName: 'Etonify-arm64-v8a.apk',
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.science_outlined), findsOneWidget);
    expect(find.text('ARMv8 (64-bit)'), findsOneWidget);
    final size = find.text(formatBytes(25165824));
    expect(size, findsOneWidget);
    expect(tester.getTopRight(size).dx, 346);
    final action = find.widgetWithText(FilledButton, 'Download update');
    final later = find.widgetWithText(TextButton, 'Later');
    final actionPosition = tester.getTopLeft(action);
    final laterPosition = tester.getTopLeft(later);
    final versionPosition = tester.getTopLeft(find.text('0.4.1-beta.1'));
    await tester.drag(
      find.byKey(const ValueKey('app-update-changelog')),
      const Offset(0, -210),
    );
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(action), actionPosition);
    expect(tester.getTopLeft(later), laterPosition);
    expect(tester.getTopLeft(find.text('0.4.1-beta.1')), versionPosition);
    expect(find.byType(BackdropFilter), findsOneWidget);
  });

  testWidgets('the update header fits a narrow screen with large text', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(300, 560));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(2)),
          child: child!,
        ),
        home: Scaffold(
          body: AppUpdateOfferSheet(
            info: _info(
              version: '0.4.1-beta.1',
              apkName: 'Etonify-arm64-v8a.apk',
              sizeBytes: 0,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byType(BackdropFilter), findsNothing);
    expect(find.text('Download update'), findsOneWidget);
  });

  testWidgets('a restored download opens the installer from the bottom bar', (
    tester,
  ) async {
    final navigatorKey = GlobalKey<NavigatorState>();
    final offer = ValueNotifier<AppUpdateCheckResult?>(
      AppUpdateCheckResult(
        status: AppUpdateStatus.downloaded,
        checkedAt: DateTime(2026),
        info: _info(version: '0.4.1', apkName: 'Etonify-arm64-v8a.apk'),
        downloadedFilePath: 'updates/Etonify-arm64-v8a.apk',
      ),
    );
    var installCalls = 0;
    addTearDown(offer.dispose);
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigatorKey,
        locale: const Locale('en'),
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const Scaffold(),
        builder: (context, navigator) => AppUpdatePromptHost(
          offer: offer,
          service: AppUpdateService.instance,
          navigatorKey: navigatorKey,
          installMode: AppUpdateInstallMode.manual,
          install: () async => installCalls++,
          child: navigator!,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(AppUpdateOfferSheet), findsNothing);
    expect(find.byIcon(Icons.close_rounded), findsNothing);
    final install = find.widgetWithText(FilledButton, 'Update now');
    expect(install, findsOneWidget);
    await tester.tap(install);
    await tester.pumpAndSettle();
    expect(installCalls, 1);
    expect(install, findsOneWidget);
  });

  testWidgets(
    'stable release has no flask and the compact bar can reopen or hide it',
    (tester) async {
      var opened = false;
      var dismissed = false;
      final info = _info(version: '0.4.1', apkName: 'Etonify-universal.apk');
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: AppUpdateOfferSheet(info: info),
            bottomNavigationBar: AppUpdateDownloadBar(
              info: info,
              operation: null,
              downloaded: false,
              installing: false,
              onOpen: () => opened = true,
              onDismiss: () => dismissed = true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.science_outlined), findsNothing);
      expect(find.text('Universal'), findsOneWidget);
      await tester.tap(find.text('Etonify update'));
      await tester.tap(find.byIcon(Icons.close_rounded));
      expect(opened, isTrue);
      expect(dismissed, isTrue);
    },
  );
}
