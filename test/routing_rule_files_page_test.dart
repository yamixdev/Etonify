import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'dart:io';
import 'support/windows_storage_fixture.dart';
import 'package:meow_client/data/routing/russia_route_data_service.dart';
import 'package:meow_client/features/settings/routing_rule_files_page.dart';
import 'package:meow_client/l10n/app_localizations.dart';
import 'package:meow_client/widgets/app_loading_indicator.dart';

void main() {
  setUpAll(() async {
    final directory = await Directory.systemTemp.createTemp(
      'etonify-route-page-',
    );
    await bootstrapWindowsStorageFixture(directory);
    addTearDown(() => directory.delete(recursive: true));
  });
  testWidgets('route page unlocks after an update started on another page', (
    tester,
  ) async {
    final activity = _FakeRouteActivity();
    addTearDown(activity.progress.dispose);
    const status = RussiaRouteDataStatus(
      available: true,
      sourceName: RussiaRouteDataService.sourceName,
      versionTag: '202609280600',
    );
    Widget build(RussiaRouteDataStatus currentStatus) => MaterialApp(
      locale: const Locale('ru'),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: appLocalizationsDelegates,
      home: RoutingRuleFilesPage(
        currentStatus: currentStatus,
        onRefresh: () async => status,
        activity: activity,
      ),
    );
    await tester.pumpWidget(build(status));
    expect(find.byType(AppLoadingIndicator), findsOneWidget);
    activity.progress.value = const RussiaRouteUpdateProgress(
      stage: RussiaRouteUpdateStage.downloadingPackage,
      completedBytes: 25,
      totalBytes: 100,
    );
    await tester.pump();
    expect(
      tester
          .widget<AppLinearProgressIndicator>(
            find.byType(AppLinearProgressIndicator),
          )
          .value,
      .25,
    );
    for (final stage in [
      RussiaRouteUpdateStage.downloadingCategories,
      RussiaRouteUpdateStage.compiling,
      RussiaRouteUpdateStage.downloadingCategories,
    ]) {
      activity.progress.value = RussiaRouteUpdateProgress(
        stage: stage,
        completedItems: 1,
        totalItems: 2,
      );
      await tester.pump();
      expect(find.text('Обновляем списки сервисов…'), findsOneWidget);
      expect(
        tester
            .widget<AppLinearProgressIndicator>(
              find.byType(AppLinearProgressIndicator),
            )
            .value,
        isNull,
      );
    }

    await tester.pumpWidget(
      build(
        const RussiaRouteDataStatus(
          available: true,
          sourceName: RussiaRouteDataService.sourceName,
          versionTag: '202609290600',
        ),
      ),
    );

    activity.isUpdating = false;
    activity.progress.value = null;
    await tester.pump();

    expect(find.byType(AppLoadingIndicator), findsNothing);
    expect(find.byType(AppLinearProgressIndicator), findsNothing);
    expect(find.text('29.09.2026 06:00'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('route files use compact metadata and readable version', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(420, 860));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    const status = RussiaRouteDataStatus(
      available: true,
      sourceName: RussiaRouteDataService.sourceName,
      sourceKind: RussiaRouteDataService.sourceKindLive,
      versionTag: '202608261635',
      releaseTag: '202608261635',
    );

    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('ru'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: appLocalizationsDelegates,
        home: RoutingRuleFilesPage(
          currentStatus: status,
          onRefresh: () async => status,
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('Источник'), findsOneWidget);
    expect(find.text('runetfreedom'), findsOneWidget);
    expect(find.byIcon(Icons.open_in_new_rounded), findsOneWidget);
    expect(find.text('Установленный релиз RunetFreedom'), findsOneWidget);
    expect(find.text('Установлено наборов: 1 из 4'), findsOneWidget);
    expect(find.text('26.08.2026 16:35'), findsOneWidget);
    expect(find.text('Общий размер'), findsOneWidget);
    expect(find.text('0 B'), findsOneWidget);
    expect(find.text('Последнее полное обновление'), findsOneWidget);
    expect(find.text('RunetFreedom'), findsNothing);
    expect(find.text('Список прямых сервисов'), findsNothing);
    expect(find.byIcon(Icons.verified_rounded), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('version check is separate from the single all-files update', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(340, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    var checks = 0;
    var updates = 0;
    const installed = RussiaRouteDataStatus(
      available: true,
      sourceName: RussiaRouteDataService.sourceName,
      versionTag: '202611221620',
    );
    const checked = RussiaRouteDataStatus(
      available: true,
      sourceName: RussiaRouteDataService.sourceName,
      versionTag: '202611221620',
      latestReleaseTag: '202611232015',
    );
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('ru'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: appLocalizationsDelegates,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(1.7)),
          child: child!,
        ),
        home: RoutingRuleFilesPage(
          currentStatus: installed,
          loadFiles: () async => const [
            RussiaRouteDataFile(name: 'geoip-ru.srs', sizeBytes: 1200),
          ],
          onRefresh: () async {
            updates++;
            return checked;
          },
          onCheck: () async {
            checks++;
            return const RussiaRouteUpdateCheck(
              status: checked,
              latestTag: '202611232015',
              updateAvailable: true,
            );
          },
        ),
      ),
    );
    final check = find.text('Проверить релиз RunetFreedom');
    await tester.ensureVisible(check);
    await tester.pump();
    await tester.tap(check);
    await tester.pumpAndSettle();
    expect(checks, 1);
    expect(updates, 0);
    expect(find.text('22.11.2026 16:20'), findsOneWidget);
    expect(find.text('23.11.2026 20:15'), findsOneWidget);
    final update = find.text('Обновить все файлы');
    expect(update, findsOneWidget);
    await tester.ensureVisible(update);
    await tester.pump();
    await tester.tap(update);
    await tester.pumpAndSettle();
    expect(updates, 1);
    expect(tester.takeException(), isNull);
  });
}

class _FakeRouteActivity implements RussiaRouteUpdateActivity {
  @override
  bool isUpdating = true;
  @override
  final ValueNotifier<RussiaRouteUpdateProgress?> progress = ValueNotifier(
    const RussiaRouteUpdateProgress(stage: RussiaRouteUpdateStage.activating),
  );
}
