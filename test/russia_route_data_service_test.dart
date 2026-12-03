import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'support/windows_storage_fixture.dart';
import 'package:meow_client/data/routing/russia_route_data_service.dart';

final _routeZipFixture = base64Decode(
  'UEsDBBQAAAAIAAAAHl2jVcmtCAAAABAAAAAnAAAAcnVsZS1zZXQtZ2Vvc2l0ZS9nZW9zaXRlLXJ1LWJsb2NrZWQuc3JzCw4KZmRAAgBQSwMEFAAAAAgAAAAeXctE2EQHAAAAEAAAADUAAABydWxlLXNldC1nZW9zaXRlL2dlb3NpdGUtcnUtYXZhaWxhYmxlLW9ubHktaW5zaWRlLnNycwsOCmZEBgBQSwMEFAAAAAgAAAAeXTJxmqQIAAAAEAAAACgAAABydWxlLXNldC1nZW9zaXRlL2dlb3NpdGUtY2F0ZWdvcnktcnUuc3JzCw4KZmRCAgBQSwMEFAAAAAgAAAAeXVpgi00IAAAAEAAAACMAAABydWxlLXNldC1nZW9pcC9nZW9pcC1ydS1ibG9ja2VkLnNycwsOCmZkRgIAUEsDBBQAAAAIAAAAHl2BHG+/CAAAABAAAAAlAAAAcnVsZS1zZXQtZ2VvaXAvZ2VvaXAtcnUtd2hpdGVsaXN0LnNycwsOCmZkQQIAUEsDBBQAAAAIAAAAHl3pDX5WCAAAABAAAAAbAAAAcnVsZS1zZXQtZ2VvaXAvZ2VvaXAtcnUuc3JzCw4KZmRFAgBQSwECFAAUAAAACAAAAB5do1XJrQgAAAAQAAAAJwAAAAAAAAAAAAAAgAEAAAAAcnVsZS1zZXQtZ2Vvc2l0ZS9nZW9zaXRlLXJ1LWJsb2NrZWQuc3JzUEsBAhQAFAAAAAgAAAAeXctE2EQHAAAAEAAAADUAAAAAAAAAAAAAAIABTQAAAHJ1bGUtc2V0LWdlb3NpdGUvZ2Vvc2l0ZS1ydS1hdmFpbGFibGUtb25seS1pbnNpZGUuc3JzUEsBAhQAFAAAAAgAAAAeXTJxmqQIAAAAEAAAACgAAAAAAAAAAAAAAIABpwAAAHJ1bGUtc2V0LWdlb3NpdGUvZ2Vvc2l0ZS1jYXRlZ29yeS1ydS5zcnNQSwECFAAUAAAACAAAAB5dWmCLTQgAAAAQAAAAIwAAAAAAAAAAAAAAgAH1AAAAcnVsZS1zZXQtZ2VvaXAvZ2VvaXAtcnUtYmxvY2tlZC5zcnNQSwECFAAUAAAACAAAAB5dgRxvvwgAAAAQAAAAJQAAAAAAAAAAAAAAgAE+AQAAcnVsZS1zZXQtZ2VvaXAvZ2VvaXAtcnUtd2hpdGVsaXN0LnNyc1BLAQIUABQAAAAIAAAAHl3pDX5WCAAAABAAAAAbAAAAAAAAAAAAAACAAYkBAABydWxlLXNldC1nZW9pcC9nZW9pcC1ydS5zcnNQSwUGAAAAAAYABgD7AQAAygEAAAAA',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('retains usable rule paths and repairs an incomplete bundle', () async {
    await _withIsolatedRouteStorage(() async {
      final service = RussiaRouteDataService.instance;
      final installed = await service.ensureBundledInstalled();
      await File(installed.geoipRuWhitelistPath!).delete();

      final partial = await service.loadStatus();
      expect(partial.available, isFalse);
      expect(partial.geoipRuWhitelistPath, isNull);
      expect(partial.geoipRuPath, installed.geoipRuPath);
      expect(partial.geositeRuBlockedPath, installed.geositeRuBlockedPath);
      expect(partial.geoipRuBlockedPath, installed.geoipRuBlockedPath);

      final repaired = await service.ensureBundledInstalled();
      expect(repaired.available, isTrue);
      expect(File(repaired.geoipRuWhitelistPath!).existsSync(), isTrue);
      expect(
        repaired.geoipRuWhitelistPath,
        isNot(installed.geoipRuWhitelistPath),
      );
    });
  });

  test('rate-limited release API falls back to the public release tag', () async {
    await _withIsolatedRouteStorage(() async {
      final service = RussiaRouteDataService.instance;
      final requests = <Uri>[];
      await HttpOverrides.runZoned(
        () async {
          final check = await service.checkForUpdate();
          expect(check.latestTag, '202611211010');
          expect(
            check.status.latestReleasePublishedAt,
            DateTime.utc(2026, 11, 21, 10, 10),
          );
          final updated = await service.ensureUpdated(
            force: true,
            bundles: {RussiaRouteBundle.runetFreedom},
          );
          expect(updated.releaseTag, check.latestTag);
          expect(
            updated.bundleStatus(RussiaRouteBundle.runetFreedom).updateFailed,
            isFalse,
          );
          expect(
            requests.map((uri) => uri.path),
            contains(
              '/runetfreedom/russia-v2ray-rules-dat/releases/download/202611211010/sing-box.zip',
            ),
          );
        },
        createHttpClient: (_) => _RouteFixtureHttpClient(
          {},
          requests: requests,
          runetArchiveBytes: _routeZipFixture,
          rateLimitReleaseApi: true,
        ),
      );
    });
  });

  test(
    'checks the release and updates all bundles as a single operation',
    () async {
      await _withIsolatedRouteStorage(() async {
        final service = RussiaRouteDataService.instance;
        final requests = <Uri>[];
        final bundled = await service.ensureBundledInstalled();
        await HttpOverrides.runZoned(
          () async {
            final check = await service.checkForUpdate();
            expect(check.updateAvailable, isTrue);
            expect(check.status.lastCompleteUpdateAt, isNull);
            expect(check.status.versionTag, bundled.versionTag);
            expect(check.status.latestReleaseTag, '202611211010');
            expect(
              check.status.latestReleasePublishedAt,
              DateTime.utc(2026, 11, 21, 10, 10),
            );
            expect(requests.map((uri) => uri.host), ['api.github.com']);

            final progress = <RussiaRouteUpdateProgress>[];
            void recordProgress() {
              if (service.progress.value case final next?) progress.add(next);
            }

            service.progress.addListener(recordProgress);
            final status = await service
                .ensureUpdated(force: true)
                .whenComplete(
                  () => service.progress.removeListener(recordProgress),
                );
            expect(status.releaseTag, check.latestTag);
            expect(status.lastCompleteUpdateAt, isNotNull);
            final categoryCounts = progress
                .where(
                  (event) =>
                      event.stage ==
                      RussiaRouteUpdateStage.downloadingCategories,
                )
                .map((event) => event.completedItems)
                .toList();
            expect(categoryCounts.first, 0);
            expect(categoryCounts.last, greaterThan(0));
            expect(categoryCounts, [...categoryCounts]..sort());
            expect(
              progress.where(
                (event) => event.stage == RussiaRouteUpdateStage.activating,
              ),
              hasLength(1),
            );
            for (final bundle in RussiaRouteBundle.values) {
              expect(
                status.bundleStatus(bundle).available,
                isTrue,
                reason: bundle.name,
              );
              expect(status.bundleStatus(bundle).updateFailed, isFalse);
            }
            expect(await service.listInstalledFiles(), hasLength(9));
            expect(
              requests.where((uri) => uri.host == 'fixture.invalid'),
              hasLength(1),
            );
          },
          createHttpClient: (_) => _RouteFixtureHttpClient(
            {'vk': 'direct.fixture'},
            requests: requests,
            runetArchiveBytes: _routeZipFixture,
          ),
        );

        final second = await HttpOverrides.runZoned(
          () => service.ensureUpdated(force: true),
          createHttpClient: (_) => _RouteFixtureHttpClient(
            {},
            requests: requests,
            runetArchiveBytes: _routeZipFixture,
            notModified: true,
          ),
        );
        expect(second.curatedDirectServicesPath, isNotNull);
        expect(second.lastCompleteUpdateAt, isNotNull);
        final stillLive = await service.ensureBundledInstalled();
        expect(stillLive.sourceKind, RussiaRouteDataService.sourceKindLive);
        expect(stillLive.geoipRuPath, second.geoipRuPath);
        expect(
          second.bundles.values.every((bundle) => !bundle.updateFailed),
          isTrue,
        );
        expect(
          requests.where((uri) => uri.host == 'fixture.invalid'),
          hasLength(1),
        );
        expect(
          (await service.loadStatus()).latestReleaseTag,
          second.releaseTag,
        );

        final updatedDirect = await HttpOverrides.runZoned(
          () => service.ensureUpdated(force: true),
          createHttpClient: (_) => _RouteFixtureHttpClient(
            {'vk': 'new-direct.fixture'},
            requests: requests,
            runetArchiveBytes: _routeZipFixture,
          ),
        );
        expect(updatedDirect.releaseTag, second.releaseTag);
        expect(
          updatedDirect.curatedDirectServicesPath,
          isNot(second.curatedDirectServicesPath),
        );
        expect(
          await _srsDomains(File(updatedDirect.curatedDirectServicesPath!)),
          contains('suffix:new-direct.fixture'),
        );
        expect(
          requests.where((uri) => uri.host == 'fixture.invalid'),
          hasLength(1),
        );
      });
    },
  );

  test(
    'generation cleanup preserves runtime pins and rollback, not newest two alone',
    () async {
      await _withIsolatedRouteStorage(() async {
        final old = await _updateFixture({'category-ai-!cn': 'old.fixture'});
        final obsolete = await _updateFixture({
          'category-ai-!cn': 'obsolete.fixture',
        }, force: true);
        final previous = await _updateFixture({
          'category-ai-!cn': 'previous.fixture',
        }, force: true);
        final current = await _updateFixture({
          'category-ai-!cn': 'current.fixture',
        }, force: true);
        final base = _manifestFile(current).parent;
        final unrelated = Directory(
          '${base.path}/domain-list-compiled-user-data',
        );
        await unrelated.create();
        await File('${unrelated.path}/keep').writeAsString('unrelated');
        final runtimePaths = [old.aiServicesPath!, old.socialServicesPath!];
        await RussiaRouteDataService.instance.cleanupSupersededDomainLists(
          protectedRuleSetPaths: runtimePaths,
        );
        expect(File(old.aiServicesPath!).existsSync(), isTrue);
        expect(File(previous.aiServicesPath!).existsSync(), isTrue);
        expect(File(current.aiServicesPath!).existsSync(), isTrue);
        expect(
          Directory(File(obsolete.aiServicesPath!).parent.path).existsSync(),
          isFalse,
        );
        expect(File('${unrelated.path}/keep').readAsStringSync(), 'unrelated');
      });
    },
  );

  test('cleanup fails closed for unreadable metadata', () async {
    await _withIsolatedRouteStorage(() async {
      final current = await _updateFixture({
        'category-ai-!cn': 'current.fixture',
      });
      final manifest = _manifestFile(current);
      final obsolete = Directory(
        '${manifest.parent.path}/domain-list-compiled-v1-100',
      );
      await obsolete.create();
      await File('${obsolete.path}/keep').writeAsString('intact');
      await manifest.writeAsString('{broken');
      await RussiaRouteDataService.instance.cleanupSupersededDomainLists(
        protectedRuleSetPaths: <String>[],
      );
      expect(File('${obsolete.path}/keep').readAsStringSync(), 'intact');
      expect(File(current.aiServicesPath!).existsSync(), isTrue);
    });
  });

  test('Russia route status only needs daily update after 24 hours', () {
    final now = DateTime.now().millisecondsSinceEpoch;
    final fresh = RussiaRouteDataStatus(
      available: true,
      sourceName: RussiaRouteDataService.sourceName,
      versionTag: RussiaRouteDataService.bundledTag,
      lastUpdateCheckAtMillis: now,
    );
    final stale = RussiaRouteDataStatus(
      available: true,
      sourceName: RussiaRouteDataService.sourceName,
      versionTag: RussiaRouteDataService.bundledTag,
      lastUpdateCheckAtMillis: DateTime.now()
          .subtract(const Duration(hours: 25))
          .millisecondsSinceEpoch,
    );

    expect(fresh.needsDailyUpdate, isFalse);
    expect(stale.needsDailyUpdate, isTrue);
  });

  test('cleanup never follows linked generation directories', () async {
    await _withIsolatedRouteStorage(() async {
      final current = await _updateFixture({
        'category-ai-!cn': 'current.fixture',
      });
      final base = _manifestFile(current).parent;
      final outside = Directory('${base.parent.path}/outside');
      await outside.create();
      final marker = File('${outside.path}/keep');
      await marker.writeAsString('external');
      final link = Link('${base.path}/domain-list-compiled-v1-100');
      try {
        await link.create(outside.path);
      } on FileSystemException catch (error) {
        markTestSkipped(
          'Directory links unavailable: ${error.osError?.errorCode}',
        );
        return;
      }
      await RussiaRouteDataService.instance.cleanupSupersededDomainLists(
        protectedRuleSetPaths: <String>[],
      );
      expect(await marker.readAsString(), 'external');
      expect(await link.exists(), isTrue);
    });
  });

  test('corrupt previous metadata does not prevent bundled recovery', () async {
    await _withIsolatedRouteStorage(() async {
      final current = await _updateFixture({
        'category-ai-!cn': 'current.fixture',
      });
      await _manifestFile(current).writeAsString('{broken');
      final recovered = await RussiaRouteDataService.instance
          .ensureBundledInstalled();
      expect(recovered.available, isTrue);
      expect(File(recovered.geositeRuBlockedPath!).existsSync(), isTrue);
    });
  });

  test(
    'a broken forced RunetFreedom archive preserves it and updates AI',
    () async {
      await _withIsolatedRouteStorage(() async {
        final service = RussiaRouteDataService.instance;
        final bundled = await service.ensureBundledInstalled();
        final requests = <Uri>[];
        final updated = await HttpOverrides.runZoned(
          () => service.ensureUpdated(
            force: true,
            bundles: {RussiaRouteBundle.runetFreedom, RussiaRouteBundle.ai},
          ),
          createHttpClient: (_) => _RouteFixtureHttpClient(
            {'category-ai-!cn': 'updated-ai.fixture'},
            requests: requests,
            runetArchive: 'invalid ZIP',
          ),
        );

        expect(updated.geositeRuBlockedPath, bundled.geositeRuBlockedPath);
        expect(
          updated.bundleStatus(RussiaRouteBundle.runetFreedom).updateFailed,
          isTrue,
        );
        expect(
          updated.bundleStatus(RussiaRouteBundle.ai).updateFailed,
          isFalse,
        );
        expect(
          updated.bundleStatus(RussiaRouteBundle.ai).lastUpdateCheckAt,
          isNotNull,
        );
        expect(await _srsDomains(File(updated.aiServicesPath!)), {
          'suffix:updated-ai.fixture',
        });
        expect(requests.map((uri) => uri.host), contains('fixture.invalid'));
        expect(
          requests
              .where((uri) => uri.host == 'raw.githubusercontent.com')
              .map((uri) => uri.pathSegments.last),
          ['category-ai-!cn'],
        );
        expect(updated.curatedDirectServicesPath, isNull);
        expect(updated.lastCompleteUpdateAt, isNull);
        expect(updated.socialServicesPath, isNull);
      });
    },
  );

  test(
    'AI and social updates remain usable independently of RunetFreedom',
    () async {
      await _withIsolatedRouteStorage(() async {
        final service = RussiaRouteDataService.instance;
        Future<RussiaRouteDataStatus> update(
          Map<String, String> categories, {
          Set<String> unavailableCategories = const {},
        }) => HttpOverrides.runZoned(
          () => service.ensureUpdated(
            force: true,
            bundles: {RussiaRouteBundle.ai, RussiaRouteBundle.social},
          ),
          createHttpClient: (_) => _RouteFixtureHttpClient(
            categories,
            unavailableCategories: unavailableCategories,
          ),
        );

        final initial = await update({'category-ai-!cn': 'working-ai.fixture'});
        final current = await update(
          {'discord': 'updated-social.fixture'},
          unavailableCategories: {'category-ai-!cn'},
        );
        final reloaded = await service.loadStatus();

        expect(reloaded.available, isFalse);
        expect(reloaded.bundleStatus(RussiaRouteBundle.ai).available, isTrue);
        expect(
          reloaded.bundleStatus(RussiaRouteBundle.ai).updateFailed,
          isTrue,
        );
        expect(reloaded.aiServicesPath, initial.aiServicesPath);
        expect(reloaded.socialServicesPath, current.socialServicesPath);
        expect(
          await _srsDomains(File(reloaded.socialServicesPath!)),
          contains('suffix:updated-social.fixture'),
        );

        final recovered = await HttpOverrides.runZoned(
          () => service.ensureUpdated(
            force: true,
            bundles: {RussiaRouteBundle.ai},
          ),
          createHttpClient: (_) => _RouteFixtureHttpClient({
            'category-ai-!cn': '# upstream comment\nworking-ai.fixture',
          }),
        );
        final ai = recovered.bundleStatus(RussiaRouteBundle.ai);
        expect(ai.updateFailed, isFalse);
        expect(
          ai.revision,
          initial.bundleStatus(RussiaRouteBundle.ai).revision,
        );
        expect(recovered.socialServicesPath, current.socialServicesPath);
      });
    },
  );

  group('domain-list rebuild policy', () {
    test('keeps installed files when downloaded content is unchanged', () {
      expect(
        shouldRebuildRussiaRouteDomainLists(
          currentDataAvailable: true,
          downloadedContentChanged: false,
          compiledFilesAvailable: true,
        ),
        isFalse,
      );
    });

    test('rebuilds when downloaded content changed', () {
      expect(
        shouldRebuildRussiaRouteDomainLists(
          currentDataAvailable: true,
          downloadedContentChanged: true,
          compiledFilesAvailable: true,
        ),
        isTrue,
      );
    });

    test('rebuilds when compiled output is missing', () {
      expect(
        shouldRebuildRussiaRouteDomainLists(
          currentDataAvailable: true,
          downloadedContentChanged: false,
          compiledFilesAvailable: false,
        ),
        isTrue,
      );
    });

    test('builds files for a fresh installation', () {
      expect(
        shouldRebuildRussiaRouteDomainLists(
          currentDataAvailable: false,
          downloadedContentChanged: false,
          compiledFilesAvailable: false,
        ),
        isTrue,
      );
    });
  });

  test(
    'social preset includes social networks beyond the original vendor list',
    () async {
      await _withIsolatedRouteStorage(() async {
        final status = await _updateFixture({
          'category-social-media-!cn': 'include:twitter\ninclude:bluesky',
          'twitter': 'x.fixture\ntwitter.fixture',
          'bluesky': 'bsky.fixture',
        });
        final domains = await _srsDomains(File(status.socialServicesPath!));
        expect(
          domains,
          containsAll({
            'suffix:x.fixture',
            'suffix:twitter.fixture',
            'suffix:bsky.fixture',
          }),
        );
      });
    },
  );

  test('AI rules preserve keyword entries without advertising rules', () async {
    await _withIsolatedRouteStorage(() async {
      final status = await _updateFixture({
        'category-ai-!cn': r'''
example.fixture
keyword:example-ai
keyword:advertising-ai @ads
''',
      });
      final rules = await _srsDomains(File(status.aiServicesPath!));
      expect(
        rules,
        containsAll({'suffix:example.fixture', 'keyword:example-ai'}),
      );
      expect(rules, isNot(contains('keyword:advertising-ai')));
    });
  });

  test(
    'generated keyword rules match with local sing-box executable',
    () async {
      await _withIsolatedRouteStorage(() async {
        final status = await _updateFixture({
          'category-ai-!cn': 'keyword:assistant-fixture',
        });
        Future<ProcessResult> match(String domain) =>
            Process.run('etonify-core/sing-box.exe', [
              'rule-set',
              'match',
              '--format',
              'binary',
              status.aiServicesPath!,
              domain,
            ]);
        final keywordMatch = await match('api.assistant-fixture.example');
        final unrelated = await match('unrelated.example');
        expect(
          keywordMatch.exitCode,
          0,
          reason: '${keywordMatch.stdout} ${keywordMatch.stderr}',
        );
        expect(
          '${keywordMatch.stdout}${keywordMatch.stderr}',
          contains('match rules.'),
        );
        expect(
          unrelated.exitCode,
          0,
          reason: '${unrelated.stdout} ${unrelated.stderr}',
        );
        expect(
          '${unrelated.stdout}${unrelated.stderr}',
          isNot(contains('match rules.')),
        );
      });
    },
    skip:
        !Platform.isWindows || !File('etonify-core/sing-box.exe').existsSync(),
  );

  test(
    'old cached lists migrate offline and gain social categories on update',
    () async {
      await _withIsolatedRouteStorage(() async {
        final installed = await _updateFixture({
          'category-ai-!cn': 'keyword:assistant-fixture',
          'discord': 'discord.fixture',
        });
        final manifest = _manifestFile(installed);
        final metadata =
            jsonDecode(await manifest.readAsString()) as Map<String, dynamic>;
        metadata['domainListCommunityCompilerVersion'] = 1;
        await manifest.writeAsString(jsonEncode(metadata));
        final newCategory = File(
          '${manifest.parent.path}/domain-list-community/${Uri.encodeComponent('category-social-media-!cn')}.txt',
        );
        await newCategory.delete();

        final migrated = await HttpOverrides.runZoned(
          () => RussiaRouteDataService.instance.loadStatus(),
          createHttpClient: (_) =>
              throw StateError('Migration must stay offline'),
        );
        expect(
          await _srsDomains(File(migrated.aiServicesPath!)),
          contains('keyword:assistant-fixture'),
        );
        expect(
          await _srsDomains(File(migrated.socialServicesPath!)),
          contains('suffix:discord.fixture'),
        );
        expect(migrated.domainListCommunityCompilerVersion, greaterThan(1));

        final updated = await _updateFixture({
          'category-ai-!cn': 'keyword:assistant-fixture',
          'category-social-media-!cn': 'include:twitter',
          'twitter': 'x.fixture',
          'discord': 'discord.fixture',
        }, force: true);
        expect(
          await _srsDomains(File(updated.socialServicesPath!)),
          containsAll({'suffix:discord.fixture', 'suffix:x.fixture'}),
        );
      });
    },
  );

  test(
    'compiler preserves attributes and selective nested includes in SRS',
    () async {
      await _withIsolatedRouteStorage(() async {
        final status = await _updateFixture({
          'category-ai-!cn': '''
coze.fixture @!cn
domain:trae.fixture @!cn @extra
full:api.dola.fixture @!cn
ads.fixture @ads
ads2.fixture @ads @!cn
include:filtered @!cn @-ads
include:filtered @other
include:nested @!cn
''',
          'filtered': '''
selected.fixture @!cn
excluded.fixture
excluded-ad.fixture @!cn @ads
other.fixture @other
''',
          'nested': 'include:leaf @other\ninclude:category-ai-!cn',
          'leaf': 'nested.fixture @other @!cn\nnot-nested.fixture @!cn',
        });
        expect(await _srsDomains(File(status.aiServicesPath!)), {
          'suffix:coze.fixture',
          'suffix:trae.fixture',
          'exact:api.dola.fixture',
          'suffix:selected.fixture',
          'suffix:other.fixture',
          'suffix:nested.fixture',
        });
      });
    },
  );

  test(
    'status migrates cached sources once without network or a daily update',
    () async {
      await _withIsolatedRouteStorage(() async {
        final installed = await _updateFixture({
          'category-ai-!cn': 'legacy.fixture',
        });
        final manifest = _manifestFile(installed);
        final metadata =
            jsonDecode(await manifest.readAsString()) as Map<String, dynamic>;
        metadata.remove('domainListCommunityCompilerVersion');
        metadata['lastUpdateCheckAtMillis'] =
            DateTime.now().millisecondsSinceEpoch;
        await manifest.writeAsString(jsonEncode(metadata));
        final source = File(
          '${manifest.parent.path}/domain-list-community/category-ai-!cn.txt',
        );
        await source.writeAsString('coze.fixture @!cn');
        final legacyBytes = await File(installed.aiServicesPath!).readAsBytes();
        final service = RussiaRouteDataService.instance;
        final migrated = await HttpOverrides.runZoned(
          () => service.loadStatus(),
          createHttpClient: (_) =>
              throw StateError('Migration must stay offline'),
        );
        expect(await _srsDomains(File(migrated.aiServicesPath!)), {
          'suffix:coze.fixture',
        });
        expect(migrated.needsDailyUpdate, isFalse);
        expect(
          await File(installed.aiServicesPath!).readAsBytes(),
          legacyBytes,
        );

        final migratedFile = File(migrated.aiServicesPath!);
        final sentinel = DateTime(2020);
        await migratedFile.setLastModified(sentinel);
        final reloaded = await service.loadStatus();
        expect(reloaded.aiServicesPath, migrated.aiServicesPath);
        expect(await migratedFile.lastModified(), sentinel);
      });
    },
  );

  test(
    'failed cached migration preserves installed data and retries after repair',
    () async {
      await _withIsolatedRouteStorage(() async {
        final installed = await _updateFixture({
          'category-ai-!cn': 'working.fixture',
        });
        final manifest = _manifestFile(installed);
        final metadata =
            jsonDecode(await manifest.readAsString()) as Map<String, dynamic>;
        metadata.remove('domainListCommunityCompilerVersion');
        await manifest.writeAsString(jsonEncode(metadata));
        final before = await manifest.readAsString();
        final source = File(
          '${manifest.parent.path}/domain-list-community/category-ai-!cn.txt',
        );
        await source.writeAsString('include:missing-fixture');

        final failed = await RussiaRouteDataService.instance.loadStatus();
        expect(failed.available, isTrue);
        expect(await _srsDomains(File(failed.aiServicesPath!)), {
          'suffix:working.fixture',
        });
        expect(await manifest.readAsString(), before);

        await source.writeAsString('repaired.fixture @!cn');
        final repaired = await RussiaRouteDataService.instance.loadStatus();
        expect(await _srsDomains(File(repaired.aiServicesPath!)), {
          'suffix:repaired.fixture',
        });
      });
    },
  );

  test(
    '304 update recompiles an old compiler version and then reuses SRS',
    () async {
      await _withIsolatedRouteStorage(() async {
        final installed = await _updateFixture({
          'category-ai-!cn': 'old.fixture',
        });
        final manifest = _manifestFile(installed);
        final metadata =
            jsonDecode(await manifest.readAsString()) as Map<String, dynamic>;
        metadata.remove('domainListCommunityCompilerVersion');
        await manifest.writeAsString(jsonEncode(metadata));
        await File(
          '${manifest.parent.path}/domain-list-community/category-ai-!cn.txt',
        ).writeAsString('updated.fixture @!cn');
        Future<RussiaRouteDataStatus> updateNotModified() =>
            HttpOverrides.runZoned(
              () => RussiaRouteDataService.instance.ensureUpdated(),
              createHttpClient: (_) =>
                  _RouteFixtureHttpClient({}, notModified: true),
            );

        final updated = await updateNotModified();
        expect(await _srsDomains(File(updated.aiServicesPath!)), {
          'suffix:updated.fixture',
        });
        expect(updated.aiServicesPath, isNot(installed.aiServicesPath));
        final file = File(updated.aiServicesPath!);
        final sentinel = DateTime(2020);
        await file.setLastModified(sentinel);
        final unchanged = await updateNotModified();
        expect(unchanged.aiServicesPath, updated.aiServicesPath);
        expect(await file.lastModified(), sentinel);
      });
    },
  );

  test(
    'fresh data still migrates through ensureUpdated without network',
    () async {
      await _withIsolatedRouteStorage(() async {
        final installed = await _updateFixture({
          'category-ai-!cn': 'old.fixture',
        });
        final manifest = _manifestFile(installed);
        final metadata =
            jsonDecode(await manifest.readAsString()) as Map<String, dynamic>;
        metadata.remove('domainListCommunityCompilerVersion');
        metadata['lastUpdateCheckAtMillis'] =
            DateTime.now().millisecondsSinceEpoch;
        await manifest.writeAsString(jsonEncode(metadata));
        await File(
          '${manifest.parent.path}/domain-list-community/category-ai-!cn.txt',
        ).writeAsString('fresh.fixture @!cn');
        final updated = await HttpOverrides.runZoned(
          () => RussiaRouteDataService.instance.ensureUpdated(),
          createHttpClient: (_) =>
              throw StateError('Fresh cached migration must stay offline'),
        );
        expect(await _srsDomains(File(updated.aiServicesPath!)), {
          'suffix:fresh.fixture',
        });
      });
    },
  );

  test('domain-list normalization keeps domains and rejects invalid rules', () {
    expect(normalizeRussiaRouteDomainForTest('..Example.COM..'), 'example.com');
    expect(
      normalizeRussiaRouteDomainForTest('cdn_service-1.example'),
      'cdn_service-1.example',
    );
    expect(normalizeRussiaRouteDomainForTest('example..com'), isNull);
    expect(normalizeRussiaRouteDomainForTest('regexp:^example'), isNull);
  });

  test('release archive is extracted in a background isolate', () async {
    final archive = _routeZipFixture;

    final extracted = await extractRussiaRouteArchiveForTest(archive);

    expect(extracted.keys, {
      'geositeRuBlocked',
      'geositeRuAvailableOnlyInside',
      'geositeCategoryRu',
      'geoipRuBlocked',
      'geoipRuWhitelist',
      'geoipRu',
    });
    for (final bytes in extracted.values) {
      expect(bytes.sublist(0, 3), [0x53, 0x52, 0x53]);
    }
  });

  group('route data version timestamp', () {
    test('parses release tags with and without bundled prefix', () {
      expect(
        parseRussiaRouteVersionTimestamp('202608261635'),
        DateTime(2026, 8, 26, 16, 35),
      );
      expect(
        parseRussiaRouteVersionTimestamp('bundled-202608291020'),
        DateTime(2026, 8, 29, 10, 20),
      );
    });

    test('rejects missing and invalid timestamps', () {
      expect(parseRussiaRouteVersionTimestamp('latest'), isNull);
      expect(parseRussiaRouteVersionTimestamp('202613401280'), isNull);
    });
  });

  test(
    'bundled smart routing installs offline and remains due for refresh',
    () async {
      await _withIsolatedRouteStorage(() async {
        final status = await RussiaRouteDataService.instance
            .ensureBundledInstalled();

        expect(status.available, isTrue);
        expect(status.sourceKind, RussiaRouteDataService.sourceKindBundled);
        expect(status.versionTag, RussiaRouteDataService.bundledTag);
        expect(
          status.verifiedAt,
          parseRussiaRouteVersionTimestamp(RussiaRouteDataService.bundledTag),
        );
        expect(status.needsDailyUpdate, isTrue);
        expect(status.verifiedFiles, hasLength(6));
        expect(status.curatedDirectServicesPath, isNull);
        expect(status.aiServicesPath, isNull);
        expect(File(status.geositeRuBlockedPath!).existsSync(), isTrue);
        expect(File(status.geoipRuPath!).existsSync(), isTrue);
      });
    },
  );

  test('bundled installation publishes and clears shared activity', () async {
    await _withIsolatedRouteStorage(() async {
      final service = RussiaRouteDataService.instance;
      final install = service.ensureBundledInstalled();

      expect(service.isUpdating, isTrue);
      await Future<void>.delayed(Duration.zero);
      expect(service.progress.value, isNotNull);

      await install;

      expect(service.isUpdating, isFalse);
      expect(service.progress.value, isNull);
    });
  });

  test('an app upgrade replaces an old bundled generation offline', () async {
    await _withIsolatedRouteStorage(() async {
      final service = RussiaRouteDataService.instance;
      final old = await service.ensureBundledInstalled();
      final generation = File(old.geoipRuPath!).parent.parent;
      final manifest = _manifestFile(old);
      final metadata = jsonDecode(await manifest.readAsString()) as Map;
      for (final section in ['rule-set-geoip', 'rule-set-geosite']) {
        final legacy = await Directory(
          '${manifest.parent.path}/$section',
        ).create();
        await for (final entry in Directory(
          '${generation.path}/$section',
        ).list()) {
          if (entry is File) {
            await entry.copy('${legacy.path}/${entry.uri.pathSegments.last}');
          }
        }
      }
      (metadata['bundles']['runetFreedom'] as Map).remove('directory');
      metadata['versionTag'] = 'bundled-202608291020';
      await manifest.writeAsString(jsonEncode(metadata));

      final stale = await service.loadStatus();
      final oldFile = File(
        '${manifest.parent.path}/rule-set-geoip/geoip-ru.srs',
      );
      expect(stale.available, isTrue);
      expect(stale.geoipRuPath, oldFile.path);
      expect(stale.needsBundledInstall, isTrue);
      final refreshed = await HttpOverrides.runZoned(
        service.ensureBundledInstalled,
        createHttpClient: (_) => throw StateError('Expected offline install'),
      );
      expect(refreshed.versionTag, RussiaRouteDataService.bundledTag);
      expect(refreshed.geoipRuPath, isNot(oldFile.path));
      expect(oldFile.existsSync(), isTrue);
      expect(refreshed.needsBundledInstall, isFalse);
      expect(
        (await service.ensureBundledInstalled()).geoipRuPath,
        refreshed.geoipRuPath,
      );
    });
  });

  test(
    'matching bundled archive is checked without downloading again',
    () async {
      await _withIsolatedRouteStorage(() async {
        final service = RussiaRouteDataService.instance;
        final requests = <Uri>[];
        final bundled = await service.ensureBundledInstalled();
        expect(bundled.packageSha256, isNotNull);
        await HttpOverrides.runZoned(
          () async {
            expect((await service.checkForUpdate()).updateAvailable, isFalse);
            final status = await service.ensureUpdated(
              force: true,
              bundles: const {RussiaRouteBundle.runetFreedom},
            );
            expect(status.geoipRuPath, bundled.geoipRuPath);
            expect(requests.map((uri) => uri.host), [
              'api.github.com',
              'api.github.com',
            ]);
          },
          createHttpClient: (_) => _RouteFixtureHttpClient(
            {},
            requests: requests,
            runetArchiveBytes: _routeZipFixture,
            runetTag: bundled.versionTag.substring('bundled-'.length),
            runetSha256: bundled.packageSha256,
          ),
        );
      });
    },
  );

  test('corrupt bundled SRS is rejected on the next status load', () async {
    await _withIsolatedRouteStorage(() async {
      final installed = await RussiaRouteDataService.instance
          .ensureBundledInstalled();
      await File(installed.geoipRuPath!).writeAsBytes([1, 2, 3, 4, 5]);

      final reloaded = await RussiaRouteDataService.instance.loadStatus();

      expect(reloaded.available, isFalse);
    });
  });

  test('smart routing progress is bounded for bytes and items', () {
    expect(
      const RussiaRouteUpdateProgress(
        stage: RussiaRouteUpdateStage.downloadingPackage,
        completedBytes: 25,
        totalBytes: 100,
      ).fraction,
      0.25,
    );
    expect(
      const RussiaRouteUpdateProgress(
        stage: RussiaRouteUpdateStage.downloadingCategories,
        completedItems: 12,
        totalItems: 4,
      ).fraction,
      1,
    );
    expect(
      const RussiaRouteUpdateProgress(
        stage: RussiaRouteUpdateStage.verifyingPackage,
      ).fraction,
      isNull,
    );
    expect(
      const RussiaRouteUpdateProgress(
        stage: RussiaRouteUpdateStage.downloadingCategories,
        completedItems: 12,
      ).fraction,
      isNull,
    );
  });

  test('smart routing progress tracks isRetryingWithoutVpn and copyWith', () {
    const initial = RussiaRouteUpdateProgress(
      stage: RussiaRouteUpdateStage.downloadingPackage,
      completedBytes: 10,
      totalBytes: 50,
    );
    expect(initial.isRetryingWithoutVpn, isFalse);

    final retrying = initial.copyWith(isRetryingWithoutVpn: true);
    expect(retrying.isRetryingWithoutVpn, isTrue);
    expect(retrying.stage, RussiaRouteUpdateStage.downloadingPackage);
    expect(retrying.completedBytes, 10);
    expect(retrying.totalBytes, 50);

    final extracting = retrying.copyWith(
      stage: RussiaRouteUpdateStage.extractingPackage,
      isRetryingWithoutVpn: false,
    );
    expect(extracting.stage, RussiaRouteUpdateStage.extractingPackage);
    expect(extracting.isRetryingWithoutVpn, isFalse);
  });
}

File _manifestFile(RussiaRouteDataStatus status) => File(
  '${File(status.geositeRuBlockedPath!).parent.parent.parent.path}/manifest.json',
);

Future<RussiaRouteDataStatus> _updateFixture(
  Map<String, String> categories, {
  bool force = false,
}) async {
  await RussiaRouteDataService.instance.ensureBundledInstalled();
  return HttpOverrides.runZoned(
    () => RussiaRouteDataService.instance.ensureUpdated(force: force),
    createHttpClient: (_) => _RouteFixtureHttpClient(categories),
  );
}

class _RouteFixtureHttpClient implements HttpClient {
  _RouteFixtureHttpClient(
    this.categories, {
    this.notModified = false,
    this.requests,
    this.unavailableCategories = const {},
    this.runetArchive,
    this.runetArchiveBytes,
    this.runetTag = '202611211010',
    this.runetSha256,
    this.rateLimitReleaseApi = false,
  });
  final Map<String, String> categories;
  final bool notModified;
  final List<Uri>? requests;
  final Set<String> unavailableCategories;
  final String? runetArchive;
  final List<int>? runetArchiveBytes;
  final String runetTag;
  final String? runetSha256;
  final bool rateLimitReleaseApi;

  @override
  Future<HttpClientRequest> getUrl(Uri url) async {
    requests?.add(url);
    final archive =
        runetArchiveBytes ??
        (runetArchive == null ? null : utf8.encode(runetArchive!));
    if (url.host == 'api.github.com') {
      if (rateLimitReleaseApi) {
        return _RouteFixtureRequest('', HttpStatus.forbidden);
      }
      return archive == null
          ? _RouteFixtureRequest('', HttpStatus.notFound)
          : _RouteFixtureRequest(
              jsonEncode({
                'tag_name': runetTag,
                'published_at': '2026-11-21T10:10:00Z',
                'assets': [
                  {
                    'name': 'sing-box.zip',
                    'browser_download_url':
                        'https://fixture.invalid/sing-box.zip',
                    'size': archive.length,
                    if (runetSha256 != null) 'digest': 'sha256:$runetSha256',
                  },
                ],
              }),
              HttpStatus.ok,
            );
    }
    if (url.host == 'github.com' && rateLimitReleaseApi) {
      const releasePath = '/runetfreedom/russia-v2ray-rules-dat/releases';
      if (url.path == '$releasePath/latest') {
        return _RouteFixtureRequest(
          '',
          HttpStatus.found,
          location: '$releasePath/tag/$runetTag',
        );
      }
      if (url.path == '$releasePath/tag/$runetTag') {
        return _RouteFixtureRequest('', HttpStatus.ok);
      }
      if (url.path == '$releasePath/download/$runetTag/sing-box.zip') {
        return _RouteFixtureRequest('', HttpStatus.ok, bytes: archive);
      }
    }
    if (url.host == 'fixture.invalid' && archive != null) {
      return _RouteFixtureRequest('', HttpStatus.ok, bytes: archive);
    }
    if (url.host != 'raw.githubusercontent.com' ||
        !url.path.startsWith('/v2fly/domain-list-community/master/data/')) {
      throw StateError('Unexpected fixture request: $url');
    }
    if (unavailableCategories.contains(url.pathSegments.last)) {
      return _RouteFixtureRequest('', HttpStatus.notFound);
    }
    return _RouteFixtureRequest(
      categories[url.pathSegments.last] ?? 'base.fixture',
      notModified ? HttpStatus.notModified : HttpStatus.ok,
    );
  }

  @override
  void close({bool force = false}) {}
  @override
  set connectionTimeout(Duration? value) {}
  @override
  set idleTimeout(Duration value) {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _RouteFixtureRequest implements HttpClientRequest {
  _RouteFixtureRequest(this.content, this.status, {this.bytes, this.location});
  final String content;
  final int status;
  final List<int>? bytes;
  final String? location;
  @override
  final _RouteFixtureHeaders headers = _RouteFixtureHeaders();
  @override
  set followRedirects(bool value) {}
  @override
  Future<HttpClientResponse> close() async {
    if (status == HttpStatus.notModified &&
        headers.values['If-None-Match'] != '"fixture"') {
      throw StateError('304 fixture requires a conditional request');
    }
    return _RouteFixtureResponse(
      status == HttpStatus.notModified ? [] : bytes ?? utf8.encode(content),
      status,
      location,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _RouteFixtureResponse extends Stream<List<int>>
    implements HttpClientResponse {
  _RouteFixtureResponse(this.bytes, this.statusCode, String? location) {
    if (location != null) headers.set(HttpHeaders.locationHeader, location);
  }
  final List<int> bytes;
  @override
  final int statusCode;
  @override
  int get contentLength => bytes.length;
  @override
  final HttpHeaders headers = _RouteFixtureHeaders();
  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int>)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => Stream.value(bytes).listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _RouteFixtureHeaders implements HttpHeaders {
  final values = <String, Object>{};
  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {
    values[name] = value;
  }

  @override
  String? value(String name) => values[name]?.toString();

  @override
  void forEach(void Function(String, List<String>) action) =>
      action('etag', ['"fixture"']);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<Set<String>> _srsDomains(File file) async {
  final bytes = await file.readAsBytes();
  expect(bytes.take(4), [0x53, 0x52, 0x53, 2]);
  final body = Uint8List.fromList(ZLibDecoder().convert(bytes.sublist(4)));
  var offset = 0;
  int readVarint() {
    var result = 0;
    var shift = 0;
    while (true) {
      final value = body[offset++];
      result |= (value & 0x7f) << shift;
      if (value < 128) return result;
      shift += 7;
    }
  }

  final rules = readVarint();
  if (rules == 0) return {};
  expect(rules, 1);
  expect(body[offset++], 0);
  final result = <String>{};
  var item = body[offset++];
  if (item == 2) {
    expect(body[offset++], 0);
    List<int> readBitmap() {
      final length = readVarint();
      final view = ByteData.sublistView(body);
      return List.generate(length, (_) {
        final word = view.getUint64(offset);
        offset += 8;
        return word;
      });
    }

    final leaves = readBitmap();
    final bitmap = readBitmap();
    final labelCount = readVarint();
    final labels = body.sublist(offset, offset + labelCount);
    bool bit(List<int> words, int index) =>
        (words[index >> 6] & (1 << (index & 63))) != 0;
    final queue = <String>[''];
    var label = 0;
    var bitmapIndex = 0;
    for (var node = 0; node < queue.length; node++) {
      final key = queue[node];
      if (bit(leaves, node)) {
        final domain = String.fromCharCodes(key.codeUnits.reversed);
        result.add(
          domain.startsWith('\n')
              ? 'suffix:${domain.substring(1)}'
              : 'exact:$domain',
        );
      }
      while (!bit(bitmap, bitmapIndex++)) {
        queue.add('$key${String.fromCharCode(labels[label++])}');
      }
    }
    offset += labelCount;
    item = body[offset++];
  }
  if (item == 3) {
    final count = readVarint();
    for (var index = 0; index < count; index++) {
      final length = readVarint();
      result.add(
        'keyword:${utf8.decode(body.sublist(offset, offset + length))}',
      );
      offset += length;
    }
    item = body[offset++];
  }
  expect(item, 0xff);
  expect(body[offset++], 0);
  return result;
}

Future<T> _withIsolatedRouteStorage<T>(Future<T> Function() action) async {
  final root = await Directory.systemTemp.createTemp('etonify-route-test-');
  await bootstrapWindowsStorageFixture(root);
  try {
    return await IOOverrides.runZoned(
      action,
      getSystemTempDirectory: () => root,
    );
  } finally {
    if (root.existsSync()) {
      await root.delete(recursive: true);
    }
  }
}
