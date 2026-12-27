import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'support/windows_storage_fixture.dart';
import 'package:hive_ce/hive.dart';
import 'package:meow_client/app/subscription_coordinator.dart';
import 'package:meow_client/app/subscription_runtime_controller.dart';
import 'package:meow_client/data/backup/etonify_backup_service.dart';
import 'package:meow_client/core/proxy_selection_catalog.dart';
import 'package:meow_client/data/local/secure_hive_storage.dart';
import 'package:meow_client/data/subscription/subscription_parser.dart';
import 'package:meow_client/data/subscription/subscription_failure.dart';
import 'package:meow_client/data/subscription/subscription_store.dart';
import 'package:meow_client/logging/app_log_store.dart';
import 'package:meow_client/models/subscription.dart';
import 'package:meow_client/models/xray_provider_profile.dart';

void main() {
  late Directory tempDir;
  HttpOverrides? previousHttpOverrides;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    previousHttpOverrides = HttpOverrides.current;
    HttpOverrides.global = _PassthroughHttpOverrides();
    tempDir = await Directory.systemTemp.createTemp('meow-client-hive-');
    await bootstrapWindowsStorageFixture(tempDir);
    Hive.init(tempDir.path);
    await SubscriptionStore.init();
  });

  setUp(() async {
    await SubscriptionStore.clear();
  });

  tearDownAll(() async {
    await SubscriptionStore.clear();
    await Hive.close();
    HttpOverrides.global = previousHttpOverrides;
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('restores a FinalMask link from a previous parser version', () async {
    const uuid = '00000000-0000-4000-8000-000000000001';
    final raw = base64.encode(
      utf8.encode(
        'vless://$uuid@one.example:443#First\n'
        'vless://$uuid@two.example:443?fragment=2,0,tlshello#Second',
      ),
    );
    final old = Subscription(
      id: 'legacy-finalmask-link',
      name: 'Stored subscription',
      url: 'https://subscription.example/list',
      rawContent: raw,
      providerProfileParserVersion: 3,
      selectedProxyTag: 'original',
      outbounds: [
        Outbound(
          tag: 'original',
          name: 'First',
          config: {
            'type': 'vless',
            'server': 'one.example',
            'server_port': 443,
            'uuid': uuid,
          },
        ),
      ],
    );
    await SubscriptionStore.save(old);
    await SubscriptionStore.ensureProviderProfileMigration(old.id);
    final migrated = (await SubscriptionStore.get(old.id))!;
    expect(migrated.providerProfileParserVersion, 9);
    expect(migrated.outbounds.map((node) => node.name), ['First', 'Second']);
    expect(migrated.outbounds.last.config['xray_fragment'], isNotNull);
    expect(
      migrated.outbounds
          .singleWhere((node) => node.tag == migrated.selectedProxyTag)
          .name,
      'First',
    );
  });

  test('migrates a cached loopback profile with no FinalMask fields', () async {
    final raw = jsonEncode({
      'outbounds': [
        for (final tag in ['main', 'reserve'])
          {
            'tag': tag,
            'protocol': 'vless',
            'settings': {
              'address': '$tag.example',
              'port': 443,
              'id': '00000000-0000-4000-8000-000000000001',
            },
          },
        {
          'tag': 'retry',
          'protocol': 'loopback',
          'settings': {'inboundTag': 'retry-scope'},
        },
      ],
      'routing': {
        'rules': [
          {
            'inboundTag': ['retry-scope'],
            'balancerTag': 'reserve-pool',
          },
          {'network': 'tcp,udp', 'balancerTag': 'main-pool'},
        ],
        'balancers': [
          {
            'tag': 'main-pool',
            'selector': ['main'],
            'fallbackTag': 'retry',
          },
          {
            'tag': 'reserve-pool',
            'selector': ['reserve'],
          },
        ],
      },
    });
    final payload = SubscriptionStore.buildSubscriptionPayloadForTest(
      SubscriptionParser.parse(raw),
    );
    final stored = Subscription(
      id: 'legacy-loopback',
      name: 'Stored subscription',
      url: 'https://subscription.example/list',
      rawContent: raw,
      providerProfileParserVersion: 5,
      outbounds: payload.outbounds.map(Outbound.fromMap).toList(),
    );
    await SubscriptionStore.save(stored);
    await SubscriptionStore.ensureProviderProfileMigration(stored.id);
    final migrated = (await SubscriptionStore.get(stored.id))!;
    expect(migrated.providerProfileParserVersion, 9);
    final main = migrated.groups.singleWhere((g) => g.tag == 'group-main-pool');
    expect(main.fallbackOutboundTags, ['group-reserve-pool']);
  });

  test(
    'upgrades a stored Xray balancer and preserves its selection and pin',
    () async {
      const oldBalancer = SubscriptionGroup(
        tag: 'group-lb-tier3',
        name: 'Provider · lb_tier3',
        type: 'leastping',
        outboundTags: ['proxy-one', 'proxy-two'],
      );
      final raw = jsonEncode({
        'remarks': 'Provider',
        'routing': {
          'rules': [
            {'balancerTag': 'lb_tier3'},
          ],
          'balancers': [
            {
              'tag': 'lb_tier3',
              'selector': ['proxy-'],
              'strategy': {'type': 'leastPing'},
            },
          ],
        },
        'outbounds': [
          for (final id in ['one', 'two'])
            {
              'tag': 'proxy-$id',
              'protocol': 'vless',
              'settings': {
                'vnext': [
                  {
                    'address': '$id.example',
                    'port': 443,
                    'users': [
                      {'id': 'test-user-$id', 'encryption': 'none'},
                    ],
                  },
                ],
              },
            },
        ],
      });
      final old = Subscription(
        id: 'provider-migration',
        name: 'Stored profile',
        url: 'https://example.test/profile',
        rawContent: raw,
        selectedProxyTag: oldBalancer.tag,
        groups: [oldBalancer],
        outbounds: [
          for (final id in ['one', 'two'])
            Outbound(
              tag: 'proxy-$id',
              name: 'proxy-$id',
              config: {
                'type': 'vless',
                'server': '$id.example',
                'server_port': 443,
                'uuid': 'test-user-$id',
              },
            ),
        ],
      );
      await SubscriptionStore.save(old);
      expect(
        await SubscriptionStore.setProxyPinned(
          old.id,
          oldBalancer.tag,
          expectedIdentity: SubscriptionStore.proxyPinIdentity(
            old,
            oldBalancer.tag,
          )!,
          pinned: true,
        ),
        isTrue,
      );
      await SubscriptionStore.ensureProviderProfileMigration(old.id);
      final migrated = (await SubscriptionStore.get(old.id))!;
      final profile = migrated.groups.singleWhere(
        (group) => group.config[xrayProfileKey] == true,
      );
      expect(profile.name, 'Provider');
      expect(profile.outboundTags, oldBalancer.outboundTags);
      expect(profile.config[xrayProfileSelectionAliasesKey], [oldBalancer.tag]);
      expect(migrated.selectedProxyTag, profile.tag);
      expect(migrated.proxyPins, contains(profile.tag));
      expect(migrated.showGroupMembers, isFalse);
      expect(migrated.providerProfileParserVersion, 9);
      expect(
        (await SubscriptionStore.get(old.id))!.payloadRevision,
        migrated.payloadRevision,
      );
    },
  );

  test(
    'offline Xray migration keeps a manual selection when its tag is reused',
    () async {
      final old = Subscription(
        id: 'legacy-manual-selection',
        name: 'Legacy subscription',
        url: 'https://subscription.example/list',
        selectedProxyTag: 'first',
        rawContent: jsonEncode([
          for (final (name, server) in [
            ('first', 'new.example'),
            ('renamed', 'selected.example'),
          ])
            {
              'remarks': name,
              'outbounds': [
                {
                  'protocol': 'vless',
                  'tag': 'proxy',
                  'settings': {
                    'address': server,
                    'port': 443,
                    'id': '00000000-0000-4000-8000-000000000001',
                  },
                },
              ],
            },
        ]),
        outbounds: const [
          Outbound(
            tag: 'first',
            name: 'Legacy selection',
            config: {
              'type': 'vless',
              'server': 'selected.example',
              'server_port': 443,
              'uuid': '00000000-0000-4000-8000-000000000001',
            },
          ),
        ],
      );
      final pin = SubscriptionStore.proxyPinIdentity(
        old,
        old.selectedProxyTag,
      )!;
      await SubscriptionStore.save(
        old.copyWith(proxyPins: {old.selectedProxyTag: pin}),
      );

      final coordinator = SubscriptionCoordinator(
        runtime: SubscriptionRuntimeController(),
      );
      final hydrated = await coordinator.hydrateActiveSubscription(
        metadata: SubscriptionStore.getMetadata(old.id)!,
        selectedProxyTag: old.selectedProxyTag,
        preferSelectedProxyTag: true,
        preserveRuntimeState: false,
        runtimeSnapshot: const SubscriptionRuntimeSnapshot(),
      );
      expect(hydrated.normalized.selectedProxyTag, 'renamed');
      expect(hydrated.subscription.selectedProxyTag, 'renamed');
      expect(hydrated.subscription.proxyPins, {'renamed': pin});
      expect(hydrated.subscription.outbounds.first.tag, 'first');
      expect(hydrated.subscription.outbounds.last.server, 'selected.example');
    },
  );

  for (final version in [7, 8]) {
    test(
      'repairs a version $version profile offline without resetting manual selection',
      () async {
        final fixture = _xraySelectionFixture(['wifi']);
        final selected = fixture.outbounds.single.tag;
        final old = fixture.copyWith(
          selectedProxyTag: selected,
          providerProfileParserVersion: version,
          groups: [
            for (final group in fixture.groups)
              if (group.config[xrayProfileKey] == true)
                group.copyWith(
                  config: {
                    ...group.config,
                    xrayProfileUnsupportedKey: 'unsupported domain route data',
                  },
                )
              else
                group,
          ],
        );
        await SubscriptionStore.saveImportedProfile(old);
        await SubscriptionStore.ensureProviderProfileMigration(old.id);
        final migrated = (await SubscriptionStore.get(old.id))!;
        expect(migrated.providerProfileParserVersion, 9);
        expect(migrated.rawContent, fixture.rawContent);
        expect(migrated.selectedProxyTag, selected);
        expect(
          migrated.groups.any(
            (g) => g.config[xrayProfileUnsupportedKey] != null,
          ),
          isFalse,
        );
      },
    );
  }

  for (final otherSource in ['none', 'current', 'unusable']) {
    final withSources = otherSource != 'none';
    test(
      'reparses previously migrated Xray profiles offline ($otherSource)',
      () async {
        final fixture = _xraySelectionFixture(['wifi']);
        final old =
            Subscription.fromMap({
              ...fixture.toMap(),
              'provider_profiles_migrated': true,
            }).copyWith(
              showGroupMembers: true,
              groups: [
                for (final group in fixture.groups)
                  if (group.config[xrayProfileKey] == true)
                    group.copyWith(
                      config: {
                        ...group.config,
                        xrayProfileUnsupportedKey:
                            'unsupported balancer strategy options',
                      },
                    )
                  else
                    group,
              ],
            );
        final stored = switch (otherSource) {
          'current' => (await SubscriptionStore.addFromContent(
            _xraySelectionFixture(['lte']).rawContent,
            customName: 'Second source',
          )).subscription,
          'unusable' => _xraySelectionFixture(['lte']).copyWith(
            providerProfileParserVersion: 1,
            rawContent:
                '{"outbounds":[{"protocol":"blackhole","tag":"block"}]}',
          ),
          _ => null,
        };
        final subscription = withSources
            ? old.copyWith(
                sources: [
                  SubscriptionSource(id: 'primary', snapshot: old),
                  SubscriptionSource(
                    id: 'unchanged',
                    snapshot: stored!,
                    enabled: false,
                  ),
                ],
              )
            : old;
        final profile = subscription.groups.singleWhere(
          (group) => group.config[xrayProfileKey] == true,
        );
        await SubscriptionStore.saveImportedProfile(
          subscription.copyWith(
            selectedProxyTag: profile.tag,
            proxyPins: {
              profile.tag: SubscriptionStore.proxyPinIdentity(
                subscription,
                profile.tag,
              )!,
            },
          ),
        );
        expect(
          SubscriptionStore.getMetadata(old.id)!.providerProfileParserVersion,
          1,
        );

        await Future.wait([
          SubscriptionStore.ensureProviderProfileMigration(old.id),
          SubscriptionStore.ensureProviderProfileMigration(old.id),
        ]);
        final migrated = (await SubscriptionStore.get(old.id))!;
        final migratedProfile = migrated.groups.singleWhere(
          (group) => group.config[xrayProfileKey] == true,
        );
        expect(migratedProfile.config[xrayProfileUnsupportedKey], isNull);
        expect(
          migrated.providerProfileParserVersion,
          otherSource == 'unusable' ? 1 : 9,
        );
        expect(migrated.selectedProxyTag, profile.tag);
        expect(migrated.proxyPins, contains(profile.tag));
        expect(migrated.showGroupMembers, isTrue);
        expect(migrated.rawContent, old.rawContent);
        if (withSources) {
          expect(
            migrated.sources.first.snapshot.providerProfileParserVersion,
            9,
          );
          expect(migrated.sources.last.enabled, isFalse);
          expect(migrated.sources.last.snapshot.rawContent, stored!.rawContent);
          expect(
            migrated.sources.last.snapshot.outbounds.map((node) => node.server),
            ['lte.example'],
          );
        }
        await SubscriptionStore.ensureProviderProfileMigration(old.id);
        expect(
          SubscriptionStore.getMetadata(old.id)!.payloadRevision,
          migrated.payloadRevision,
        );
      },
    );
  }

  test('same-name and unnamed Xray profile IDs survive reordering', () {
    for (final remarks in ['Автовыбор', null]) {
      final before = _xraySelectionFixture(['wifi', 'lte'], remarks: remarks);
      final after = _xraySelectionFixture(['lte', 'wifi'], remarks: remarks);
      Map<String, String> profileTags(Subscription subscription) => {
        for (final group in subscription.groups)
          if (group.config[xrayProfileKey] == true)
            _profileServer(subscription, group): group.tag,
      };
      expect(profileTags(after), profileTags(before));
      expect(profileTags(after).values.toSet(), hasLength(2));
    }
  });

  test(
    'refresh migrates old duplicate Xray selections, aliases and pins',
    () async {
      final imported = _xraySelectionFixture(['wifi', 'lte']);
      final originalGroups = imported.groups
          .where((group) => group.config[xrayProfileKey] == true)
          .toList();
      const oldWifi = 'group-xray-26d41a4d';
      const oldLte = '$oldWifi-2';
      final old = imported.copyWith(
        selectedProxyTag: oldWifi,
        groups: [
          for (final group in imported.groups)
            if (group.config[xrayProfileKey] == true)
              group.copyWith(
                tag: group == originalGroups.first ? oldWifi : oldLte,
              )
            else
              group,
        ],
      );
      await SubscriptionStore.save(old);
      final wifiPin = SubscriptionStore.proxyPinIdentity(old, oldWifi)!;
      expect(
        await SubscriptionStore.setProxyPinned(
          old.id,
          oldWifi,
          expectedIdentity: wifiPin,
          pinned: true,
        ),
        isTrue,
      );

      for (final order in [
        ['lte', 'wifi'],
        ['wifi', 'lte'],
      ]) {
        final previous = (await SubscriptionStore.get(old.id))!;
        final raw = _xraySelectionFixture(order).rawContent;
        final refreshed = await SubscriptionStore.applyBackgroundDownload(
          old.id,
          revision: SubscriptionStore.backgroundRevision(previous),
          bytes: utf8.encode(raw),
          headers: const {},
        );
        final catalog = ProxySelectionCatalog(
          refreshed.outbounds,
          refreshed.groups,
        );
        final profiles = {
          for (final group in catalog.groups)
            _profileServer(refreshed, group): group,
        };
        final wifi = profiles['wifi.example']!;
        final lte = profiles['lte.example']!;
        expect(refreshed.selectedProxyTag, wifi.tag);
        expect(catalog.resolveSelection(oldWifi), wifi.tag);
        expect(catalog.resolveSelection(oldLte), lte.tag);
        expect(catalog.resolveSelection('group-auto'), wifi.tag);
        expect(catalog.resolveSelection('group-auto-2'), lte.tag);
        expect(refreshed.proxyPins.keys, [wifi.tag]);
      }
    },
  );

  test(
    'pins follow a profile refresh only while the server identity matches',
    () async {
      const server = Outbound(
        tag: 'server',
        name: 'Server',
        config: {'type': 'socks', 'server': 'a.test', 'server_port': 1080},
      );
      const profile = Subscription(
        id: 'profile',
        name: 'Profile',
        url: 'https://example.test/profile',
        outbounds: [server],
      );
      await SubscriptionStore.save(profile);
      final snapshot = SubscriptionStore.getMetadata(profile.id)!;
      final identity = SubscriptionStore.proxyPinIdentity(profile, server.tag)!;
      expect(
        await SubscriptionStore.setProxyPinned(
          profile.id,
          server.tag,
          expectedIdentity: identity,
          expectedPayloadRevision: snapshot.payloadRevision,
          expectedPayloadGeneration: snapshot.payloadGeneration,
          pinned: true,
        ),
        isTrue,
      );

      final updatedConfig = {...server.config, 'connect_timeout': '5s'};
      await SubscriptionStore.save(
        profile.copyWith(outbounds: [server.copyWith(config: updatedConfig)]),
      );
      final refreshed = (await SubscriptionStore.get(profile.id))!;
      expect(refreshed.proxyPins, {server.tag: identity});
      expect(refreshed.outbounds.single.config, updatedConfig);

      await SubscriptionStore.save(
        profile.copyWith(
          outbounds: [
            server.copyWith(config: {...server.config, 'server': 'b.test'}),
          ],
        ),
      );
      expect(SubscriptionStore.getMetadata(profile.id)!.proxyPins, isEmpty);
      expect(
        await SubscriptionStore.setProxyPinned(
          profile.id,
          server.tag,
          expectedIdentity: identity,
          expectedPayloadRevision: snapshot.payloadRevision,
          expectedPayloadGeneration: snapshot.payloadGeneration,
          pinned: true,
        ),
        isFalse,
      );
    },
  );

  test('local list flags and payload survive backup and storage', () async {
    final empty = (await SubscriptionStore.addFromContent(
      '',
      customName: ' Favorites ',
      createLocalList: true,
      quickAdd: true,
    )).subscription;
    const link =
        'vless://11111111-1111-4111-8111-111111111111@a.test:443'
        '?security=tls&type=tcp#Server';
    final populated = (await SubscriptionStore.addFromContent(
      link,
      customName: 'Favorites',
      createLocalList: true,
    )).subscription;
    final legacy = (await SubscriptionStore.addFromContent(link)).subscription;
    expect(empty.name, 'Favorites');
    expect(empty.url, isNot(populated.url));
    expect(populated.concreteServerCount, 1);
    expect(legacy.isLocalList, isFalse);
    expect(SubscriptionStore.getMetadata(empty.id)?.cachedVisibleProxyCount, 0);
    expect(
      (await SubscriptionStore.getQuickAddLocalLists()).map((list) => list.id),
      [empty.id],
    );

    const service = EtonifyBackupService();
    final exported = service.buildProfileExport(
      subscriptions: [(await SubscriptionStore.get(empty.id))!],
      clientVersion: '0.3.15',
      encryption: EtonifyProfileEncryption.plain,
    );
    final restored = service
        .parseProfileExport(
          bytes: utf8.encode(exported),
          currentClientVersion: '0.3.15',
        )
        .subscriptions
        .single;
    expect(restored.isLocalList, isTrue);
    expect(restored.quickAdd, isTrue);
    expect(restored.outbounds, isEmpty);

    final proxy = populated.outbounds.single;
    await SubscriptionStore.addProxyToLocalList(empty.id, proxy);
    await SubscriptionStore.save(SubscriptionStore.getMetadata(empty.id)!);
    expect((await SubscriptionStore.get(empty.id))?.outbounds, hasLength(1));
    await SubscriptionStore.saveImportedProfile(restored);
    expect((await SubscriptionStore.get(empty.id))?.outbounds, isEmpty);
  });

  test(
    'concurrent local-list copies deduplicate and allocate unique tags',
    () async {
      final list = (await SubscriptionStore.addFromContent(
        '',
        customName: 'Favorites',
        createLocalList: true,
        quickAdd: true,
      )).subscription;
      const outbound = Outbound(
        tag: 'source',
        name: 'Same name',
        config: {'type': 'socks', 'server': 'a.test', 'server_port': 1080},
        info: OutboundInfo(country: 'US', latestPing: 12),
      );
      final results = await Future.wait([
        SubscriptionStore.addProxyToLocalList(list.id, outbound),
        SubscriptionStore.addProxyToLocalList(
          list.id,
          outbound.copyWith(tag: 'other-source', name: 'Different name'),
        ),
        SubscriptionStore.addProxyToLocalList(
          list.id,
          outbound.copyWith(config: {...outbound.config, 'server': 'b.test'}),
        ),
      ]);
      expect(results, [
        LocalListAddResult.added,
        LocalListAddResult.alreadyAdded,
        LocalListAddResult.added,
      ]);
      final saved = (await SubscriptionStore.get(list.id))!;
      expect(saved.sources, isEmpty);
      expect(saved.concreteServerCount, 2);
      expect(saved.outbounds.map((item) => item.tag).toSet(), hasLength(2));
      expect(saved.outbounds.first.info.country, 'US');
      expect(saved.outbounds.first.info.latestPing, isNull);
      await SubscriptionStore.updateMetadata(
        list.id,
        (profile) => profile.copyWith(quickAdd: false),
      );
      expect(
        await SubscriptionStore.addProxyToLocalList(list.id, outbound),
        LocalListAddResult.unavailable,
      );
    },
  );

  test(
    'local-list copy remaps detours with a matching destination tag',
    () async {
      const existing = Outbound(
        tag: 'relay',
        name: 'relay',
        config: {'type': 'socks', 'server': 'other.test', 'server_port': 1080},
      );
      const relay = Outbound(
        tag: 'relay',
        name: 'relay',
        config: {'type': 'socks', 'server': 'relay.test', 'server_port': 1080},
      );
      const proxy = Outbound(
        tag: 'entry',
        name: 'entry',
        config: {
          'type': 'socks',
          'server': 'entry.test',
          'server_port': 1080,
          'detour': 'relay',
        },
      );
      await SubscriptionStore.save(
        const Subscription(
          id: 'source',
          name: 'Source',
          url: '',
          outbounds: [relay, proxy],
        ),
      );
      final target = (await SubscriptionStore.addFromContent(
        '',
        customName: 'Target',
        createLocalList: true,
        quickAdd: true,
      )).subscription;
      expect(
        await SubscriptionStore.addProxyToLocalList(target.id, existing),
        LocalListAddResult.added,
      );
      expect(
        await SubscriptionStore.addProxyToLocalList(target.id, proxy),
        LocalListAddResult.unavailable,
      );
      expect(
        await SubscriptionStore.addProxyToLocalList(
          target.id,
          proxy,
          sourceProfileId: 'source',
        ),
        LocalListAddResult.added,
      );
      final saved = (await SubscriptionStore.get(target.id))!;
      final detour = saved.outbounds.last.config['detour'];
      expect(detour, isNot('relay'));
      expect(
        saved.outbounds.singleWhere((item) => item.tag == detour).server,
        'relay.test',
      );
      expect(saved.concreteServerCount, 2);
      expect(
        await SubscriptionStore.addProxyToLocalList(
          target.id,
          proxy,
          sourceProfileId: 'source',
        ),
        LocalListAddResult.alreadyAdded,
      );
    },
  );

  test(
    'pasting into a local list appends servers without adding a source',
    () async {
      const firstLink =
          'vless://11111111-1111-4111-8111-111111111111@a.test:443'
          '?security=tls&type=tcp#First';
      const secondLink =
          'vless://11111111-1111-4111-8111-111111111111@b.test:443'
          '?security=tls&type=tcp#Second';
      final created = (await SubscriptionStore.addFromContent(
        firstLink,
        customName: 'Favorites',
        createLocalList: true,
      )).subscription;
      final added = await SubscriptionStore.addFromContent(
        '$firstLink\n$secondLink',
        targetProfileId: created.id,
      );
      expect(added.alreadyAdded, isFalse);
      expect(added.subscription.sources, isEmpty);
      expect(added.subscription.outbounds.map((item) => item.server), [
        'a.test',
        'b.test',
      ]);
      expect(
        added.subscription.outbounds.first.tag,
        created.outbounds.first.tag,
      );
      expect(added.subscription.selectedProxyTag, created.selectedProxyTag);
      final revision = SubscriptionStore.getMetadata(
        created.id,
      )?.payloadRevision;
      final duplicate = await SubscriptionStore.addFromContent(
        secondLink,
        targetProfileId: created.id,
      );
      expect(duplicate.alreadyAdded, isTrue);
      expect(
        SubscriptionStore.getMetadata(created.id)?.payloadRevision,
        revision,
      );
    },
  );

  test(
    'addFromUrl saves placeholder subscription when initial fetch fails',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);

      server.listen((request) async {
        request.response.statusCode = HttpStatus.forbidden;
        await request.response.close();
      });

      final result = await SubscriptionStore.addFromUrl(
        'http://${server.address.host}:${server.port}/sub',
        customName: 'Saved Anyway',
        requestInfo: const SubscriptionInfo(
          requireHwid: true,
          customHwid: 'spoofed-hwid',
        ),
      );

      expect(result.hasWarning, isTrue);
      expect(result.subscription.name, 'Saved Anyway');
      expect(result.subscription.outbounds, isEmpty);

      final saved = await SubscriptionStore.get(result.subscription.id);
      expect(saved, isNotNull);
      expect(saved!.url, 'http://${server.address.host}:${server.port}/sub');
      expect(saved.info?.requireHwid, isTrue);
      expect(saved.info?.customHwid, 'spoofed-hwid');
      expect(saved.outbounds, isEmpty);
    },
  );

  test('addFromContent imports a subscription from file content', () async {
    final result = await SubscriptionStore.addFromContent(
      'vless://uuid@server.com:443?type=tcp&security=tls#Node1',
      sourceName: 'nodes.txt',
    );

    expect(result.hasWarning, isFalse);
    expect(
      SubscriptionStore.isLocalFileImportUrl(result.subscription.url),
      isTrue,
    );
    expect(result.subscription.disableAutoUpdate, isTrue);
    expect(result.subscription.outbounds, isNotEmpty);

    final metadata = SubscriptionStore.getAllMetadata().single;
    expect(metadata.cachedVisibleProxyCount, greaterThan(0));
    expect(metadata.hasRawPayload, isTrue);
  });

  test('payload summary cannot replace a newer nonzero count', () async {
    await SubscriptionStore.save(
      const Subscription(
        id: 'summary-race',
        name: 'Summary race',
        url: 'https://example.com/summary',
        outbounds: [
          Outbound(tag: 'proxy', name: 'Proxy', config: {'type': 'vless'}),
        ],
      ),
    );
    final current = SubscriptionStore.getMetadata('summary-race')!;
    await SubscriptionStore.cachePayloadSummaries({
      current.id: (
        visibleProxyCount: 0,
        hasRawPayload: false,
        payloadRevision: current.payloadRevision,
      ),
    });
    expect(
      SubscriptionStore.getMetadata(current.id)!.cachedVisibleProxyCount,
      1,
    );
  });

  test('payload summary ignores a superseded payload revision', () async {
    await SubscriptionStore.save(
      const Subscription(
        id: 'summary-revision',
        name: 'Summary revision',
        url: 'https://example.com/summary',
        outbounds: [
          Outbound(tag: 'proxy', name: 'Proxy', config: {'type': 'vless'}),
        ],
      ),
    );
    final current = SubscriptionStore.getMetadata('summary-revision')!;
    await SubscriptionStore.cachePayloadSummaries({
      current.id: (
        visibleProxyCount: 0,
        hasRawPayload: false,
        payloadRevision: 'old-revision',
      ),
    });
    expect(
      SubscriptionStore.getMetadata(current.id)!.cachedVisibleProxyCount,
      1,
    );
  });

  test('payload summary repairs a stale zero count', () async {
    await SubscriptionStore.save(
      const Subscription(
        id: 'summary-repair',
        name: 'Summary repair',
        url: 'https://example.com/summary',
        rawContent: 'vless://uuid@example.com:443#Proxy',
        outbounds: [
          Outbound(tag: 'proxy', name: 'Proxy', config: {'type': 'vless'}),
        ],
      ),
    );
    final current = SubscriptionStore.getMetadata('summary-repair')!;
    await SubscriptionStore.saveMetadata(
      current.copyWith(cachedVisibleProxyCount: 0),
    );
    await SubscriptionStore.cachePayloadSummaries({
      current.id: (
        visibleProxyCount: 1,
        hasRawPayload: true,
        payloadRevision: current.payloadRevision,
      ),
    });
    expect(
      SubscriptionStore.getMetadata(current.id)!.cachedVisibleProxyCount,
      1,
    );
  });

  test(
    'a changed outbound config changes the metadata payload revision',
    () async {
      await SubscriptionStore.save(
        const Subscription(
          id: 'config-revision',
          name: 'Config revision',
          url: 'https://example.com/config',
          outbounds: [
            Outbound(
              tag: 'proxy',
              name: 'Proxy',
              config: {'type': 'vless', 'server': 'one.example.com'},
            ),
          ],
        ),
      );
      final before = SubscriptionStore.getMetadata('config-revision')!;
      final hydrated = (await SubscriptionStore.get(before.id))!;
      await SubscriptionStore.save(
        hydrated.copyWith(
          outbounds: const [
            Outbound(
              tag: 'proxy',
              name: 'Proxy',
              config: {'type': 'vless', 'server': 'two.example.com'},
            ),
          ],
        ),
      );
      final after = SubscriptionStore.getMetadata(before.id)!;
      expect(after.payloadRevision, isNot(before.payloadRevision));
    },
  );

  test(
    'file import rejects a WireGuard-only profile with a clear reason',
    () async {
      const content = '''
[Interface]
PrivateKey = yGXGKezPjPNbRfHAJNmkDDT4hPsYRFJ+/GIOQ1kzIXM=
Address = 10.0.0.2/32

[Peer]
PublicKey = bmXOC+F1FxEMF9dyiK2H5/1SUtzH0JuVo51h2wPfgyo=
AllowedIPs = 0.0.0.0/0
Endpoint = wg.example.com:51820
''';

      await expectLater(
        SubscriptionStore.addFromContent(content, sourceName: 'wireguard.conf'),
        throwsA(
          isA<SubscriptionContentException>().having(
            (error) => error.kind,
            'kind',
            SubscriptionContentFailureKind.wireGuardUnsupported,
          ),
        ),
      );
    },
  );

  test('mixed import skips WireGuard and keeps supported servers', () async {
    final result = await SubscriptionStore.addFromContent(
      jsonEncode({
        'outbounds': [
          {
            'type': 'vless',
            'tag': 'supported',
            'server': 'server.example.com',
            'server_port': 443,
            'uuid': '11111111-1111-1111-1111-111111111111',
          },
          {
            'type': 'wireguard',
            'tag': 'unsupported',
            'private_key': 'yGXGKezPjPNbRfHAJNmkDDT4hPsYRFJ+/GIOQ1kzIXM=',
            'address': ['10.0.0.2/32'],
            'peers': [
              {
                'address': 'wg.example.com',
                'port': 51820,
                'public_key': 'bmXOC+F1FxEMF9dyiK2H5/1SUtzH0JuVo51h2wPfgyo=',
                'allowed_ips': ['0.0.0.0/0'],
              },
            ],
          },
        ],
      }),
      sourceName: 'mixed.json',
    );

    expect(result.subscription.outbounds, hasLength(1));
    expect(result.subscription.outbounds.single.type, 'vless');
    expect(
      result.warning,
      isA<SubscriptionContentException>().having(
        (error) => error.kind,
        'kind',
        SubscriptionContentFailureKind.wireGuardUnsupported,
      ),
    );
  });

  test('cancelled file import does not persist a subscription', () async {
    var cancellationChecks = 0;

    await expectLater(
      SubscriptionStore.addFromContent(
        'vless://uuid@server.com:443?type=tcp&security=tls#Node1',
        sourceName: 'nodes.txt',
        isCancelled: () => ++cancellationChecks >= 3,
      ),
      throwsA(isA<SubscriptionImportCancelledException>()),
    );

    expect(SubscriptionStore.getAllMetadata(), isEmpty);
  });

  test(
    'stores payloads compressed without changing hydrated profiles',
    () async {
      final subscription = Subscription(
        id: 'compressed-profile',
        name: 'Compressed profile',
        url: 'file:///compressed.txt',
        rawContent: ''.padRight(512 * 1024, 'a'),
        outbounds: const [
          Outbound(
            tag: 'node-1',
            name: 'Node 1',
            config: {'type': 'vless', 'server': 'server.example'},
          ),
        ],
      );

      await SubscriptionStore.save(subscription);

      final stored = await Hive.lazyBox<dynamic>(
        'subscription_payloads_secure_v1',
      ).get(subscription.id);
      expect(stored, isA<Uint8List>());
      expect(
        (stored as Uint8List).length,
        lessThan(subscription.rawContent.length ~/ 10),
      );
      expect(
        await SubscriptionStore.payloadSnapshotFor(subscription.id),
        stored,
      );
      expect(
        jsonDecode((await SubscriptionStore.payloadJsonFor(subscription.id))!)
            as Map<String, dynamic>,
        containsPair('raw_content', subscription.rawContent),
      );

      final hydrated = await SubscriptionStore.getInBackground(subscription.id);
      expect(hydrated, isNotNull);
      expect(hydrated!.rawContent, subscription.rawContent);
      expect(hydrated.outbounds.single.tag, 'node-1');
    },
  );

  test('addFromUrl reports a successful response without proxies', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);

    server.listen((request) async {
      request.response.statusCode = HttpStatus.ok;
      request.response.write('{"message":"subscription expired"}');
      await request.response.close();
    });

    final result = await SubscriptionStore.addFromUrl(
      'http://${server.address.host}:${server.port}/sub',
    );

    expect(result.hasWarning, isTrue);
    expect(
      result.warning,
      isA<SubscriptionContentException>().having(
        (error) => error.kind,
        'kind',
        SubscriptionContentFailureKind.noUsableProxies,
      ),
    );
    expect(result.subscription.outbounds, isEmpty);
  });

  test('coalesces concurrent refreshes of the same subscription', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    var requestCount = 0;

    server.listen((request) async {
      requestCount++;
      request.response.statusCode = HttpStatus.ok;
      request.response.headers.contentType = ContentType.text;
      request.response.write(
        'vless://3a1a58e6-e167-4d9f-8b60-34fee9ee51e9@server.example.com:443'
        '?encryption=none&security=tls#Node',
      );
      await request.response.close();
    });

    final url = 'http://${server.address.host}:${server.port}/subscription';
    await SubscriptionStore.save(
      Subscription(
        id: 'single-flight-refresh',
        name: 'Single flight',
        url: url,
        outbounds: const [
          Outbound(
            tag: 'old-node',
            name: 'Old node',
            config: {
              'type': 'vless',
              'server': 'old.example.com',
              'server_port': 443,
            },
          ),
        ],
      ),
    );

    AppLogStore.clear();
    final first = SubscriptionStore.refresh('single-flight-refresh');
    final second = SubscriptionStore.refresh('single-flight-refresh');

    final results = await Future.wait([first, second]);
    expect(requestCount, 1);
    expect(results[0].outbounds.single.tag, results[1].outbounds.single.tag);
    final refreshTimings = AppLogStore.entries.value
        .where((entry) => entry.title == 'subscription refresh timing')
        .toList();
    expect(refreshTimings, hasLength(1));
    final timing = refreshTimings.single.message;
    for (final stage in [
      'totalMs',
      'payloadOpenMs',
      'metadataMs',
      'fetchMs',
      'buildMs',
      'lockReadMs',
      'preserveMs',
      'saveMs',
    ]) {
      expect(timing, matches(RegExp('$stage=\\d+')));
    }
    expect(timing, contains('nodes=1'));
    expect(timing, isNot(contains(url)));
    expect(
      AppLogStore.entries.value.any(
        (entry) =>
            entry.title == 'subscription fetch timing' &&
            RegExp(r'networkMs=\d+').hasMatch(entry.message),
      ),
      isTrue,
    );
    expect(
      AppLogStore.entries.value.any(
        (entry) =>
            entry.title == 'subscription parse timing' &&
            RegExp(r'parseMs=\d+').hasMatch(entry.message),
      ),
      isTrue,
    );
    expect(
      AppLogStore.entries.value.any(
        (entry) =>
            entry.title == 'subscription save timing' &&
            RegExp(r'encodeMs=\d+').hasMatch(entry.message) &&
            RegExp(r'payloadWriteMs=\d+').hasMatch(entry.message),
      ),
      isTrue,
    );
  });

  test('builds Husi-style proxy chain detours from parsed links', () {
    const raw =
        'vless://3a1a58e6-e167-4d9f-8b60-34fee9ee51e9@144.31.94.151:443'
        '?encryption=none&flow=xtls-rprx-vision&security=reality'
        '&sni=kinopoisk.ru&fp=chrome'
        '&pbk=mhvT7-nUtXaWrw1Xf7JmBsB0Twj4-alH73mgsN4PZz0'
        '&sid=29f847c151f96091#%D0%90%D0%B2%D1%81%D1%82%D1%80%D0%B8%D1%8F%E2%9A%A1%F0%9F%A4%96%C2%B7%20TCP'
        ' -> socks5://VzBzbTRTOkJETEx0Vw==@178.171.42.39:9909#178.171.42.39%3A9909';

    final payload = SubscriptionStore.buildSubscriptionPayloadForTest(
      SubscriptionParser.parse(raw),
    );

    expect(payload.warnings, isEmpty);
    expect(payload.outbounds.length, 2);
    final firstHop = payload.outbounds[0];
    final chained = payload.outbounds[1];
    expect(firstHop['config']['type'], 'vless');
    expect(firstHop['config']['_group_only'], true);
    expect(chained['config']['type'], 'socks');
    expect(chained['config']['detour'], firstHop['tag']);
    expect(chained['config']['username'], 'W0sm4S');
    expect(chained['config']['password'], 'BDLLtW');
  });

  test('get hydrates saved proxy groups from payload storage', () async {
    const subscription = Subscription(
      id: 'grouped-sub',
      name: 'Grouped subscription',
      url: 'https://example.com/sub',
      outbounds: [
        Outbound(
          tag: 'leaf-1',
          name: 'Leaf 1',
          config: {'type': 'vless', 'tag': 'leaf-1'},
        ),
        Outbound(
          tag: 'leaf-2',
          name: 'Leaf 2',
          config: {'type': 'vless', 'tag': 'leaf-2'},
        ),
      ],
      groups: [
        SubscriptionGroup(
          tag: 'group-auto',
          name: 'Auto group',
          outboundTags: ['leaf-1', 'leaf-2'],
        ),
      ],
    );

    await SubscriptionStore.save(subscription);

    final saved = await SubscriptionStore.get(subscription.id);
    expect(saved, isNotNull);
    expect(saved!.outbounds.map((entry) => entry.tag), ['leaf-1', 'leaf-2']);
    expect(saved.groups, hasLength(1));
    expect(saved.groups.single.tag, 'group-auto');
    expect(saved.groups.single.outboundTags, ['leaf-1', 'leaf-2']);
  });

  test(
    'selected proxy save preserves newer subscription metadata and payload',
    () async {
      const original = Subscription(
        id: 'selection-race-sub',
        name: 'Original name',
        url: 'https://example.com/original',
        selectedProxyTag: 'leaf-1',
        lastUpdated: 1,
        rawContent: 'original subscription payload',
        outbounds: [
          Outbound(
            tag: 'leaf-1',
            name: 'Leaf 1',
            config: {'type': 'vless', 'tag': 'leaf-1'},
          ),
        ],
      );
      await SubscriptionStore.save(original);
      final staleSelection = (await SubscriptionStore.get(original.id))!;

      const refreshed = Subscription(
        id: 'selection-race-sub',
        name: 'Refreshed name',
        url: 'https://example.com/refreshed',
        selectedProxyTag: 'leaf-1',
        lastUpdated: 2,
        rawContent: 'refreshed subscription payload',
        outbounds: [
          Outbound(
            tag: 'leaf-1',
            name: 'Leaf 1 refreshed',
            config: {'type': 'vless', 'tag': 'leaf-1'},
          ),
          Outbound(
            tag: 'leaf-2',
            name: 'Leaf 2',
            config: {'type': 'vless', 'tag': 'leaf-2'},
          ),
        ],
      );
      await SubscriptionStore.save(refreshed);

      await SubscriptionStore.saveSelectedProxyMetadata(
        staleSelection.copyWith(selectedProxyTag: 'leaf-2'),
      );

      final saved = await SubscriptionStore.get(original.id);
      expect(saved, isNotNull);
      expect(saved!.selectedProxyTag, 'leaf-2');
      expect(saved.name, 'Refreshed name');
      expect(saved.url, 'https://example.com/refreshed');
      expect(saved.lastUpdated, 2);
      expect(saved.rawContent, 'refreshed subscription payload');
      expect(saved.outbounds.map((outbound) => outbound.tag), [
        'leaf-1',
        'leaf-2',
      ]);
    },
  );

  test('keeps selected proxy group when group still has live children', () {
    const outbounds = [
      Outbound(
        tag: 'leaf-1',
        name: 'Leaf 1',
        config: {'type': 'vless', 'tag': 'leaf-1'},
      ),
      Outbound(
        tag: 'leaf-2',
        name: 'Leaf 2',
        config: {'type': 'vless', 'tag': 'leaf-2'},
      ),
    ];
    const groups = [
      SubscriptionGroup(
        tag: 'group-auto',
        name: 'Auto group',
        outboundTags: ['leaf-1', 'leaf-2'],
      ),
    ];

    final selected = SubscriptionStore.selectedProxyTagForOutboundsForTest(
      outbounds,
      preferredTag: 'group-auto',
      groups: groups,
    );

    expect(selected, 'group-auto');
  });

  test('falls back when selected proxy group has no live children', () {
    const outbounds = [
      Outbound(
        tag: 'leaf-1',
        name: 'Leaf 1',
        config: {'type': 'vless', 'tag': 'leaf-1'},
      ),
      Outbound(
        tag: 'leaf-2',
        name: 'Leaf 2',
        config: {'type': 'vless', 'tag': 'leaf-2'},
      ),
    ];
    const groups = [
      SubscriptionGroup(
        tag: 'group-auto',
        name: 'Auto group',
        outboundTags: ['missing'],
      ),
    ];

    final selected = SubscriptionStore.selectedProxyTagForOutboundsForTest(
      outbounds,
      preferredTag: 'group-auto',
      groups: groups,
    );

    expect(selected, 'leaf-1');
  });

  test('refresh keeps selected server when its configuration changes', () async {
    var body =
        'vless://aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa@old.example:443?security=tls#Chosen\n'
        'vless://bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb@other.example:443?security=tls#Other';
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);
    server.listen((request) async {
      request.response.headers.contentType = ContentType.text;
      request.response.write(body);
      await request.response.close();
    });
    final added = await SubscriptionStore.addFromUrl(
      'http://${server.address.host}:${server.port}/sub',
    );
    final original = added.subscription;
    final chosen = original.outbounds.singleWhere(
      (outbound) => outbound.name == 'Chosen',
    );
    await SubscriptionStore.saveSelectedProxyMetadata(
      original.copyWith(selectedProxyTag: chosen.tag),
    );

    body = body.replaceFirst('old.example:443', 'new.example:8443');
    final refreshed = await SubscriptionStore.refresh(original.id);

    expect(refreshed.selectedProxyTag, chosen.tag);
    expect(
      refreshed.outbounds
          .singleWhere((outbound) => outbound.tag == chosen.tag)
          .config['server'],
      'new.example',
    );
  });

  test(
    'unchanged refresh updates provider metadata and retains the payload',
    () async {
      var download = 1;
      var requests = 0;
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);
      server.listen((request) async {
        requests++;
        request.response.headers.set(
          'subscription-userinfo',
          'upload=0; download=$download; total=100',
        );
        request.response.write(
          'vless://aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa@example.test:443?security=tls#Node',
        );
        await request.response.close();
      });
      final imported = await SubscriptionStore.addFromUrl(
        'http://127.0.0.1:${server.port}/sub',
      );
      final id = imported.subscription.id;
      final original = SubscriptionStore.getMetadata(id)!;
      await SubscriptionStore.saveMetadata(original.copyWith(lastUpdated: 0));
      download = 7;

      final updated = await SubscriptionStore.refresh(id);
      final persisted = SubscriptionStore.getMetadata(id)!;
      expect(persisted.lastUpdated, greaterThan(0));
      expect(updated.info?.consumed, 7);
      expect(persisted.info?.consumed, 7);
      expect(persisted.payloadRevision, original.payloadRevision);
      expect(persisted.payloadGeneration, original.payloadGeneration);
      expect(updated.outbounds.single.name, 'Node');
      expect(requests, 2);

      await SubscriptionStore.saveMetadata(
        persisted.copyWith(disableAutoUpdate: true, lastUpdated: 0),
      );
      final skipped = await SubscriptionStore.refresh(id, onlyDueSources: true);
      expect(requests, 2);
      expect(skipped.lastUpdated, 0);
      expect(skipped.outbounds.single.name, 'Node');
    },
  );

  test(
    'refresh respects a user interval instead of the provider header',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);
      server.listen((request) async {
        request.response.headers.set('profile-update-interval', '3');
        request.response.write(
          'vless://aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa@example.com:443?security=tls#Node',
        );
        await request.response.close();
      });
      final added = await SubscriptionStore.addFromUrl(
        'http://${server.address.host}:${server.port}/sub',
      );
      expect(added.subscription.autoRefreshMinutes, 180);
      final metadata = added.subscription.toMetadataMap()
        ..['auto_refresh_minutes'] = 2880
        ..['auto_refresh_overridden'] = true;
      await SubscriptionStore.saveMetadata(
        Subscription.fromMetadataMap(metadata),
      );
      final refreshed = await SubscriptionStore.refresh(added.subscription.id);
      expect(refreshed.autoRefreshMinutes, 2880);
      expect(refreshed.toMetadataMap()['auto_refresh_overridden'], true);
    },
  );

  test('persists latest latency alongside location fields', () async {
    const subscription = Subscription(
      id: 'runtime-sub',
      name: 'Runtime subscription',
      url: 'https://example.com/sub',
      outbounds: [
        Outbound(
          tag: 'leaf-1',
          name: 'Leaf 1',
          config: {'type': 'vless', 'tag': 'leaf-1'},
          info: OutboundInfo(
            externalIp: '1.1.1.1',
            country: 'FI',
            exitCountry: 'SE',
          ),
        ),
      ],
    );

    await SubscriptionStore.save(subscription);
    final payloadBox = Hive.lazyBox<dynamic>('subscription_payloads_secure_v1');
    final originalPayload = await payloadBox.get(subscription.id);
    await SubscriptionStore.saveOutboundRuntimeInfoInBackground(
      subscription.id,
      latestPings: const {'leaf-1': 42},
      expectedOutboundKeys: {
        'leaf-1': SubscriptionStore.outboundIdentityKey(
          subscription.outbounds.single.config,
        ),
      },
    );

    var saved = await SubscriptionStore.get(subscription.id);
    expect(saved, isNotNull);
    expect(saved!.outbounds.single.info.latestPing, 42);
    expect(saved.outbounds.single.info.externalIp, '1.1.1.1');
    expect(saved.outbounds.single.info.country, 'FI');
    expect(saved.outbounds.single.info.exitCountry, 'SE');

    await SubscriptionStore.saveOutboundRuntimeInfoInBackground(
      subscription.id,
      expectedOutboundKeys: {
        'leaf-1': SubscriptionStore.outboundIdentityKey(
          subscription.outbounds.single.config,
        ),
      },
      externalInfos: const {
        'leaf-1': {
          'external_ip': '2.2.2.2',
          'source_country': 'FI',
          'exit_country': 'DE',
        },
      },
    );

    saved = await SubscriptionStore.get(subscription.id);
    expect(saved, isNotNull);
    expect(saved!.outbounds.single.info.latestPing, 42);
    expect(saved.outbounds.single.info.externalIp, '2.2.2.2');
    expect(saved.outbounds.single.info.country, 'FI');
    expect(saved.outbounds.single.info.exitCountry, 'DE');
    expect(await payloadBox.get(subscription.id), originalPayload);
    final key = SubscriptionStore.outboundIdentityKey(
      subscription.outbounds.single.config,
    );
    expect(
      await SubscriptionStore.saveOutboundRuntimeInfoInBackground(
        subscription.id,
        expectedOutboundKeys: {'leaf-1': key},
        externalInfos: const {
          'leaf-1': {'exit_country': 'DE'},
        },
      ),
      isFalse,
    );
    expect(
      await SubscriptionStore.saveOutboundRuntimeInfoInBackground(
        subscription.id,
        expectedOutboundKeys: {'leaf-1': key},
        externalInfos: const {
          'leaf-1': {'exit_country': 'US'},
        },
      ),
      isTrue,
    );
    await SubscriptionStore.close();
    await SubscriptionStore.init();
    final reopened = (await SubscriptionStore.get(subscription.id))!;
    expect(reopened.outbounds.single.info.externalIp, '2.2.2.2');
    expect(reopened.outbounds.single.info.latestPing, 42);
    final exported = SubscriptionStore.hydratePayloadJson(
      SubscriptionStore.getMetadata(subscription.id)!,
      (await SubscriptionStore.payloadJsonFor(subscription.id))!,
    );
    expect(exported.outbounds.single.info.exitCountry, 'US');
    expect(exported.outbounds.single.info.externalIp, '2.2.2.2');
    final token = SubscriptionStore.latestPingWriteToken(subscription.id);
    await SubscriptionStore.saveImportedProfile(subscription);
    expect(
      Hive.lazyBox<dynamic>('subscription_location_blocks_secure_v1').isEmpty,
      isTrue,
    );
    expect(
      await SubscriptionStore.saveOutboundRuntimeInfoInBackground(
        subscription.id,
        expectedProfileToken: token,
        expectedOutboundKeys: {'leaf-1': key},
        externalInfos: const {
          'leaf-1': {'external_ip': '192.0.2.1'},
        },
      ),
      isFalse,
    );
    final restored = (await SubscriptionStore.get(subscription.id))!;
    expect(restored.outbounds.single.info.externalIp, '1.1.1.1');
    expect(restored.outbounds.single.info.exitCountry, 'SE');
  });

  test(
    'ping updates survive reopen and appear in hydrated reads without rewriting the profile',
    () async {
      const profile = Subscription(
        id: 'ping-overlay',
        name: 'Ping overlay',
        url: 'https://example.com/sub',
        outbounds: [
          Outbound(
            tag: 'measured',
            name: 'Measured server',
            config: {'type': 'vless', 'server': 'measured.example'},
            info: OutboundInfo(latestPing: 61, country: 'FI'),
          ),
          Outbound(
            tag: 'embedded',
            name: 'Server with an older measurement',
            config: {'type': 'vless', 'server': 'embedded.example'},
            info: OutboundInfo(latestPing: 76),
          ),
        ],
      );
      await SubscriptionStore.save(profile);
      final box = Hive.lazyBox<dynamic>('subscription_payloads_secure_v1');
      final original = await box.get(profile.id);
      final cached = (await SubscriptionStore.loadProfileSnapshotInBackground(
        profile.id,
      ))!;
      final measuredKey = SubscriptionStore.outboundIdentityKey(
        profile.outbounds.first.config,
      );
      expect(
        await SubscriptionStore.saveLatestPingsInBackground(
          profile.id,
          const {'measured': 42},
          expectedOutboundKeys: {'measured': measuredKey},
        ),
        isTrue,
      );
      expect(await box.get(profile.id), original);
      final fresh = await SubscriptionStore.loadProfileSnapshotInBackground(
        profile.id,
        cachedPayload: cached,
      );
      expect(fresh?.outbounds.first.info.latestPing, 42);
      expect(fresh?.payloadRevision, cached.payloadRevision);
      await SubscriptionStore.close();
      await SubscriptionStore.init();

      final stored = await SubscriptionStore.get(profile.id);
      expect(stored?.outbounds.first.info.country, 'FI');
      expect(
        (await SubscriptionStore.getAllInBackground()).single.id,
        profile.id,
      );
      final payloadJson = (await SubscriptionStore.payloadJsonFor(profile.id))!;
      final exported = SubscriptionStore.hydratePayloadJson(
        SubscriptionStore.getMetadata(profile.id)!,
        payloadJson,
      );
      for (final snapshot in [
        stored,
        await SubscriptionStore.getInBackground(profile.id),
        (await SubscriptionStore.getAllInBackground()).single,
        exported,
      ]) {
        expect(snapshot?.outbounds.map((ob) => ob.info.latestPing), [42, 76]);
      }
      const backup = EtonifyBackupService();
      final bytes = await backup.buildProfileExportBytesInBackground(
        subscriptions: [fresh!],
        clientVersion: '0.5.31',
        encryption: EtonifyProfileEncryption.plain,
      );
      final restored = backup
          .parseProfileExport(bytes: bytes, currentClientVersion: '0.5.31')
          .subscriptions
          .single;
      expect(restored.outbounds.map((ob) => ob.info.latestPing), [42, 76]);
      expect(restored.payloadGeneration, isEmpty);
    },
  );

  test(
    'backup restore with the same profile bytes discards newer pings',
    () async {
      final outbound = _outbound(tag: 'leaf', name: 'Leaf', server: '1.2.3.4');
      final profile = Subscription(
        id: 'restore-pings',
        name: 'Restore pings',
        url: '',
        outbounds: [outbound],
      );
      final expected = {
        'leaf': SubscriptionStore.outboundIdentityKey(outbound.config),
      };
      await SubscriptionStore.save(profile);
      final token = SubscriptionStore.latestPingWriteToken(profile.id);
      await SubscriptionStore.saveLatestPingsInBackground(profile.id, const {
        'leaf': 42,
      }, expectedOutboundKeys: expected);
      final cached = await SubscriptionStore.loadProfileSnapshotInBackground(
        profile.id,
      );

      await SubscriptionStore.saveImportedProfile(profile);
      expect(
        Hive.lazyBox<dynamic>(
          'subscription_latest_ping_blocks_secure_v2',
        ).isEmpty,
        isTrue,
      );
      expect(
        await SubscriptionStore.saveLatestPingsInBackground(
          profile.id,
          const {'leaf': 56},
          expectedOutboundKeys: expected,
          expectedProfileToken: token,
        ),
        isFalse,
      );
      final restored = await SubscriptionStore.loadProfileSnapshotInBackground(
        profile.id,
        cachedPayload: cached,
      );
      expect(restored?.payloadRevision, cached?.payloadRevision);
      expect(restored?.outbounds.single.info.latestPing, isNull);
    },
  );

  test(
    'legacy measurements migrate durably and a single update writes one bucket',
    () async {
      final profile = Subscription(
        id: 'legacy-ping-blocks',
        name: 'Large list',
        url: '',
        outbounds: [
          for (var index = 0; index < 300; index++)
            _outbound(
              tag: 'leaf-$index',
              name: 'Leaf $index',
              server: 'node-$index.example',
            ),
        ],
      );
      await SubscriptionStore.save(profile);
      final metadata = SubscriptionStore.getMetadata(profile.id)!;
      final keys = {
        for (final outbound in profile.outbounds)
          outbound.tag: SubscriptionStore.outboundIdentityKey(outbound.config),
      };
      final legacy = Hive.lazyBox<dynamic>(
        'subscription_latest_pings_secure_v1',
      );
      final original = {
        'payloadRevision': metadata.payloadRevision,
        'payloadGeneration': metadata.payloadGeneration,
        'measurements': {
          for (final entry in keys.entries)
            entry.key: [
              sha256.convert(utf8.encode(entry.value)).toString(),
              42,
            ],
        },
      };
      await legacy.put(profile.id, original);
      expect(
        (await SubscriptionStore.get(
          profile.id,
        ))!.outbounds.last.info.latestPing,
        42,
      );
      expect(
        await SubscriptionStore.saveLatestPingsInBackground(profile.id, const {
          'leaf-0': 43,
        }, expectedOutboundKeys: keys),
        isTrue,
      );
      final blocks = Hive.lazyBox<dynamic>(
        'subscription_latest_ping_blocks_secure_v2',
      );
      expect(blocks.length, greaterThan(1));
      expect(legacy.containsKey(profile.id), isFalse);
      // Model an interruption after the blocks were flushed but before old
      // frame deletion. New values must win over the legacy map.
      await legacy.put(profile.id, original);
      expect(
        (await SubscriptionStore.get(
          profile.id,
        ))!.outbounds.first.info.latestPing,
        43,
      );
      final changedKeys = <dynamic>[];
      final watcher = blocks.watch().listen(
        (event) => changedKeys.add(event.key),
      );
      try {
        expect(
          await SubscriptionStore.saveLatestPingsInBackground(
            profile.id,
            const {'leaf-1': 44},
            expectedOutboundKeys: keys,
          ),
          isTrue,
        );
        await Future<void>.delayed(Duration.zero);
        expect(changedKeys, hasLength(1));
      } finally {
        await watcher.cancel();
      }
      await SubscriptionStore.close();
      await SubscriptionStore.init();
      final reopened = (await SubscriptionStore.get(profile.id))!;
      expect(reopened.outbounds.map((ob) => ob.info.latestPing), [
        43,
        44,
        ...List.filled(298, 42),
      ]);
    },
  );

  test(
    'pings and queued writes expire across profile deletion and recreation',
    () async {
      final outbound = _outbound(tag: 'leaf', name: 'Leaf', server: '1.2.3.4');
      final profile = Subscription(
        id: 'delete-pings',
        name: 'Delete pings',
        url: '',
        outbounds: [outbound],
      );
      final expected = {
        'leaf': SubscriptionStore.outboundIdentityKey(outbound.config),
      };
      await SubscriptionStore.save(profile);
      final token = SubscriptionStore.latestPingWriteToken(profile.id);
      await SubscriptionStore.saveLatestPingsInBackground(profile.id, const {
        'leaf': 42,
      }, expectedOutboundKeys: expected);
      final cached = await SubscriptionStore.loadProfileSnapshotInBackground(
        profile.id,
      );
      await SubscriptionStore.delete(profile.id);
      await SubscriptionStore.saveImportedProfile(profile);
      final restored = await SubscriptionStore.loadProfileSnapshotInBackground(
        profile.id,
        cachedPayload: cached,
      );
      expect(restored?.payloadRevision, cached?.payloadRevision);
      expect(restored?.outbounds.single.info.latestPing, isNull);
      expect(
        await SubscriptionStore.saveLatestPingsInBackground(
          profile.id,
          const {'leaf': 56},
          expectedOutboundKeys: expected,
          expectedProfileToken: token,
        ),
        isFalse,
      );
    },
  );

  test('ping identities distinguish WireGuard peers with the same tag', () {
    const config = {
      'type': 'wireguard',
      'peers': [
        {'address': 'old.example', 'port': 51820},
      ],
    };
    const changed = {
      'type': 'wireguard',
      'peers': [
        {'port': 51820, 'address': 'new.example'},
      ],
    };
    const reordered = {
      'peers': [
        {'port': 51820, 'address': 'old.example'},
      ],
      'type': 'wireguard',
    };
    final key = SubscriptionStore.outboundIdentityKey(config);
    expect(SubscriptionStore.outboundIdentityKey(changed), isNot(key));
    expect(SubscriptionStore.outboundIdentityKey(reordered), key);
  });

  test(
    'profile reads work while the encrypted ping store is unavailable',
    () async {
      final outbound = _outbound(
        tag: 'leaf',
        name: 'Leaf',
        server: '1.2.3.4',
        latestPing: 61,
      );
      final profile = Subscription(
        id: 'unavailable-pings',
        name: 'Unavailable pings',
        url: '',
        outbounds: [outbound],
      );
      final expected = {
        'leaf': SubscriptionStore.outboundIdentityKey(outbound.config),
      };
      await SubscriptionStore.save(profile);
      await SubscriptionStore.saveLatestPingsInBackground(profile.id, const {
        'leaf': 42,
      }, expectedOutboundKeys: expected);
      await SubscriptionStore.close();

      // An incompatible open handle makes opening the lazy box fail.
      final blockingHandle = await Hive.openBox<dynamic>(
        'subscription_latest_ping_blocks_secure_v2',
        encryptionCipher: SecureHiveStorage.cipher,
      );
      try {
        await SubscriptionStore.init();
        final fallback =
            await SubscriptionStore.loadProfileSnapshotInBackground(profile.id);
        expect(fallback?.outbounds.single.info.latestPing, 61);
        expect(
          await SubscriptionStore.saveOutboundRuntimeInfoInBackground(
            profile.id,
            latestPings: const {'leaf': 45},
            expectedOutboundKeys: expected,
            externalInfos: const {
              'leaf': {'external_ip': '1.2.3.4'},
            },
          ),
          isTrue,
        );
        final edited = await SubscriptionStore.get(profile.id);
        expect(edited?.outbounds.single.info.externalIp, '1.2.3.4');
        expect(edited?.outbounds.single.info.latestPing, 61);
        // Replacing a profile stays available with the sidecar blocked.
        await SubscriptionStore.saveImportedProfile(profile);
      } finally {
        await blockingHandle.close();
      }
      expect(
        await SubscriptionStore.saveLatestPingsInBackground(profile.id, const {
          'leaf': 61,
        }, expectedOutboundKeys: expected),
        isFalse,
      );
      final restored = await SubscriptionStore.get(profile.id);
      expect(restored?.outbounds.single.info.latestPing, 61);
    },
  );

  test(
    'an unavailable location cache does not block valid ping writes',
    () async {
      final outbound = _outbound(tag: 'leaf', name: 'Leaf', server: '1.2.3.4');
      final profile = Subscription(
        id: 'unavailable-location',
        name: 'Locations',
        url: '',
        outbounds: [outbound],
      );
      final keys = {
        'leaf': SubscriptionStore.outboundIdentityKey(outbound.config),
      };
      await SubscriptionStore.save(profile);
      await SubscriptionStore.close();
      final handle = await Hive.openBox<dynamic>(
        'subscription_location_blocks_secure_v1',
        encryptionCipher: SecureHiveStorage.cipher,
      );
      try {
        await SubscriptionStore.init();
        expect(
          await SubscriptionStore.saveOutboundRuntimeInfoInBackground(
            profile.id,
            expectedOutboundKeys: keys,
            latestPings: const {'leaf': 42},
            externalInfos: const {
              'leaf': {'external_ip': '192.0.2.1'},
            },
          ),
          isTrue,
        );
        final saved = (await SubscriptionStore.get(profile.id))!;
        expect(saved.outbounds.single.info.latestPing, 42);
        expect(saved.outbounds.single.info.externalIp, isNull);
      } finally {
        await handle.close();
      }
      expect(
        await SubscriptionStore.saveOutboundRuntimeInfoInBackground(
          profile.id,
          expectedOutboundKeys: keys,
          externalInfos: const {
            'leaf': {'external_ip': '192.0.2.1'},
          },
        ),
        isTrue,
      );
      expect(
        (await SubscriptionStore.get(
          profile.id,
        ))!.outbounds.single.info.externalIp,
        '192.0.2.1',
      );
    },
  );

  test(
    'refresh keeps pings written during fetch only for the same endpoint',
    () async {
      final refreshStarted = Completer<void>();
      final finishRefresh = Completer<void>();
      var fetches = 0;
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);
      server.listen((request) async {
        final refreshing = fetches++ > 0;
        if (refreshing) {
          refreshStarted.complete();
          await finishRefresh.future;
        }
        final host = refreshing ? 'replacement.example' : 'old.example';
        request.response.write(
          'vless://aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa@same.example:443#Stable\n'
          'vless://bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb@$host:443#Changed',
        );
        await request.response.close();
      });
      final imported = await SubscriptionStore.addFromUrl(
        'http://${server.address.host}:${server.port}/sub',
      );
      final original = imported.subscription;
      final refreshing = SubscriptionStore.refresh(original.id);
      await refreshStarted.future;
      try {
        expect(
          await SubscriptionStore.saveLatestPingsInBackground(
            original.id,
            {for (final ob in original.outbounds) ob.tag: 42},
            expectedOutboundKeys: {
              for (final ob in original.outbounds)
                ob.tag: SubscriptionStore.outboundIdentityKey(ob.config),
            },
          ),
          isTrue,
        );
      } finally {
        finishRefresh.complete();
      }
      final refreshed = await refreshing;
      expect(
        refreshed.outbounds
            .singleWhere((ob) => ob.name == 'Stable')
            .info
            .latestPing,
        42,
      );
      expect(
        refreshed.outbounds
            .singleWhere((ob) => ob.name == 'Changed')
            .info
            .latestPing,
        isNull,
      );
    },
  );

  test(
    'delayed latency write cannot attach to a refreshed server with the same tag',
    () async {
      const oldOutbound = Outbound(
        tag: 'leaf-1',
        name: 'Leaf 1',
        config: {
          'type': 'vless',
          'tag': 'leaf-1',
          'server': 'old.example',
          'server_port': 443,
          'uuid': '11111111-1111-1111-1111-111111111111',
        },
      );
      const refreshedOutbound = Outbound(
        tag: 'leaf-1',
        name: 'Leaf 1',
        config: {
          'type': 'vless',
          'tag': 'leaf-1',
          'server': 'new.example',
          'server_port': 443,
          'uuid': '11111111-1111-1111-1111-111111111111',
        },
      );
      const oldSubscription = Subscription(
        id: 'refreshed-sub',
        name: 'Refreshed subscription',
        url: 'https://example.com/sub',
        outbounds: [oldOutbound],
      );
      await SubscriptionStore.save(oldSubscription);
      final oldKey = SubscriptionStore.outboundIdentityKey(oldOutbound.config);
      await SubscriptionStore.save(
        oldSubscription.copyWith(outbounds: [refreshedOutbound]),
      );

      expect(
        await SubscriptionStore.saveLatestPingsInBackground(
          oldSubscription.id,
          const {'leaf-1': 42},
          expectedOutboundKeys: {'leaf-1': oldKey},
        ),
        isFalse,
      );
      final saved = await SubscriptionStore.get(oldSubscription.id);
      expect(saved!.outbounds.single.info.latestPing, isNull);
    },
  );

  test(
    'delayed location write cannot attach to a refreshed server with the same tag',
    () async {
      const oldOutbound = Outbound(
        tag: 'leaf-1',
        name: 'Leaf 1',
        config: {'type': 'vless', 'tag': 'leaf-1', 'server': 'old.example'},
      );
      const newOutbound = Outbound(
        tag: 'leaf-1',
        name: 'Leaf 1',
        config: {'type': 'vless', 'tag': 'leaf-1', 'server': 'new.example'},
      );
      const stableOutbound = Outbound(
        tag: 'leaf-2',
        name: 'Leaf 2',
        config: {'type': 'vless', 'tag': 'leaf-2', 'server': 'stable.example'},
      );
      const subscription = Subscription(
        id: 'location-refresh-sub',
        name: 'Location refresh',
        url: 'https://example.com/sub',
        outbounds: [oldOutbound, stableOutbound],
      );
      await SubscriptionStore.save(subscription);
      final oldKey = SubscriptionStore.outboundIdentityKey(oldOutbound.config);
      await SubscriptionStore.save(
        subscription.copyWith(outbounds: [newOutbound, stableOutbound]),
      );

      expect(
        await SubscriptionStore.saveOutboundRuntimeInfoInBackground(
          subscription.id,
          expectedOutboundKeys: {
            'leaf-1': oldKey,
            'leaf-2': SubscriptionStore.outboundIdentityKey(
              stableOutbound.config,
            ),
          },
          externalInfos: const {
            'leaf-1': {'external_ip': '1.2.3.4', 'exit_country': 'DE'},
            'leaf-2': {'external_ip': '5.6.7.8', 'exit_country': 'FI'},
          },
        ),
        isTrue,
      );
      final saved = await SubscriptionStore.get(subscription.id);
      expect(saved!.outbounds[0].info.externalIp, isNull);
      expect(saved.outbounds[0].info.exitCountry, isNull);
      expect(saved.outbounds[1].info.externalIp, '5.6.7.8');
      expect(saved.outbounds[1].info.exitCountry, 'FI');
    },
  );

  test('preserves state across duplicate endpoints when credentials match', () {
    final oldOutbounds = [
      _outbound(
        tag: 'proxy',
        name: 'proxy',
        server: '89.106.85.2',
        country: 'DE',
        latestPing: 42,
      ),
      _outbound(
        tag: 'germany',
        name: 'Germany',
        server: '89.106.85.2',
        country: 'SE',
        latestPing: 84,
      ),
    ];
    final newOutbounds = [
      _outbound(tag: 'proxy', name: 'proxy', server: '89.106.85.2'),
      _outbound(tag: 'germany', name: 'Germany', server: '89.106.85.2'),
    ];

    final preserved = SubscriptionStore.preserveUserStateForTest(
      oldOutbounds,
      newOutbounds,
    );

    expect(preserved[0].info.country, 'DE');
    expect(preserved[0].info.latestPing, 42);
    expect(preserved[1].info.country, 'SE');
    expect(preserved[1].info.latestPing, 84);
  });

  test('does not preserve runtime state when outbound credentials change', () {
    final oldOutbounds = [
      _outbound(
        tag: 'proxy',
        name: 'proxy',
        server: '89.106.85.2',
        country: 'DE',
        latestPing: 42,
      ),
    ];
    final newOutbounds = [
      _outbound(
        tag: 'proxy',
        name: 'proxy',
        server: '89.106.85.2',
        uuid: 'changed-uuid',
      ),
    ];

    final preserved = SubscriptionStore.preserveUserStateForTest(
      oldOutbounds,
      newOutbounds,
    );

    expect(preserved.single.info.country, isNull);
    expect(preserved.single.info.latestPing, isNull);
  });

  test('preserves runtime state when outbound credentials stay the same', () {
    final oldOutbounds = [
      _outbound(
        tag: 'proxy',
        name: 'proxy',
        server: '89.106.85.2',
        country: 'DE',
        latestPing: 42,
      ),
    ];
    final newOutbounds = [
      _outbound(tag: 'proxy', name: 'proxy', server: '89.106.85.2'),
    ];

    final preserved = SubscriptionStore.preserveUserStateForTest(
      oldOutbounds,
      newOutbounds,
    );

    expect(preserved.single.info.country, 'DE');
    expect(preserved.single.info.latestPing, 42);
  });

  test('normalizes LagomVPN full-profile outbounds', () {
    final payload = SubscriptionStore.buildSubscriptionPayloadForTest(
      ParseResult(
        format: SubscriptionFormat.xrayConfig,
        outbounds: [
          _parsedLagomVless(
            sourceTag: 'proxy',
            sourceScope: 'xray-0',
            profileName: '🇫🇮 Финляндия',
            server: 'pro-fi.emrata.top',
          ),
          _parsedLagomVless(
            sourceTag: 'proxy',
            sourceScope: 'xray-1',
            profileName: 'YouTube (Глобальный)',
            server: 'pro-se.emrata.top',
          ),
          _parsedLagomVless(sourceTag: 'WL-01-VKC-01-02'),
          _parsedLagomVless(sourceTag: 'WL-01-VKC-01-07'),
          _parsedLagomVless(sourceTag: 'WL-01-CON-01-04'),
          _parsedLagomVless(sourceTag: 'WL-02-SEL-01-04'),
          _parsedLagomVless(sourceTag: 'WL-02-CDN-YA-01'),
          _parsedLagomVless(sourceTag: 'WL-03-YAD-01-04'),
          _parsedLagomVless(sourceTag: 'WL-03-YAD-02-04'),
          _parsedLagomVless(
            sourceTag: 'WL-03-YAD-02-04',
            sourceScope: 'xray-1',
          ),
          {
            '_name': 'WL-IN',
            '_source_tag': 'WL-IN',
            '_source_scope': 'xray-0',
            'type': 'socks',
            'server': '127.0.0.1',
            'server_port': 10810,
          },
        ],
        groups: const [
          ParsedOutboundGroup(
            sourceTag: '01-FALLBACK',
            name: 'fallback',
            sourceOutboundTags: ['WL-01-VKC-01-02', 'WL-01-VKC-01-07'],
            url: 'https://www.google.com/generate_204',
            intervalSeconds: 300,
          ),
        ],
      ),
      providerName: 'LagomVPN 🫠',
    );

    expect(payload.outbounds.map((entry) => entry['name']), [
      'Direct',
      'WL',
      'Direct',
      'WL',
      'WL VK Cloud',
      'WL VK Cloud 2',
      'WL Contell',
      'WL SEL',
      'WL CDN Yandex',
      'WL Yandex',
      'WL Yandex 2',
    ]);
    expect(payload.outbounds.map((entry) => entry['info']?['country']), [
      'FI',
      'FI',
      null,
      null,
      'RU',
      'RU',
      'RU',
      'RU',
      'RU',
      'RU',
      'RU',
    ]);
    final finlandWhitelist = payload.outbounds[1]['config'] as Map;
    final youtubeWhitelist = payload.outbounds[3]['config'] as Map;
    expect(finlandWhitelist['detour'], 'whitelist');
    expect(finlandWhitelist['_group_only'], isTrue);
    expect(youtubeWhitelist['detour'], 'whitelist');
    expect(youtubeWhitelist['_group_only'], isTrue);

    expect(payload.groups, hasLength(3));
    expect(payload.groups[0]['name'], 'Финляндия');
    expect(payload.groups[0]['type'], 'urltest');
    expect(payload.groups[0]['outbounds'], ['vless-0', 'wl']);
    expect(payload.groups[0]['urltest_config'], {
      'method': 'setback',
      'url': 'https://www.google.com/generate_204',
      'interval': 300,
    });
    expect(payload.groups[1]['name'], 'YouTube');
    expect(payload.groups[1]['type'], 'urltest');
    expect(payload.groups[1]['outbounds'], ['vless-2', 'vless-3']);
    expect(payload.groups[1]['urltest_config'], {
      'method': 'setback',
      'url': 'https://www.google.com/generate_204',
      'interval': 300,
    });
    expect(payload.groups[2]['tag'], 'whitelist');
    expect(payload.groups[2]['name'], 'Whitelist');
    expect(payload.groups[2]['type'], 'urltest');
    expect(payload.groups[2]['outbounds'], [
      'wl-vk-cloud',
      'wl-vk-cloud-2',
      'wl-contell',
      'wl-sel',
      'wl-cdn-yandex',
      'wl-yandex',
      'wl-yandex-2',
    ]);
    expect(payload.groups[2]['urltest_config'], {
      'method': 'lowest',
      'url': 'https://www.google.com/generate_204',
      'interval': 300,
    });
  });

  test('shouldCompactMetadataBox triggers when threshold is reached', () {
    expect(shouldCompactMetadataBox(10, 9), isFalse);
    expect(shouldCompactMetadataBox(20, 10), isFalse);
    expect(shouldCompactMetadataBox(10, 10), isTrue);
    expect(shouldCompactMetadataBox(5, 10), isTrue);
  });

  test(
    'saving with unchanged payload content updates metadata and avoids redundant write',
    () async {
      final sub = Subscription(
        id: 'sub-test-id',
        name: 'Test Profile',
        url: 'https://example.com/sub',
        outbounds: [
          _outbound(tag: 'node-1', name: 'Node 1', server: '1.2.3.4'),
        ],
        lastUpdated: 1000,
      );

      await SubscriptionStore.save(sub);
      final saved1 = await SubscriptionStore.get('sub-test-id');
      expect(saved1, isNotNull);
      expect(saved1!.payloadRevision, isNotEmpty);
      final revision = saved1.payloadRevision;

      // Simulate refresh with identical outbounds but updated timestamp
      final updated = saved1.copyWith(
        lastUpdated: 2000,
        name: 'Test Profile Updated',
      );

      final payloadBox = Hive.lazyBox<dynamic>(
        'subscription_payloads_secure_v1',
      );
      final payloadEvents = <BoxEvent>[];
      final payloadEventsSubscription = payloadBox
          .watch(key: sub.id)
          .listen(payloadEvents.add);
      addTearDown(payloadEventsSubscription.cancel);

      await SubscriptionStore.save(updated);
      await Future<void>.delayed(Duration.zero);

      final saved2 = await SubscriptionStore.get('sub-test-id');
      expect(saved2, isNotNull);
      expect(saved2!.name, 'Test Profile Updated');
      expect(saved2.lastUpdated, 2000);
      expect(saved2.payloadRevision, revision);
      expect(saved2.outbounds.length, 1);
      expect(saved2.outbounds.first.tag, 'node-1');
      expect(payloadEvents, isEmpty);
    },
  );

  test('stale payload revision cannot skip a required payload write', () async {
    final original = Subscription(
      id: 'stale-revision-test',
      name: 'Original',
      url: 'https://example.com/sub',
      outbounds: [_outbound(tag: 'node-1', name: 'Node 1', server: '1.1.1.1')],
    );
    await SubscriptionStore.save(original);
    final staleSnapshot = await SubscriptionStore.get(original.id);
    expect(staleSnapshot, isNotNull);

    await SubscriptionStore.save(
      staleSnapshot!.copyWith(
        name: 'New payload',
        outbounds: [
          _outbound(tag: 'node-1', name: 'Node 1', server: '2.2.2.2'),
        ],
      ),
    );

    await SubscriptionStore.save(staleSnapshot.copyWith(name: 'Restored'));

    final restored = await SubscriptionStore.get(original.id);
    expect(restored, isNotNull);
    expect(restored!.name, 'Restored');
    expect(restored.outbounds.single.server, '1.1.1.1');
    expect(restored.payloadRevision, staleSnapshot.payloadRevision);
  });

  test('payload comparison repairs mismatched metadata revision', () async {
    final original = Subscription(
      id: 'mismatched-revision-test',
      name: 'Original',
      url: 'https://example.com/sub',
      outbounds: [_outbound(tag: 'node-1', name: 'Node 1', server: '1.1.1.1')],
    );
    await SubscriptionStore.save(original);
    final originalSnapshot = await SubscriptionStore.get(original.id);
    expect(originalSnapshot, isNotNull);

    await SubscriptionStore.save(
      originalSnapshot!.copyWith(
        name: 'New payload',
        outbounds: [
          _outbound(tag: 'node-1', name: 'Node 1', server: '2.2.2.2'),
        ],
      ),
    );

    // Simulate a previous interrupted save: metadata still describes the old
    // payload while the payload box already contains the newer bytes.
    await Hive.box<dynamic>(
      'subscriptions_secure_v1',
    ).put(original.id, jsonEncode(originalSnapshot.toMetadataMap()));

    await SubscriptionStore.save(originalSnapshot.copyWith(name: 'Restored'));

    final restored = await SubscriptionStore.get(original.id);
    expect(restored, isNotNull);
    expect(restored!.name, 'Restored');
    expect(restored.outbounds.single.server, '1.1.1.1');
    expect(restored.payloadRevision, originalSnapshot.payloadRevision);
  });
}

Subscription _xraySelectionFixture(
  List<String> servers, {
  String? remarks = 'Автовыбор',
}) {
  final raw = jsonEncode([
    for (final server in servers)
      {
        'remarks': ?remarks,
        'routing': {
          'rules': [
            {'balancerTag': 'auto'},
          ],
          'balancers': [
            {
              'tag': 'auto',
              'selector': ['candidate'],
              'strategy': {'type': 'leastPing'},
            },
          ],
        },
        'outbounds': [
          {
            'tag': 'candidate',
            'protocol': 'vless',
            'settings': {
              'vnext': [
                {
                  'address': '$server.example',
                  'port': 443,
                  'users': [
                    {
                      'id': '00000000-0000-0000-0000-000000000001',
                      'encryption': 'none',
                    },
                  ],
                },
              ],
            },
          },
        ],
      },
  ]);
  final payload = SubscriptionStore.buildSubscriptionPayloadForTest(
    SubscriptionParser.parse(raw),
  );
  return Subscription(
    id: 'xray-selection',
    name: 'Stored profile',
    url: 'https://example.test/profile',
    rawContent: raw,
    outbounds: payload.outbounds.map(Outbound.fromMap).toList(),
    groups: payload.groups.map(SubscriptionGroup.fromMap).toList(),
  );
}

String _profileServer(Subscription subscription, SubscriptionGroup group) =>
    subscription.outbounds
        .singleWhere((outbound) => outbound.tag == group.outboundTags.single)
        .server;

class _PassthroughHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) {
    final client = super.createHttpClient(context);
    client.connectionTimeout = const Duration(seconds: 15);
    return client;
  }
}

Outbound _outbound({
  required String tag,
  required String name,
  required String server,
  String? uuid,
  String? country,
  int? latestPing,
}) {
  return Outbound(
    tag: tag,
    name: name,
    config: {
      'type': 'vless',
      'tag': tag,
      'server': server,
      'server_port': 443,
      'uuid': uuid ?? '$tag-uuid',
    },
    info: OutboundInfo(country: country, latestPing: latestPing),
  );
}

Map<String, dynamic> _parsedLagomVless({
  required String sourceTag,
  String sourceScope = 'xray-0',
  String? profileName,
  String server = 'server.example.com',
}) {
  return {
    '_name': sourceTag,
    '_source_tag': sourceTag,
    '_source_scope': sourceScope,
    '_source_profile_name': ?profileName,
    'type': 'vless',
    'tag': '',
    'server': server,
    'server_port': 443,
    'uuid': '84efe0da-6bad-4008-98e6-37c6b6f3846b',
  };
}
