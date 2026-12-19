import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:meow_client/core/network/vpn_aware_remote_download.dart';
import 'support/windows_storage_fixture.dart';
import 'package:hive_ce/hive.dart';
import 'package:meow_client/data/local/app_settings_store.dart';
import 'package:meow_client/data/update/app_update_channel.dart';
import 'package:meow_client/data/update/app_update_service.dart';
import 'package:meow_client/features/settings/app_update_prompt.dart';
import 'package:meow_client/features/settings/settings_update_page.dart';
import 'package:meow_client/l10n/app_localizations.dart';
import 'package:meow_client/widgets/app_loading_indicator.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

class _UpdatePaths extends PathProviderPlatform {
  _UpdatePaths(this.root, {this.failSupportLookup = false});
  final String root;
  final bool failSupportLookup;

  @override
  Future<String?> getApplicationSupportPath() async {
    if (failSupportLookup) throw StateError('Update directory unavailable');
    return root;
  }

  @override
  Future<String?> getApplicationDocumentsPath() async => root;
  @override
  Future<String?> getTemporaryPath() async => root;
}

class _RealHttp extends HttpOverrides {}

class _UpdateDirectoryWithEntries implements Directory {
  _UpdateDirectoryWithEntries(this.path, this.files);

  @override
  final String path;

  final List<File> files;

  @override
  bool existsSync() => true;

  @override
  Stream<FileSystemEntity> list({
    bool recursive = false,
    bool followLinks = true,
  }) => Stream.fromIterable(files);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _LockedInstaller implements File {
  _LockedInstaller(this.uri);

  @override
  final Uri uri;

  @override
  Future<File> delete({bool recursive = false}) => Future.error(
    FileSystemException('Installer is locked', uri.toFilePath()),
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _DownloadServer {
  _DownloadServer(this.server) {
    server.listen((request) async {
      requests++;
      request.response.bufferOutput = false;
      request.response.contentLength = 4;
      request.response.add([1, 2]);
      await request.response.flush();
      if (!started.isCompleted) started.complete();
      await release.future;
      try {
        request.response.add([3, 4]);
        await request.response.close();
      } catch (_) {
        if (!allowClientAbort) rethrow;
      }
    });
  }

  final HttpServer server;
  final started = Completer<void>();
  final release = Completer<void>();
  int requests = 0;
  bool allowClientAbort = false;

  AppUpdateInfo get info => AppUpdateInfo(
    version: '0.4.0',
    tagName: 'v0.4.0',
    title: 'Test',
    body: '',
    htmlUrl: 'https://example.com',
    publishedAt: null,
    asset: AppUpdateAsset(
      name: 'test.apk',
      downloadUrl: 'http://127.0.0.1:${server.port}/test.apk',
      sizeBytes: 4,
    ),
  );

  void finish() {
    if (!release.isCompleted) release.complete();
  }
}

Future<Object?> _outcome(Future<void> operation) async {
  try {
    await operation;
    return null;
  } catch (error) {
    return error;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late PathProviderPlatform oldPaths;
  HttpOverrides? oldHttp;
  late _DownloadServer server;

  setUpAll(() async {
    root = await Directory.systemTemp.createTemp('etonify-update-download-');
    await bootstrapWindowsStorageFixture(root);
    oldPaths = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _UpdatePaths(root.path);
    oldHttp = HttpOverrides.current;
    HttpOverrides.global = _RealHttp();
  });
  tearDownAll(() async {
    await Hive.close();
    PathProviderPlatform.instance = oldPaths;
    HttpOverrides.global = oldHttp;
    await root.delete(recursive: true);
  });
  setUp(() async {
    await AppUpdateService.instance.cleanupOldDownloads();
    server = _DownloadServer(
      await HttpServer.bind(InternetAddress.loopbackIPv4, 0),
    );
  });
  tearDown(() async {
    server.finish();
    await server.server.close(force: true);
  });

  for (final scenario in [
    'resume',
    'replace',
    'invalid range',
    'changed etag',
    'weak validator',
    'cancel',
  ]) {
    test('interrupted APK transfer: $scenario', () async {
      final origin = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final assets = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() async {
        await origin.close(force: true);
        await assets.close(force: true);
      });
      final invalidPartial =
          scenario == 'invalid range' || scenario == 'changed etag';
      var redirects = 0;
      final ranges = <String?>[];
      final validators = <String?>[];
      origin.listen((request) async {
        expect(request.headers.value('if-range'), isNull);
        expect(request.headers.value('range'), isNull);
        await request.response.redirect(
          Uri.parse(
            'http://127.0.0.1:${assets.port}/asset?attempt=${++redirects}',
          ),
        );
      });
      assets.listen((request) async {
        final response = request.response;
        ranges.add(request.headers.value('range'));
        validators.add(request.headers.value('if-range'));
        if (ranges.length == 1) {
          final tag = scenario == 'weak validator' ? 'W/"apk"' : '"apk"';
          final socket = await response.detachSocket(writeHeaders: false);
          socket.write(
            'HTTP/1.1 200 OK\r\nContent-Length: 4\r\nETag: $tag\r\nConnection: close\r\n\r\n',
          );
          socket.add([1, 2]);
          await socket.flush();
          await socket.close();
          return;
        }
        if (scenario == 'resume' || (invalidPartial && ranges.length == 2)) {
          response.statusCode = HttpStatus.partialContent;
          response.headers.set(
            'etag',
            scenario == 'changed etag' ? '"new"' : '"apk"',
          );
          response.headers.set(
            'content-range',
            scenario == 'invalid range' ? 'bytes 1-2/4' : 'bytes 2-3/4',
          );
          response.contentLength = 2;
          response.add([3, 4]);
        } else {
          response.headers.set('etag', '"new"');
          response.contentLength = 4;
          response.add([5, 6, 7, 8]);
        }
        await response.close();
      });
      final info = AppUpdateInfo(
        version: '0.4.0',
        tagName: 'v0.4.0',
        title: 'Test',
        body: '',
        htmlUrl: 'https://example.com',
        publishedAt: null,
        asset: AppUpdateAsset(
          name: 'test.apk',
          downloadUrl: 'http://127.0.0.1:${origin.port}/test.apk',
          sizeBytes: 4,
        ),
      );
      final operation = AppUpdateService.instance.startDownload(info);
      final saved = <int>[];
      operation.addListener(() {
        if (operation.progress.stage !=
                AppUpdateDownloadStage.waitingForNetwork ||
            operation.isCancelling) {
          return;
        }
        saved.add(operation.progress.downloadedBytes);
        if (scenario == 'cancel') operation.cancel();
      });
      final outcome = await _outcome(
        operation.completed,
      ).timeout(const Duration(seconds: 6));
      expect(saved, [scenario == 'weak validator' ? 0 : 2]);
      expect(AppUpdateService.instance.activeDownload, isNull);
      if (scenario == 'cancel') {
        expect(outcome, isA<RemoteDownloadCancelled>());
        expect(ranges, [null]);
        expect(
          await Directory('${root.path}/updates').list().toList(),
          isEmpty,
        );
        return;
      }
      expect(outcome, isNull);
      expect(ranges, [
        null,
        scenario == 'weak validator' ? null : 'bytes=2-',
        if (invalidPartial) null,
      ]);
      expect(validators, [
        null,
        scenario == 'weak validator' ? null : '"apk"',
        if (invalidPartial) null,
      ]);
      expect(redirects, ranges.length);
      expect(operation.progress.downloadedBytes, 4);
      expect(
        await File(operation.progress.filePath!).readAsBytes(),
        scenario == 'resume' ? [1, 2, 3, 4] : [5, 6, 7, 8],
      );
    });
  }

  test(
    'cancel aborts the body stream, deletes partial files and allows retry',
    () async {
      final service = AppUpdateService.instance;
      server.allowClientAbort = true;
      final operation = service.startDownload(server.info);
      final beganWriting = Completer<void>();
      operation.addListener(() {
        if (operation.progress.downloadedBytes > 0 &&
            !beganWriting.isCompleted) {
          beganWriting.complete();
        }
      });
      final outcome = _outcome(operation.completed);
      await beganWriting.future.timeout(
        const Duration(seconds: 5),
        onTimeout: () => throw StateError('No first chunk before cancellation'),
      );
      operation.cancel();
      expect(operation.canCancel, isFalse);
      expect(
        await outcome.timeout(
          const Duration(seconds: 5),
          onTimeout: () =>
              throw StateError('The cancelled download did not finish'),
        ),
        isA<RemoteDownloadCancelled>(),
      );
      expect(service.activeDownload, isNull);
      final updates = Directory('${root.path}${Platform.pathSeparator}updates');
      expect(await updates.list().toList(), isEmpty);

      server.finish();
      final next = service.startDownload(server.info);
      await next.completed.timeout(
        const Duration(seconds: 5),
        onTimeout: () => throw StateError('The retry did not finish'),
      );
      expect(server.requests, 2);
      expect(await File(next.progress.filePath!).readAsBytes(), [1, 2, 3, 4]);
    },
  );

  test(
    'concurrent downloads share one writer and both receive ready',
    () async {
      final firstProgress = <AppUpdateDownloadProgress>[];
      final secondProgress = <AppUpdateDownloadProgress>[];
      final first = _outcome(
        AppUpdateService.instance.downloadUpdate(
          server.info,
          onProgress: firstProgress.add,
        ),
      );
      await server.started.future;
      final second = _outcome(
        AppUpdateService.instance.downloadUpdate(
          server.info,
          onProgress: secondProgress.add,
        ),
      );
      expect(secondProgress, isNotEmpty);
      expect(secondProgress.first, same(firstProgress.last));
      await Future<void>.delayed(const Duration(milliseconds: 100));
      server.finish();
      final outcomes = await Future.wait([first, second]);

      expect(server.requests, 1);
      expect(outcomes, [null, null]);
      expect(firstProgress.last.done, isTrue);
      expect(secondProgress.last.filePath, firstProgress.last.filePath);
      expect(await File(firstProgress.last.filePath!).readAsBytes(), [
        1,
        2,
        3,
        4,
      ]);
    },
  );

  test(
    'an APK download waits for an automatic profile apply to settle',
    () async {
      final service = AppUpdateService.instance;
      final finishApply = Completer<void>();
      final applyError = StateError('Profile apply failed');
      final apply = _outcome(
        service.withAutomaticSubscriptionApply(() async {
          await finishApply.future;
          throw applyError;
        }),
      );
      final operation = service.startDownload(server.info);
      late final bool requestedWhileApplying;
      try {
        requestedWhileApplying = await Future.any([
          server.started.future.then((_) => true),
          Future<bool>.delayed(const Duration(milliseconds: 100), () => false),
        ]);
      } finally {
        finishApply.complete();
        server.finish();
        await operation.completed;
      }

      expect(requestedWhileApplying, isFalse);
      expect(await apply, same(applyError));
      expect(server.requests, 1);
      expect(operation.progress.done, isTrue);
    },
  );

  test('cache cleanup preserves the active partial installer', () async {
    final download = _outcome(
      AppUpdateService.instance.downloadUpdate(server.info, onProgress: (_) {}),
    );
    await server.started.future;
    // The transport writes an attempt file, then atomically promotes it to
    // this service-owned path. Cleanup must preserve both phases of its slot.
    final partial = File('${root.path}/updates/test.apk.part');
    await partial.writeAsBytes([1, 2]);
    await AppUpdateService.instance.cleanupOldDownloads();
    final preserved = partial.existsSync();
    server.finish();
    final outcome = await download;

    expect(preserved, isTrue);
    expect(outcome, isNull);
  });

  test('deleting cached installers is rejected during download', () async {
    final download = _outcome(
      AppUpdateService.instance.downloadUpdate(server.info, onProgress: (_) {}),
    );
    await server.started.future;
    final deletion = _outcome(
      AppUpdateService.instance
          .deleteCachedInstallers(currentVersion: '0.3.0')
          .then<void>((_) {}),
    );
    final deletionOutcome = await deletion;
    server.finish();
    await download;

    expect(deletionOutcome, isA<StateError>());
  });

  testWidgets('deleting the cached APK restores the download offer', (
    tester,
  ) async {
    final service = AppUpdateService.instance;
    final navigatorKey = GlobalKey<NavigatorState>();
    final offer = ValueNotifier<AppUpdateCheckResult?>(null);
    addTearDown(offer.dispose);
    server.finish();
    offer.value = await tester.runAsync(() async {
      final download = service.startDownload(server.info);
      await download.completed;
      return service.checkForUpdates(currentVersion: '0.3.0');
    });
    final cachedPath = offer.value!.downloadedFilePath!;
    var installerLaunches = 0;

    Widget host(Key key) => MaterialApp(
      navigatorKey: navigatorKey,
      locale: const Locale('en'),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: appLocalizationsDelegates,
      home: const Scaffold(),
      builder: (context, child) => AppUpdatePromptHost(
        key: key,
        offer: offer,
        service: service,
        navigatorKey: navigatorKey,
        installMode: AppUpdateInstallMode.manual,
        install: () async {
          installerLaunches++;
        },
        child: child!,
      ),
    );
    await tester.pumpWidget(host(const ValueKey('initial')));
    await tester.pumpAndSettle();
    expect(find.text('Update now'), findsOneWidget);

    await tester.runAsync(() async {
      expect(await service.deleteCachedInstallers(currentVersion: '0.3.0'), 1);
      expect(File(cachedPath).existsSync(), isFalse);
    });
    await tester.pumpAndSettle();

    expect(find.text('Update now'), findsNothing);
    expect(find.byType(AppUpdateOfferSheet), findsNothing);
    await tester.pumpWidget(host(const ValueKey('remounted')));
    await tester.pumpAndSettle();
    expect(find.text('Update now'), findsNothing);
    expect(find.byType(AppUpdateOfferSheet), findsNothing);
    await tester.tap(find.text('Etonify update'));
    await tester.pumpAndSettle();
    expect(find.text('Download update'), findsOneWidget);
    await tester.tap(find.text('Later'));
    await tester.pumpAndSettle();
    expect(installerLaunches, 0);

    offer.value = await tester.runAsync(() async {
      await service.startDownload(server.info).completed;
      return service.checkForUpdates(currentVersion: '0.3.0');
    });
    await tester.pumpAndSettle();
    expect(find.text('Update now'), findsOneWidget);
  });

  test(
    'channel checks and installed cleanup do not disturb a download',
    () async {
      final operation = AppUpdateService.instance.startDownload(server.info);
      await server.started.future;
      final check = await AppUpdateService.instance.checkForUpdates(
        currentVersion: '0.5.0',
        manual: true,
        channel: AppUpdateChannel.beta,
      );
      final cleanup = await AppUpdateService.instance
          .cleanupInstalledUpdateArtifacts(currentVersion: '0.5.0');
      server.finish();
      await operation.completed;

      expect(check.status, AppUpdateStatus.downloading);
      expect(check.info, same(operation.info));
      expect(cleanup.changed, isFalse);
      expect(await File(operation.progress.filePath!).readAsBytes(), [
        1,
        2,
        3,
        4,
      ]);
    },
  );

  test(
    'automatic check restores an installer before fetching releases',
    () async {
      final service = AppUpdateService.instance;
      server.finish();
      await service.startDownload(server.info).completed;
      final metadata = await service.loadMetadata();
      await Hive.box<dynamic>('app_update_state').putAll(
        AppUpdateMetadata(
          lastCheckAtMillis: DateTime(2020).millisecondsSinceEpoch,
          lastStatus: AppUpdateStatus.downloaded,
          latestInfo: metadata.latestInfo,
          downloadedUpdatePath: metadata.downloadedUpdatePath,
        ).toMap(),
      );
      var networkAttempts = 0;

      final result = await HttpOverrides.runZoned(
        () => service.checkForUpdates(currentVersion: '0.3.0'),
        createHttpClient: (_) {
          networkAttempts++;
          throw const SocketException('Offline');
        },
      );

      expect(result.status, AppUpdateStatus.downloaded);
      expect(result.downloadedFilePath, metadata.downloadedUpdatePath);
      expect(networkAttempts, 0);
    },
  );

  test('a conflicting asset cannot replace the active operation', () async {
    final operation = AppUpdateService.instance.startDownload(server.info);
    await server.started.future;
    final other = AppUpdateInfo(
      version: '0.5.0',
      tagName: 'v0.5.0',
      title: 'Other',
      body: '',
      htmlUrl: '',
      publishedAt: null,
      asset: server.info.asset,
    );
    expect(
      () => AppUpdateService.instance.startDownload(other),
      throwsStateError,
    );
    expect(AppUpdateService.instance.activeDownload, same(operation));
    server.finish();
    await operation.completed;
    expect(server.requests, 1);
  });

  test('a failed download releases its slot for a retry', () async {
    final info = server.info;
    final invalid = AppUpdateInfo(
      version: info.version,
      tagName: info.tagName,
      title: info.title,
      body: info.body,
      htmlUrl: info.htmlUrl,
      publishedAt: info.publishedAt,
      asset: info.asset.copyWith(digestSha256: '0' * 64),
    );
    final failed = AppUpdateService.instance.startDownload(invalid);
    final failure = _outcome(failed.completed);
    await server.started.future;
    server.finish();
    expect(await failure, isA<FormatException>());
    expect(AppUpdateService.instance.activeDownload, isNull);
    final retry = AppUpdateService.instance.startDownload(info);
    await retry.completed;
    expect(server.requests, 2);
    expect(await File(retry.progress.filePath!).readAsBytes(), [1, 2, 3, 4]);
  });

  test('concurrent installer launches share one platform call', () async {
    final released = Completer<void>();
    var launches = 0;
    Future<void> launch() {
      launches++;
      return released.future;
    }

    final service = AppUpdateService.instance;
    final first = _outcome(
      Future<void>.sync(() => service.launchInstaller(launch)),
    );
    final second = _outcome(
      Future<void>.sync(() => service.launchInstaller(launch)),
    );
    await Future<void>.delayed(Duration.zero);
    released.complete();
    final outcomes = await Future.wait([first, second]);
    expect(launches, 1);
    expect(outcomes, [null, null]);
  });

  test('installer launch failure releases its slot for a retry', () async {
    final service = AppUpdateService.instance;
    final failure = await _outcome(
      Future<void>.sync(
        () => service.launchInstaller(
          () => Future<void>.error(StateError('platform launch failed')),
        ),
      ),
    );
    var launched = false;
    final retry = await _outcome(
      Future<void>.sync(
        () => service.launchInstaller(() async {
          launched = true;
        }),
      ),
    );
    expect(failure, isA<StateError>());
    expect(launched, isTrue);
    expect(retry, isNull);
  });

  test(
    'permission flow protects the APK from replacement and deletion',
    () async {
      final service = AppUpdateService.instance;
      final held = Completer<void>();
      final launch = service.launchInstaller(() => held.future);
      try {
        expect(() => service.startDownload(server.info), throwsStateError);
        await expectLater(
          service.deleteCachedInstallers(currentVersion: '0.3.0'),
          throwsStateError,
        );
      } finally {
        held.complete();
        await launch;
      }

      final deletion = service.deleteCachedInstallers(currentVersion: '0.3.0');
      await expectLater(service.launchInstaller(() async {}), throwsStateError);
      await deletion;
    },
  );

  test('installer cannot open while a new APK is being written', () async {
    final service = AppUpdateService.instance;
    final operation = service.startDownload(server.info);
    try {
      await expectLater(service.launchInstaller(() async {}), throwsStateError);
    } finally {
      server.finish();
      await operation.completed;
    }
  });

  test(
    'explicit cache clearance reports an installer deletion failure',
    () async {
      final service = AppUpdateService.instance;
      final initialRevision = service.installerCacheRevision.value;
      final updates = Directory('${root.path}${Platform.pathSeparator}updates');
      final removable = await File.fromUri(
        updates.uri.resolve('removable.apk'),
      ).writeAsBytes([1]);
      final locked = await File.fromUri(
        updates.uri.resolve('locked.apk'),
      ).writeAsBytes([2]);
      final lockedInstaller = _LockedInstaller(locked.uri);

      Future<int> clear(List<File> files) => IOOverrides.runZoned(
        () => service.deleteCachedInstallers(currentVersion: '0.3.0'),
        createDirectory: (path) => _UpdateDirectoryWithEntries(path, files),
      );

      await expectLater(
        clear([lockedInstaller]),
        throwsA(isA<FileSystemException>()),
      );
      expect(locked.existsSync(), isTrue);
      expect(service.installerCacheRevision.value, initialRevision);

      await expectLater(
        clear([removable, lockedInstaller]),
        throwsA(isA<FileSystemException>()),
      );
      expect(removable.existsSync(), isFalse);
      expect(locked.existsSync(), isTrue);
      expect(service.installerCacheRevision.value, initialRevision + 1);
    },
  );

  testWidgets('cache deletion errors leave the update page usable', (
    tester,
  ) async {
    late AppUpdateDownloadOperation download;
    await tester.runAsync(() async {
      download = AppUpdateService.instance.startDownload(server.info);
      await server.started.future;
    });
    await tester.pumpWidget(
      const MaterialApp(
        locale: Locale('en'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: appLocalizationsDelegates,
        home: SettingsUpdatePage(currentVersion: '0.3.0'),
      ),
    );
    server.finish();
    await tester.runAsync(() => download.completed);
    await tester.pumpAndSettle();
    final deleteInstaller = find.widgetWithText(
      OutlinedButton,
      'Delete installer APK',
    );
    await tester.ensureVisible(deleteInstaller);
    await tester.tap(deleteInstaller);
    await tester.pumpAndSettle();
    expect(find.text('Delete installer APK?'), findsOneWidget);

    final paths = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _UpdatePaths(
      root.path,
      failSupportLookup: true,
    );
    addTearDown(() => PathProviderPlatform.instance = paths);
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(tester.widget<OutlinedButton>(deleteInstaller).onPressed, isNotNull);
    expect(File(download.progress.filePath!).existsSync(), isTrue);
  });

  testWidgets('installation choices scroll on a short screen with large text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 480);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    await tester.runAsync(() async {
      await AppUpdateService.instance.loadMetadata();
      await Hive.box<dynamic>('app_update_state').putAll(
        AppUpdateMetadata(
          lastCheckAtMillis: DateTime.now().millisecondsSinceEpoch,
          lastStatus: AppUpdateStatus.updateAvailable,
          latestInfo: AppUpdateInfo(
            version: '0.4.1',
            tagName: 'v0.4.1',
            title: 'Etonify 0.4.1',
            body: '',
            htmlUrl: '',
            publishedAt: null,
            asset: AppUpdateAsset(
              name: 'Etonify-armeabi-v7a.apk',
              downloadUrl: 'https://example.com/etonify.apk',
              sizeBytes: 1024,
              digestSha256: '0' * 64,
            ),
          ),
        ).toMap(),
      );

      await tester.pumpWidget(
        const MaterialApp(
          locale: Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: appLocalizationsDelegates,
          home: SettingsUpdatePage(currentVersion: '0.4.0'),
        ),
      );
      final result = await AppUpdateService.instance.checkForUpdates(
        currentVersion: '0.4.0',
      );
      expect(result.status, AppUpdateStatus.updateAvailable);
    });
    await tester.pumpAndSettle();
    final download = find.text('Download update');
    await tester.scrollUntilVisible(download, 140);
    await tester.pumpAndSettle();
    await tester.tap(download);
    await tester.pumpAndSettle();

    expect(find.text('Download only'), findsOneWidget);
    expect(find.text('Download and install'), findsOneWidget);
    final next = find.widgetWithText(FilledButton, 'Continue');
    await tester.ensureVisible(next);
    await tester.pumpAndSettle();
    expect(next.hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('reopened update page attaches to the active download', (
    tester,
  ) async {
    late Future<void> download;
    await tester.runAsync(() async {
      download = AppUpdateService.instance.downloadUpdate(
        server.info,
        onProgress: (_) {},
      );
      await server.started.future;
    });
    Widget page(Key key) => MaterialApp(
      locale: const Locale('en'),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: appLocalizationsDelegates,
      home: SettingsUpdatePage(
        key: key,
        currentVersion: '0.3.0',
        installMode: AppUpdateInstallMode.auto,
      ),
    );
    await tester.pumpWidget(page(const ValueKey('first')));
    await tester.pump();
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(page(const ValueKey('reopened')));
    await tester.pump();
    final menu = tester.widget<UpdateOverflowMenu>(
      find.byType(UpdateOverflowMenu),
    );
    final menuDisabled = !menu.enabled;
    server.finish();
    await tester.runAsync(() => download);
    await tester.pump();
    await tester.runAsync(() async {});
    await tester.pump();

    expect(menuDisabled, isTrue);
    expect(server.requests, 1);
    expect(find.text('Install update'), findsOneWidget);
    expect(find.text('Update package'), findsOneWidget);
    expect(find.text('For Android'), findsOneWidget);
    expect(find.textContaining('test.apk'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'compact download progress puts the percentage after the animation',
    (tester) async {
      late AppUpdateDownloadOperation operation;
      await tester.runAsync(() async {
        operation = AppUpdateService.instance.startDownload(server.info);
        final received = Completer<void>();
        void onProgress() {
          if (operation.progress.downloadedBytes >= 2 &&
              !received.isCompleted) {
            received.complete();
          }
        }

        operation.addListener(onProgress);
        await received.future;
        operation.removeListener(onProgress);
      });
      await tester.binding.setSurfaceSize(const Size(360, 640));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: appLocalizationsDelegates,
          home: Scaffold(
            bottomNavigationBar: AppUpdateDownloadBar(
              info: server.info,
              operation: operation,
              downloaded: false,
              installing: false,
              onOpen: () {},
              onDismiss: () {},
            ),
          ),
        ),
      );
      final label = find.text('Downloading update');
      final indicator = find.byType(AppLinearProgressIndicator);
      final percent = find.text('50%');
      expect(
        tester.getCenter(label).dx,
        lessThan(tester.getCenter(indicator).dx),
      );
      expect(
        tester.getCenter(indicator).dx,
        lessThan(tester.getCenter(percent).dx),
      );
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox());
      server.finish();
      await tester.runAsync(() => operation.completed);
    },
  );

  testWidgets(
    'double install taps reserve permission flow before verification',
    (tester) async {
      late Future<void> download;
      await tester.runAsync(() async {
        download = AppUpdateService.instance.downloadUpdate(
          server.info,
          onProgress: (_) {},
        );
        await server.started.future;
      });
      await tester.pumpWidget(
        const MaterialApp(
          locale: Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: appLocalizationsDelegates,
          home: SettingsUpdatePage(currentVersion: '0.3.0'),
        ),
      );
      server.finish();
      await tester.runAsync(() => download);
      await tester.pump();
      await tester.pump();
      final installButton = tester.widget<FilledButton>(
        find.ancestor(
          of: find.text('Install update'),
          matching: find.byType(FilledButton),
        ),
      );
      // Invoke the still-rendered callback twice, before the next frame disables
      // the button. Windows then exposes the permission dialog boundary.
      installButton.onPressed!();
      installButton.onPressed!();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      final dialogs = find
          .byType(AlertDialog, skipOffstage: false)
          .evaluate()
          .length;
      await tester.tap(find.text('Cancel'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      final retryButton = tester.widget<FilledButton>(
        find.ancestor(
          of: find.text('Install update'),
          matching: find.byType(FilledButton),
        ),
      );
      retryButton.onPressed!();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      final retryDialogs = find.byType(AlertDialog).evaluate().length;
      await tester.pumpWidget(const SizedBox());
      await tester.pump();

      expect(dialogs, 1);
      expect(retryDialogs, 1);
      expect(tester.takeException(), isNull);
    },
  );
}
