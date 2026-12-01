import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:meow_client/core/network/vpn_aware_remote_download.dart';
import 'package:meow_client/data/update/app_changelog_service.dart';
import 'package:meow_client/data/update/app_update_service.dart';
import 'package:meow_client/features/settings/changelog_page.dart';
import 'package:meow_client/l10n/app_localizations.dart';

void main() {
  test(
    'installed notes match the exact beta and never borrow another release',
    () {
      const changelog =
          '# Changelog\r\n'
          '## [0.4.0-beta.3]\r\nThird beta notes\r\n'
          '## [0.4.0-beta.2]\r\nSecond beta notes\r\n'
          '## [0.4.0] - 2026-11-22\r\n### VPN\r\nStable notes\r\n';

      expect(
        AppChangelogService.installedReleaseNotes(
          changelog,
          'v0.4.0-beta.3+52',
        ),
        'Third beta notes',
      );
      expect(
        AppChangelogService.installedReleaseNotes(changelog, '0.4.0-beta.2'),
        'Second beta notes',
      );
      expect(
        AppChangelogService.installedReleaseNotes(changelog, '0.4.0'),
        '### VPN\r\nStable notes',
      );
      expect(
        AppChangelogService.installedReleaseNotes(changelog, '0.4.0-beta.1'),
        isEmpty,
      );
    },
  );

  testWidgets('changelog has one heading and full notes on a narrow screen', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    const info = AppUpdateInfo(
      version: '0.3.7-beta.4',
      tagName: 'v0.3.7-beta.4',
      title: 'Release',
      body: '## Fixes\nA longer release note.',
      htmlUrl: 'https://example.com/release',
      publishedAt: null,
      asset: AppUpdateAsset(
        name: 'etonify.apk',
        downloadUrl: 'https://example.com/etonify.apk',
        sizeBytes: 100,
      ),
    );
    await tester.pumpWidget(
      const MaterialApp(
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: appLocalizationsDelegates,
        home: ChangelogPage(currentVersion: '0.3.7-beta.4', initialInfo: info),
      ),
    );
    await tester.pump();

    expect(find.text("What's new"), findsOneWidget);
    expect(find.text('0.3.7-beta.4'), findsOneWidget);
    expect(find.textContaining('A longer release note'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('fresh notes survive a restart and changed releases use ETag', () async {
    final requests = <Map<String, String>>[];
    var now = DateTime.utc(2026, 12, 1);
    Map<String, Object?>? stored;
    final uri = Uri.https('example.org', '/CHANGELOG.md');
    AppChangelogService service() => AppChangelogService(
      source: uri,
      readCache: () async => stored,
      writeCache: (value) async => stored = value,
      now: () => now,
      download: (source, headers) async {
        requests.add(headers);
        return _response(
          source,
          body: requests.length == 1 ? '## [0.4.1]\nNotes' : null,
          etag: requests.length == 1 ? '"one"' : null,
        );
      },
    );

    final first = service();
    await first.refresh(channel: 'stable', releaseTag: 'v0.4.1');
    expect(await first.cachedNotes('0.4.1'), 'Notes');
    final restarted = service();
    expect(await restarted.cachedNotes('0.4.1+61'), 'Notes');
    await restarted.refresh(channel: 'stable', releaseTag: 'v0.4.1');
    expect(requests, hasLength(1));
    await restarted.refresh(channel: 'stable', releaseTag: 'v0.4.2');
    expect(requests, hasLength(2));
    expect(requests.last['If-None-Match'], '"one"');
    expect(await restarted.cachedNotes('0.4.1'), 'Notes');
    expect(await restarted.cachedNotes('0.4.2'), isEmpty);
    await restarted.refresh(channel: 'stable', releaseTag: 'v0.4.2');
    expect(requests, hasLength(2));
    now = now.add(AppChangelogService.refreshInterval);
    await restarted.refresh(channel: 'stable', releaseTag: 'v0.4.2');
    expect(requests, hasLength(3));
    expect(requests.last['If-None-Match'], '"one"');
  });

  test(
    'parallel refreshes are shared and invalid responses keep cached notes',
    () async {
      final firstResponse = Completer<RemoteDownloadResult>();
      final uri = Uri.https('example.org', '/CHANGELOG.md');
      var count = 0;
      var now = DateTime.utc(2026, 12, 1);
      final service = AppChangelogService(
        source: uri,
        readCache: () async => null,
        writeCache: (_) async {},
        now: () => now,
        download: (_, _) {
          count++;
          return count == 1
              ? firstResponse.future
              : Future.value(_response(uri, body: '<html>Error</html>'));
        },
      );
      final first = service.refresh();
      final second = service.refresh();
      expect(identical(first, second), isTrue);
      firstResponse.complete(_response(uri, body: '## [0.4.1]\nWorking notes'));
      await Future.wait([first, second]);
      expect(count, 1);
      now = now.add(AppChangelogService.refreshInterval);
      await service.refresh();
      await service.refresh();
      expect(count, 2);
      expect(await service.cachedNotes('0.4.1'), 'Working notes');
    },
  );

  testWidgets(
    'checking shows the new release and keeps bundled installed notes',
    (tester) async {
      final uri = Uri.https('example.org', '/CHANGELOG.md');
      final download = Completer<RemoteDownloadResult>();
      var downloads = 0;
      var opened = 0;
      final service = AppChangelogService(
        source: uri,
        readCache: () async => null,
        writeCache: (_) async {},
        download: (_, _) {
          downloads++;
          return download.future;
        },
      );
      const info = AppUpdateInfo(
        version: '0.4.2',
        tagName: 'v0.4.2',
        title: 'Release',
        body: 'Release body fallback',
        htmlUrl: 'https://example.org/release',
        publishedAt: null,
        asset: AppUpdateAsset(
          name: 'etonify.apk',
          downloadUrl: 'https://example.org/etonify.apk',
          sizeBytes: 100,
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: appLocalizationsDelegates,
          home: ChangelogPage(
            currentVersion: '0.4.1',
            changelog: service,
            onOpenUpdates: () => opened++,
            onCheckUpdates: () async => AppUpdateCheckResult(
              status: AppUpdateStatus.updateAvailable,
              checkedAt: DateTime.utc(2026, 12, 1),
              info: info,
            ),
          ),
        ),
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pumpAndSettle();
      final check = find.text('Check for updates');
      expect(downloads, 0);
      await tester.tap(check);
      await tester.pump();
      expect(find.text('0.4.2'), findsOneWidget);
      expect(find.text('Release body fallback'), findsOneWidget);
      expect(downloads, 1);
      download.complete(_response(uri, body: '## [0.4.2]\nNotes from GitHub'));
      await tester.pumpAndSettle();
      expect(find.text('Notes from GitHub'), findsOneWidget);
      expect(find.text('Release body fallback'), findsNothing);
      expect(find.text('0.4.1'), findsOneWidget);
      expect(find.textContaining('Один профиль Xray'), findsOneWidget);
      await tester.tap(find.text('Open updates'));
      expect(opened, 1);
      await tester.tap(check);
      await tester.pumpAndSettle();
      expect(downloads, 1);
    },
  );
}

RemoteDownloadResult _response(Uri uri, {String? body, String? etag}) {
  final bytes = body == null ? null : Uint8List.fromList(utf8.encode(body));
  return RemoteDownloadResult(
    statusCode: body == null ? 304 : 200,
    headers: {'etag': ?etag},
    finalUri: uri,
    route: RemoteDownloadRoute.app,
    downloadedBytes: bytes?.length ?? 0,
    bytes: bytes,
  );
}
