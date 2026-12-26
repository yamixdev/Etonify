import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:meow_client/app/app_background_tasks.dart';
import 'package:meow_client/core/lowest_proxy_groups.dart';
import 'package:meow_client/core/proxy_selection_catalog.dart';
import 'package:meow_client/data/local/app_settings_store.dart';
import 'package:meow_client/data/backup/etonify_backup_service.dart';
import 'package:meow_client/data/routing/traffic_rule_override.dart';
import 'package:meow_client/data/routing/traffic_rule_preset.dart';
import 'package:meow_client/data/subscription/subscription_parser.dart';
import 'package:meow_client/data/subscription/subscription_store.dart';
import 'package:meow_client/models/subscription.dart';
import 'package:meow_client/models/proxy_exclusion_rules.dart';
import 'package:meow_client/features/subscriptions/subscription_server_catalog.dart';
import 'package:meow_client/singbox/singbox_config_builder.dart';
import 'package:meow_client/singbox/libbox_capabilities.dart';
import 'package:meow_client/models/xray_provider_profile.dart';

void main() {
  test('fastest is opt-in and shares the concrete probe results', () {
    const subscription = Subscription(
      id: 'flat',
      name: 'Flat',
      url: '',
      outbounds: [
        Outbound(
          tag: 'slow',
          name: 'Slow',
          config: {
            'type': 'trojan',
            'server': 'slow.example',
            'server_port': 443,
            'password': 'p',
          },
        ),
        Outbound(
          tag: 'fast',
          name: 'Fast',
          config: {
            'type': 'trojan',
            'server': 'fast.example',
            'server_port': 443,
            'password': 'p',
          },
        ),
      ],
    );
    for (final tag in ['slow', lowestProxyTag]) {
      final plan = _defaultBuilder(
        subscription,
        selectedProxyTag: tag,
      ).buildPlan();
      final nodes = (plan.config['outbounds'] as List)
          .cast<Map<String, dynamic>>();
      expect(nodes.first['default'], tag);
      expect(nodes.first['outbounds'], contains(lowestProxyTag));
      final auto = nodes.singleWhere((node) => node['tag'] == lowestProxyTag);
      expect(auto['type'], 'urltest');
      expect(auto['outbounds'], ['slow', 'fast']);
      expect(plan.urlTestOutboundTags, unorderedEquals(['slow', 'fast']));
      for (final entry in plan.proxyOutboundTagsByIndex.entries) {
        expect(nodes[entry.key]['tag'], entry.value);
      }
    }
    const input = ProxyCacheBuildInput(
      subscription: subscription,
      selectedProxyTag: lowestProxyTag,
      lowestLatency: 5,
      runtimeLowestOutboundTag: 'fast',
      runtimeLowestSelections: {lowestProxyTag: 'fast'},
      urlTestInFlight: false,
      runtimeLatencies: {'fast': 31},
      unavailableLatencyTags: {'slow'},
      latencyErrors: {},
      runtimeGroupSelections: {},
      markAllServersRussia: false,
    );
    for (final result in [buildProxyCache(input), buildHomeProxyCache(input)]) {
      expect(result.displayProxy!.tag, lowestProxyTag);
      expect(result.displayProxy!.selectedChildTag, 'fast');
      expect(result.displayProxy!.latency, 31);
      expect(result.totalTopLevelProxyCount, 2);
      expect(result.concreteServerTags, unorderedEquals(['slow', 'fast']));
    }
    expect(buildProxyCache(input).activeProxies.first.tag, lowestProxyTag);
    final rules = ProxyExclusionRules(excludedTags: {'slow'});
    final eligible = rules.eligibleSubscription(subscription);
    final catalog = ProxySelectionCatalog(eligible.outbounds, eligible.groups);
    expect(catalog.supportsFastest, isFalse);
    expect(catalog.resolveSelection(lowestProxyTag), 'fast');
    final runtime = _defaultBuilder(
      rules.runtimeSubscription(subscription),
      selectedProxyTag: lowestProxyTag,
    ).build();
    expect(
      (runtime['experimental']
          as Map<String, dynamic>)['url_test_excluded_tags'],
      ['slow'],
    );
  });

  test('fastest cannot implicitly select a provider direct dependency', () {
    const nodes = [
      Outbound(
        tag: 'a',
        name: 'A',
        config: {'type': 'trojan', 'server': 'a.example'},
      ),
      Outbound(
        tag: 'b',
        name: 'B',
        config: {'type': 'trojan', 'server': 'b.example'},
      ),
    ];
    const group = SubscriptionGroup(
      tag: 'provider',
      name: 'Provider',
      outboundTags: ['a'],
      config: {
        'type': 'selector',
        'outbounds': ['a', 'bypass'],
        '_direct_outbounds': {
          'bypass': {'tag': 'bypass', 'type': 'direct'},
        },
      },
    );
    final catalog = ProxySelectionCatalog(nodes, const [group]);
    expect(catalog.candidateTags, ['provider', 'b']);
    expect(catalog.supportsFastest, isFalse);
    expect(catalog.resolveSelection(lowestProxyTag), 'b');
    final mixed = ProxySelectionCatalog(
      [
        ...nodes,
        const Outbound(
          tag: 'c',
          name: 'C',
          config: {'type': 'trojan', 'server': 'c.example'},
        ),
      ],
      [
        group,
        const SubscriptionGroup(
          tag: 'parent',
          name: 'Parent',
          outboundTags: ['a'],
          config: {
            'outbounds': ['provider'],
          },
        ),
        const SubscriptionGroup(
          tag: 'safe',
          name: 'Safe',
          outboundTags: ['c'],
          config: {
            'outbounds': ['c'],
            '_direct_outbounds': {
              'bypass': {'tag': 'bypass', 'type': 'direct'},
            },
          },
        ),
      ],
    );
    expect(mixed.automaticCandidates, ['safe', 'b']);
  });

  test(
    'tile shows the unique owning group without guessing shared members',
    () {
      const sweden = SubscriptionGroup(
        tag: 'se',
        name: 'Швеция',
        outboundTags: ['de-1', 'de-2'],
      );
      const other = SubscriptionGroup(
        tag: 'other',
        name: 'Other',
        outboundTags: ['de-2'],
      );
      final labels = proxyTileGroupLabels([sweden, other]);
      expect(labels['de-1'], 'Швеция');
      expect(labels['se'], 'Швеция');
      expect(labels, isNot(contains('de-2')));
    },
  );

  test(
    'runtime retains membership so removing an exclusion needs no restart',
    () {
      const source = Subscription(
        id: 'live',
        name: 'Live',
        url: '',
        outbounds: [
          Outbound(
            tag: 'a',
            name: 'A',
            config: {
              'type': 'trojan',
              'server': 'a.example',
              'server_port': 443,
              'password': 'p',
            },
          ),
          Outbound(
            tag: 'b',
            name: 'B',
            config: {
              'type': 'trojan',
              'server': 'b.example',
              'server_port': 443,
              'password': 'p',
            },
          ),
        ],
        groups: [
          SubscriptionGroup(
            tag: 'auto',
            name: 'Auto',
            outboundTags: ['a', 'b'],
          ),
        ],
      );
      final dynamic policy = ProxyExclusionRules(excludedTags: {'a'});
      final Subscription runtime =
          policy.runtimeSubscription(source) as Subscription;
      final config = _defaultBuilder(runtime, selectedProxyTag: 'a').build();
      final outbounds = (config['outbounds'] as List)
          .cast<Map<dynamic, dynamic>>();
      final auto = outbounds.firstWhere((n) => n['tag'] == 'auto');
      expect(auto['outbounds'], containsAll(['a', 'b']));
      final selector = outbounds.firstWhere((n) => n['tag'] == 'select');
      expect(selector['outbounds'], containsAll(['a', 'b']));
      expect(selector['default'], isNot('a'));
      expect((config['experimental'] as Map)['url_test_excluded_tags'], ['a']);
      expect(
        source.outbounds.first.config,
        isNot(contains('_excluded_by_user')),
      );
    },
  );

  test(
    'a chain through an auto group with no eligible leaves is not usable',
    () {
      const source = Subscription(
        id: 'group-dependency',
        name: 'Group dependency',
        url: '',
        outbounds: [
          Outbound(
            tag: 'leaf',
            name: 'Leaf',
            config: {
              'type': 'trojan',
              'server': 'leaf.example',
              'server_port': 443,
              'password': 'p',
            },
          ),
          Outbound(
            tag: 'chain',
            name: 'Chain',
            config: {
              'type': 'trojan',
              'server': 'chain.example',
              'server_port': 443,
              'password': 'p',
              'detour': 'group',
            },
          ),
          Outbound(
            tag: 'safe',
            name: 'Safe',
            config: {
              'type': 'trojan',
              'server': 'safe.example',
              'server_port': 443,
              'password': 'p',
            },
          ),
        ],
        groups: [
          SubscriptionGroup(
            tag: 'group',
            name: 'Group',
            outboundTags: ['leaf'],
          ),
        ],
      );
      final projection = ProxyExclusionRules(
        excludedTags: {'leaf'},
      ).eligibleSubscription(source);
      expect(projection.concreteServerTags, {'safe'});
      final runtime = _defaultBuilder(projection).build()['outbounds'] as List;
      expect(
        runtime.where((dynamic node) => (node as Map)['tag'] == 'chain'),
        isEmpty,
      );
      final select =
          runtime.firstWhere((dynamic node) => (node as Map)['tag'] == 'select')
              as Map;
      expect(select['outbounds'], ['safe']);
    },
  );
  test('excluded choice stays a core detour dependency but not selectable', () {
    const source = Subscription(
      id: 'exclusions',
      name: 'Exclusions',
      url: '',
      outbounds: [
        Outbound(
          tag: 'dep',
          name: 'Dependency',
          config: {
            'type': 'trojan',
            'server': 'dep.example',
            'server_port': 443,
            'password': 'p',
          },
        ),
        Outbound(
          tag: 'chain',
          name: 'Chain',
          config: {
            'type': 'trojan',
            'server': 'chain.example',
            'server_port': 443,
            'password': 'p',
            'detour': 'dep',
          },
        ),
      ],
    );
    final projection = ProxyExclusionRules(
      excludedTags: {'dep'},
    ).eligibleSubscription(source);
    final runtime = _defaultBuilder(projection).build()['outbounds'] as List;
    expect(
      runtime.where((dynamic node) => (node as Map)['tag'] == 'dep'),
      hasLength(1),
    );
    final select =
        runtime.firstWhere((dynamic node) => (node as Map)['tag'] == 'select')
            as Map;
    expect(select['outbounds'], ['chain']);
    final none = ProxyExclusionRules(
      excludedTags: {'dep', 'chain'},
    ).eligibleSubscription(source);
    expect(() => _defaultBuilder(none).build(), throwsStateError);
  });
  test('group members and nested groups are valid manual runtime choices', () {
    const subscription = Subscription(
      id: 'manual-member',
      name: 'Manual member',
      url: '',
      outbounds: [
        Outbound(
          tag: 'leaf',
          name: 'Leaf',
          config: {
            'type': 'socks',
            'server': 'leaf.example',
            'server_port': 1080,
            '_group_only': true,
          },
        ),
        Outbound(
          tag: 'orphan-helper',
          name: 'Helper',
          config: {
            'type': 'socks',
            'server': 'helper.example',
            'server_port': 1080,
            '_group_only': true,
          },
        ),
        Outbound(
          tag: 'standalone',
          name: 'Standalone',
          config: {
            'type': 'socks',
            'server': 'standalone.example',
            'server_port': 1080,
          },
        ),
      ],
      groups: [
        SubscriptionGroup(
          tag: 'parent',
          name: 'Parent',
          outboundTags: ['leaf'],
          config: {
            'outbounds': ['nested'],
          },
        ),
        SubscriptionGroup(
          tag: 'nested',
          name: 'Nested',
          outboundTags: ['leaf'],
          config: {
            '_group_only': true,
            'outbounds': ['leaf'],
          },
        ),
      ],
    );
    final catalog = ProxySelectionCatalog(
      subscription.outbounds,
      subscription.groups,
    );
    expect(catalog.candidateTags, ['parent', 'standalone']);
    expect(catalog.resolveSelection('leaf'), 'leaf');
    expect(catalog.resolveSelection('nested'), 'nested');
    expect(catalog.resolveSelection('orphan-helper'), catalog.defaultTag);
    for (final selected in ['leaf', 'nested']) {
      final config = _defaultBuilder(
        subscription,
        selectedProxyTag: selected,
      ).build();
      final outbounds = (config['outbounds'] as List)
          .cast<Map<String, dynamic>>();
      final root = outbounds.singleWhere((node) => node['tag'] == 'select');
      expect(root['default'], selected);
      expect(
        root['outbounds'],
        containsAll(['parent', 'nested', 'leaf', 'standalone']),
      );
      expect(root['outbounds'], isNot(contains('orphan-helper')));
      expect(
        outbounds.singleWhere(
          (node) => node['tag'] == lowestProxyTag,
        )['outbounds'],
        ['parent', 'standalone'],
      );
    }
  });
  test(
    'import removes transitive detours to missing or unsupported-only groups',
    () {
      for (final target in ['missing', 'empty-auto']) {
        final payload = SubscriptionStore.buildSubscriptionPayloadForTest(
          SubscriptionParser.parse(
            jsonEncode({
              'outbounds': [
                {
                  'type': 'vless',
                  'tag': 'outer',
                  'server': 'outer.example',
                  'server_port': 443,
                  'uuid': 'test-uuid',
                  'detour': 'hop',
                },
                {
                  'type': 'socks',
                  'tag': 'hop',
                  'server': 'hop.example',
                  'server_port': 1080,
                  'detour': target,
                },
                {
                  'type': 'urltest',
                  'tag': 'empty-auto',
                  'outbounds': ['unsupported'],
                },
                {
                  'type': 'wireguard',
                  'tag': 'unsupported',
                  'private_key': 'test',
                },
              ],
            }),
          ),
        );
        expect(payload.outbounds, isEmpty);
        expect(payload.groups, isEmpty);
      }
    },
  );

  test('runtime excludes detours when their nested dependency is deleted', () {
    final payload = SubscriptionStore.buildSubscriptionPayloadForTest(
      SubscriptionParser.parse(
        jsonEncode({
          'outbounds': [
            {
              'type': 'vless',
              'tag': 'outer',
              'server': 'outer.example',
              'server_port': 443,
              'uuid': 'test-uuid',
              'detour': 'hop',
            },
            {
              'type': 'urltest',
              'tag': 'hop',
              'outbounds': ['leaf'],
            },
            {
              'type': 'socks',
              'tag': 'leaf',
              'server': 'hop.example',
              'server_port': 1080,
            },
          ],
        }),
      ),
    );
    final nodes = payload.outbounds.map(Outbound.fromMap).toList();
    final groups = payload.groups.map(SubscriptionGroup.fromMap).toList();
    final catalog = SubscriptionServerCatalog(
      Subscription(
        id: 'sub',
        name: 'Sub',
        url: '',
        outbounds: nodes,
        groups: groups,
      ),
    );
    expect(catalog.roots.map((node) => node.tag), ['outer']);
    final subscription = Subscription(
      id: 'sub',
      name: 'Sub',
      url: '',
      groups: groups,
      outbounds: nodes
          .map(
            (node) => node.tag == 'leaf'
                ? node.copyWith(info: const OutboundInfo(deleted: true))
                : node,
          )
          .toList(),
    );
    final runtime = (_defaultBuilder(subscription).build()['outbounds'] as List)
        .cast<Map<String, dynamic>>();
    expect(runtime.where((node) => node['tag'] == 'outer'), isEmpty);
    expect(runtime.where((node) => node['tag'] == groups.single.tag), isEmpty);
  });
  test(
    'native selectors preserve direct defaults without counting direct as a proxy',
    () {
      for (final entrySelector in [false, true]) {
        final payload = SubscriptionStore.buildSubscriptionPayloadForTest(
          SubscriptionParser.parse(
            jsonEncode({
              if (entrySelector) 'route': {'final': 'choice'},
              'outbounds': [
                {'type': 'direct', 'tag': 'bypass'},
                {
                  'type': 'vless',
                  'tag': 'proxy',
                  'server': 'one.example',
                  'server_port': 443,
                  'uuid': 'test-uuid',
                },
                {
                  'type': 'selector',
                  'tag': 'choice',
                  'outbounds': ['bypass', 'proxy'],
                  'default': 'bypass',
                },
              ],
            }),
          ),
        );
        final subscription = Subscription(
          id: 'sub',
          name: 'Sub',
          url: '',
          outbounds: payload.outbounds.map(Outbound.fromMap).toList(),
          groups: payload.groups.map(SubscriptionGroup.fromMap).toList(),
        );
        final catalog = SubscriptionServerCatalog(subscription);
        final groupTag = subscription.groups.single.tag;
        expect(catalog.roots.map((node) => node.tag), [
          entrySelector ? 'proxy' : groupTag,
        ]);
        final config = (catalog.exportGroup(groupTag)['outbounds'] as List)
            .cast<Map<String, dynamic>>();
        expect(config.map((node) => node['type']), [
          'selector',
          'direct',
          'vless',
        ]);
        expect(config.first['default'], config[1]['tag']);
        expect(catalog.visibleProxyCount, 1);
        final runtime =
            (_defaultBuilder(subscription).build()['outbounds'] as List)
                .cast<Map<String, dynamic>>();
        final selector = runtime.singleWhere((node) => node['tag'] == groupTag);
        expect(selector['default'], config[1]['tag']);
        expect(
          runtime.singleWhere(
            (node) => node['tag'] == selector['default'],
          )['type'],
          'direct',
        );
      }
    },
  );
  test('nested export prunes an empty branch after a leaf is deleted', () {
    final payload = SubscriptionStore.buildSubscriptionPayloadForTest(
      SubscriptionParser.parse(
        jsonEncode({
          'outbounds': [
            for (final tag in ['one', 'two']) ...[
              {
                'type': 'socks',
                'tag': tag,
                'server': '$tag.example',
                'server_port': 1080,
              },
              {
                'type': 'urltest',
                'tag': 'inner-$tag',
                'outbounds': [tag],
              },
            ],
            {
              'type': 'selector',
              'tag': 'outer',
              'outbounds': ['inner-one', 'inner-two'],
            },
          ],
        }),
      ),
    );
    final profile = Subscription(
      id: 'sub',
      name: 'Sub',
      url: '',
      outbounds: payload.outbounds
          .map(Outbound.fromMap)
          .map(
            (node) => node.tag == 'one'
                ? node.copyWith(info: const OutboundInfo(deleted: true))
                : node,
          )
          .toList(),
      groups: payload.groups.map(SubscriptionGroup.fromMap).toList(),
    );
    final catalog = SubscriptionServerCatalog(profile);
    final outer = catalog.roots.single;
    expect(catalog.members(outer.tag).map((node) => node.name), ['inner-two']);
    final exported = (catalog.exportGroup(outer.tag)['outbounds'] as List)
        .cast<Map<String, dynamic>>();
    expect(exported.map((node) => node['type']), [
      'selector',
      'urltest',
      'socks',
    ]);
    expect(exported.last['server'], 'two.example');
  });
  test(
    'native forward detours keep scoped dependencies after tag normalization',
    () {
      final payload = SubscriptionStore.buildSubscriptionPayloadForTest(
        SubscriptionParser.parse(
          jsonEncode([
            for (final scope in ['first', 'second'])
              {
                'outbounds': [
                  {
                    'type': 'vless',
                    'tag': 'outer proxy',
                    'server': '$scope.example',
                    'server_port': 443,
                    'uuid': 'test-uuid',
                    'detour': 'inner proxy',
                  },
                  {
                    'type': 'socks',
                    'tag': 'inner proxy',
                    'server': 'hop-$scope.example',
                    'server_port': 1080,
                  },
                  {
                    'type': 'urltest',
                    'tag': 'auto',
                    'outbounds': ['outer proxy'],
                  },
                ],
              },
          ]),
        ),
      );
      final catalog = SubscriptionServerCatalog(
        Subscription(
          id: 'sub',
          name: 'Sub',
          url: '',
          outbounds: payload.outbounds.map(Outbound.fromMap).toList(),
          groups: payload.groups.map(SubscriptionGroup.fromMap).toList(),
        ),
      );
      final exported =
          (catalog.exportGroup(catalog.roots.first.tag)['outbounds'] as List)
              .cast<Map<String, dynamic>>();
      expect(exported, hasLength(3));
      expect(exported[1]['detour'], exported[2]['tag']);
      expect(exported[2]['server'], 'hop-first.example');
      expect(catalog.roots.map((node) => node.name), ['auto', 'auto']);
    },
  );
  test(
    'sing-box nested groups survive import, export and repeated source tags',
    () {
      final parsed = SubscriptionParser.parse(
        jsonEncode([
          for (final country in ['Netherlands', 'Sweden'])
            {
              'outbounds': [
                {
                  'type': 'vless',
                  'tag': 'candidate',
                  'server': '$country.example',
                  'server_port': 443,
                  'uuid': 'test-uuid',
                },
                {
                  'type': 'urltest',
                  'tag': 'inner',
                  'outbounds': ['candidate'],
                  'url': 'https://example.com/test',
                  'interval': '30s',
                  'tolerance': 20,
                },
                {
                  'type': 'selector',
                  'tag': country,
                  'outbounds': ['inner'],
                  'default': 'inner',
                  'interrupt_exist_connections': true,
                },
              ],
              'route': {'final': country},
            },
        ]),
      );
      final payload = SubscriptionStore.buildSubscriptionPayloadForTest(parsed);
      final subscription = Subscription(
        id: 'sub',
        name: 'Sub',
        url: '',
        outbounds: payload.outbounds.map(Outbound.fromMap).toList(),
        groups: payload.groups.map(SubscriptionGroup.fromMap).toList(),
      );
      final catalog = SubscriptionServerCatalog(subscription);
      expect(catalog.roots.map((node) => node.name), ['inner', 'inner']);
      final profileJson = const EtonifyBackupService().buildProfileExport(
        subscriptions: [subscription],
        clientVersion: '0.3.7',
        encryption: EtonifyProfileEncryption.plain,
      );
      final restored = const EtonifyBackupService()
          .parseProfileExport(
            bytes: utf8.encode(profileJson),
            currentClientVersion: '0.3.7',
          )
          .subscriptions
          .single;
      expect(
        restored.groups.map((group) => group.toMap()).toList(),
        subscription.groups.map((group) => group.toMap()).toList(),
      );
      expect(catalog.visibleProxyCount, 2);
      expect(
        ProxySelectionCatalog(
          subscription.outbounds,
          subscription.groups,
        ).candidateTags,
        catalog.roots.map((node) => node.tag).toList(),
      );
      final root = subscription.groups.firstWhere(
        (group) => group.name == 'Netherlands',
      );
      final exported = catalog.exportGroup(root.tag);
      final configs = (exported['outbounds'] as List)
          .cast<Map<String, dynamic>>();
      expect(configs.map((config) => config['type']), [
        'selector',
        'urltest',
        'vless',
      ]);
      expect(configs.first['default'], configs[1]['tag']);
      expect(configs.first['interrupt_exist_connections'], true);
      expect(configs[1]['tolerance'], 20);
      expect(configs.last['server'], 'Netherlands.example');
      final input = ProxyCacheBuildInput(
        subscription: subscription.copyWith(
          outbounds: subscription.outbounds
              .map(
                (node) => node.copyWith(
                  info: const OutboundInfo(externalIp: '203.0.113.1'),
                ),
              )
              .toList(),
        ),
        selectedProxyTag: root.tag,
        lowestLatency: null,
        runtimeLowestOutboundTag: null,
        runtimeLowestSelections: const {},
        urlTestInFlight: false,
        runtimeLatencies: {configs.last['tag'] as String: 144},
        unavailableLatencyTags: const {},
        latencyErrors: const {},
        runtimeGroupSelections: {
          root.tag: configs[1]['tag'] as String,
          configs[1]['tag'] as String: configs.last['tag'] as String,
        },
        markAllServersRussia: false,
      );
      for (final cache in [
        buildProxyCache(input),
        buildHomeProxyCache(input),
      ]) {
        expect(cache.displayProxy?.latency, 144);
        expect(cache.displayProxy?.ip, '203.0.113.1');
      }
      expect(buildProxyCache(input).activeProxies.map((node) => node.tag), [
        lowestProxyTag,
        ...catalog.roots.map((node) => node.tag),
      ]);
      final lowestInput = ProxyCacheBuildInput(
        subscription: input.subscription!.copyWith(
          groups: input.subscription!.groups.reversed
              .map(
                (group) => group.copyWith(
                  config: Map<String, dynamic>.from(group.config)
                    ..remove('_provider_root'),
                ),
              )
              .toList(),
        ),
        selectedProxyTag: lowestProxyTag,
        lowestLatency: null,
        runtimeLowestOutboundTag: root.tag,
        runtimeLowestSelections: {lowestProxyTag: root.tag},
        urlTestInFlight: false,
        runtimeLatencies: input.runtimeLatencies,
        unavailableLatencyTags: const {},
        latencyErrors: const {},
        runtimeGroupSelections: input.runtimeGroupSelections,
        markAllServersRussia: false,
      );
      for (final cache in [
        buildProxyCache(lowestInput),
        buildHomeProxyCache(lowestInput),
      ]) {
        expect(cache.displayProxy?.latency, 144);
        expect(cache.displayProxy?.ip, '203.0.113.1');
      }
      expect(
        buildProxyCache(
          lowestInput,
        ).groupChildrenByTag[root.tag]!.map((node) => node.tag),
        [configs[1]['tag']],
      );
      expect(
        buildProxyCache(
          lowestInput,
        ).groupChildrenByTag[root.tag]!.single.highlighted,
        isTrue,
      );
      final roundtrip = SubscriptionStore.buildSubscriptionPayloadForTest(
        SubscriptionParser.parse(jsonEncode(exported)),
      );
      expect(roundtrip.groups, hasLength(2));
      expect(roundtrip.outbounds, hasLength(1));
      final runtime =
          (_defaultBuilder(subscription).build()['outbounds'] as List)
              .cast<Map<String, dynamic>>();
      for (final group in subscription.groups) {
        final config = runtime.singleWhere(
          (config) => config['tag'] == group.tag,
        );
        expect(config['type'], group.type);
        for (final tag in config['outbounds'] as List) {
          expect(runtime.where((config) => config['tag'] == tag), hasLength(1));
        }
      }
    },
  );

  test('provider order interleaves standalone profiles and auto groups', () {
    final parsed = SubscriptionParser.parse(
      jsonEncode([
        {
          'remarks': 'First standalone',
          'outbounds': [_xrayVlessOutbound('proxy', 'first.example')],
        },
        {
          'remarks': 'Auto group',
          'routing': {
            'balancers': [
              {
                'tag': 'auto',
                'selector': ['member'],
                'strategy': {'type': 'leastPing'},
              },
            ],
          },
          'outbounds': [_xrayVlessOutbound('member', 'middle.example')],
        },
        {
          'remarks': 'Last standalone',
          'outbounds': [_xrayVlessOutbound('proxy', 'last.example')],
        },
      ]),
    );
    final payload = SubscriptionStore.buildSubscriptionPayloadForTest(parsed);
    final catalog = SubscriptionServerCatalog(
      Subscription(
        id: 'sub',
        name: 'Sub',
        url: '',
        outbounds: payload.outbounds.map(Outbound.fromMap).toList(),
        groups: payload.groups.map(SubscriptionGroup.fromMap).toList(),
      ),
    );
    expect(catalog.roots.map((node) => node.name), [
      'First standalone',
      'Auto group',
      'Last standalone',
    ]);
  });
  final schema114Corpus =
      jsonDecode(
            File('test/fixtures/etonify_schema114.json').readAsStringSync(),
          )
          as List;
  for (final fixture in schema114Corpus.cast<Map<String, dynamic>>()) {
    test('saved profile 1.14 migration: ${fixture['name']}', () {
      final input = fixture['input'] as Map<String, dynamic>;
      final original = jsonEncode(input);
      final subscription = Subscription(
        id: 'schema114',
        name: 'Schema 1.14',
        url: 'file:///schema114',
        outbounds: [Outbound(tag: 'proxy', name: 'Proxy', config: input)],
      );
      final built = _defaultBuilder(subscription).build();
      final outbound = (built['outbounds'] as List)
          .cast<Map<String, dynamic>>()
          .singleWhere((outbound) => outbound['tag'] == 'proxy');
      expect(
        outbound,
        containsPair('tls', (fixture['expected'] as Map)['tls']),
      );
      for (final entry in (fixture['expected'] as Map).entries) {
        expect(outbound, containsPair(entry.key, entry.value));
      }
      for (final key in [
        'domain_strategy',
        'recv_window_conn',
        'recv_window',
        'disable_mtu_discovery',
      ]) {
        expect(outbound.containsKey(key), false);
      }
      expect(jsonEncode(input), original);
    });
  }
  final localExport = Platform.environment['ETONIFY_TEST_PROFILE'];
  test(
    'local exported provider profile has no exposed fallback candidates',
    () {
      final exported = jsonDecode(File(localExport!).readAsStringSync()) as Map;
      final saved =
          ((exported['profile'] as Map)['subscriptions'] as List).single as Map;
      final parsed = SubscriptionParser.parse(saved['raw_content'] as String);
      final payload = SubscriptionStore.buildSubscriptionPayloadForTest(parsed);
      final outbounds = payload.outbounds.map(Outbound.fromMap).toList();
      final groups = payload.groups.map(SubscriptionGroup.fromMap).toList();
      final catalog = ProxySelectionCatalog(outbounds, groups);
      expect(outbounds, hasLength(318));
      expect(groups, hasLength(11));
      expect(
        groups.expand((group) => group.fallbackOutboundTags).toSet(),
        hasLength(10),
      );
      expect(catalog.memberTags, hasLength(54));
      expect(catalog.standaloneOutbounds, hasLength(264));
      expect(
        catalog.standaloneOutbounds.where(
          (outbound) => outbound.name.startsWith('cand-'),
        ),
        isEmpty,
      );
      expect(catalog.candidateTags, hasLength(275));
    },
    skip: localExport == null
        ? 'Set ETONIFY_TEST_PROFILE for private local fixture'
        : false,
  );
  test(
    'Xray fallback is scoped and stays separate from primary candidates',
    () {
      final parsed = SubscriptionParser.parse(
        jsonEncode([
          for (final scope in ['one', 'two'])
            {
              'remarks': 'Provider $scope',
              'routing': {
                'rules': [
                  {'balancerTag': 'auto'},
                ],
                'balancers': [
                  {
                    'tag': 'auto',
                    'selector': ['primary'],
                    'fallbackTag': 'reserve',
                  },
                ],
              },
              'outbounds': [
                _xrayVlessOutbound('primary', '$scope.example'),
                _xrayVlessOutbound('reserve', 'backup-$scope.example'),
                _xrayVlessOutbound('reserve-extra', 'own-$scope.example'),
              ],
            },
        ]),
      );
      // Exercise the isolate serialization boundary too.
      expect(
        ParsedOutboundGroup.fromMap(
          parsed.groups.first.toMap(),
        ).sourceFallbackTag,
        'reserve',
      );
      final payload = SubscriptionStore.buildSubscriptionPayloadForTest(parsed);
      final subscription = Subscription(
        id: 'sub',
        name: 'Sub',
        url: 'file:///sub',
        outbounds: payload.outbounds.map(Outbound.fromMap).toList(),
        groups: payload.groups.map(SubscriptionGroup.fromMap).toList(),
      );
      final backups = subscription.groups
          .expand((group) => group.fallbackOutboundTags)
          .toSet();
      expect(backups, hasLength(2));
      final profiles = subscription.groups
          .where((group) => group.config[xrayProfileKey] == true)
          .toList();
      final config = _defaultBuilder(
        subscription,
        selectedProxyTag: profiles.first.tag,
        capabilities: LibboxCapabilities.parseOrLegacy(
          '{"api_version":1,"supports_provider_profiles":true}',
        ),
      ).build();
      final runtime = (config['outbounds'] as List)
          .cast<Map<String, dynamic>>();
      expect(runtime.map((outbound) => outbound['tag']), containsAll(backups));
      for (final route in runtime.where(
        (outbound) => outbound['type'] == xrayProfileBalancerType,
      )) {
        expect((route['outbounds'] as List).where(backups.contains), isEmpty);
        expect(backups, contains(route['fallback']));
      }
      final select = runtime.singleWhere(
        (outbound) => outbound['tag'] == 'select',
      );
      expect(select['default'], profiles.first.tag);
      final cache = buildProxyCache(
        ProxyCacheBuildInput(
          subscription: subscription,
          selectedProxyTag: profiles.first.tag,
          lowestLatency: null,
          runtimeLowestOutboundTag: null,
          runtimeLowestSelections: const {},
          urlTestInFlight: false,
          runtimeLatencies: const {},
          unavailableLatencyTags: const {},
          latencyErrors: const {},
          runtimeGroupSelections: const {},
          markAllServersRussia: false,
        ),
      );
      expect(
        cache.activeProxies.where((proxy) => backups.contains(proxy.tag)),
        isEmpty,
      );
      expect(
        cache.activeProxies.where(
          (proxy) => proxy.displayName == 'reserve-extra',
        ),
        isEmpty,
      );
    },
  );
  test('provider auto is default but members can be selected explicitly', () {
    final parsed = SubscriptionParser.parse(
      jsonEncode({
        'remarks': 'Provider auto',
        'routing': {
          'rules': [
            {'balancerTag': 'auto'},
          ],
          'balancers': [
            {
              'tag': 'auto',
              'selector': ['cand-'],
              'strategy': {'type': 'leastPing'},
            },
          ],
        },
        'outbounds': [
          _xrayVlessOutbound('cand-01', 'one.example'),
          _xrayVlessOutbound('cand-02', 'two.example'),
        ],
      }),
    );
    final payload = SubscriptionStore.buildSubscriptionPayloadForTest(parsed);
    final subscription = Subscription(
      id: 'sub',
      name: 'Sub',
      url: 'file:///sub',
      outbounds: payload.outbounds.map(Outbound.fromMap).toList(),
      groups: payload.groups.map(SubscriptionGroup.fromMap).toList(),
      showGroupMembers: true,
    );
    final group = subscription.groups.singleWhere(
      (group) => group.config[xrayProfileKey] == true,
    );
    final config = _defaultBuilder(
      subscription,
      selectedProxyTag: 'cand-01',
    ).build();
    final outbounds = (config['outbounds'] as List)
        .cast<Map<String, dynamic>>();
    final select = outbounds.singleWhere(
      (outbound) => outbound['tag'] == 'select',
    );
    expect(select['outbounds'], [group.tag, 'cand-01', 'cand-02']);
    expect(select['default'], 'cand-01');
    final automatic =
        (_defaultBuilder(subscription).build()['outbounds'] as List)
            .cast<Map<String, dynamic>>()
            .singleWhere((node) => node['tag'] == 'select');
    expect(automatic['default'], group.tag);
    expect(
      outbounds.map((outbound) => outbound['tag']),
      containsAll(group.outboundTags),
    );
    final input = ProxyCacheBuildInput(
      subscription: subscription,
      selectedProxyTag: group.tag,
      lowestLatency: null,
      runtimeLowestOutboundTag: null,
      runtimeLowestSelections: const {},
      urlTestInFlight: false,
      runtimeLatencies: const {'cand-01': 200, 'cand-02': 50},
      unavailableLatencyTags: const {},
      latencyErrors: const {},
      runtimeGroupSelections: {group.tag: 'cand-01'},
      markAllServersRussia: false,
    );
    for (final cache in [buildProxyCache(input), buildHomeProxyCache(input)]) {
      final proxy = cache.displayProxy!;
      expect(proxy.tag, group.tag);
      expect(proxy.displayName, 'Provider auto');
      expect(
        proxy.latency,
        200,
      ); // Actual selection, not the minimum measurement.
      expect(proxy.membersSelectable, isTrue);
      expect(proxy.protocolLabel, isNot(contains('cand-')));
      expect(proxy.selectedChildName, 'cand-01');
    }
    expect(buildProxyCache(input).activeProxies.map((proxy) => proxy.tag), [
      group.tag,
    ]);
  });

  test('hides only a singleton group that represents its own named server', () {
    for (final (name, expandable) in [
      ('Sweden', false),
      ('Auto Sweden', true),
    ]) {
      final parsed = SubscriptionParser.parse(
        jsonEncode({
          'remarks': 'Sweden',
          'outbounds': [_xrayVlessOutbound('proxy', 'proxy.example')],
          'routing': {
            'rules': [
              {'outboundTag': 'proxy'},
            ],
          },
        }),
      );
      final payload = SubscriptionStore.buildSubscriptionPayloadForTest(parsed);
      final group = SubscriptionGroup.fromMap(
        payload.groups.single,
      ).copyWith(name: name);
      final input = ProxyCacheBuildInput(
        subscription: Subscription(
          id: 'sub',
          name: 'Sub',
          url: 'file:///sub',
          outbounds: payload.outbounds.map(Outbound.fromMap).toList(),
          groups: [group],
        ),
        selectedProxyTag: group.tag,
        lowestLatency: null,
        runtimeLowestOutboundTag: null,
        runtimeLowestSelections: const {},
        urlTestInFlight: false,
        runtimeLatencies: const {},
        unavailableLatencyTags: const {},
        latencyErrors: const {},
        runtimeGroupSelections: const {},
        markAllServersRussia: false,
      );
      for (final cache in [
        buildProxyCache(input),
        buildHomeProxyCache(input),
      ]) {
        expect(cache.displayProxy?.tag, group.tag);
        expect(cache.displayProxy?.membersSelectable, expandable);
      }
    }
  });

  test(
    'resolves Xray detours after tag renaming and rejects broken chains',
    () {
      Map<String, dynamic> node(
        String name, {
        String? via,
        bool legacy = false,
      }) => {
        'tag': name,
        'protocol': 'vless',
        'settings': {
          'address': 'proxy.example',
          'port': 443,
          'id': '00000000-0000-0000-0000-000000000001',
        },
        if (via != null && legacy) 'proxySettings': {'tag': via},
        if (via != null && !legacy)
          'streamSettings': {
            'network': 'tcp',
            'sockopt': {'dialerProxy': via},
          },
      };
      final result = SubscriptionParser.parse(
        jsonEncode([
          {
            'outbounds': [
              node('Top Proxy', via: 'Middle Proxy'),
              node('Middle Proxy', via: 'Exit Proxy', legacy: true),
              node('Exit Proxy'),
              node('Cycle A', via: 'Cycle B'),
              node('Cycle B', via: 'Cycle A'),
              node('Cycle Dependent', via: 'Cycle A'),
              node('Missing', via: 'Foreign Outbound'),
            ],
          },
          {
            'outbounds': [node('Foreign Outbound')],
          },
        ]),
      );

      final payload = SubscriptionStore.buildSubscriptionPayloadForTest(result);
      final configs = {
        for (final node in payload.outbounds)
          node['tag']: node['config'] as Map,
      };
      expect(configs.keys, [
        'top-proxy',
        'middle-proxy',
        'exit-proxy',
        'foreign-outbound',
      ]);
      expect(configs['top-proxy']?['detour'], 'middle-proxy');
      expect(configs['middle-proxy']?['detour'], 'exit-proxy');
      expect(
        result.warnings.where((warning) => warning.contains('cycle')),
        hasLength(3),
      );
      expect(
        result.warnings.where((warning) => warning.contains('missing')),
        hasLength(1),
      );
    },
  );

  test('parses Xray balancer as a proxy group', () {
    final content = jsonEncode({
      'remarks': '🇪🇺 Авто | Самый быстрый',
      'routing': {
        'balancers': [
          {
            'tag': 'Auto_Balancer',
            'selector': ['proxy'],
            'strategy': {
              'type': 'leastPing',
              'settings': {'maxRTT': '500ms'},
            },
            'fallbackTag': 'direct',
          },
        ],
      },
      'burstObservatory': {
        'pingConfig': {
          'timeout': '5s',
          'interval': '30s',
          'concurrency': 12,
          'destination': 'http://www.gstatic.com/generate_204',
        },
        'subjectSelector': ['proxy'],
      },
      'outbounds': [
        _xrayVlessOutbound('proxy', 'one.example.com'),
        _xrayVlessOutbound('proxy-2', 'two.example.com'),
        _xrayVlessOutbound('other', 'other.example.com'),
        {'protocol': 'freedom', 'tag': 'direct'},
      ],
    });

    final result = SubscriptionParser.parse(content);

    expect(result.outbounds, hasLength(3));
    expect(result.groups, hasLength(2));
    final balancer = result.groups.first;
    expect(balancer.name, 'Авто | Самый быстрый');
    expect(balancer.countryCode, 'EU');
    expect(balancer.sourceTag, 'Auto_Balancer');
    expect(balancer.sourceOutboundTags, ['proxy', 'proxy-2']);
    expect(balancer.url, 'http://www.gstatic.com/generate_204');
    expect(balancer.intervalSeconds, 30);
    expect(balancer.timeoutSeconds, isNull);
    expect(balancer.concurrency, isNull);
    expect(balancer.unavailableCheckIntervalSeconds, isNull);

    final payload = SubscriptionStore.buildSubscriptionPayloadForTest(result);
    expect(payload.groups.last['name'], 'Авто | Самый быстрый');
    expect(payload.groups.last['country'], 'EU');
  });

  test('keeps a one-member Xray balancer through runtime config', () {
    final result = SubscriptionParser.parse(
      jsonEncode({
        'remarks': 'Single fallback',
        'routing': {
          'rules': [
            {'balancerTag': 'Single_Balancer'},
          ],
          'balancers': [
            {
              'tag': 'Single_Balancer',
              'selector': ['only-proxy'],
              'strategy': {'type': 'leastPing'},
            },
          ],
        },
        'outbounds': [_xrayVlessOutbound('only-proxy', 'only.example.com')],
      }),
    );
    final payload = SubscriptionStore.buildSubscriptionPayloadForTest(result);

    expect(result.groups, hasLength(2));
    expect(result.groups.first.sourceOutboundTags, ['only-proxy']);
    expect(payload.groups, hasLength(2));
    expect(payload.groups.first['outbounds'], hasLength(1));

    final subscription = Subscription(
      id: 'single-group',
      name: 'Single group',
      url: 'https://example.com/sub',
      outbounds: payload.outbounds.map(Outbound.fromMap).toList(),
      groups: payload.groups.map(SubscriptionGroup.fromMap).toList(),
    );
    final config = _defaultBuilder(subscription).build();
    final balancer = subscription.groups.first;
    final groupTag = balancer.tag;
    final runtimeGroup = (config['outbounds'] as List)
        .cast<Map<String, dynamic>>()
        .singleWhere((outbound) => outbound['tag'] == groupTag);

    expect(runtimeGroup['type'], 'urltest');
    expect(runtimeGroup['outbounds'], balancer.outboundTags);
  });

  test('parses grouped Xray subscription array', () {
    final content = jsonEncode([
      {
        'remarks': 'EU Auto Balancer',
        'balancers': [
          {
            'tag': 'Auto_EU_Balancer',
            'selector': ['eu-proxy'],
            'strategy': {'type': 'leastPing'},
          },
        ],
        'outbounds': [
          _xrayVlessOutbound('eu-proxy', 'eu1.example.com'),
          _xrayVlessOutbound('eu-proxy-2', 'eu2.example.com'),
          _xrayVlessOutbound('eu-proxy-3', 'eu3.example.com'),
          _xrayVlessOutbound('eu-proxy-4', 'eu4.example.com'),
          {'protocol': 'freedom', 'tag': 'direct'},
        ],
      },
      {
        'remarks': 'US Auto Balancer',
        'routing': {
          'balancers': [
            {
              'tag': 'Auto_US_Balancer',
              'selector': ['us-proxy'],
              'strategy': {'type': 'leastPing'},
            },
          ],
        },
        'outbounds': [
          _xrayVlessOutbound('us-proxy', 'us1.example.com'),
          _xrayVlessOutbound('us-proxy-2', 'us2.example.com'),
          _xrayVlessOutbound('us-proxy-3', 'us3.example.com'),
          _xrayVlessOutbound('us-proxy-4', 'us4.example.com'),
          {'protocol': 'freedom', 'tag': 'direct'},
        ],
      },
      {
        'remarks': 'DE Single',
        'outbounds': [_xrayVlessOutbound('de-single', 'de.example.com')],
      },
      {
        'remarks': 'JP Single',
        'outbounds': [_xrayVlessOutbound('jp-single', 'jp.example.com')],
      },
    ]);

    final result = SubscriptionParser.parse(content);
    final payload = SubscriptionStore.buildSubscriptionPayloadForTest(result);

    expect(result.outbounds, hasLength(10));
    final profiles = result.groups.where(
      (group) => group.config[xrayProfileKey] == true,
    );
    expect(profiles.map((group) => group.name), [
      'EU Auto Balancer',
      'US Auto Balancer',
    ]);
    expect(payload.groups, hasLength(4));
    expect(payload.groups.first['outbounds'], hasLength(4));
    expect(payload.groups.last['outbounds'], hasLength(4));
    final subscription = Subscription(
      id: 'grouped',
      name: 'Grouped',
      url: '',
      outbounds: payload.outbounds.map(Outbound.fromMap).toList(),
      groups: payload.groups.map(SubscriptionGroup.fromMap).toList(),
    );
    final plan = _defaultBuilder(
      subscription,
      selectedProxyTag: lowestProxyTag,
      capabilities: LibboxCapabilities.parseOrLegacy(
        '{"api_version":1,"supports_provider_profiles":true}',
      ),
    ).build();
    final nodes = (plan['outbounds'] as List).cast<Map<String, dynamic>>();
    expect(nodes.first['default'], lowestProxyTag);
    final fastest = nodes.singleWhere((node) => node['tag'] == lowestProxyTag);
    final catalog = ProxySelectionCatalog(
      subscription.outbounds,
      subscription.groups,
    );
    expect(fastest['outbounds'], catalog.candidateTags);
    expect(fastest['outbounds'], hasLength(4));
  });

  test('keeps Xray balancer members scoped to their source config', () {
    final content = jsonEncode([
      {
        'remarks': 'Auto group',
        'routing': {
          'balancers': [
            {
              'tag': 'Auto_Balancer',
              'selector': ['proxy'],
              'strategy': {'type': 'leastPing'},
            },
          ],
        },
        'outbounds': [
          _xrayVlessOutbound('proxy', 'group-1.example.com'),
          _xrayVlessOutbound('proxy-2', 'group-2.example.com'),
        ],
      },
      {
        'remarks': 'Single one',
        'outbounds': [_xrayVlessOutbound('proxy', 'single-1.example.com')],
      },
      {
        'remarks': 'Single two',
        'outbounds': [_xrayVlessOutbound('proxy', 'single-2.example.com')],
      },
    ]);

    final result = SubscriptionParser.parse(content);
    final payload = SubscriptionStore.buildSubscriptionPayloadForTest(result);

    expect(result.outbounds, hasLength(4));
    expect(result.groups, hasLength(2));
    expect(result.groups.first.sourceOutboundTags, ['proxy', 'proxy-2']);
    expect(payload.groups, hasLength(2));
    expect(payload.groups.first['outbounds'], hasLength(2));
  });

  test('does not mix duplicate Xray source tags across separate groups', () {
    final content = jsonEncode([
      {
        'remarks': 'EU Auto',
        'routing': {
          'balancers': [
            {
              'tag': 'Auto_Balancer',
              'selector': ['proxy'],
              'strategy': {'type': 'leastPing'},
            },
          ],
        },
        'outbounds': [
          _xrayVlessOutbound('proxy-1', 'eu1.example.com'),
          _xrayVlessOutbound('proxy-2', 'eu2.example.com'),
        ],
      },
      {
        'remarks': 'US Auto',
        'routing': {
          'balancers': [
            {
              'tag': 'Auto_Balancer',
              'selector': ['proxy'],
              'strategy': {'type': 'leastPing'},
            },
          ],
        },
        'outbounds': [
          _xrayVlessOutbound('proxy-1', 'us1.example.com'),
          _xrayVlessOutbound('proxy-2', 'us2.example.com'),
        ],
      },
    ]);

    final result = SubscriptionParser.parse(content);
    final payload = SubscriptionStore.buildSubscriptionPayloadForTest(result);
    final serverByTag = {
      for (final outbound in payload.outbounds)
        outbound['tag'] as String:
            (outbound['config'] as Map)['server'] as String,
    };

    expect(result.groups, hasLength(4));
    expect(payload.groups, hasLength(4));

    final firstGroupServers = (payload.groups.first['outbounds'] as List)
        .map((tag) => serverByTag[tag])
        .toList(growable: false);
    final secondGroupServers = (payload.groups.last['outbounds'] as List)
        .map((tag) => serverByTag[tag])
        .toList(growable: false);

    expect(firstGroupServers, ['eu1.example.com', 'eu2.example.com']);
    expect(secondGroupServers, ['us1.example.com', 'us2.example.com']);
    expect(
      (payload.groups.first['outbounds'] as List).toSet().intersection(
        (payload.groups.last['outbounds'] as List).toSet(),
      ),
      isEmpty,
    );
  });

  test('resolves parsed group source tags to generated outbound tags', () {
    final result = SubscriptionParser.parse(
      jsonEncode({
        'remarks': 'Auto fastest',
        'routing': {
          'balancers': [
            {
              'tag': 'Auto_Balancer',
              'selector': ['proxy'],
              'strategy': {'type': 'leastPing'},
            },
          ],
        },
        'outbounds': [
          _xrayVlessOutbound('proxy', 'one.example.com'),
          _xrayVlessOutbound('proxy-2', 'two.example.com'),
        ],
      }),
    );

    final payload = SubscriptionStore.buildSubscriptionPayloadForTest(result);

    expect(payload.warnings, isEmpty);
    expect(payload.outbounds, hasLength(2));
    expect(payload.groups, hasLength(2));
    final outboundTags = payload.outbounds
        .map((entry) => entry['tag'])
        .toList(growable: false);
    expect(payload.groups.first['outbounds'], outboundTags);
    expect(payload.groups.first['tag'], 'group-auto-balancer');
  });

  test(
    'imports one Xray profile with TCP and UDP balancers and a fallback',
    () {
      Map<String, dynamic> providerProfile(String scope) => {
        'remarks': 'Provider $scope',
        'routing': {
          'rules': [
            {'network': 'tcp', 'balancerTag': 'lb_tier3'},
            {'network': 'udp', 'balancerTag': 'lb_tier3-udp'},
          ],
          'balancers': [
            {
              'tag': 'lb_tier3',
              'selector': ['rfb-tcp'],
              'strategy': {'type': 'leastPing'},
              'fallbackTag': 'fallback',
            },
            {
              'tag': 'lb_tier3-udp',
              'selector': ['rfb-udp'],
              'strategy': {
                'type': 'roundRobin',
                'settings': {
                  'costs': [
                    {'match': 'rfb-udp', 'value': 23},
                  ],
                },
              },
            },
          ],
        },
        'outbounds': [
          _xrayVlessOutbound('rfb-tcp-1', 'tcp1-$scope.example'),
          _xrayVlessOutbound('rfb-tcp-2', 'tcp2-$scope.example'),
          _xrayVlessOutbound('rfb-udp', 'udp-$scope.example'),
          _xrayVlessOutbound('fallback', 'reserve-$scope.example'),
        ],
      };
      final raw = jsonEncode([
        providerProfile('one'),
        providerProfile('two'),
        {
          'remarks': 'Standalone',
          'outbounds': [_xrayVlessOutbound('rfb-tcp-1', 'standalone.example')],
        },
      ]);
      final parsed = SubscriptionParser.parse(raw);
      final payload = SubscriptionStore.buildSubscriptionPayloadForTest(parsed);
      expect(payload.warnings, isEmpty);
      final subscription = Subscription(
        id: 'sub',
        name: 'Sub',
        url: 'file:///sub',
        rawContent: raw,
        outbounds: payload.outbounds.map(Outbound.fromMap).toList(),
        groups: payload.groups.map(SubscriptionGroup.fromMap).toList(),
      );
      final catalog = ProxySelectionCatalog(
        subscription.outbounds,
        subscription.groups,
      );
      expect(catalog.groups.map((group) => group.name), [
        'Provider one',
        'Provider two',
      ]);
      expect(catalog.standaloneOutbounds.single.name, 'Standalone');
      expect(catalog.groups.map((group) => group.outboundTags.length), [4, 4]);
      final profile = catalog.groups.first;
      expect(
        SubscriptionServerCatalog(subscription).exportGroup(profile.tag),
        providerProfile('one'),
      );
      final aliases = (profile.config[xrayProfileSelectionAliasesKey] as List)
          .cast<String>();
      expect(aliases, ['group-lb-tier3', 'group-lb-tier3-udp']);
      expect(catalog.resolveSelection(aliases.last), profile.tag);
      final capabilities = LibboxCapabilities.parseOrLegacy(
        '{"api_version":1,"supports_provider_profiles":true}',
      );
      final config = _defaultBuilder(
        subscription.copyWith(
          proxyChains: [
            for (final (tag, detour) in [
              ('legacy-lowest-chain', 'lowest'),
              ('legacy-provider-chain', aliases.first),
              ('unknown-chain', 'unknown-detour'),
            ])
              SubscriptionProxyChain(
                tag: tag,
                name: tag,
                targetTag: catalog.standaloneOutbounds.single.tag,
                detourTag: detour,
              ),
          ],
        ),
        capabilities: capabilities,
      ).build();
      final outbounds = {
        for (final outbound
            in (config['outbounds'] as List).cast<Map<String, dynamic>>())
          outbound['tag']: outbound,
      };
      final runtime = outbounds[profile.tag]!;
      expect(outbounds['legacy-lowest-chain']!['detour'], profile.tag);
      expect(outbounds['legacy-provider-chain']!['detour'], profile.tag);
      expect(outbounds['unknown-chain'], isNull);
      expect(runtime['type'], xrayProfileType);
      expect(runtime['rules'], [
        {
          'network': ['tcp'],
          'outbound': aliases.first,
        },
        {
          'network': ['udp'],
          'outbound': aliases.last,
        },
      ]);
      expect(outbounds[aliases.first]!['strategy'], 'leastping');
      expect(outbounds[aliases.last]!['strategy'], 'roundrobin');
      expect(
        outbounds[outbounds[aliases.first]!['fallback']]!['server'],
        'reserve-one.example',
      );
      expect(outbounds[lowestProxyTag]!['outbounds'], catalog.candidateTags);
      expect(catalog.resolveSelection(lowestProxyTag), lowestProxyTag);
      expect(
        SingboxConfigBuilder.xrayProfileCompatibilityError(
          subscription,
          profile.tag,
          LibboxCapabilities.bundledLegacy,
        ),
        isNotNull,
      );
      expect(
        SingboxConfigBuilder.xrayProfileCompatibilityError(
          subscription,
          profile.tag,
          capabilities,
        ),
        isNull,
      );
      final legacyConfig = _defaultBuilder(
        subscription,
        selectedProxyTag: profile.tag,
        capabilities: LibboxCapabilities.bundledLegacy,
      ).build();
      final legacyOutbounds = (legacyConfig['outbounds'] as List)
          .cast<Map<String, dynamic>>();
      final selector = legacyOutbounds.singleWhere((o) => o['tag'] == 'select');
      expect(selector['default'], xrayProfileRejectTag);
      expect(selector['outbounds'], isNot(contains(profile.tag)));
      expect(selector['outbounds'], isNot(contains(lowestProxyTag)));
      expect(
        selector['outbounds'],
        contains(catalog.standaloneOutbounds.single.tag),
      );
    },
  );

  test('keeps a working profile when a provider ad-list cannot be loaded', () {
    final parsed = SubscriptionParser.parse(
      jsonEncode({
        'remarks': 'Provider',
        'routing': {
          'rules': [
            {
              'domain': ['geosite:category-ads-all'],
              'outboundTag': 'deny',
            },
            {
              'domain': ['geosite:category-ads', 'full:ads.example'],
              'outboundTag': 'deny',
            },
            {'outboundTag': 'proxy'},
          ],
        },
        'outbounds': [
          _xrayVlessOutbound('proxy', 'proxy.example'),
          {'tag': 'deny', 'protocol': 'blackhole'},
        ],
      }),
    );
    expect(
      parsed.warnings,
      contains(contains('ad filter; site data unavailable')),
    );
    final payload = SubscriptionStore.buildSubscriptionPayloadForTest(parsed);
    final subscription = Subscription(
      id: 'sub',
      name: 'Sub',
      url: 'file:///sub',
      outbounds: payload.outbounds.map(Outbound.fromMap).toList(),
      groups: payload.groups.map(SubscriptionGroup.fromMap).toList(),
    );
    final profile = subscription.groups.single;
    final capabilities = LibboxCapabilities.parseOrLegacy(
      '{"api_version":1,"supports_provider_profiles":true}',
    );
    expect(
      SingboxConfigBuilder.xrayProfileCompatibilityError(
        subscription,
        profile.tag,
        capabilities,
      ),
      isNull,
    );
    final config = _defaultBuilder(
      subscription,
      capabilities: capabilities,
    ).build();
    final outbounds = (config['outbounds'] as List)
        .cast<Map<String, dynamic>>();
    final runtime = outbounds.singleWhere(
      (outbound) => outbound['tag'] == profile.tag,
    );
    expect(runtime['rules'], hasLength(1));
    final rule = (runtime['rules'] as List).single as Map<String, dynamic>;
    expect(rule['domain'], ['ads.example']);
    expect(
      outbounds.singleWhere(
        (outbound) => outbound['tag'] == rule['outbound'],
      )['type'],
      'block',
    );
  });

  test(
    'excludes a profile with unsupported proxy-routing data from selection',
    () {
      final parsed = SubscriptionParser.parse(
        jsonEncode({
          'remarks': 'Provider',
          'routing': {
            'rules': [
              {
                'domain': ['geosite:category-ads-all'],
                'outboundTag': 'proxy',
              },
              {'outboundTag': 'other'},
            ],
          },
          'outbounds': [
            _xrayVlessOutbound('proxy', 'proxy.example'),
            _xrayVlessOutbound('other', 'other.example'),
          ],
        }),
      );
      final payload = SubscriptionStore.buildSubscriptionPayloadForTest(parsed);
      final subscription = Subscription(
        id: 'sub',
        name: 'Sub',
        url: 'file:///sub',
        outbounds: payload.outbounds.map(Outbound.fromMap).toList(),
        groups: payload.groups.map(SubscriptionGroup.fromMap).toList(),
      );
      final profile = subscription.groups.single;
      final capabilities = LibboxCapabilities.parseOrLegacy(
        '{"api_version":1,"supports_provider_profiles":true}',
      );
      expect(
        SingboxConfigBuilder.xrayProfileCompatibilityError(
          subscription,
          profile.tag,
          capabilities,
        ),
        'unsupported domain route data',
      );
      final config = _defaultBuilder(
        subscription,
        selectedProxyTag: profile.tag,
        capabilities: capabilities,
      ).build();
      final outbounds = (config['outbounds'] as List)
          .cast<Map<String, dynamic>>();
      final selector = outbounds.singleWhere(
        (outbound) => outbound['tag'] == 'select',
      );
      expect(selector['default'], xrayProfileRejectTag);
      expect(selector['outbounds'], isNot(contains(profile.tag)));

      final member = subscription.outbounds.first.tag;
      final manualConfig = _defaultBuilder(
        subscription,
        selectedProxyTag: member,
        capabilities: capabilities,
      ).build();
      final manualSelector = (manualConfig['outbounds'] as List)
          .cast<Map<String, dynamic>>()
          .singleWhere((outbound) => outbound['tag'] == 'select');
      expect(manualSelector['default'], member);
      expect(manualSelector['outbounds'], isNot(contains(profile.tag)));
    },
  );

  test('Xray provider direct rules cannot override app routing', () {
    final parsed = SubscriptionParser.parse(
      jsonEncode({
        'remarks': 'Provider',
        'routing': {
          'rules': [
            {
              'domain': ['geosite:category-ru'],
              'outboundTag': 'provider-direct',
            },
            {'network': 'tcp', 'balancerTag': 'provider-proxy'},
          ],
          'balancers': [
            {
              'tag': 'provider-proxy',
              'selector': ['primary'],
              'strategy': {'type': 'leastPing'},
              'fallbackTag': 'provider-direct',
            },
          ],
        },
        'outbounds': [
          _xrayVlessOutbound('primary', 'primary.example'),
          {
            'tag': 'provider-direct',
            'protocol': 'freedom',
            'settings': {'domainStrategy': 'UseIPv4'},
          },
        ],
      }),
    );
    final payload = SubscriptionStore.buildSubscriptionPayloadForTest(parsed);
    final subscription = Subscription(
      id: 'sub',
      name: 'Sub',
      url: 'file:///sub',
      outbounds: payload.outbounds.map(Outbound.fromMap).toList(),
      groups: payload.groups.map(SubscriptionGroup.fromMap).toList(),
    );
    final config = _defaultBuilder(
      subscription,
      capabilities: LibboxCapabilities.parseOrLegacy(
        '{"api_version":1,"supports_provider_profiles":true}',
      ),
    ).build();
    final outbounds = (config['outbounds'] as List)
        .cast<Map<String, dynamic>>();
    final profile = outbounds.singleWhere((o) => o['type'] == xrayProfileType);
    final balancer = outbounds.singleWhere(
      (o) => o['type'] == xrayProfileBalancerType,
    );
    expect(profile['rules'], [
      {
        'network': ['tcp'],
        'outbound': balancer['tag'],
      },
    ]);
    final fallback = outbounds.singleWhere(
      (o) => o['tag'] == balancer['fallback'],
    );
    expect(fallback['type'], 'block');
  });

  test(
    'Xray profile keeps weighted members, suffix rules and regular probes',
    () {
      final parsed = SubscriptionParser.parse(
        jsonEncode({
          'remarks': 'Provider',
          'inbounds': [
            {'tag': 'socks', 'protocol': 'socks'},
            {'tag': 'http', 'protocol': 'http'},
          ],
          'observatory': {
            'probeUrl': 'https://probe.example/generate_204',
            'probeInterval': '2m',
            'subjectSelector': ['cand'],
          },
          'routing': {
            'rules': [
              {
                'domain': ['domain:target.example'],
                'balancerTag': 'price',
              },
              {
                'protocol': ['quic'],
                'outboundTag': 'block',
              },
              {
                'inboundTag': ['socks', 'http'],
                'network': 'tcp,udp',
                'balancerTag': 'price',
              },
            ],
            'balancers': [
              {
                'tag': 'price',
                'selector': ['cand'],
                'fallbackTag': 'cand-01',
                'strategy': {
                  'type': 'leastLoad',
                  'settings': {
                    'expected': 1,
                    'baselines': ['2s'],
                    'maxRTT': '2s',
                    'costs': [
                      {'match': 'cand-01', 'value': 0},
                      {'match': r'^cand-02$', 'regexp': true, 'value': 100000},
                    ],
                  },
                },
              },
            ],
          },
          'outbounds': [
            _xrayVlessOutbound('cand-01', 'first.example'),
            _xrayVlessOutbound('cand-02', 'second.example'),
            {'tag': 'block', 'protocol': 'blackhole'},
          ],
        }),
      );
      expect(parsed.warnings, isEmpty);
      final payload = SubscriptionStore.buildSubscriptionPayloadForTest(parsed);
      final subscription = Subscription(
        id: 'weighted',
        name: 'Provider',
        url: 'file:///provider',
        outbounds: payload.outbounds.map(Outbound.fromMap).toList(),
        groups: payload.groups.map(SubscriptionGroup.fromMap).toList(),
      );
      final tag = subscription.groups
          .singleWhere((group) => group.type == xrayProfileType)
          .tag;
      const oldContract = '{"api_version":1,"supports_provider_profiles":true}';
      const weightedContract =
          '{"api_version":1,"supports_provider_profiles":true,'
          '"supports_provider_balancer_costs":true}';
      for (final (contract, supported) in [
        (oldContract, false),
        (weightedContract, true),
      ]) {
        final capabilities = LibboxCapabilities.parseOrLegacy(contract);
        expect(
          SingboxConfigBuilder.xrayProfileCompatibilityError(
            subscription,
            tag,
            capabilities,
          ),
          supported ? isNull : contains('costs require a newer VPN core'),
        );
        final config = _defaultBuilder(
          subscription,
          selectedProxyTag: tag,
          capabilities: capabilities,
        ).build();
        final outbounds = (config['outbounds'] as List)
            .cast<Map<String, dynamic>>();
        final selector = outbounds.singleWhere(
          (outbound) => outbound['tag'] == 'select',
        );
        expect(selector['default'], supported ? tag : xrayProfileRejectTag);
        if (!supported) {
          expect(
            outbounds.any((outbound) => outbound.containsKey('costs')),
            isFalse,
          );
          continue;
        }
        final balancer = outbounds.singleWhere(
          (outbound) => outbound['type'] == xrayProfileBalancerType,
        );
        expect(balancer['source_tags'], {
          for (final node in subscription.outbounds)
            node.tag: node.config[xraySourceOutboundTagKey],
        });
        expect(balancer['url'], 'https://probe.example/generate_204');
        expect(balancer['interval'], '2m');
        expect(balancer['sampling'], 1);
        expect(balancer['fallback'], subscription.outbounds.first.tag);
        expect(balancer['costs'], [
          {'match': 'cand-01', 'regexp': false, 'value': 0},
          {'match': r'^cand-02$', 'regexp': true, 'value': 100000},
        ]);
        final profile = outbounds.singleWhere(
          (outbound) => outbound['tag'] == tag,
        );
        final rules = (profile['rules'] as List).cast<Map<String, dynamic>>();
        expect(rules.first['domain_suffix'], ['target.example']);
        expect(rules.last['protocol'], ['quic']);
        expect(profile['default'], balancer['tag']);
      }
    },
  );

  test(
    'Xray keeps automatic pools across local forwarders and direct DNS options',
    () {
      final parsed = SubscriptionParser.parse(
        jsonEncode({
          'inbounds': [
            {'tag': 'socks', 'protocol': 'socks'},
            {'tag': 'retry-in', 'protocol': 'tunnel'},
            {'tag': 'reserve-in', 'protocol': 'dokodemo-door'},
          ],
          'outbounds': [
            for (final tag in ['main-a', 'main-b', 'backup', 'last'])
              _xrayVlessOutbound(tag, '$tag.example'),
            {
              'tag': 'local',
              'protocol': 'freedom',
              'streamSettings': {
                'sockopt': {
                  'domainStrategy': 'ForceIPv4',
                  'happyEyeballs': {'tryDelayMs': 250},
                },
              },
            },
            {'tag': 'deny', 'protocol': 'block'},
            for (final tag in ['retry', 'reserve'])
              {
                'tag': tag,
                'protocol': 'loopback',
                'settings': {'inboundTag': '$tag-in'},
              },
          ],
          'burstObservatory': {
            'subjectSelector': ['main-', 'backup', 'last'],
            'pingConfig': {'interval': '45s', 'sampling': 2, 'timeout': '5s'},
          },
          'routing': {
            'domainStrategy': 'IPIfNonMatch',
            'rules': [
              {
                'inboundTag': ['retry-in'],
                'balancerTag': 'secondary',
              },
              {
                'inboundTag': ['reserve-in'],
                'balancerTag': 'tertiary',
              },
              {'network': 'udp', 'port': '443', 'outboundTag': 'deny'},
              {
                'domain': ['geosite:private', 'domain:example.org'],
                'outboundTag': 'local',
              },
              {
                'protocol': ['bittorrent'],
                'outboundTag': 'local',
              },
              {'network': 'tcp,udp', 'balancerTag': 'primary'},
            ],
            'balancers': [
              {
                'tag': 'primary',
                'selector': ['main-'],
                'strategy': {'type': 'roundRobin'},
                'fallbackTag': 'retry',
              },
              {
                'tag': 'secondary',
                'selector': ['backup'],
                'strategy': {'type': 'leastPing'},
                'fallbackTag': 'reserve',
              },
              {
                'tag': 'tertiary',
                'selector': ['last'],
                'strategy': {'type': 'leastLoad'},
                'fallbackTag': 'deny',
              },
            ],
          },
        }),
      );
      expect(parsed.warnings, isEmpty);
      final payload = SubscriptionStore.buildSubscriptionPayloadForTest(parsed);
      expect(payload.warnings, isEmpty);
      final sub = Subscription(
        id: 'auto',
        name: 'Auto',
        url: '',
        outbounds: payload.outbounds.map(Outbound.fromMap).toList(),
        groups: payload.groups.map(SubscriptionGroup.fromMap).toList(),
      );
      final tag = ProxySelectionCatalog(
        sub.outbounds,
        sub.groups,
      ).candidateTags.single;
      final caps = LibboxCapabilities.parseOrLegacy(
        '{"api_version":1,"supports_provider_profiles":true}',
      );
      expect(
        SingboxConfigBuilder.xrayProfileCompatibilityError(sub, tag, caps),
        isNull,
      );
      final config = _defaultBuilder(
        sub,
        selectedProxyTag: tag,
        capabilities: caps,
      ).build();
      final nodes = {
        for (final o
            in (config['outbounds'] as List).cast<Map<String, dynamic>>())
          o['tag']: o,
      };
      expect(nodes['select']!['default'], tag);
      final profile = nodes[tag]!;
      expect(profile['type'], xrayProfileType);
      final rule = (profile['rules'] as List).single as Map;
      expect(rule['network'], ['udp']);
      expect(rule['port'], [443]);
      expect(nodes[rule['outbound']]!['type'], 'block');
      final primary = nodes[profile['default']]!;
      final backup = nodes[primary['fallback']]!;
      final last = nodes[backup['fallback']]!;
      expect(primary['outbounds'], hasLength(2));
      expect(primary['interval'], '45s');
      expect(primary['sampling'], 2);
      expect(primary['strategy'], 'roundrobin');
      expect(backup['strategy'], 'leastping');
      expect(last['strategy'], 'leastload');
      expect(nodes[last['fallback']]!['type'], 'block');
    },
  );

  test(
    'Xray does not discard conditional routes through a chained freedom outbound',
    () {
      for (final extra in [
        {
          'streamSettings': {
            'sockopt': {'dialerProxy': 'node'},
          },
        },
        {
          'settings': {'redirect': 'proxy.example:443'},
        },
        {
          'proxySettings': {'tag': 'node'},
        },
      ]) {
        final parsed = SubscriptionParser.parse(
          jsonEncode({
            'outbounds': [
              _xrayVlessOutbound('node', 'server.example'),
              {'tag': 'local', 'protocol': 'direct', ...extra},
            ],
            'routing': {
              'rules': [
                {
                  'domain': ['geosite:private'],
                  'outboundTag': 'local',
                },
                {'network': 'tcp,udp', 'outboundTag': 'node'},
              ],
            },
          }),
        );
        expect(
          parsed.warnings.single,
          contains('unsupported domain route data'),
        );
      }
    },
  );

  test('Xray auto keeps a shared pool across app and loopback rules', () {
    final parsed = SubscriptionParser.parse(
      jsonEncode({
        'remarks': 'Auto',
        'outbounds': [
          _xrayVlessOutbound('alt-direct', 'first.example'),
          _xrayVlessOutbound('alt-direct-2', 'second.example'),
          {'tag': 'local', 'protocol': 'freedom'},
          {'tag': 'deny', 'protocol': 'blackhole'},
          {
            'tag': 'retry',
            'protocol': 'loopback',
            'settings': {'inboundTag': 'retry-in'},
          },
        ],
        'routing': {
          'domainStrategy': 'IPIfNonMatch',
          'rules': [
            {
              'domain': ['geosite:private'],
              'outboundTag': 'local',
            },
            {
              'inboundTag': ['retry-in'],
              'outboundTag': 'alt-direct-2',
            },
            {'network': 'UDP', 'port': 443, 'outboundTag': 'deny'},
            {
              'domain': ['geosite:proxy'],
              'balancerTag': 'pool',
            },
            {
              'ip': ['geoip:private'],
              'outboundTag': 'local',
            },
            {
              'inboundTag': ['socks', 'http'],
              'network': 'TCP,UDP',
              'balancerTag': 'pool',
            },
          ],
          'balancers': [
            {
              'tag': 'pool',
              'selector': ['alt-direct'],
              'strategy': {'type': 'leastPing'},
              'fallbackTag': 'retry',
            },
          ],
        },
      }),
    );
    expect(parsed.warnings, isEmpty);
    final payload = SubscriptionStore.buildSubscriptionPayloadForTest(parsed);
    expect(payload.warnings, isEmpty);
    final sub = Subscription(
      id: 'auto',
      name: 'Auto',
      url: '',
      outbounds: payload.outbounds.map(Outbound.fromMap).toList(),
      groups: payload.groups.map(SubscriptionGroup.fromMap).toList(),
    );
    final tag = ProxySelectionCatalog(
      sub.outbounds,
      sub.groups,
    ).automaticCandidates.single;
    final caps = LibboxCapabilities.parseOrLegacy(
      '{"api_version":1,"supports_provider_profiles":true}',
    );
    expect(
      SingboxConfigBuilder.xrayProfileCompatibilityError(sub, tag, caps),
      isNull,
    );
    final config = _defaultBuilder(
      sub,
      selectedProxyTag: tag,
      capabilities: caps,
    ).build();
    final nodes = {
      for (final o
          in (config['outbounds'] as List).cast<Map<String, dynamic>>())
        o['tag']: o,
    };
    expect(nodes['select']!['default'], tag);
    final profile = nodes[tag]!;
    final rule = (profile['rules'] as List).single as Map;
    expect(rule['network'], ['udp']);
    expect(rule['port'], [443]);
    expect(nodes[rule['outbound']]!['type'], 'block');
    final pool = nodes[profile['default']]!;
    expect(pool['strategy'], 'leastping');
    expect(pool['outbounds'], sub.outbounds.map((node) => node.tag).toList());
    expect(pool['fallback'], sub.outbounds.last.tag);
  });

  test('Xray maps a virtual inbound to its fallback balancer', () {
    final parsed = SubscriptionParser.parse(
      jsonEncode({
        'remarks': 'Provider profile',
        'inbounds': [
          {'tag': 'socks', 'protocol': 'socks'},
        ],
        'outbounds': [
          _xrayVlessOutbound('primary-1', 'primary.example'),
          _xrayVlessOutbound('reserve-1', 'reserve.example'),
          {
            'tag': 'retry-loop',
            'protocol': 'loopback',
            'settings': {'inboundTag': 'retry-in'},
          },
        ],
        'routing': {
          'rules': [
            {
              'inboundTag': ['retry-in'],
              'balancerTag': 'reserve-pool',
            },
            {'network': 'tcp,udp', 'balancerTag': 'primary-pool'},
          ],
          'balancers': [
            {
              'tag': 'primary-pool',
              'selector': ['primary-'],
              'fallbackTag': 'retry-loop',
            },
            {
              'tag': 'reserve-pool',
              'selector': ['reserve-'],
            },
          ],
        },
      }),
    );
    expect(parsed.warnings, isEmpty);
    final payload = SubscriptionStore.buildSubscriptionPayloadForTest(parsed);
    expect(payload.warnings, isEmpty);
    final subscription = Subscription(
      id: 'loopback-sub',
      name: 'Provider',
      url: 'file:///sub',
      outbounds: payload.outbounds.map(Outbound.fromMap).toList(),
      groups: payload.groups.map(SubscriptionGroup.fromMap).toList(),
    );
    final config = _defaultBuilder(
      subscription,
      capabilities: LibboxCapabilities.parseOrLegacy(
        '{"api_version":1,"supports_provider_profiles":true}',
      ),
    ).build();
    final outbounds = (config['outbounds'] as List)
        .cast<Map<String, dynamic>>();
    final primary = outbounds.singleWhere(
      (o) => o['tag'] == 'group-primary-pool',
    );
    final reserve = outbounds.singleWhere(
      (o) => o['tag'] == 'group-reserve-pool',
    );
    expect(primary['fallback'], reserve['tag']);
    expect(reserve['type'], xrayProfileBalancerType);
    expect(outbounds.any((o) => o['tag'] == 'retry-loop'), isFalse);
  });

  test('Xray loopback without a matching rule uses the default outbound', () {
    final parsed = SubscriptionParser.parse(
      jsonEncode({
        'outbounds': [
          _xrayVlessOutbound('reserve', 'reserve.example'),
          _xrayVlessOutbound('candidate', 'primary.example'),
          {
            'tag': 'retry',
            'protocol': 'loopback',
            'settings': {'inboundTag': 'retry-in'},
          },
        ],
        'routing': {
          'rules': [
            {
              'inboundTag': ['socks'],
              'balancerTag': 'pool',
            },
          ],
          'balancers': [
            {
              'tag': 'pool',
              'selector': ['candidate'],
              'fallbackTag': 'retry',
            },
          ],
        },
      }),
    );
    expect(parsed.warnings, isEmpty);
    final payload = SubscriptionStore.buildSubscriptionPayloadForTest(parsed);
    expect(payload.warnings, isEmpty);
    final pool = payload.groups
        .map(SubscriptionGroup.fromMap)
        .singleWhere((group) => group.config[xrayProfileBalancerKey] == true);
    final reserve = payload.outbounds
        .map(Outbound.fromMap)
        .singleWhere((outbound) => outbound.server == 'reserve.example');
    expect(pool.fallbackOutboundTags, [reserve.tag]);
    expect(pool.outboundTags, isNot(contains(reserve.tag)));
  });

  test('keeps provider URLTest tuning with a separate fastest group', () {
    const group = SubscriptionGroup(
      tag: 'group-auto',
      name: 'Auto group',
      outboundTags: ['leaf-1', 'leaf-2'],
      urlTestConfig: UrlTestConfig(
        url: 'http://www.gstatic.com/generate_204',
        method: 'setback',
        intervalSeconds: 30,
        timeoutSeconds: 6,
        concurrency: 4,
        unavailableCheckIntervalSeconds: 5,
      ),
    );
    const subscription = Subscription(
      id: 'sub',
      name: 'Sub',
      url: 'file:///sub.json',
      selectedProxyTag: 'group-auto',
      groups: [group],
      urlTestConfig: UrlTestConfig(
        url: 'https://subscription.example/generate_204',
        intervalSeconds: 77,
        timeoutSeconds: 8,
        concurrency: 9,
        unavailableCheckIntervalSeconds: 11,
      ),
      outbounds: [
        Outbound(
          tag: 'standalone',
          name: 'Standalone',
          config: {
            'type': 'vless',
            'server': 'standalone.example',
            'server_port': 443,
            'uuid': 'standalone-uuid',
          },
        ),
        Outbound(
          tag: 'leaf-1',
          name: 'Leaf 1',
          config: {
            'type': 'vless',
            'tag': 'leaf-1',
            'server': 'one.example.com',
            'server_port': 443,
            'uuid': 'uuid-1',
          },
        ),
        Outbound(
          tag: 'leaf-2',
          name: 'Leaf 2',
          config: {
            'type': 'vless',
            'tag': 'leaf-2',
            'server': 'two.example.com',
            'server_port': 443,
            'uuid': 'uuid-2',
          },
        ),
      ],
    );

    final plan = SingboxConfigBuilder(
      activeSubscription: subscription,
      selectedProxyTag: 'group-auto',
      vpnInboundEnabled: false,
      vpnMtu: 3400,
      vpnStrictRoute: true,
      vpnEnableIpv6: false,
      vpnTunImplementation: TunImplementationPreference.native,
      proxyInboundEnabled: false,
      proxyMixedListen: '127.0.0.1',
      proxyMixedPort: 1080,
      dnsDirectResolver: 'udp://1.1.1.1',
      dnsProxyResolver: 'https://dns.cloudflare.com/dns-query',
      urlTestUrl: 'https://www.gstatic.com/generate_204',
      urlTestIntervalSeconds: 180,
      urlTestTimeoutSeconds: 15,
      urlTestConcurrency: 30,
      urlTestUnavailableCheckIntervalSeconds: 5,
      blockLeaks: false,
      adBlockEnabled: false,
      useRussiaRouteData: false,
      bypassLocalNetwork: true,
      splitRoutingMode: SplitRoutingMode.disabled,
      splitRoutingPackages: const <String>[],
      logLevel: 'warning',
      tcpFastOpenEnabled: true,
      tcpMultiPathEnabled: false,
      tlsFragmentationMode: TlsFragmentationMode.disabled,
      interruptExistingConnections: true,
      urlTestStrictTolerance: true,
      markAllServersRussia: false,
    ).buildPlan();

    expect(plan.config['global'], {'urltest_concurrency_limit': 9});
    final outbounds = (plan.config['outbounds'] as List)
        .cast<Map<String, dynamic>>();
    final selector = outbounds.firstWhere((entry) => entry['tag'] == 'select');
    final groupUrltest = outbounds.firstWhere(
      (entry) => entry['tag'] == 'group-auto',
    );

    expect(selector['outbounds'], [
      'group-auto',
      'standalone',
      'leaf-1',
      'leaf-2',
      lowestProxyTag,
    ]);
    expect(selector['default'], 'group-auto');
    final fastest = outbounds.singleWhere(
      (entry) => entry['tag'] == lowestProxyTag,
    );
    expect(fastest['outbounds'], ['group-auto', 'standalone']);
    expect(fastest['url'], groupUrltest['url']);
    expect(fastest['method'], isNot('setback'));
    expect(
      outbounds.map((entry) => entry['tag']).toSet().intersection({
        'lowest-open',
        'lowest-free',
        'mixed',
      }),
      isEmpty,
    );
    expect(groupUrltest['outbounds'], ['leaf-1', 'leaf-2']);
    expect(groupUrltest['method'], 'setback');
    expect(groupUrltest['url'], 'https://subscription.example/generate_204');
    expect(groupUrltest['interval'], '77s');
    expect(groupUrltest['idle_timeout'], '77s');
    expect(groupUrltest['timeout'], '8s');
    expect(groupUrltest['concurrency'], 9);
    expect(groupUrltest['unavailable_check_interval'], '120s');
    expect(groupUrltest['tolerance'], 1);
    expect(groupUrltest['interrupt_exist_connections'], isFalse);
    expect(groupUrltest['interrupt_delay_threshold'], 300);

    final stableConfig = _defaultBuilder(
      subscription,
      capabilities: LibboxCapabilities.parseOrLegacy(
        '{"api_version":1,"core_version":"1.13.14-etonify",'
        '"supports_url_test_timeout":true,'
        '"supports_url_test_concurrency":true,'
        '"supports_url_test_deadline":true,'
        '"supports_url_test_force":true,'
        '"supports_config_check":true,'
        '"tun_stacks":["native","system"]}',
      ),
    ).build();
    expect(stableConfig, isNot(contains('global')));
    final stableOutbounds = (stableConfig['outbounds'] as List)
        .cast<Map<String, dynamic>>();
    expect(
      stableOutbounds.any((entry) => entry['tag'] == mixedProxyTag),
      isFalse,
    );
    expect(
      stableOutbounds.map((entry) => entry['tag']),
      contains(lowestProxyTag),
    );
    final stableGroup = stableOutbounds.firstWhere(
      (entry) => entry['tag'] == 'group-auto',
    );
    for (final legacyKey in const <String>[
      'timeout',
      'concurrency',
      'unavailable_check_interval',
      'interrupt_delay_threshold',
    ]) {
      expect(stableGroup, isNot(contains(legacyKey)));
    }
    expect(stableGroup, isNot(contains('method')));
    expect(stableGroup['url'], isNotEmpty);
    expect(stableGroup['interval'], isNotEmpty);
    expect(stableGroup['idle_timeout'], isNotEmpty);
    expect(stableGroup['tolerance'], 1);
  });

  test('keeps group-only detour clone out of top-level selector', () {
    const subscription = Subscription(
      id: 'sub',
      name: 'Sub',
      url: 'file:///sub.json',
      selectedProxyTag: 'lagom-server-0',
      groups: [
        SubscriptionGroup(
          tag: 'lagom-server-0',
          name: 'Lagom server',
          outboundTags: ['direct-leaf', 'wl-clone'],
          urlTestConfig: UrlTestConfig(method: 'setback'),
        ),
        SubscriptionGroup(
          tag: 'whitelist',
          name: 'Whitelist',
          outboundTags: ['wl-real-1', 'wl-real-2'],
        ),
      ],
      outbounds: [
        Outbound(
          tag: 'direct-leaf',
          name: 'Direct',
          config: {
            'type': 'vless',
            'tag': 'direct-leaf',
            'server': 'direct.example.com',
            'server_port': 443,
            'uuid': 'direct-uuid',
          },
        ),
        Outbound(
          tag: 'wl-clone',
          name: 'WL',
          config: {
            'type': 'vless',
            'tag': 'wl-clone',
            'server': 'direct.example.com',
            'server_port': 443,
            'uuid': 'direct-uuid',
            'detour': 'whitelist',
            '_group_only': true,
          },
        ),
        Outbound(
          tag: 'wl-real-1',
          name: 'WL Real 1',
          config: {
            'type': 'vless',
            'tag': 'wl-real-1',
            'server': 'wl1.example.com',
            'server_port': 443,
            'uuid': 'wl-1-uuid',
          },
        ),
        Outbound(
          tag: 'wl-real-2',
          name: 'WL Real 2',
          config: {
            'type': 'vless',
            'tag': 'wl-real-2',
            'server': 'wl2.example.com',
            'server_port': 443,
            'uuid': 'wl-2-uuid',
          },
        ),
      ],
    );

    final plan = _defaultBuilder(
      subscription,
      selectedProxyTag: 'lagom-server-0',
    ).buildPlan();
    final outbounds = (plan.config['outbounds'] as List)
        .cast<Map<String, dynamic>>();
    final selector = outbounds.firstWhere((entry) => entry['tag'] == 'select');
    final group = outbounds.firstWhere(
      (entry) => entry['tag'] == 'lagom-server-0',
    );
    final clone = outbounds.firstWhere((entry) => entry['tag'] == 'wl-clone');

    expect(selector['outbounds'], isNot(contains('wl-clone')));
    expect(selector['outbounds'], contains('lagom-server-0'));
    expect(selector['outbounds'], contains('whitelist'));
    expect(group['outbounds'], ['direct-leaf', 'wl-clone']);
    expect(clone, isNot(contains('_group_only')));
    expect(clone['detour'], 'whitelist');
  });

  test('subscription group urltest falls back to global settings', () {
    const group = SubscriptionGroup(
      tag: 'group-auto',
      name: 'Auto group',
      outboundTags: ['leaf-1', 'leaf-2'],
      urlTestConfig: UrlTestConfig(
        url: 'http://ignored-from-import.example/generate_204',
        intervalSeconds: 30,
        timeoutSeconds: 6,
        concurrency: 4,
        unavailableCheckIntervalSeconds: 5,
      ),
    );
    const subscription = Subscription(
      id: 'sub',
      name: 'Sub',
      url: 'file:///sub.json',
      selectedProxyTag: 'group-auto',
      groups: [group],
      outbounds: [
        Outbound(
          tag: 'leaf-1',
          name: 'Leaf 1',
          config: {
            'type': 'vless',
            'tag': 'leaf-1',
            'server': 'one.example.com',
            'server_port': 443,
            'uuid': 'uuid-1',
          },
        ),
        Outbound(
          tag: 'leaf-2',
          name: 'Leaf 2',
          config: {
            'type': 'vless',
            'tag': 'leaf-2',
            'server': 'two.example.com',
            'server_port': 443,
            'uuid': 'uuid-2',
          },
        ),
      ],
    );

    final plan = _defaultBuilder(
      subscription,
      selectedProxyTag: 'group-auto',
      urlTestUrl: 'https://global.example/generate_204',
      urlTestIntervalSeconds: 3600,
      urlTestTimeoutSeconds: 16,
      urlTestConcurrency: 31,
      urlTestUnavailableCheckIntervalSeconds: 12,
      urlTestStrictTolerance: true,
    ).buildPlan();

    final outbounds = (plan.config['outbounds'] as List)
        .cast<Map<String, dynamic>>();
    final groupUrltest = outbounds.firstWhere(
      (entry) => entry['tag'] == 'group-auto',
    );

    expect(groupUrltest['url'], 'https://global.example/generate_204');
    expect(groupUrltest['interval'], '3600s');
    expect(groupUrltest['idle_timeout'], '3600s');
    expect(groupUrltest['timeout'], '16s');
    expect(groupUrltest['concurrency'], 10);
    expect(groupUrltest['unavailable_check_interval'], '120s');
    expect(groupUrltest['tolerance'], 1);
    expect(plan.urlTestOutboundTags, ['leaf-1', 'leaf-2']);
    expect(plan.urlTestOutboundTags, isNot(contains('group-auto')));
  });

  test('does not build lowest proxies for a single outbound subscription', () {
    const subscription = Subscription(
      id: 'sub',
      name: 'Sub',
      url: 'file:///sub.json',
      selectedProxyTag: 'lowest',
      outbounds: [
        Outbound(
          tag: 'leaf-only',
          name: 'Leaf Only',
          config: {
            'type': 'vless',
            'tag': 'leaf-only',
            'server': 'one.example.com',
            'server_port': 443,
            'uuid': 'uuid-only',
          },
          info: OutboundInfo(latestPing: 124),
        ),
      ],
    );

    final cache = buildProxyCache(
      ProxyCacheBuildInput(
        subscription: subscription,
        selectedProxyTag: lowestProxyTag,
        lowestLatency: null,
        runtimeLowestOutboundTag: null,
        runtimeLowestSelections: const <String, String>{},
        urlTestInFlight: false,
        runtimeLatencies: const <String, int>{},
        unavailableLatencyTags: const <String>{},
        latencyErrors: const <String, String>{},
        runtimeGroupSelections: const <String, String>{},
        markAllServersRussia: false,
      ),
    );
    final plan = _defaultBuilder(
      subscription,
      selectedProxyTag: 'leaf-only',
    ).buildPlan();
    final outbounds = (plan.config['outbounds'] as List)
        .cast<Map<String, dynamic>>();
    final selector = outbounds.firstWhere((entry) => entry['tag'] == 'select');
    expect(cache.displayProxy?.tag, 'leaf-only');
    expect(cache.displayProxy?.latency, 124);
    expect(cache.activeProxies.map((proxy) => proxy.tag), ['leaf-only']);
    expect(selector['outbounds'], ['leaf-only']);
    expect(selector['default'], 'leaf-only');
    expect(
      outbounds.any((entry) => isLowestProxyTag(entry['tag'] as String)),
      isFalse,
    );
    expect(outbounds.any((entry) => entry['tag'] == mixedProxyTag), isFalse);
  });

  test('excludes legacy WireGuard servers from proxy cache and config', () {
    const subscription = Subscription(
      id: 'wireguard-sub',
      name: 'WireGuard',
      url: 'file:///wireguard.conf',
      selectedProxyTag: 'wireguard-node',
      outbounds: [
        Outbound(
          tag: 'wireguard-node',
          name: 'WireGuard node',
          config: {
            'type': 'wireguard',
            'tag': 'wireguard-node',
            'private_key': 'yGXGKezPjPNbRfHAJNmkDDT4hPsYRFJ+/GIOQ1kzIXM=',
            'address': ['10.0.0.2/32'],
            'peers': [
              {
                'address': 'wg.example.com',
                'port': 51820,
                'public_key': 'bmXOC+F1FxEMF9dyiK2H5/1SUtzH0JuVo51h2wPfgyo=',
                'allowed_ips': ['0.0.0.0/0', '::/0'],
                'persistent_keepalive_interval': '25s',
              },
            ],
          },
        ),
        Outbound(
          tag: 'vless-node',
          name: 'VLESS node',
          config: {
            'type': 'vless',
            'tag': 'vless-node',
            'server': 'vless.example.com',
            'server_port': 443,
            'uuid': '11111111-1111-1111-1111-111111111111',
          },
        ),
      ],
    );

    final cache = buildProxyCache(
      const ProxyCacheBuildInput(
        subscription: subscription,
        selectedProxyTag: 'wireguard-node',
        lowestLatency: null,
        runtimeLowestOutboundTag: null,
        runtimeLowestSelections: <String, String>{},
        urlTestInFlight: false,
        runtimeLatencies: <String, int>{},
        unavailableLatencyTags: <String>{},
        latencyErrors: <String, String>{},
        runtimeGroupSelections: <String, String>{},
        markAllServersRussia: false,
      ),
    );
    expect(cache.unsupportedWireGuardCount, 1);
    expect(cache.activeProxies.map((proxy) => proxy.tag), ['vless-node']);
    expect(cache.displayProxy?.tag, 'vless-node');

    final plan = _defaultBuilder(
      subscription,
      selectedProxyTag: 'wireguard-node',
    ).buildPlan();
    final config = plan.config;
    final outbounds = (config['outbounds'] as List)
        .cast<Map<String, dynamic>>();
    final selector = outbounds.firstWhere((entry) => entry['tag'] == 'select');
    expect(config.containsKey('endpoints'), isFalse);
    expect(selector['outbounds'], ['vless-node']);
    expect(selector['default'], 'vless-node');
    expect(outbounds.any((entry) => entry['tag'] == 'wireguard-node'), isFalse);
    expect(outbounds.any((entry) => entry['tag'] == lowestProxyTag), isFalse);
    expect(plan.urlTestOutboundTags, ['vless-node']);
  });

  test('applies TLS record fragmentation only to TLS proxy outbounds', () {
    const subscription = Subscription(
      id: 'sub',
      name: 'Sub',
      url: 'file:///sub.json',
      selectedProxyTag: 'tls-node',
      outbounds: [
        Outbound(
          tag: 'tls-node',
          name: 'TLS Node',
          config: {
            'type': 'vless',
            'tag': 'tls-node',
            'server': 'tls.example.com',
            'server_port': 443,
            'uuid': 'tls-uuid',
            'tls': {'enabled': true, 'server_name': 'tls.example.com'},
          },
        ),
        Outbound(
          tag: 'plain-node',
          name: 'Plain Node',
          config: {
            'type': 'vless',
            'tag': 'plain-node',
            'server': 'plain.example.com',
            'server_port': 80,
            'uuid': 'plain-uuid',
          },
        ),
      ],
    );

    final config = _defaultBuilder(
      subscription,
      selectedProxyTag: 'tls-node',
      tlsFragmentationMode: TlsFragmentationMode.record,
    ).build();
    final outbounds = (config['outbounds'] as List)
        .cast<Map<String, dynamic>>();
    final tlsNode = outbounds.firstWhere((entry) => entry['tag'] == 'tls-node');
    final plainNode = outbounds.firstWhere(
      (entry) => entry['tag'] == 'plain-node',
    );
    final direct = outbounds.firstWhere((entry) => entry['tag'] == 'direct');
    final tls = (tlsNode['tls'] as Map).cast<String, dynamic>();

    expect(tls['record_fragment'], isTrue);
    expect(tls.containsKey('fragment'), isFalse);
    expect(plainNode.containsKey('tls'), isFalse);
    expect(direct.containsKey('tls_fragment'), isFalse);
    expect(direct.containsKey('tls'), isFalse);
  });

  test('TLS fragment mode replaces record fragmentation', () {
    const subscription = Subscription(
      id: 'sub',
      name: 'Sub',
      url: 'file:///sub.json',
      selectedProxyTag: 'tls-node',
      outbounds: [
        Outbound(
          tag: 'tls-node',
          name: 'TLS Node',
          config: {
            'type': 'vless',
            'tag': 'tls-node',
            'server': 'tls.example.com',
            'server_port': 443,
            'uuid': 'tls-uuid',
            'tls': {'enabled': true, 'record_fragment': true},
          },
        ),
      ],
    );

    final config = _defaultBuilder(
      subscription,
      selectedProxyTag: 'tls-node',
      tlsFragmentationMode: TlsFragmentationMode.fragment,
    ).build();
    final outbounds = (config['outbounds'] as List)
        .cast<Map<String, dynamic>>();
    final tlsNode = outbounds.firstWhere((entry) => entry['tag'] == 'tls-node');
    final tls = (tlsNode['tls'] as Map).cast<String, dynamic>();

    expect(tls['fragment'], isTrue);
    expect(tls['fragment_fallback_delay'], '300ms');
    expect(tls.containsKey('record_fragment'), isFalse);
  });

  test('FakeIP is generated only for the full VPN TUN', () {
    const subscription = Subscription(
      id: 'fakeip-sub',
      name: 'FakeIP',
      url: 'file:///fakeip.json',
      outbounds: [
        Outbound(
          tag: 'node',
          name: 'Node',
          config: {
            'type': 'vless',
            'tag': 'node',
            'server': 'node.example.com',
            'server_port': 443,
            'uuid': 'node-uuid',
          },
        ),
      ],
    );

    final fullTunConfig = _defaultBuilder(
      subscription,
      vpnInboundEnabled: true,
      experimentalFakeIpEnabled: true,
    ).build();
    expect(fullTunConfig['experimental'], {
      'cache_file': {'enabled': true, 'store_fakeip': true},
    });
    final fullTunDns = (fullTunConfig['dns'] as Map).cast<String, dynamic>();
    final fullTunServers = (fullTunDns['servers'] as List)
        .cast<Map<dynamic, dynamic>>();
    final fullTunRules = (fullTunDns['rules'] as List)
        .cast<Map<dynamic, dynamic>>();

    expect(
      fullTunServers.any(
        (server) =>
            server['type'] == 'fakeip' &&
            server['tag'] == 'dns-fakeip' &&
            server['inet4_range'] == '198.18.0.0/15',
      ),
      isTrue,
    );
    final fakeIpRule = fullTunRules.firstWhere(
      (rule) => rule['server'] == 'dns-fakeip',
    );
    expect(fakeIpRule['query_type'], ['A']);
    expect(fullTunDns['final'], 'dns-remote');

    final splitTunConfig = _defaultBuilder(
      subscription,
      vpnInboundEnabled: true,
      experimentalFakeIpEnabled: true,
      splitRoutingMode: SplitRoutingMode.proxySelected,
      splitRoutingPackages: const ['com.example.app'],
    ).build();
    final splitTunDns = (splitTunConfig['dns'] as Map).cast<String, dynamic>();
    final splitTunServers = (splitTunDns['servers'] as List)
        .cast<Map<dynamic, dynamic>>();

    expect(
      splitTunServers.any((server) => server['tag'] == 'dns-fakeip'),
      isFalse,
    );
    expect(splitTunDns.containsKey('rules'), isFalse);
    expect(splitTunConfig['experimental'], isNull);
  });

  test('hides group-only chain hop from proxy list and lowest', () {
    const subscription = Subscription(
      id: 'sub',
      name: 'Sub',
      url: 'file:///sub.json',
      selectedProxyTag: 'chain-exit',
      outbounds: [
        Outbound(
          tag: 'first-hop',
          name: 'First Hop',
          config: {
            'type': 'vless',
            'tag': 'first-hop',
            'server': 'first.example.com',
            'server_port': 443,
            'uuid': 'first-uuid',
            '_group_only': true,
          },
        ),
        Outbound(
          tag: 'chain-exit',
          name: 'Chain Exit',
          config: {
            'type': 'socks',
            'tag': 'chain-exit',
            'server': 'exit.example.com',
            'server_port': 9909,
            'version': '5',
            'username': 'user',
            'password': 'pass',
            'detour': 'first-hop',
          },
        ),
      ],
    );

    final cache = buildProxyCache(
      const ProxyCacheBuildInput(
        subscription: subscription,
        selectedProxyTag: 'chain-exit',
        lowestLatency: null,
        runtimeLowestOutboundTag: null,
        runtimeLowestSelections: <String, String>{},
        urlTestInFlight: false,
        runtimeLatencies: <String, int>{},
        unavailableLatencyTags: <String>{},
        latencyErrors: <String, String>{},
        runtimeGroupSelections: <String, String>{},
        markAllServersRussia: false,
      ),
    );
    final plan = _defaultBuilder(
      subscription,
      selectedProxyTag: 'chain-exit',
    ).buildPlan();
    final outbounds = (plan.config['outbounds'] as List)
        .cast<Map<String, dynamic>>();
    final selector = outbounds.firstWhere((entry) => entry['tag'] == 'select');

    expect(cache.activeProxies.map((proxy) => proxy.tag), ['chain-exit']);
    expect(cache.totalTopLevelProxyCount, 1);
    expect(selector['outbounds'], ['chain-exit']);
    expect(outbounds.any((entry) => entry['tag'] == lowestProxyTag), isFalse);
    expect(outbounds.firstWhere((entry) => entry['tag'] == 'first-hop'), {
      'type': 'vless',
      'tag': 'first-hop',
      'server': 'first.example.com',
      'server_port': 443,
      'uuid': 'first-uuid',
      'tcp_fast_open': true,
      'tcp_multi_path': false,
    });
  });

  test('global TCP Fast Open is not injected into AnyTLS outbounds', () {
    const subscription = Subscription(
      id: 'anytls-tfo',
      name: 'AnyTLS',
      url: 'file:///anytls.json',
      selectedProxyTag: 'anytls-node',
      outbounds: [
        Outbound(
          tag: 'anytls-node',
          name: 'AnyTLS Node',
          config: {
            'type': 'anytls',
            'tag': 'anytls-node',
            'server': 'anytls.example.com',
            'server_port': 443,
            'password': 'secret',
            'tls': {'enabled': true, 'server_name': 'anytls.example.com'},
          },
        ),
      ],
    );

    final config = _defaultBuilder(subscription).build();
    final outbounds = (config['outbounds'] as List)
        .cast<Map<String, dynamic>>();
    final anytls = outbounds.firstWhere(
      (entry) => entry['tag'] == 'anytls-node',
    );

    expect(anytls.containsKey('tcp_fast_open'), isFalse);
  });

  test('ordinary TLS unsafe fingerprint falls back to standard TLS', () {
    const subscription = Subscription(
      id: 'unsafe-tls',
      name: 'Unsafe TLS',
      url: 'file:///unsafe-tls.json',
      selectedProxyTag: 'tls-node',
      outbounds: [
        Outbound(
          tag: 'tls-node',
          name: 'TLS Node',
          config: {
            'type': 'vless',
            'tag': 'tls-node',
            'server': 'tls.example.com',
            'server_port': 443,
            'uuid': 'tls-uuid',
            'tls': {
              'enabled': true,
              'server_name': 'tls.example.com',
              'utls': {'enabled': true, 'fingerprint': 'unsafe'},
            },
          },
        ),
      ],
    );

    final config = _defaultBuilder(subscription).build();
    final outbounds = (config['outbounds'] as List)
        .cast<Map<String, dynamic>>();
    final node = outbounds.firstWhere((entry) => entry['tag'] == 'tls-node');
    final tls = (node['tls'] as Map).cast<String, dynamic>();

    expect(tls.containsKey('utls'), isFalse);
  });

  test('Reality unsafe fingerprint is rejected before native startup', () {
    const subscription = Subscription(
      id: 'unsafe-reality',
      name: 'Unsafe Reality',
      url: 'file:///unsafe-reality.json',
      selectedProxyTag: 'valid-node',
      outbounds: [
        Outbound(
          tag: 'invalid-reality',
          name: 'Invalid Reality',
          config: {
            'type': 'vless',
            'tag': 'invalid-reality',
            'server': 'invalid.example.com',
            'server_port': 443,
            'uuid': 'invalid-uuid',
            'tls': {
              'enabled': true,
              'server_name': 'invalid.example.com',
              'utls': {'enabled': true, 'fingerprint': 'unsafe'},
              'reality': {
                'enabled': true,
                'public_key': 'public-key',
                'short_id': '0123456789abcdef',
              },
            },
          },
        ),
        Outbound(
          tag: 'valid-node',
          name: 'Valid Node',
          config: {
            'type': 'vless',
            'tag': 'valid-node',
            'server': 'valid.example.com',
            'server_port': 443,
            'uuid': 'valid-uuid',
          },
        ),
      ],
    );

    final plan = _defaultBuilder(subscription).buildPlan();
    final outbounds = (plan.config['outbounds'] as List)
        .cast<Map<String, dynamic>>();
    final selector = outbounds.firstWhere((entry) => entry['tag'] == 'select');

    expect(
      outbounds.any((entry) => entry['tag'] == 'invalid-reality'),
      isFalse,
    );
    expect(selector['outbounds'], isNot(contains('invalid-reality')));
    expect(plan.urlTestOutboundTags, isNot(contains('invalid-reality')));
  });

  test('startup validation reports every incompatible Reality fingerprint', () {
    const subscription = Subscription(
      id: 'startup-validation',
      name: 'Startup validation',
      url: 'file:///startup-validation.json',
      outbounds: [
        Outbound(
          tag: 'unsafe-reality',
          name: 'Unsafe Reality',
          config: {
            'type': 'vless',
            'server': 'unsafe.example.com',
            'server_port': 443,
            'uuid': 'unsafe-uuid',
            'tls': {
              'enabled': true,
              'utls': {'enabled': true, 'fingerprint': 'unsafe'},
              'reality': {
                'enabled': true,
                'public_key': 'thwa3P0vSbbPNr0n94LqAzpFJGwTX3bpIlTyrIis7S8',
              },
            },
          },
        ),
        Outbound(
          tag: 'hellogolang-reality',
          name: 'Hello Go Reality',
          config: {
            'type': 'vless',
            'server': 'hellogolang.example.com',
            'server_port': 443,
            'uuid': 'hellogolang-uuid',
            'tls': {
              'enabled': true,
              'utls': {'enabled': true, 'fingerprint': 'hellogolang'},
              'reality': {
                'enabled': true,
                'public_key': 'thwa3P0vSbbPNr0n94LqAzpFJGwTX3bpIlTyrIis7S8',
              },
            },
          },
        ),
        Outbound(
          tag: 'ordinary-unsafe-tls',
          name: 'Ordinary unsafe TLS',
          config: {
            'type': 'vless',
            'server': 'ordinary.example.com',
            'server_port': 443,
            'uuid': 'ordinary-uuid',
            'tls': {
              'enabled': true,
              'utls': {'enabled': true, 'fingerprint': 'unsafe'},
            },
          },
        ),
      ],
    );

    final result = validateStartupOutbounds(
      const StartupValidationInput(
        subscription: subscription,
        excludedOutboundTags: <String>{},
      ),
    );

    expect(result.startableCount, 1);
    expect(result.invalidOutbounds.map((outbound) => outbound.tag), [
      'unsafe-reality',
      'hellogolang-reality',
    ]);
    expect(
      result.invalidOutbounds.map((outbound) => outbound.reason),
      everyElement(contains('Reality')),
    );
  });

  test('legacy filtered automatic selection resolves to the first server', () {
    const subscription = Subscription(
      id: 'sub',
      name: 'Sub',
      url: 'file:///sub.json',
      selectedProxyTag: 'lowest-free',
      outbounds: [
        Outbound(
          tag: 'leaf-fi',
          name: 'Leaf FI',
          config: {
            'type': 'vless',
            'tag': 'leaf-fi',
            'server': 'fi.example.com',
            'server_port': 443,
            'uuid': 'uuid-fi',
          },
          info: OutboundInfo(country: 'FI'),
        ),
        Outbound(
          tag: 'leaf-ru',
          name: 'Leaf RU',
          config: {
            'type': 'vless',
            'tag': 'leaf-ru',
            'server': 'ru.example.com',
            'server_port': 443,
            'uuid': 'uuid-ru',
          },
          info: OutboundInfo(country: 'RU'),
        ),
        Outbound(
          tag: 'leaf-kz',
          name: 'Leaf KZ',
          config: {
            'type': 'vless',
            'tag': 'leaf-kz',
            'server': 'kz.example.com',
            'server_port': 443,
            'uuid': 'uuid-kz',
          },
          info: OutboundInfo(country: 'KZ'),
        ),
        Outbound(
          tag: 'leaf-us',
          name: 'Leaf US',
          config: {
            'type': 'vless',
            'tag': 'leaf-us',
            'server': 'us.example.com',
            'server_port': 443,
            'uuid': 'uuid-us',
          },
          info: OutboundInfo(country: 'US'),
        ),
      ],
    );

    final plan = _defaultBuilder(
      subscription,
      selectedProxyTag: 'lowest-free',
      useRussiaRouteData: true,
    ).buildPlan();
    final outbounds = (plan.config['outbounds'] as List)
        .cast<Map<String, dynamic>>();
    final selector = outbounds.firstWhere((entry) => entry['tag'] == 'select');
    expect(selector['default'], 'leaf-fi');
    expect(selector['outbounds'], [
      'leaf-fi',
      'leaf-ru',
      'leaf-kz',
      'leaf-us',
      lowestProxyTag,
    ]);
    expect(
      outbounds.map((entry) => entry['tag']).toSet().intersection({
        'lowest-open',
        'lowest-free',
        'mixed',
      }),
      isEmpty,
    );
  });

  test(
    'Russia override preserves the first server as the migrated default',
    () {
      const subscription = Subscription(
        id: 'sub',
        name: 'Sub',
        url: 'file:///sub.json',
        selectedProxyTag: 'lowest-open',
        markAllServersRussia: true,
        outbounds: [
          Outbound(
            tag: 'leaf-fi',
            name: 'Leaf FI',
            config: {
              'type': 'vless',
              'tag': 'leaf-fi',
              'server': 'fi.example.com',
              'server_port': 443,
              'uuid': 'uuid-fi',
            },
            info: OutboundInfo(country: 'FI'),
          ),
          Outbound(
            tag: 'leaf-us',
            name: 'Leaf US',
            config: {
              'type': 'vless',
              'tag': 'leaf-us',
              'server': 'us.example.com',
              'server_port': 443,
              'uuid': 'uuid-us',
            },
            info: OutboundInfo(country: 'US'),
          ),
        ],
      );

      final plan = _defaultBuilder(
        subscription,
        selectedProxyTag: 'lowest-open',
        useRussiaRouteData: true,
        markAllServersRussia: subscription.markAllServersRussia,
      ).buildPlan();
      final outbounds = (plan.config['outbounds'] as List)
          .cast<Map<String, dynamic>>();
      final selector = outbounds.firstWhere(
        (entry) => entry['tag'] == 'select',
      );
      expect(selector['default'], 'leaf-fi');
      expect(selector['outbounds'], ['leaf-fi', 'leaf-us', lowestProxyTag]);

      final cache = buildProxyCache(
        ProxyCacheBuildInput(
          subscription: subscription,
          selectedProxyTag: 'leaf-fi',
          lowestLatency: null,
          runtimeLowestOutboundTag: null,
          runtimeLowestSelections: <String, String>{},
          urlTestInFlight: false,
          runtimeLatencies: <String, int>{},
          unavailableLatencyTags: <String>{},
          latencyErrors: <String, String>{},
          runtimeGroupSelections: <String, String>{},
          markAllServersRussia: subscription.markAllServersRussia,
        ),
      );
      final leafFi = cache.activeProxies.firstWhere(
        (proxy) => proxy.tag == 'leaf-fi',
      );

      expect(leafFi.countryCode, 'RU');
    },
  );

  test('legacy mixed selection resolves to the first server', () {
    const subscription = Subscription(
      id: 'sub',
      name: 'Sub',
      url: 'file:///sub.json',
      selectedProxyTag: 'mixed',
      outbounds: [
        Outbound(
          tag: 'leaf-fi',
          name: 'Leaf FI',
          config: {
            'type': 'vless',
            'tag': 'leaf-fi',
            'server': 'fi.example.com',
            'server_port': 443,
            'uuid': 'uuid-fi',
          },
          info: OutboundInfo(country: 'FI'),
        ),
        Outbound(
          tag: 'leaf-ru',
          name: 'Leaf RU',
          config: {
            'type': 'vless',
            'tag': 'leaf-ru',
            'server': 'ru.example.com',
            'server_port': 443,
            'uuid': 'uuid-ru',
          },
          info: OutboundInfo(country: 'RU'),
        ),
        Outbound(
          tag: 'leaf-kz',
          name: 'Leaf KZ',
          config: {
            'type': 'vless',
            'tag': 'leaf-kz',
            'server': 'kz.example.com',
            'server_port': 443,
            'uuid': 'uuid-kz',
          },
          info: OutboundInfo(country: 'KZ'),
        ),
      ],
    );

    final plan = _defaultBuilder(
      subscription,
      selectedProxyTag: 'mixed',
      useRussiaRouteData: true,
    ).buildPlan();
    final config = plan.config;
    final outbounds = (config['outbounds'] as List)
        .cast<Map<String, dynamic>>();
    final selector = outbounds.firstWhere((entry) => entry['tag'] == 'select');
    final route = (config['route'] as Map).cast<String, dynamic>();
    final routeRules = (route['rules'] as List).cast<Map<String, dynamic>>();
    final ruleSets =
        (route['rule_set'] as List?)?.cast<Map<String, dynamic>>() ??
        const <Map<String, dynamic>>[];

    expect(selector['default'], 'leaf-fi');
    expect(outbounds.any((entry) => entry['tag'] == mixedProxyTag), isFalse);
    expect(route['final'], 'select');
    expect(
      ruleSets.map((entry) => entry['tag']).toSet().intersection({
        'telegram-services',
        'ru-ai-services',
      }),
      isEmpty,
    );
    expect(
      routeRules,
      isNot(
        contains(
          allOf([
            containsPair('rule_set', 'ru-ai-services'),
            containsPair('outbound', lowestProxyTag),
          ]),
        ),
      ),
    );
    expect(
      routeRules,
      contains(
        allOf([
          containsPair('rule_set', [
            'ru-geosite-ru-blocked',
            'ru-geoip-ru-blocked',
          ]),
          containsPair('outbound', 'select'),
        ]),
      ),
    );
  });

  test('uses group flag as fallback and selected child flag as priority', () {
    const subscription = Subscription(
      id: 'sub',
      name: 'Sub',
      url: 'file:///sub.json',
      selectedProxyTag: 'group-auto',
      groups: [
        SubscriptionGroup(
          tag: 'group-auto',
          name: 'Auto',
          country: 'EU',
          outboundTags: ['leaf-fi', 'leaf-us'],
        ),
      ],
      outbounds: [
        Outbound(
          tag: 'leaf-fi',
          name: 'Leaf FI',
          config: {
            'type': 'vless',
            'tag': 'leaf-fi',
            'server': 'fi.example.com',
            'server_port': 443,
            'uuid': 'uuid-fi',
          },
        ),
        Outbound(
          tag: 'leaf-us',
          name: 'Leaf US',
          config: {
            'type': 'vless',
            'tag': 'leaf-us',
            'server': 'us.example.com',
            'server_port': 443,
            'uuid': 'uuid-us',
          },
          info: OutboundInfo(country: 'US'),
        ),
      ],
    );

    final fallback = buildProxyCache(
      const ProxyCacheBuildInput(
        subscription: subscription,
        selectedProxyTag: 'group-auto',
        lowestLatency: null,
        runtimeLowestOutboundTag: null,
        runtimeLowestSelections: <String, String>{},
        urlTestInFlight: false,
        runtimeLatencies: <String, int>{},
        unavailableLatencyTags: <String>{},
        latencyErrors: <String, String>{},
        runtimeGroupSelections: <String, String>{},
        markAllServersRussia: false,
      ),
    );
    final fallbackGroup = fallback.activeProxies.firstWhere(
      (proxy) => proxy.tag == 'group-auto',
    );
    expect(fallbackGroup.countryCode, 'EU');

    final selectedChild = buildProxyCache(
      const ProxyCacheBuildInput(
        subscription: subscription,
        selectedProxyTag: 'group-auto',
        lowestLatency: null,
        runtimeLowestOutboundTag: null,
        runtimeLowestSelections: <String, String>{},
        urlTestInFlight: false,
        runtimeLatencies: <String, int>{},
        unavailableLatencyTags: <String>{},
        latencyErrors: <String, String>{},
        runtimeGroupSelections: <String, String>{'group-auto': 'leaf-us'},
        markAllServersRussia: false,
      ),
    );
    final selectedGroup = selectedChild.activeProxies.firstWhere(
      (proxy) => proxy.tag == 'group-auto',
    );
    expect(selectedGroup.countryCode, 'US');
  });

  test('fastest preserves the selected provider group and its latency', () {
    const subscription = Subscription(
      id: 'sub',
      name: 'Sub',
      url: 'file:///sub.json',
      selectedProxyTag: lowestProxyTag,
      groups: [
        SubscriptionGroup(
          tag: 'group-auto',
          name: 'Auto',
          country: 'EU',
          outboundTags: ['leaf-fi', 'leaf-us'],
          urlTestConfig: UrlTestConfig(method: 'setback'),
        ),
      ],
      outbounds: [
        Outbound(
          tag: 'standalone',
          name: 'Standalone',
          config: {
            'type': 'vless',
            'server': 'standalone.example',
            'server_port': 443,
            'uuid': 'standalone-uuid',
          },
        ),
        Outbound(
          tag: 'leaf-fi',
          name: 'Leaf FI',
          config: {
            'type': 'vless',
            'tag': 'leaf-fi',
            'server': 'fi.example.com',
            'server_port': 443,
            'uuid': 'uuid-fi',
          },
          info: OutboundInfo(country: 'FI'),
        ),
        Outbound(
          tag: 'leaf-us',
          name: 'Leaf US',
          config: {
            'type': 'vless',
            'tag': 'leaf-us',
            'server': 'us.example.com',
            'server_port': 443,
            'uuid': 'uuid-us',
          },
          info: OutboundInfo(country: 'US'),
        ),
      ],
    );

    final cache = buildProxyCache(
      const ProxyCacheBuildInput(
        subscription: subscription,
        selectedProxyTag: lowestProxyTag,
        lowestLatency: null,
        runtimeLowestOutboundTag: null,
        runtimeLowestSelections: <String, String>{lowestProxyTag: 'group-auto'},
        urlTestInFlight: false,
        runtimeLatencies: <String, int>{'leaf-us': 42},
        unavailableLatencyTags: <String>{},
        latencyErrors: <String, String>{},
        runtimeGroupSelections: <String, String>{'group-auto': 'leaf-us'},
        markAllServersRussia: false,
      ),
    );

    final active = cache.displayProxy!;
    expect(active.tag, lowestProxyTag);
    expect(active.selectedChildTag, 'group-auto');
    expect(active.countryCode, 'US');
    expect(active.latency, 42);
  });

  test('fastest uses only the current server latency', () {
    const subscription = Subscription(
      id: 'sub',
      name: 'Sub',
      url: 'file:///sub.json',
      selectedProxyTag: lowestProxyTag,
      outbounds: [
        Outbound(
          tag: 'leaf-fi',
          name: 'Finland',
          config: {
            'type': 'vless',
            'tag': 'leaf-fi',
            'server': 'fi.example.com',
            'server_port': 443,
            'uuid': 'uuid-fi',
          },
          info: OutboundInfo(country: 'FI'),
        ),
        Outbound(
          tag: 'leaf-fr',
          name: 'France',
          config: {
            'type': 'vless',
            'tag': 'leaf-fr',
            'server': 'fr.example.com',
            'server_port': 443,
            'uuid': 'uuid-fr',
          },
          info: OutboundInfo(country: 'FR'),
        ),
      ],
    );

    final cache = buildProxyCache(
      const ProxyCacheBuildInput(
        subscription: subscription,
        selectedProxyTag: lowestProxyTag,
        lowestLatency: 42,
        runtimeLowestOutboundTag: 'leaf-fr',
        runtimeLowestSelections: <String, String>{lowestProxyTag: 'leaf-fr'},
        urlTestInFlight: false,
        runtimeLatencies: <String, int>{'leaf-fi': 42},
        unavailableLatencyTags: <String>{},
        latencyErrors: <String, String>{},
        runtimeGroupSelections: <String, String>{},
        markAllServersRussia: false,
      ),
    );
    final active = cache.displayProxy!;
    expect(active.tag, lowestProxyTag);
    expect(active.selectedChildTag, 'leaf-fr');
    expect(active.latency, isNull);
    expect(active.latencyFresh, isFalse);
  });

  test('normalizes stored reality uTLS fingerprint before startup', () {
    const subscription = Subscription(
      id: 'sub',
      name: 'Sub',
      url: 'file:///sub.json',
      outbounds: [
        Outbound(
          tag: 'leaf',
          name: 'Leaf',
          config: {
            'type': 'vless',
            'tag': 'leaf',
            'server': 'one.example.com',
            'server_port': 443,
            'uuid': '7c6a5b3e-4f1a-4d2b-8c9e-1a2b3c4d5e6f',
            'encryption': 'none',
            'tls': {
              'enabled': true,
              'alpn': ['h2', 'http/1.1'],
              'utls': {'enabled': true, 'fingerprint': 'QQ'},
              'reality': {
                'enabled': true,
                'public_key': 'thwa3P0vSbbPNr0n94LqAzpFJGwTX3bpIlTyrIis7S8',
              },
            },
          },
        ),
      ],
    );

    final plan = _defaultBuilder(
      subscription,
      selectedProxyTag: 'leaf',
    ).buildPlan();
    final outbounds = (plan.config['outbounds'] as List)
        .cast<Map<String, dynamic>>();
    final leaf = outbounds.firstWhere((entry) => entry['tag'] == 'leaf');

    expect(leaf['tls']['utls']['fingerprint'], 'qq');
    expect(leaf['tls'], isNot(contains('alpn')));
    expect(leaf, isNot(contains('encryption')));
  });

  test('startup config normalizes comma separated reality short id', () {
    const subscription = Subscription(
      id: 'sub',
      name: 'Sub',
      url: 'file:///sub.json',
      outbounds: [
        Outbound(
          tag: 'leaf',
          name: 'Leaf',
          config: {
            'type': 'vless',
            'tag': 'leaf',
            'server': 'one.example.com',
            'server_port': 443,
            'uuid': '7c6a5b3e-4f1a-4d2b-8c9e-1a2b3c4d5e6f',
            'tls': {
              'enabled': true,
              'utls': {'enabled': true, 'fingerprint': 'chrome'},
              'reality': {
                'enabled': true,
                'public_key': 'thwa3P0vSbbPNr0n94LqAzpFJGwTX3bpIlTyrIis7S8',
                'short_id': 'ab01,cd02',
              },
            },
          },
        ),
      ],
    );

    final validation = validateStartupOutbounds(
      const StartupValidationInput(
        subscription: subscription,
        excludedOutboundTags: <String>{},
      ),
    );

    expect(validation.startableCount, 1);
    expect(validation.invalidOutbounds, isEmpty);

    final plan = _defaultBuilder(
      subscription,
      selectedProxyTag: 'leaf',
    ).buildPlan();
    final outbounds = (plan.config['outbounds'] as List)
        .cast<Map<String, dynamic>>();
    final leaf = outbounds.firstWhere((entry) => entry['tag'] == 'leaf');

    expect(leaf['tls']['reality']['short_id'], 'ab01');
  });

  test('startup config gates reality spider_x by core capability', () {
    const subscription = Subscription(
      id: 'sub',
      name: 'Sub',
      url: 'file:///sub.json',
      outbounds: [
        Outbound(
          tag: 'leaf',
          name: 'Leaf',
          config: {
            'type': 'vless',
            'tag': 'leaf',
            'server': 'one.example.com',
            'server_port': 443,
            'uuid': '7c6a5b3e-4f1a-4d2b-8c9e-1a2b3c4d5e6f',
            'tls': {
              'enabled': true,
              'utls': {'enabled': true, 'fingerprint': 'chrome'},
              'reality': {
                'enabled': true,
                'public_key': 'thwa3P0vSbbPNr0n94LqAzpFJGwTX3bpIlTyrIis7S8',
                'short_id': 'ab01',
                'spider_x': '/assets?ed=2560',
              },
            },
          },
        ),
      ],
    );

    Map<String, dynamic> realityFor(LibboxCapabilities capabilities) {
      final plan = _defaultBuilder(
        subscription,
        selectedProxyTag: 'leaf',
        capabilities: capabilities,
      ).buildPlan();
      final outbounds = (plan.config['outbounds'] as List)
          .cast<Map<String, dynamic>>();
      final leaf = outbounds.firstWhere((entry) => entry['tag'] == 'leaf');
      return Map<String, dynamic>.from((leaf['tls'] as Map)['reality'] as Map);
    }

    final unsupported = LibboxCapabilities.parseOrLegacy('{"api_version":1}');
    final supported = LibboxCapabilities.parseOrLegacy(
      '{"api_version":1,"supports_reality_spider_x":true}',
    );

    expect(realityFor(unsupported), isNot(contains('spider_x')));
    expect(realityFor(supported)['spider_x'], '/assets?ed=2560');
    expect(
      realityFor(LibboxCapabilities.bundledLegacy)['spider_x'],
      '/assets?ed=2560',
    );
  });

  test('startup config omits DNS fields removed by sing-box 1.14', () {
    const subscription = Subscription(
      id: 'sub',
      name: 'Sub',
      url: 'file:///sub.json',
      outbounds: [],
    );

    final config = _defaultBuilder(subscription).build();
    final dns = Map<String, dynamic>.from(config['dns'] as Map);

    expect(dns, isNot(contains('independent_cache')));
    expect(dns['cache_capacity'], 4096);
  });

  test('startup config gates XHTTP transports by core capability', () {
    const subscription = Subscription(
      id: 'sub',
      name: 'Sub',
      url: 'file:///sub.json',
      outbounds: [
        Outbound(
          tag: 'xhttp-leaf',
          name: 'XHTTP',
          config: {
            'type': 'vless',
            'tag': 'xhttp-leaf',
            'server': 'xhttp.example.com',
            'server_port': 443,
            'uuid': '7c6a5b3e-4f1a-4d2b-8c9e-1a2b3c4d5e6f',
            'encryption': 'none',
            'transport': {'type': 'xhttp', 'path': '/api'},
          },
        ),
        Outbound(
          tag: 'splithttp-leaf',
          name: 'SplitHTTP',
          config: {
            'type': 'vless',
            'tag': 'splithttp-leaf',
            'server': 'splithttp.example.com',
            'server_port': 443,
            'uuid': '7c6a5b3e-4f1a-4d2b-8c9e-1a2b3c4d5e6f',
            'encryption': 'none',
            'transport': {'type': 'splithttp', 'path': '/api'},
          },
        ),
        Outbound(
          tag: 'xhttp-auto-leaf',
          name: 'XHTTP Auto',
          config: {
            'type': 'vless',
            'tag': 'xhttp-auto-leaf',
            'server': 'xhttp-auto.example.com',
            'server_port': 443,
            'uuid': '7c6a5b3e-4f1a-4d2b-8c9e-1a2b3c4d5e6f',
            'encryption': 'none',
            'transport': {'type': 'xhttp', 'mode': 'auto', 'path': '/api'},
          },
        ),
      ],
    );

    Set<String> emittedTags(LibboxCapabilities capabilities) {
      final outbounds =
          (_defaultBuilder(
                    subscription,
                    capabilities: capabilities,
                  ).build()['outbounds']
                  as List)
              .cast<Map<String, dynamic>>();
      return outbounds
          .map((outbound) => outbound['tag']?.toString() ?? '')
          .toSet();
    }

    final unsupported = LibboxCapabilities.parseOrLegacy('{"api_version":1}');
    final xhttpOnly = LibboxCapabilities.parseOrLegacy(
      '{"api_version":1,"supports_xhttp":true}',
    );
    final supported = LibboxCapabilities.parseOrLegacy(
      '{"api_version":1,"supports_xhttp":true,'
      '"supports_splithttp_alias":true}',
    );

    expect(emittedTags(unsupported), isNot(contains('xhttp-leaf')));
    expect(emittedTags(unsupported), isNot(contains('xhttp-auto-leaf')));
    expect(emittedTags(unsupported), isNot(contains('splithttp-leaf')));
    expect(emittedTags(xhttpOnly), contains('xhttp-leaf'));
    expect(emittedTags(xhttpOnly), contains('xhttp-auto-leaf'));
    expect(emittedTags(xhttpOnly), isNot(contains('splithttp-leaf')));
    expect(
      emittedTags(supported),
      containsAll(<String>{'xhttp-leaf', 'xhttp-auto-leaf', 'splithttp-leaf'}),
    );
  });

  test('startup config preserves supported VLESS encryption', () {
    const encryption =
        'mlkem768x25519plus.native.0rtt.'
        'MDG42I0GTLyH5a6fuXipicFe-A_m-FHNYyJGkheQJTs';
    const subscription = Subscription(
      id: 'sub',
      name: 'Sub',
      url: 'file:///sub.json',
      outbounds: [
        Outbound(
          tag: 'encrypted-leaf',
          name: 'Encrypted',
          config: {
            'type': 'vless',
            'tag': 'encrypted-leaf',
            'server': 'encrypted.example.com',
            'server_port': 443,
            'uuid': '7c6a5b3e-4f1a-4d2b-8c9e-1a2b3c4d5e6f',
            'encryption': encryption,
          },
        ),
      ],
    );

    Map<String, dynamic>? emittedLeaf(LibboxCapabilities capabilities) {
      final outbounds =
          (_defaultBuilder(
                    subscription,
                    capabilities: capabilities,
                  ).build()['outbounds']
                  as List)
              .cast<Map<String, dynamic>>();
      for (final outbound in outbounds) {
        if (outbound['tag'] == 'encrypted-leaf') return outbound;
      }
      return null;
    }

    final unsupported = LibboxCapabilities.parseOrLegacy('{"api_version":1}');
    final supported = LibboxCapabilities.parseOrLegacy(
      '{"api_version":1,"supports_vless_encryption":true}',
    );

    expect(emittedLeaf(unsupported), isNull);
    expect(emittedLeaf(supported)?['encryption'], encryption);
    expect(
      emittedLeaf(LibboxCapabilities.bundledLegacy)?['encryption'],
      encryption,
    );
  });

  test('proxy chain strips inherited domain resolver', () {
    const subscription = Subscription(
      id: 'sub',
      name: 'Sub',
      url: 'file:///sub.json',
      proxyChains: [
        SubscriptionProxyChain(
          tag: 'chain',
          name: 'Chain',
          targetTag: 'leaf',
          detourTag: 'first-hop',
        ),
      ],
      outbounds: [
        Outbound(
          tag: 'leaf',
          name: 'Leaf',
          config: {
            'type': 'vless',
            'tag': 'leaf',
            'server': 'target.example.com',
            'server_port': 443,
            'uuid': '7c6a5b3e-4f1a-4d2b-8c9e-1a2b3c4d5e6f',
            'encryption': 'none',
            'domain_resolver': 'dns-remote',
          },
        ),
        Outbound(
          tag: 'first-hop',
          name: 'First Hop',
          config: {
            'type': 'hysteria2',
            'tag': 'first-hop',
            'server': 'first.example.com',
            'server_port': 443,
            'password': 'secret',
          },
        ),
      ],
    );

    final plan = _defaultBuilder(
      subscription,
      selectedProxyTag: 'chain',
    ).buildPlan();
    final outbounds = (plan.config['outbounds'] as List)
        .cast<Map<String, dynamic>>();
    final chain = outbounds.firstWhere((entry) => entry['tag'] == 'chain');

    expect(chain['detour'], 'first-hop');
    expect(chain.containsKey('domain_resolver'), isFalse);
  });

  test('global proxy TLS override is scoped to TLS outbounds', () {
    final tls = <String, dynamic>{
      'enabled': true,
      'server_name': 'secure.example.com',
    };
    final subscription = Subscription(
      id: 'tls-policy',
      name: 'TLS policy',
      url: 'file:///tls-policy.json',
      outbounds: [
        Outbound(
          tag: 'secure',
          name: 'Secure',
          config: {
            'type': 'vless',
            'tag': 'secure',
            'server': 'secure.example.com',
            'server_port': 443,
            'uuid': '7c6a5b3e-4f1a-4d2b-8c9e-1a2b3c4d5e6f',
            'tls': tls,
          },
        ),
        const Outbound(
          tag: 'plain',
          name: 'Plain',
          config: {
            'type': 'socks',
            'tag': 'plain',
            'server': 'plain.example.com',
            'server_port': 1080,
          },
        ),
      ],
    );

    final plan = _defaultBuilder(
      subscription,
      selectedProxyTag: 'secure',
      allowUntrustedProxyCertificates: true,
    ).buildPlan();
    final outbounds = (plan.config['outbounds'] as List)
        .cast<Map<String, dynamic>>();
    final secure = outbounds.firstWhere((entry) => entry['tag'] == 'secure');
    final plain = outbounds.firstWhere((entry) => entry['tag'] == 'plain');

    expect((secure['tls'] as Map)['insecure'], isTrue);
    expect(plain, isNot(contains('tls')));
    expect(tls, isNot(contains('insecure')));
  });

  test('disabled global TLS override preserves profile policy', () {
    const subscription = Subscription(
      id: 'profile-tls-policy',
      name: 'Profile TLS policy',
      url: 'file:///profile-tls-policy.json',
      outbounds: [
        Outbound(
          tag: 'secure',
          name: 'Secure',
          config: {
            'type': 'vless',
            'tag': 'secure',
            'server': 'secure.example.com',
            'server_port': 443,
            'uuid': '7c6a5b3e-4f1a-4d2b-8c9e-1a2b3c4d5e6f',
            'tls': {'enabled': true, 'insecure': true},
          },
        ),
      ],
    );

    final plan = _defaultBuilder(
      subscription,
      selectedProxyTag: 'secure',
    ).buildPlan();
    final secure = (plan.config['outbounds'] as List)
        .cast<Map<String, dynamic>>()
        .firstWhere((entry) => entry['tag'] == 'secure');

    expect((secure['tls'] as Map)['insecure'], isTrue);
  });

  for (final removed in [false, true]) {
    for (final targetProfileId in ['', 'active', 'external']) {
      test(
        'chain snapshot cannot revive ${removed ? 'removed' : 'disabled'} source with target profile "$targetProfileId"',
        () {
          const firstHop = Outbound(
            tag: 'first-hop',
            name: 'First hop',
            config: {
              'type': 'socks',
              'server': 'first.example.com',
              'server_port': 1080,
            },
          );
          const targetConfig = <String, dynamic>{
            'type': 'socks',
            'server': 'disabled.example.com',
            'server_port': 1080,
          };
          final subscription = Subscription(
            id: 'active',
            name: 'Active',
            url: '',
            outbounds: const [firstHop],
            sources: [
              const SubscriptionSource(
                id: 'primary',
                snapshot: Subscription(
                  id: 'primary',
                  name: 'Primary',
                  url: '',
                  outbounds: [firstHop],
                ),
              ),
              if (!removed)
                const SubscriptionSource(
                  id: 'disabled',
                  enabled: false,
                  snapshot: Subscription(
                    id: 'disabled',
                    name: 'Disabled',
                    url: '',
                    outbounds: [
                      Outbound(
                        tag: 'target',
                        name: 'Target',
                        config: targetConfig,
                      ),
                    ],
                  ),
                ),
            ],
            proxyChains: [
              SubscriptionProxyChain(
                tag: 'chain',
                name: 'Chain',
                targetTag: 'target',
                detourTag: 'first-hop',
                targetSubscriptionId: targetProfileId,
                targetConfig: targetConfig,
              ),
            ],
          );
          final plan = _defaultBuilder(
            subscription,
            selectedProxyTag: 'chain',
          ).buildPlan();
          final outbounds = (plan.config['outbounds'] as List)
              .cast<Map<String, dynamic>>();
          final chains = outbounds.where(
            (outbound) => outbound['tag'] == 'chain',
          );
          if (targetProfileId == 'external') {
            expect(chains, hasLength(1));
            expect(chains.single['server'], 'disabled.example.com');
          } else {
            expect(chains, isEmpty);
            expect(
              outbounds.any(
                (outbound) => outbound['server'] == 'disabled.example.com',
              ),
              isFalse,
            );
          }
        },
      );
    }
  }

  test('proxy chain uses cross subscription snapshot on tag collision', () {
    const subscription = Subscription(
      id: 'active',
      name: 'Active',
      url: 'file:///active.json',
      proxyChains: [
        SubscriptionProxyChain(
          tag: 'chain',
          name: 'Chain',
          targetTag: 'same-tag',
          detourTag: 'first-hop',
          targetSubscriptionId: 'other',
          targetName: 'Germany HTTPS',
          targetConfig: {
            'type': 'vless',
            'tag': 'same-tag',
            'server': 'stream.burger-vpn.ru',
            'server_port': 443,
            'uuid': '7c6a5b3e-4f1a-4d2b-8c9e-1a2b3c4d5e6f',
            'encryption': 'none',
            'tls': {'enabled': true, 'server_name': 'stream.burger-vpn.ru'},
            'transport': {
              'type': 'ws',
              'path': '/stream/ws',
              'headers': {'Host': 'stream.burger-vpn.ru'},
            },
          },
        ),
      ],
      outbounds: [
        Outbound(
          tag: 'same-tag',
          name: 'Local UDP With Same Tag',
          config: {
            'type': 'hysteria2',
            'tag': 'same-tag',
            'server': 'finland.burger-vpn.ru',
            'server_port': 443,
            'password': 'secret',
          },
        ),
        Outbound(
          tag: 'first-hop',
          name: 'First Hop',
          config: {
            'type': 'hysteria2',
            'tag': 'first-hop',
            'server': 'first.example.com',
            'server_port': 443,
            'password': 'secret',
          },
        ),
      ],
    );

    final plan = _defaultBuilder(
      subscription,
      selectedProxyTag: 'chain',
    ).buildPlan();
    final outbounds = (plan.config['outbounds'] as List)
        .cast<Map<String, dynamic>>();
    final chain = outbounds.firstWhere((entry) => entry['tag'] == 'chain');

    expect(chain['type'], 'vless');
    expect(chain['detour'], 'first-hop');
    expect(chain['server'], 'stream.burger-vpn.ru');
    expect(chain['transport']['type'], 'ws');
  });

  test('proxy chain cache uses chain runtime latency and can be selected', () {
    const subscription = Subscription(
      id: 'sub',
      name: 'Sub',
      url: 'file:///sub.json',
      selectedProxyTag: 'chain',
      proxyChains: [
        SubscriptionProxyChain(
          tag: 'chain',
          name: 'First -> Exit',
          targetTag: 'exit',
          detourTag: 'first',
        ),
      ],
      outbounds: [
        Outbound(
          tag: 'first',
          name: 'First',
          config: {
            'type': 'vless',
            'tag': 'first',
            'server': 'first.example.com',
            'server_port': 443,
            'uuid': '7c6a5b3e-4f1a-4d2b-8c9e-1a2b3c4d5e6f',
            'encryption': 'none',
          },
          info: OutboundInfo(latestPing: 44),
        ),
        Outbound(
          tag: 'exit',
          name: 'Exit',
          config: {
            'type': 'vless',
            'tag': 'exit',
            'server': 'exit.example.com',
            'server_port': 443,
            'uuid': '7c6a5b3e-4f1a-4d2b-8c9e-1a2b3c4d5e6f',
            'encryption': 'none',
          },
          info: OutboundInfo(latestPing: 222),
        ),
      ],
    );

    final cache = buildProxyCache(
      const ProxyCacheBuildInput(
        subscription: subscription,
        selectedProxyTag: 'chain',
        lowestLatency: null,
        runtimeLowestOutboundTag: null,
        runtimeLowestSelections: <String, String>{},
        urlTestInFlight: false,
        runtimeLatencies: <String, int>{'chain': 91},
        unavailableLatencyTags: <String>{},
        latencyErrors: <String, String>{},
        runtimeGroupSelections: <String, String>{},
        markAllServersRussia: false,
      ),
    );

    expect(cache.displayProxy?.tag, 'chain');
    expect(cache.displayProxy?.latency, 91);
    expect(cache.displayProxy?.latencyFresh, isTrue);
    expect(
      cache.activeProxies.firstWhere((proxy) => proxy.tag == 'chain').latency,
      91,
    );
  });

  test('proxy chain stays pinned when preview list is limited', () {
    final outbounds = [
      const Outbound(
        tag: 'first',
        name: 'First',
        config: {
          'type': 'vless',
          'tag': 'first',
          'server': 'first.example.com',
          'server_port': 443,
          'uuid': '7c6a5b3e-4f1a-4d2b-8c9e-1a2b3c4d5e6f',
          'encryption': 'none',
        },
      ),
      const Outbound(
        tag: 'exit',
        name: 'Exit',
        config: {
          'type': 'vless',
          'tag': 'exit',
          'server': 'exit.example.com',
          'server_port': 443,
          'uuid': '7c6a5b3e-4f1a-4d2b-8c9e-1a2b3c4d5e6f',
          'encryption': 'none',
        },
      ),
      for (var i = 0; i < 80; i++)
        Outbound(
          tag: 'z-$i',
          name: 'Node $i',
          config: {
            'type': 'vless',
            'tag': 'z-$i',
            'server': 'node-$i.example.com',
            'server_port': 443,
            'uuid': '7c6a5b3e-4f1a-4d2b-8c9e-1a2b3c4d5e6f',
            'encryption': 'none',
          },
        ),
    ];
    final subscription = Subscription(
      id: 'sub',
      name: 'Sub',
      url: 'file:///sub.json',
      proxyChains: const [
        SubscriptionProxyChain(
          tag: 'chain',
          name: 'zzzz chain',
          targetTag: 'exit',
          detourTag: 'first',
        ),
      ],
      outbounds: outbounds,
    );

    final cache = buildProxyCache(
      ProxyCacheBuildInput(
        subscription: subscription,
        selectedProxyTag: 'z-0',
        lowestLatency: null,
        runtimeLowestOutboundTag: null,
        runtimeLowestSelections: const <String, String>{},
        urlTestInFlight: false,
        runtimeLatencies: const <String, int>{},
        unavailableLatencyTags: const <String>{},
        latencyErrors: const <String, String>{},
        runtimeGroupSelections: const <String, String>{},
        markAllServersRussia: false,
      ),
    );

    expect(cache.activeProxies.map((proxy) => proxy.tag), contains('chain'));
  });

  test('mark all servers as Russia does not rewrite proxy chain country', () {
    const subscription = Subscription(
      id: 'sub',
      name: 'Sub',
      url: 'file:///sub.json',
      selectedProxyTag: 'chain',
      markAllServersRussia: true,
      proxyChains: [
        SubscriptionProxyChain(
          tag: 'chain',
          name: 'First -> Exit',
          targetTag: 'exit',
          detourTag: 'first',
        ),
      ],
      outbounds: [
        Outbound(
          tag: 'first',
          name: 'First',
          config: {
            'type': 'vless',
            'tag': 'first',
            'server': 'first.example.com',
            'server_port': 443,
            'uuid': '7c6a5b3e-4f1a-4d2b-8c9e-1a2b3c4d5e6f',
            'encryption': 'none',
          },
          info: OutboundInfo(country: 'RU'),
        ),
        Outbound(
          tag: 'exit',
          name: 'Exit',
          config: {
            'type': 'vless',
            'tag': 'exit',
            'server': 'exit.example.com',
            'server_port': 443,
            'uuid': '7c6a5b3e-4f1a-4d2b-8c9e-1a2b3c4d5e6f',
            'encryption': 'none',
          },
          info: OutboundInfo(country: 'FI'),
        ),
      ],
    );

    final cache = buildProxyCache(
      const ProxyCacheBuildInput(
        subscription: subscription,
        selectedProxyTag: 'chain',
        lowestLatency: null,
        runtimeLowestOutboundTag: null,
        runtimeLowestSelections: <String, String>{},
        urlTestInFlight: false,
        runtimeLatencies: <String, int>{},
        unavailableLatencyTags: <String>{},
        latencyErrors: <String, String>{},
        runtimeGroupSelections: <String, String>{},
        markAllServersRussia: true,
      ),
    );

    final chain = cache.activeProxies.firstWhere(
      (proxy) => proxy.tag == 'chain',
    );
    final exit = cache.activeProxies.firstWhere((proxy) => proxy.tag == 'exit');

    expect(exit.countryCode, 'RU');
    expect(chain.countryCode, 'FI');
  });

  test('split proxy-selected uses only Android TUN include packages', () {
    const subscription = Subscription(
      id: 'split-sub',
      name: 'Split',
      url: 'https://example.com/sub',
      outbounds: [
        Outbound(
          tag: 'node',
          name: 'Node',
          config: {
            'type': 'vless',
            'tag': 'node',
            'server': 'node.example.com',
            'server_port': 443,
            'uuid': 'node-uuid',
          },
        ),
      ],
    );
    final config = _defaultBuilder(
      subscription,
      vpnInboundEnabled: true,
      splitRoutingMode: SplitRoutingMode.proxySelected,
      splitRoutingPackages: const [
        'Telegram',
        'com.example.app',
        'bad package',
        'com.example.app',
        '',
      ],
    ).build();

    final tunInbound = (config['inbounds'] as List)
        .cast<Map<dynamic, dynamic>>()
        .firstWhere((inbound) => inbound['type'] == 'tun');
    expect(tunInbound['include_package'], [
      'com.example.app',
      'com.etonify.meow_client',
    ]);
    expect(tunInbound.containsKey('exclude_package'), isFalse);
    expect(tunInbound['address'], ['172.19.0.1/30']);

    final route = (config['route'] as Map).cast<String, dynamic>();
    final routeRules = (route['rules'] as List).cast<Map<dynamic, dynamic>>();
    expect(route['final'], 'select');
    expect(routeRules.any((rule) => rule.containsKey('package_name')), isFalse);
    final dnsHijackRule = routeRules.firstWhere(
      (rule) =>
          rule['action'] == 'hijack-dns' &&
          rule['type'] == 'logical' &&
          rule['mode'] == 'or',
    );
    final dnsHijackChildren = (dnsHijackRule['rules'] as List)
        .cast<Map<dynamic, dynamic>>();
    expect(dnsHijackChildren, contains(containsPair('protocol', 'dns')));
    expect(dnsHijackChildren, contains(containsPair('port', 53)));
    expect(route['default_domain_resolver'], 'dns-local');
    expect(
      routeRules.any(
        (rule) =>
            rule['inbound'] == 'tun-in' &&
            rule['network'] == 'icmp' &&
            rule['ip_cidr'] == '172.19.0.2/32' &&
            rule['action'] == 'reject' &&
            rule['method'] == 'drop',
      ),
      isTrue,
    );
  });

  test('empty proxy-selected mode cannot become an unrestricted TUN', () {
    const subscription = Subscription(
      id: 'empty-split',
      name: 'Empty split',
      url: 'https://example.com/sub',
      outbounds: [],
    );
    final config = _defaultBuilder(
      subscription,
      vpnInboundEnabled: true,
      splitRoutingMode: SplitRoutingMode.proxySelected,
      splitRoutingPackages: const [],
    ).build();

    final tunInbound = (config['inbounds'] as List)
        .cast<Map<dynamic, dynamic>>()
        .firstWhere((inbound) => inbound['type'] == 'tun');
    expect(tunInbound['include_package'], ['com.etonify.meow_client']);
    expect(tunInbound.containsKey('exclude_package'), isFalse);
  });

  test('split, local, adblock and Russia route rules keep stable priority', () {
    const subscription = Subscription(
      id: 'route-priority',
      name: 'Route priority',
      url: 'https://example.com/sub',
      outbounds: [
        Outbound(
          tag: 'node',
          name: 'Node',
          config: {
            'type': 'vless',
            'tag': 'node',
            'server': 'node.example.com',
            'server_port': 443,
            'uuid': 'node-uuid',
          },
        ),
      ],
    );
    final config = _defaultBuilder(
      subscription,
      vpnInboundEnabled: true,
      splitRoutingMode: SplitRoutingMode.proxySelected,
      splitRoutingPackages: const ['com.example.proxy'],
      useRussiaRouteData: true,
      adBlockEnabled: true,
      adBlockBlockRuleSetPath: _russiaRuleSetPath('geosite-ru-blocked.srs'),
      adBlockAllowRuleSetPath: _russiaRuleSetPath(
        'geosite-ru-available-only-inside.srs',
      ),
    ).build();

    final routeRules = ((config['route'] as Map)['rules'] as List)
        .cast<Map<dynamic, dynamic>>();
    final privateIndex = routeRules.indexWhere(
      (rule) => rule.containsKey('ip_is_private'),
    );
    final adBlockIndex = routeRules.indexWhere(
      (rule) => rule['action'] == 'reject' && rule['type'] == 'logical',
    );
    final russiaSuffixIndex = routeRules.indexWhere(
      (rule) => rule.containsKey('domain_suffix'),
    );
    final russiaDirectIndex = routeRules.indexWhere(
      (rule) => rule['rule_set'] == 'ru-geosite-ru-available-only-inside',
    );
    final russiaBlockedIndex = routeRules.indexWhere(
      (rule) =>
          rule['rule_set'] is List &&
          (rule['rule_set'] as List).contains('ru-geosite-ru-blocked'),
    );
    final russiaGeoipDirectIndex = routeRules.indexWhere(
      (rule) =>
          rule['rule_set'] is List &&
          (rule['rule_set'] as List).contains('ru-geoip-ru'),
    );

    expect(routeRules.any((rule) => rule.containsKey('package_name')), isFalse);
    expect(privateIndex, greaterThanOrEqualTo(0));
    expect(adBlockIndex, greaterThan(privateIndex));
    expect(russiaSuffixIndex, greaterThan(adBlockIndex));
    expect(russiaBlockedIndex, greaterThan(adBlockIndex));
    expect(russiaBlockedIndex, lessThan(russiaSuffixIndex));
    expect(russiaDirectIndex, greaterThan(adBlockIndex));
    expect(russiaGeoipDirectIndex, greaterThan(russiaBlockedIndex));

    final dns = (config['dns'] as Map).cast<String, dynamic>();
    final dnsServers = (dns['servers'] as List).cast<Map<dynamic, dynamic>>();
    expect(
      dnsServers.any((server) => server['tag'] == 'dns-ru-direct'),
      isFalse,
    );
    final dnsRules = (dns['rules'] as List).cast<Map<dynamic, dynamic>>();
    expect(dnsRules.first['action'], 'predefined');
    expect(dnsRules.first['rcode'], 'NXDOMAIN');
    expect(
      dnsRules[1],
      allOf([
        containsPair('rule_set', 'ru-geosite-ru-blocked'),
        containsPair('server', 'dns-remote'),
      ]),
    );
    expect(
      dnsRules,
      contains(
        allOf([
          containsPair('domain_suffix', ['ru', 'su', 'рф', 'xn--p1ai']),
          containsPair('server', 'dns-direct'),
        ]),
      ),
    );
    expect(
      dnsRules,
      contains(
        allOf([
          containsPair('rule_set', 'ru-geosite-category-ru'),
          containsPair('server', 'dns-direct'),
        ]),
      ),
    );
  });

  group('adblock exceptions preserve routing policies', () {
    late String fixturePath;
    const subscription = Subscription(
      id: 'adblock-routing',
      name: 'Adblock routing',
      url: '',
      outbounds: [
        Outbound(
          tag: 'node',
          name: 'Node',
          config: {
            'type': 'socks',
            'server': 'node.example',
            'server_port': 1080,
          },
        ),
      ],
    );

    setUp(() async {
      final directory = await Directory.systemTemp.createTemp(
        'routing-fixture-',
      );
      addTearDown(() => directory.delete(recursive: true));
      fixturePath = '${directory.path}/rules.srs';
      await File(fixturePath).writeAsBytes([0x53, 0x52, 0x53, 2, 0]);
    });

    test('custom rules follow safety rules and precede the preset', () {
      final rules = [
        TrafficRuleOverride.tryParse(
          matchType: TrafficRuleMatchType.domain,
          value: 'api.example.com',
          action: TrafficRuleAction.direct,
        )!,
        TrafficRuleOverride.tryParse(
          matchType: TrafficRuleMatchType.domainSuffix,
          value: 'example.com',
          action: TrafficRuleAction.vpn,
        )!,
        TrafficRuleOverride.tryParse(
          matchType: TrafficRuleMatchType.ipCidr,
          value: '203.0.113.1',
          action: TrafficRuleAction.vpn,
        )!,
      ];
      final plan = _defaultBuilder(
        subscription,
        vpnInboundEnabled: true,
        blockLeaks: true,
        trafficRulePreset: TrafficRulePreset.aiViaVpn,
        trafficRuleOverrides: rules,
        russiaAiServicesPath: fixturePath,
        adBlockEnabled: true,
        adBlockBlockRuleSetPath: fixturePath,
        dnsDirectThroughProxy: true,
      ).buildPlan();
      final route = plan.config['route'] as Map;
      final dns = plan.config['dns'] as Map;
      final routeRules = (route['rules'] as List).cast<Map<String, Object?>>();
      final dnsRules = (dns['rules'] as List).cast<Map<String, Object?>>();
      expect(
        routeRules
            .sublist(0, 6)
            .map((rule) => rule['action'] ?? rule['outbound']),
        ['sniff', 'reject', 'hijack-dns', 'reject', 'direct', 'reject'],
      );
      expect(routeRules[1], {'protocol': 'stun', 'action': 'reject'});
      expect(plan.trafficRuleOverridesByRouteIndex, {
        6: rules[0],
        7: rules[1],
        8: rules[2],
      });
      expect(routeRules[8], {
        'ip_cidr': ['203.0.113.1/32'],
        'outbound': 'select',
      });
      expect(routeRules[9]['rule_set'], 'ai-services');
      expect(dnsRules.first['action'], 'predefined');
      expect(dnsRules.first['rcode'], 'NXDOMAIN');
      expect(plan.trafficRuleOverridesByDnsIndex, {1: rules[0], 2: rules[1]});
      expect(dnsRules[3]['rule_set'], 'ai-services');
      expect(
        (dns['servers'] as List).cast<Map<String, Object?>>().firstWhere(
          (server) => server['tag'] == 'dns-direct',
        )['detour'],
        'select',
      );
      expect(
        _domainDecision(plan.config, 'route', 'api.example.com', {
          'ai-services',
        }),
        'direct',
      );
      expect(
        _domainDecision(plan.config, 'dns', 'api.example.com', {'ai-services'}),
        'dns-direct',
      );
      expect(
        _domainDecision(plan.config, 'route', 'www.example.com', {}),
        'select',
      );
      expect(
        _domainDecision(plan.config, 'dns', 'www.example.com', {}),
        'dns-remote',
      );
      expect(
        _domainDecision(plan.config, 'route', 'api.example.com', {
          'adblock-block',
        }),
        'reject',
      );
    });

    test(
      'disabled rules are skipped, enabled blocks reject traffic and DNS',
      () {
        final blocked = TrafficRuleOverride.tryFromJson({
          'matchType': 'domain',
          'value': 'blocked.example',
          'action': 'block',
        })!;
        final disabled = TrafficRuleOverride.tryFromJson({
          'matchType': 'domain',
          'value': 'disabled.example',
          'action': 'block',
          'enabled': false,
        })!;
        expect(TrafficRuleOverride.tryFromJson(disabled.toJson()), disabled);
        final plan = _defaultBuilder(
          subscription,
          trafficRuleOverrides: [disabled, blocked],
        ).buildPlan();
        expect(plan.trafficRuleOverridesByRouteIndex.values, [blocked]);
        expect(plan.trafficRuleOverridesByDnsIndex.values, [blocked]);
        expect(
          _domainDecision(plan.config, 'route', 'blocked.example', {}),
          'reject',
        );
        expect(
          _domainDecision(plan.config, 'dns', 'blocked.example', {}),
          'reject',
        );
      },
    );

    test('custom VPN domain rules reject traffic and DNS with no proxy', () {
      final config = _defaultBuilder(
        subscription.copyWith(outbounds: []),
        trafficRuleOverrides: [
          TrafficRuleOverride.tryParse(
            matchType: TrafficRuleMatchType.domain,
            value: 'vpn.example.com',
            action: TrafficRuleAction.vpn,
          )!,
        ],
      ).build();
      expect(_domainDecision(config, 'route', 'vpn.example.com', {}), 'reject');
      expect(_domainDecision(config, 'dns', 'vpn.example.com', {}), 'reject');
      expect(
        _domainDecision(config, 'route', 'ordinary.example.com', {}),
        'direct',
      );
    });

    test('allowed RU domains retain direct route and RU DNS', () {
      final config = _defaultBuilder(
        subscription,
        useRussiaRouteData: true,
        adBlockEnabled: true,
        adBlockBlockRuleSetPath: fixturePath,
        adBlockAllowRuleSetPath: fixturePath,
      ).build();
      const memberships = {'adblock-block', 'adblock-allow'};
      expect(
        _domainDecision(config, 'route', 'allowed.ru', memberships),
        'direct',
      );
      expect(
        _domainDecision(config, 'dns', 'allowed.ru', memberships),
        'dns-direct',
      );
    });

    test('blocked RU domains are rejected by route and DNS', () {
      final config = _defaultBuilder(
        subscription,
        useRussiaRouteData: true,
        adBlockEnabled: true,
        adBlockBlockRuleSetPath: fixturePath,
        adBlockAllowRuleSetPath: fixturePath,
      ).build();
      const memberships = {'adblock-block'};
      expect(
        _domainDecision(config, 'route', 'blocked.ru', memberships),
        'reject',
      );
      expect(
        _domainDecision(config, 'dns', 'blocked.ru', memberships),
        'NXDOMAIN',
      );
    });

    for (final preset in [
      TrafficRulePreset.aiViaVpn,
      TrafficRulePreset.socialViaVpn,
    ]) {
      final tag = preset == TrafficRulePreset.aiViaVpn
          ? 'ai-services'
          : 'social-services';
      test('allowed domains preserve ${preset.name} policies', () {
        final config = _defaultBuilder(
          subscription,
          trafficRulePreset: preset,
          russiaAiServicesPath: fixturePath,
          russiaSocialServicesPath: fixturePath,
          adBlockEnabled: true,
          adBlockBlockRuleSetPath: fixturePath,
          adBlockAllowRuleSetPath: fixturePath,
        ).build();
        final memberships = {'adblock-block', 'adblock-allow', tag};
        expect(
          _domainDecision(config, 'route', 'service.example', memberships),
          'select',
        );
        expect(
          _domainDecision(config, 'dns', 'service.example', memberships),
          'dns-remote',
        );
        expect(
          _domainDecision(config, 'route', 'ordinary.example', {
            'adblock-allow',
          }),
          'direct',
        );
        expect(
          _domainDecision(config, 'dns', 'ordinary.example', {'adblock-allow'}),
          'dns-direct',
        );
      });
      test('blocked domains cannot bypass adblock through ${preset.name}', () {
        final config = _defaultBuilder(
          subscription,
          trafficRulePreset: preset,
          russiaAiServicesPath: fixturePath,
          russiaSocialServicesPath: fixturePath,
          adBlockEnabled: true,
          adBlockBlockRuleSetPath: fixturePath,
          adBlockAllowRuleSetPath: fixturePath,
        ).build();
        final memberships = {'adblock-block', tag};
        expect(
          _domainDecision(config, 'route', 'service.example', memberships),
          'reject',
        );
        expect(
          _domainDecision(config, 'dns', 'service.example', memberships),
          'NXDOMAIN',
        );
      });
    }

    test('a missing allow artifact keeps ordinary adblock rejection', () {
      final config = _defaultBuilder(
        subscription,
        adBlockEnabled: true,
        adBlockBlockRuleSetPath: fixturePath,
      ).build();
      expect(
        _domainDecision(config, 'route', 'blocked.example', {'adblock-block'}),
        'reject',
      );
      expect(
        _domainDecision(config, 'dns', 'blocked.example', {'adblock-block'}),
        'NXDOMAIN',
      );
    });
  });

  test(
    'split routing is ignored without VPN TUN so proxy-only stays proxied',
    () {
      const subscription = Subscription(
        id: 'split-proxy-only',
        name: 'Split proxy only',
        url: 'https://example.com/sub',
        outbounds: [
          Outbound(
            tag: 'node',
            name: 'Node',
            config: {
              'type': 'vless',
              'tag': 'node',
              'server': 'node.example.com',
              'server_port': 443,
              'uuid': 'node-uuid',
            },
          ),
        ],
      );
      final config = _defaultBuilder(
        subscription,
        vpnInboundEnabled: false,
        proxyInboundEnabled: true,
        proxyPassword: 'LocalOnlyPassword123456',
        splitRoutingMode: SplitRoutingMode.proxySelected,
        splitRoutingPackages: const ['com.example.app'],
      ).build();

      final route = (config['route'] as Map).cast<String, dynamic>();
      final routeRules = (route['rules'] as List).cast<Map<dynamic, dynamic>>();
      expect(route['final'], 'select');
      expect(
        routeRules.any((rule) => rule.containsKey('package_name')),
        isFalse,
      );
      expect(
        (config['inbounds'] as List).cast<Map<dynamic, dynamic>>().any(
          (inbound) => inbound['tag'] == 'mixed-in',
        ),
        isTrue,
      );
    },
  );

  test('split routing writes Android TUN exclude packages for bypass mode', () {
    const subscription = Subscription(
      id: 'split-sub',
      name: 'Split',
      url: 'https://example.com/sub',
      outbounds: [
        Outbound(
          tag: 'node',
          name: 'Node',
          config: {
            'type': 'vless',
            'tag': 'node',
            'server': 'node.example.com',
            'server_port': 443,
            'uuid': 'node-uuid',
          },
        ),
      ],
    );
    final config = _defaultBuilder(
      subscription,
      vpnInboundEnabled: true,
      splitRoutingMode: SplitRoutingMode.bypassSelected,
      splitRoutingPackages: const ['com.example.bypass'],
    ).build();

    final tunInbound = (config['inbounds'] as List)
        .cast<Map<dynamic, dynamic>>()
        .firstWhere((inbound) => inbound['type'] == 'tun');
    expect(tunInbound['exclude_package'], ['com.example.bypass']);
    expect(tunInbound.containsKey('include_package'), isFalse);

    final routeRules = ((config['route'] as Map)['rules'] as List)
        .cast<Map<dynamic, dynamic>>();
    expect(routeRules.any((rule) => rule.containsKey('package_name')), isFalse);
  });

  test('default VPN config does not expose permanent speedtest inbound', () {
    const subscription = Subscription(
      id: 'speedtest-inbound',
      name: 'Speedtest inbound',
      url: 'https://example.com/sub',
      outbounds: [
        Outbound(
          tag: 'node',
          name: 'Node',
          config: {
            'type': 'vless',
            'tag': 'node',
            'server': 'node.example.com',
            'server_port': 443,
            'uuid': 'node-uuid',
          },
        ),
      ],
    );
    final config = _defaultBuilder(
      subscription,
      vpnInboundEnabled: true,
    ).build();

    final inbounds = (config['inbounds'] as List).cast<Map<dynamic, dynamic>>();
    expect(
      inbounds.any((inbound) => inbound['tag'] == 'speedtest-in'),
      isFalse,
    );
  });

  test('VPN TUN captures both IPv4 and IPv6', () {
    const subscription = Subscription(
      id: 'dual-stack-tun',
      name: 'Dual stack',
      url: 'https://example.com/sub',
      outbounds: [],
    );
    final config = _defaultBuilder(
      subscription,
      vpnInboundEnabled: true,
      vpnEnableIpv6: true,
    ).build();
    final tun = (config['inbounds'] as List)
        .cast<Map<dynamic, dynamic>>()
        .firstWhere((inbound) => inbound['type'] == 'tun');

    expect(tun['address'], contains('172.19.0.1/30'));
    expect(tun['address'], contains('fdfe:dcba:9876::1/126'));
  });

  test('native and migrated System TUN omit deprecated stack', () {
    const subscription = Subscription(
      id: 'tun-stack-migration',
      name: 'TUN stack migration',
      url: 'https://example.com/sub',
      outbounds: [],
    );
    final nativeConfig = _defaultBuilder(
      subscription,
      vpnInboundEnabled: true,
      vpnTunImplementation: TunImplementationPreference.native,
    ).build();
    final nativeTun = (nativeConfig['inbounds'] as List)
        .cast<Map<dynamic, dynamic>>()
        .firstWhere((inbound) => inbound['type'] == 'tun');
    expect(nativeTun, isNot(contains('stack')));

    final compatibilityConfig = _defaultBuilder(
      subscription,
      vpnInboundEnabled: true,
      vpnTunImplementation: MemoryAppSettingsStore().mapState({
        'vpn_tun_implementation': 'system',
      }).vpnTunImplementation,
    ).build();
    final compatibilityTun = (compatibilityConfig['inbounds'] as List)
        .cast<Map<dynamic, dynamic>>()
        .firstWhere((inbound) => inbound['type'] == 'tun');
    expect(compatibilityTun, isNot(contains('stack')));
  });

  test('accepts valid IP proxy servers and filters malformed literals', () {
    const subscription = Subscription(
      id: 'ip-server-validation',
      name: 'IP server validation',
      url: 'https://example.com/sub',
      outbounds: [
        Outbound(
          tag: 'ipv4',
          name: 'IPv4',
          config: {
            'type': 'vless',
            'server': '192.0.2.1',
            'server_port': 443,
            'uuid': 'ipv4-uuid',
          },
        ),
        Outbound(
          tag: 'ipv6',
          name: 'IPv6',
          config: {
            'type': 'vless',
            'server': '2001:db8::1',
            'server_port': 443,
            'uuid': 'ipv6-uuid',
          },
        ),
        Outbound(
          tag: 'bracketed-ipv6',
          name: 'Bracketed IPv6',
          config: {
            'type': 'vless',
            'server': '[2001:db8::2]',
            'server_port': 443,
            'uuid': 'bracketed-ipv6-uuid',
          },
        ),
        Outbound(
          tag: 'malformed-ipv6',
          name: 'Malformed IPv6',
          config: {
            'type': 'vless',
            'server': 'abc:def',
            'server_port': 443,
            'uuid': 'malformed-ipv6-uuid',
          },
        ),
      ],
    );

    final config = _defaultBuilder(subscription).build();
    final outboundTags = (config['outbounds'] as List)
        .cast<Map<String, dynamic>>()
        .map((outbound) => outbound['tag'])
        .toSet();

    expect(outboundTags, containsAll(['ipv4', 'ipv6', 'bracketed-ipv6']));
    expect(outboundTags, isNot(contains('malformed-ipv6')));
  });

  test('VPN TUN and local proxy can run in the same service config', () {
    const subscription = Subscription(
      id: 'vpn-with-local-proxy',
      name: 'VPN with local proxy',
      url: 'https://example.com/sub',
      outbounds: [],
    );
    final config = _defaultBuilder(
      subscription,
      vpnInboundEnabled: true,
      proxyInboundEnabled: true,
      proxyPassword: 'LocalOnlyPassword123456',
    ).build();
    final inbounds = (config['inbounds'] as List).cast<Map<dynamic, dynamic>>();

    expect(inbounds.where((inbound) => inbound['type'] == 'tun'), hasLength(1));
    expect(
      inbounds.where((inbound) => inbound['type'] == 'mixed'),
      hasLength(1),
    );
    expect(inbounds.map((inbound) => inbound['tag']).toSet(), {
      'tun-in',
      'mixed-in',
    });
  });

  test('local proxy always requires and writes credentials', () {
    const subscription = Subscription(
      id: 'lan-proxy',
      name: 'LAN proxy',
      url: 'https://example.com/sub',
      outbounds: [],
    );
    final config = _defaultBuilder(
      subscription,
      proxyInboundEnabled: true,
      proxyMixedListen: '0.0.0.0',
      proxyUsername: 'sergey',
      proxyPassword: 'LocalOnlyPassword123456',
    ).build();
    final mixed = (config['inbounds'] as List)
        .cast<Map<dynamic, dynamic>>()
        .firstWhere((inbound) => inbound['type'] == 'mixed');

    expect(mixed['users'], [
      {'username': 'sergey', 'password': 'LocalOnlyPassword123456'},
    ]);
    expect(
      () => _defaultBuilder(
        subscription,
        proxyInboundEnabled: true,
        proxyMixedListen: '0.0.0.0',
      ).build(),
      throwsStateError,
    );

    final loopbackConfig = _defaultBuilder(
      subscription,
      proxyInboundEnabled: true,
      proxyMixedListen: '127.0.0.1',
      proxyPassword: 'LocalOnlyPassword123456',
    ).build();
    final loopbackMixed = (loopbackConfig['inbounds'] as List)
        .cast<Map<dynamic, dynamic>>()
        .firstWhere((inbound) => inbound['type'] == 'mixed');
    expect(loopbackMixed['users'], [
      {'username': defaultProxyUsername, 'password': 'LocalOnlyPassword123456'},
    ]);
  });

  group('RU routing with system DNS, FakeIP and incomplete data', () {
    const subscription = Subscription(
      id: 'ru-audit',
      name: 'Routing test',
      url: '',
      outbounds: [
        Outbound(
          tag: 'proxy',
          name: 'Proxy',
          config: {
            'type': 'vless',
            'server': 'proxy.example',
            'server_port': 443,
            'uuid': '00000000-0000-4000-8000-000000000001',
          },
        ),
      ],
    );

    test('uses the single system DNS resolver for direct RU traffic', () {
      final config = _defaultBuilder(
        subscription,
        useRussiaRouteData: true,
        dnsDirectResolver: 'device://network',
      ).build();
      final servers = (config['dns'] as Map)['servers'] as List;
      expect(servers.singleWhere((server) => server['tag'] == 'dns-direct'), {
        'type': 'local',
        'tag': 'dns-direct',
      });
      expect(
        _domainDecision(config, 'dns', 'service.example.ru', {}),
        'dns-direct',
      );
    });

    test('RU traffic shares proxy DNS without changing its direct route', () {
      final config = _defaultBuilder(
        subscription,
        useRussiaRouteData: true,
        vpnInboundEnabled: true,
        experimentalFakeIpEnabled: true,
        dnsSecureOnly: true,
        dnsDirectResolver: sharedProxyDnsResolver,
        dnsProxyResolver: 'udp://1.1.1.1',
      ).build();
      final servers = (config['dns'] as Map)['servers'] as List;
      expect(
        servers.map((server) => server['tag']),
        isNot(contains('dns-direct')),
      );
      final remote = servers.singleWhere(
        (server) => server['tag'] == 'dns-remote',
      );
      expect(remote['type'], 'https');
      expect(remote['detour'], 'select');
      expect(remote['domain_resolver'], 'dns-local');
      expect(
        _domainDecision(config, 'dns', 'service.example.ru', {}),
        'dns-remote',
      );
      expect(
        _domainDecision(config, 'route', 'service.example.ru', {}),
        'direct',
      );
      final direct = (config['outbounds'] as List).singleWhere(
        (outbound) => outbound['tag'] == 'direct',
      );
      expect(direct['domain_resolver'], 'dns-remote');
      expect((config['route'] as Map)['default_domain_resolver'], 'dns-local');
    });

    test('returns real answers for GeoIP before the FakeIP fallback', () {
      final config = _defaultBuilder(
        subscription,
        useRussiaRouteData: true,
        vpnInboundEnabled: true,
        vpnEnableIpv6: true,
        experimentalFakeIpEnabled: true,
      ).build();
      final rules = (config['dns'] as Map)['rules'] as List;
      final fakeIndex = rules.indexWhere(
        (rule) => rule['server'] == 'dns-fakeip',
      );
      expect(fakeIndex, greaterThan(1));
      expect(rules[fakeIndex - 2], containsPair('action', 'evaluate'));
      expect(rules[fakeIndex - 2], containsPair('server', 'dns-remote'));
      expect(rules[fakeIndex - 2], containsPair('query_type', ['A', 'AAAA']));
      expect(rules[fakeIndex - 1], {
        'match_response': true,
        'rule_set': ['ru-geoip-ru-whitelist', 'ru-geoip-ru'],
        'action': 'respond',
      });
    });

    test('keeps direct domain rules when only a direct list is missing', () {
      final config = _defaultBuilder(
        subscription,
        useRussiaRouteData: true,
        omitRussiaWhitelist: true,
      ).build();
      final route = config['route'] as Map;
      expect(
        (route['rule_set'] as List).map((rule) => rule['tag']),
        isNot(contains('ru-geoip-ru-whitelist')),
      );
      expect(
        _domainDecision(config, 'route', 'service.example.ru', {}),
        'direct',
      );
      expect(
        _domainDecision(config, 'dns', 'service.example.ru', {}),
        'dns-direct',
      );
      expect(
        _domainDecision(config, 'route', 'service.example.ru', {
          'ru-geosite-ru-blocked',
        }),
        'select',
      );
    });

    test('keeps traffic in VPN when a blocked-resource list is missing', () {
      final config = _defaultBuilder(
        subscription,
        useRussiaRouteData: true,
        omitRussiaBlockedIp: true,
        vpnInboundEnabled: true,
        experimentalFakeIpEnabled: true,
      ).build();
      expect(
        _domainDecision(config, 'route', 'service.example.ru', {}),
        'select',
      );
      expect((config['route'] as Map).containsKey('rule_set'), isFalse);
      final dnsRules = (config['dns'] as Map)['rules'] as List;
      expect(dnsRules.map((rule) => rule['action']), ['route']);
      expect(dnsRules.single['server'], 'dns-fakeip');
    });
  });

  test('invalid Russia route paths do not activate route rule sets', () {
    const subscription = Subscription(
      id: 'invalid-russia',
      name: 'Invalid Russia',
      url: 'https://example.com/sub',
      outbounds: [
        Outbound(
          tag: 'node',
          name: 'Node',
          config: {
            'type': 'vless',
            'tag': 'node',
            'server': 'node.example.com',
            'server_port': 443,
            'uuid': 'node-uuid',
          },
        ),
      ],
    );
    final config = SingboxConfigBuilder(
      activeSubscription: subscription,
      selectedProxyTag: '',
      vpnInboundEnabled: true,
      vpnMtu: 1500,
      vpnStrictRoute: true,
      vpnEnableIpv6: false,
      vpnTunImplementation: TunImplementationPreference.native,
      proxyInboundEnabled: false,
      proxyMixedListen: '127.0.0.1',
      proxyMixedPort: 1080,
      dnsDirectResolver: 'udp://1.1.1.1',
      dnsProxyResolver: 'https://dns.cloudflare.com/dns-query',
      urlTestUrl: 'https://www.gstatic.com/generate_204',
      urlTestIntervalSeconds: 900,
      urlTestTimeoutSeconds: 15,
      urlTestConcurrency: 4,
      urlTestUnavailableCheckIntervalSeconds: 30,
      blockLeaks: false,
      adBlockEnabled: false,
      useRussiaRouteData: true,
      russiaGeositeRuBlockedPath: '/definitely/missing/geosite.srs',
      russiaGeositeRuAvailableOnlyInsidePath: '/definitely/missing/inside.srs',
      russiaGeositeCategoryRuPath: '/definitely/missing/category-ru.srs',
      russiaGeoipRuBlockedPath: '/definitely/missing/geoip.srs',
      russiaGeoipRuWhitelistPath: '/definitely/missing/whitelist.srs',
      russiaGeoipRuPath: '/definitely/missing/ru.srs',
      russiaCuratedDirectServicesPath: _russiaRuleSetPath(
        'geosite-ru-available-only-inside.srs',
      ),
      bypassLocalNetwork: true,
      splitRoutingMode: SplitRoutingMode.disabled,
      splitRoutingPackages: const <String>[],
      logLevel: 'warning',
      tcpFastOpenEnabled: true,
      tcpMultiPathEnabled: false,
      tlsFragmentationMode: TlsFragmentationMode.disabled,
      interruptExistingConnections: true,
      urlTestStrictTolerance: true,
      markAllServersRussia: false,
    ).build();

    final route = (config['route'] as Map).cast<String, dynamic>();
    final routeRules = (route['rules'] as List).cast<Map<dynamic, dynamic>>();
    expect(route.containsKey('rule_set'), isFalse);
    expect(route['final'], 'select');
    expect((config['dns'] as Map)['final'], 'dns-remote');
    expect(
      routeRules.any((rule) => rule['rule_set'] == 'ru-direct-services'),
      isFalse,
    );
    expect(
      routeRules.any((rule) => rule['rule_set'] == 'ru-geosite-ru-blocked'),
      isFalse,
    );
  });

  test(
    'punycode РФ names use RU direct DNS and route after blocked exceptions',
    () {
      const subscription = Subscription(
        id: 'idn-route',
        name: 'IDN',
        url: '',
        outbounds: [
          Outbound(
            tag: 'node',
            name: 'Node',
            config: {
              'type': 'vless',
              'server': 'node.example',
              'server_port': 443,
              'uuid': 'node-uuid',
            },
          ),
        ],
      );
      final config = _defaultBuilder(
        subscription,
        useRussiaRouteData: true,
      ).build();
      final route = (config['route'] as Map).cast<String, dynamic>();
      final routeRules = (route['rules'] as List).cast<Map<dynamic, dynamic>>();
      final blockedIndex = routeRules.indexWhere(
        (rule) =>
            (rule['rule_set'] as Object?) is List &&
            (rule['rule_set'] as List).contains('ru-geosite-ru-blocked'),
      );
      final curatedIndex = routeRules.indexWhere(
        (rule) => rule['rule_set'] == 'ru-direct-services',
      );
      expect(blockedIndex, greaterThanOrEqualTo(0));
      expect(curatedIndex, greaterThan(blockedIndex));
      expect(
        _domainDecision(config, 'dns', 'example.xn--p1ai', {}),
        'dns-direct',
      );
      expect(
        _domainDecision(config, 'route', 'example.xn--p1ai', {}),
        'direct',
      );
      expect(
        _domainDecision(config, 'route', 'example.xn--p1ai', {
          'ru-geosite-ru-blocked',
        }),
        'select',
      );
      expect(
        _domainDecision(config, 'dns', 'example.xn--p1ai', {
          'ru-geosite-ru-blocked',
        }),
        'dns-remote',
      );
      expect(
        _domainDecision(config, 'route', 'example.xn--p1ai.evil.com', {}),
        'select',
      );
    },
  );

  group('DNS follows the active traffic selector', () {
    const subscription = Subscription(
      id: 'dns-selection',
      name: 'DNS selection',
      url: '',
      groups: [
        SubscriptionGroup(
          tag: 'group',
          name: 'Group',
          outboundTags: ['ordinary', 'hop-b'],
        ),
      ],
      proxyChains: [
        SubscriptionProxyChain(
          tag: 'chain-a',
          name: 'Chain A',
          targetTag: 'exit',
          detourTag: 'hop-a',
        ),
        SubscriptionProxyChain(
          tag: 'chain-b',
          name: 'Chain B',
          targetTag: 'exit',
          detourTag: 'hop-b',
        ),
      ],
      outbounds: [
        Outbound(
          tag: 'ordinary',
          name: 'Ordinary',
          config: {
            'type': 'socks',
            'server': 'ordinary.example',
            'server_port': 1080,
            'domain_resolver': 'dns-remote',
          },
        ),
        Outbound(
          tag: 'hop-a',
          name: 'Hop A',
          config: {
            'type': 'hysteria2',
            'server': 'hop-a.example',
            'server_port': 443,
            'password': 'test-password',
            'domain_resolver': {
              'server': 'dns-remote',
              'strategy': 'ipv4_only',
              'timeout': '5s',
            },
          },
        ),
        Outbound(
          tag: 'hop-b',
          name: 'Hop B',
          config: {
            'type': 'socks',
            'server': 'hop-b.example',
            'server_port': 1080,
          },
        ),
        Outbound(
          tag: 'exit',
          name: 'Exit',
          config: {
            'type': 'vless',
            'server': 'exit.example',
            'server_port': 443,
            'uuid': 'test-uuid',
            'domain_resolver': 'dns-remote',
          },
        ),
      ],
    );

    for (final selected in ['ordinary', 'group', 'chain-a', 'chain-b']) {
      test('$selected does not pin DNS to an unrelated chain entry', () {
        final config = _defaultBuilder(
          subscription,
          selectedProxyTag: selected,
          dnsDirectThroughProxy: true,
          dnsDirectResolver: 'tls://direct-dns.example',
          dnsProxyResolver: 'https://proxy-dns.example/dns-query',
        ).build();
        final outbounds = (config['outbounds'] as List)
            .cast<Map<String, dynamic>>();
        final selector = outbounds.singleWhere(
          (outbound) => outbound['tag'] == 'select',
        );
        final dns = config['dns'] as Map;
        final servers = (dns['servers'] as List).cast<Map<String, dynamic>>();

        expect(selector['default'], selected);
        expect(selector['outbounds'], containsAll(['chain-a', 'chain-b']));
        expect(dns['final'], 'dns-remote');
        for (final tag in ['dns-remote', 'dns-direct']) {
          final server = servers.singleWhere((server) => server['tag'] == tag);
          expect(server['detour'], 'select');
          expect(server['domain_resolver'], 'dns-local');
        }
      });
    }

    test('hostname entries bootstrap independently of selected DNS', () {
      final config = _defaultBuilder(
        subscription,
        selectedProxyTag: 'chain-a',
      ).build();
      final outbounds = (config['outbounds'] as List)
          .cast<Map<String, dynamic>>();
      Map<String, dynamic> outbound(String tag) =>
          outbounds.singleWhere((outbound) => outbound['tag'] == tag);

      expect(outbound('ordinary')['domain_resolver'], 'dns-local');
      expect(outbound('hop-a')['domain_resolver'], {
        'server': 'dns-local',
        'strategy': 'ipv4_only',
        'timeout': '5s',
      });
      expect(outbound('hop-b').containsKey('domain_resolver'), isFalse);
      expect((config['route'] as Map)['default_domain_resolver'], 'dns-local');
      for (final chain in ['chain-a', 'chain-b']) {
        expect(outbound(chain)['server'], 'exit.example');
        expect(outbound(chain).containsKey('domain_resolver'), isFalse);
      }
      expect(outbound('chain-a')['detour'], 'hop-a');
      expect(outbound('chain-b')['detour'], 'hop-b');
      expect(
        subscription.outbounds[1].config['domain_resolver'],
        containsPair('server', 'dns-remote'),
      );
    });
  });

  test('DNS builder supports udp tcp tls https and device resolvers', () {
    const subscription = Subscription(
      id: 'dns-sub',
      name: 'DNS',
      url: 'https://example.com/sub',
      outbounds: [
        Outbound(
          tag: 'node',
          name: 'Node',
          config: {
            'type': 'vless',
            'tag': 'node',
            'server': 'node.example.com',
            'server_port': 443,
            'uuid': 'node-uuid',
          },
        ),
      ],
    );

    Map<String, dynamic> remoteDns(String proxyResolver) {
      final config = _defaultBuilder(
        subscription,
        dnsDirectResolver: 'device://network',
        dnsProxyResolver: proxyResolver,
      ).build();
      final servers = (config['dns'] as Map)['servers'] as List;
      return servers.cast<Map<String, dynamic>>().firstWhere(
        (server) => server['tag'] == 'dns-remote',
      );
    }

    expect(remoteDns('udp://1.1.1.1')['type'], 'udp');
    expect(remoteDns('1.1.1.1'), {
      'type': 'udp',
      'tag': 'dns-remote',
      'server': '1.1.1.1',
      'server_port': 53,
      'detour': 'select',
    });
    expect(remoteDns('tcp://1.1.1.1')['type'], 'tcp');
    expect(remoteDns('tls://dns.google')['server_port'], 853);
    expect(remoteDns('tls://dns.google')['domain_resolver'], 'dns-local');
    expect(remoteDns('https://dns.google/dns-query'), {
      'type': 'https',
      'tag': 'dns-remote',
      'server': 'dns.google',
      'server_port': 443,
      'path': '/dns-query',
      'detour': 'select',
      'domain_resolver': 'dns-local',
    });

    Map<String, dynamic> directDns(String directResolver) {
      final config = _defaultBuilder(
        subscription,
        dnsDirectResolver: directResolver,
      ).build();
      final servers = (config['dns'] as Map)['servers'] as List;
      return servers.cast<Map<String, dynamic>>().firstWhere(
        (server) => server['tag'] == 'dns-direct',
      );
    }

    for (final resolver in const [
      'udp://dns.example',
      'tcp://dns.example',
      'tls://dns.example',
      'https://dns.example/dns-query',
    ]) {
      expect(
        directDns(resolver)['domain_resolver'],
        'dns-local',
        reason: '$resolver needs a non-circular bootstrap resolver',
      );
    }
    expect(directDns('1.1.1.1'), {
      'type': 'udp',
      'tag': 'dns-direct',
      'server': '1.1.1.1',
      'server_port': 53,
    });

    final config = _defaultBuilder(
      subscription,
      dnsDirectResolver: 'device://network',
    ).build();
    final servers = (config['dns'] as Map)['servers'] as List;
    final direct = servers.cast<Map<String, dynamic>>().firstWhere(
      (server) => server['tag'] == 'dns-direct',
    );
    expect(direct['type'], 'local');
    expect(
      (config['route'] as Map)['default_domain_resolver'],
      'dns-local',
      reason: 'proxy endpoint resolution must not depend on custom DNS',
    );

    expect(
      () => _defaultBuilder(
        subscription,
        dnsProxyResolver: 'dot://1.1.1.1',
      ).build(),
      throwsFormatException,
    );
  });

  test(
    'secure DNS policy upgrades plaintext resolvers and verifies DoT SNI',
    () {
      const subscription = Subscription(
        id: 'secure-dns-sub',
        name: 'Secure DNS',
        url: 'https://example.com/sub',
        outbounds: [
          Outbound(
            tag: 'node',
            name: 'Node',
            config: {
              'type': 'vless',
              'tag': 'node',
              'server': 'node.example.com',
              'server_port': 443,
              'uuid': 'node-uuid',
            },
          ),
        ],
      );

      final config = _defaultBuilder(
        subscription,
        dnsDirectResolver: 'udp://8.8.8.8',
        dnsProxyResolver: 'device://network',
        dnsSecureOnly: true,
      ).build();
      final servers = ((config['dns'] as Map)['servers'] as List)
          .cast<Map<String, dynamic>>();
      final direct = servers.firstWhere(
        (server) => server['tag'] == 'dns-direct',
      );
      final remote = servers.firstWhere(
        (server) => server['tag'] == 'dns-remote',
      );

      expect(direct, {
        'type': 'tls',
        'tag': 'dns-direct',
        'server': '1.1.1.1',
        'server_port': 853,
        'tls': {'enabled': true, 'server_name': 'one.one.one.one'},
      });
      expect(remote['type'], 'https');
      expect(remote['server'], 'dns.cloudflare.com');
      expect(remote['detour'], 'select');
    },
  );

  test(
    'direct DNS can use the proxy without proxying direct website traffic',
    () {
      const subscription = Subscription(
        id: 'dns-detour-sub',
        name: 'DNS detour',
        url: 'https://example.com/sub',
        outbounds: [
          Outbound(
            tag: 'node',
            name: 'Node',
            config: {
              'type': 'vless',
              'tag': 'node',
              'server': 'node.example.com',
              'server_port': 443,
              'uuid': 'node-uuid',
            },
          ),
        ],
      );

      final config = _defaultBuilder(
        subscription,
        dnsDirectResolver: defaultSecureDnsDirectResolver,
        dnsDirectThroughProxy: true,
        trafficRulePreset: TrafficRulePreset.aiViaVpn,
        russiaAiServicesPath: _russiaRuleSetPath('geosite-ru-blocked.srs'),
      ).build();
      final servers = ((config['dns'] as Map)['servers'] as List)
          .cast<Map<String, dynamic>>();
      final direct = servers.firstWhere(
        (server) => server['tag'] == 'dns-direct',
      );

      expect(direct['detour'], 'select');
      expect((config['route'] as Map)['final'], 'direct');
    },
  );

  test('system DNS never silently drops a proxy detour', () {
    const subscription = Subscription(
      id: 'system-dns',
      name: 'System DNS',
      url: 'https://example.com/sub',
      outbounds: [
        Outbound(
          tag: 'node',
          name: 'Node',
          config: {
            'type': 'socks',
            'tag': 'node',
            'server': '127.0.0.1',
            'server_port': 1080,
          },
        ),
      ],
    );
    expect(
      () => _defaultBuilder(
        subscription,
        dnsDirectResolver: 'device://network',
        dnsDirectThroughProxy: true,
      ).build(),
      throwsFormatException,
    );
    expect(
      () => _defaultBuilder(
        subscription,
        dnsProxyResolver: 'device://network',
      ).build(),
      throwsFormatException,
    );
    final config = _defaultBuilder(
      subscription,
      dnsDirectResolver: 'device://network',
    ).build();
    expect(
      ((config['dns'] as Map<String, dynamic>)['servers'] as List<dynamic>)
          .cast<Map<String, dynamic>>()
          .firstWhere((server) => server['tag'] == 'dns-direct'),
      {'type': 'local', 'tag': 'dns-direct'},
    );
  });

  test('Russia routes use the configured shared direct DNS resolver', () {
    const subscription = Subscription(
      id: 'ru-dns-sub',
      name: 'RU DNS',
      url: 'https://example.com/sub',
      outbounds: [
        Outbound(
          tag: 'node',
          name: 'Node',
          config: {
            'type': 'vless',
            'tag': 'node',
            'server': 'node.example.com',
            'server_port': 443,
            'uuid': 'node-uuid',
          },
        ),
      ],
    );

    final config = _defaultBuilder(
      subscription,
      useRussiaRouteData: true,
      dnsDirectResolver: '77.88.8.1',
    ).build();

    final servers = ((config['dns'] as Map)['servers'] as List)
        .cast<Map<String, dynamic>>();
    final ruDirect = servers.firstWhere(
      (server) => server['tag'] == 'dns-direct',
    );
    expect(ruDirect['type'], 'udp');
    expect(ruDirect['server'], '77.88.8.1');
  });

  test(
    'routes only AI categories through VPN when the AI preset is active',
    () {
      const subscription = Subscription(
        id: 'ai-rule',
        name: 'AI rule',
        url: 'https://example.com/sub',
        outbounds: [
          Outbound(
            tag: 'node',
            name: 'Node',
            config: {
              'type': 'vless',
              'tag': 'node',
              'server': 'node.example.com',
              'server_port': 443,
              'uuid': 'node-uuid',
            },
          ),
        ],
      );

      final config = _defaultBuilder(
        subscription,
        trafficRulePreset: TrafficRulePreset.aiViaVpn,
        russiaAiServicesPath: _russiaRuleSetPath('geosite-ru-blocked.srs'),
      ).build();

      final route = config['route'] as Map<String, dynamic>;
      final dns = config['dns'] as Map<String, dynamic>;
      final ruleSets = (route['rule_set'] as List).cast<Map<String, dynamic>>();
      final rules = (route['rules'] as List).cast<Map<String, dynamic>>();

      expect(route['final'], 'direct');
      expect(dns['final'], 'dns-direct');
      expect(ruleSets.any((item) => item['tag'] == 'ai-services'), isTrue);
      expect(
        rules.any(
          (item) =>
              item['rule_set'] == 'ai-services' && item['outbound'] == 'select',
        ),
        isTrue,
      );
    },
  );

  test(
    'keeps the usual proxy route when selected social rule data is missing',
    () {
      const subscription = Subscription(
        id: 'social-rule',
        name: 'Social rule',
        url: 'https://example.com/sub',
        outbounds: [
          Outbound(
            tag: 'node',
            name: 'Node',
            config: {
              'type': 'vless',
              'tag': 'node',
              'server': 'node.example.com',
              'server_port': 443,
              'uuid': 'node-uuid',
            },
          ),
        ],
      );

      final config = _defaultBuilder(
        subscription,
        trafficRulePreset: TrafficRulePreset.socialViaVpn,
      ).build();

      final route = config['route'] as Map<String, dynamic>;
      final ruleSets =
          (route['rule_set'] as List?)?.cast<Map<String, dynamic>>() ??
          const <Map<String, dynamic>>[];

      expect(route['final'], 'select');
      expect(ruleSets.any((item) => item['tag'] == 'social-services'), isFalse);
    },
  );
  test(
    'home proxy cache retains only the selected proxy for a large profile',
    () {
      final subscription = Subscription(
        id: 'large',
        name: 'Large profile',
        url: 'https://example.test/large',
        selectedProxyTag: 'node-777',
        outbounds: List<Outbound>.generate(
          1000,
          (index) => Outbound(
            tag: 'node-$index',
            name: 'Node $index',
            config: {
              'type': 'vless',
              'server': 'node-$index.example.test',
              'server_port': 443,
              'uuid': '7c6a5b3e-4f1a-4d2b-8c9e-1a2b3c4d5e6f',
            },
          ),
        ),
      );

      final cache = buildHomeProxyCache(
        ProxyCacheBuildInput(
          subscription: subscription,
          selectedProxyTag: 'node-777',
          lowestLatency: null,
          runtimeLowestOutboundTag: null,
          runtimeLowestSelections: const <String, String>{},
          urlTestInFlight: false,
          runtimeLatencies: const <String, int>{},
          unavailableLatencyTags: const <String>{},
          latencyErrors: const <String, String>{},
          runtimeGroupSelections: const <String, String>{},
          markAllServersRussia: false,
        ),
      );

      expect(cache.includesFullProxyList, isFalse);
      expect(cache.totalTopLevelProxyCount, 1000);
      expect(cache.activeProxies, isEmpty);
      expect(cache.groupChildrenByTag, isEmpty);
      expect(cache.displayProxy?.tag, 'node-777');
    },
  );

  test(
    'vpnEnableIpv6: false restricts TUN to IPv4 and sets DNS strategy to ipv4_only',
    () {
      final builder = _defaultBuilder(
        const Subscription(
          id: 'sub-1',
          name: 'Sub',
          url: 'https://example.com/sub',
          selectedProxyTag: '',
          groups: <SubscriptionGroup>[],
        ),
        vpnInboundEnabled: true,
        vpnEnableIpv6: false,
        experimentalFakeIpEnabled: true,
      );
      final config = builder.build();
      final inbounds = config['inbounds'] as List<dynamic>;
      final tunIn =
          inbounds.firstWhere((i) => (i as Map)['tag'] == 'tun-in')
              as Map<String, dynamic>;
      expect(tunIn['address'], ['172.19.0.1/30']);

      final dns = config['dns'] as Map<String, dynamic>;
      expect(dns['strategy'], 'ipv4_only');

      final servers = dns['servers'] as List<dynamic>;
      final fakeIpServer =
          servers.firstWhere((s) => (s as Map)['tag'] == 'dns-fakeip')
              as Map<String, dynamic>;
      expect(fakeIpServer.containsKey('inet6_range'), isFalse);

      final rules = dns['rules'] as List<dynamic>;
      final fakeIpRule =
          rules.firstWhere((r) => (r as Map)['server'] == 'dns-fakeip')
              as Map<String, dynamic>;
      expect(fakeIpRule['query_type'], ['A']);
    },
  );

  test(
    'vpnEnableIpv6: true includes IPv6 in TUN, sets DNS strategy to prefer_ipv4, and enables AAAA in fakeip',
    () {
      final builder = _defaultBuilder(
        const Subscription(
          id: 'sub-1',
          name: 'Sub',
          url: 'https://example.com/sub',
          selectedProxyTag: '',
          groups: <SubscriptionGroup>[],
        ),
        vpnInboundEnabled: true,
        vpnEnableIpv6: true,
        experimentalFakeIpEnabled: true,
      );
      final config = builder.build();
      final inbounds = config['inbounds'] as List<dynamic>;
      final tunIn =
          inbounds.firstWhere((i) => (i as Map)['tag'] == 'tun-in')
              as Map<String, dynamic>;
      expect(tunIn['address'], ['172.19.0.1/30', 'fdfe:dcba:9876::1/126']);

      final dns = config['dns'] as Map<String, dynamic>;
      expect(dns['strategy'], 'prefer_ipv4');

      final servers = dns['servers'] as List<dynamic>;
      final fakeIpServer =
          servers.firstWhere((s) => (s as Map)['tag'] == 'dns-fakeip')
              as Map<String, dynamic>;
      expect(fakeIpServer['inet6_range'], 'fc00::/18');

      final rules = dns['rules'] as List<dynamic>;
      final fakeIpRule =
          rules.firstWhere((r) => (r as Map)['server'] == 'dns-fakeip')
              as Map<String, dynamic>;
      expect(fakeIpRule['query_type'], ['A', 'AAAA']);
    },
  );

  test('proxy-only mode leaves DNS address-family selection to the system', () {
    final config = _defaultBuilder(
      const Subscription(
        id: 'proxy-only-sub',
        name: 'Proxy only',
        url: 'https://example.com/sub',
      ),
      vpnInboundEnabled: false,
      vpnEnableIpv6: false,
      proxyInboundEnabled: true,
      proxyUsername: 'proxy-user',
      proxyPassword: 'proxy-password-123',
    ).build();

    final dns = config['dns'] as Map<String, dynamic>;
    expect(dns.containsKey('strategy'), isFalse);
  });
}

String _domainDecision(
  Map<String, dynamic> config,
  String section,
  String domain,
  Set<String> ruleSetMemberships,
) {
  bool matches(Map<dynamic, dynamic> rule) {
    bool matched;
    if (rule['type'] == 'logical') {
      final children = (rule['rules'] as List).cast<Map<dynamic, dynamic>>();
      matched = rule['mode'] == 'and'
          ? children.every(matches)
          : children.any(matches);
    } else if (rule.containsKey('rule_set')) {
      final tags = rule['rule_set'] is List
          ? rule['rule_set'] as List
          : [rule['rule_set']];
      matched = tags.any(ruleSetMemberships.contains);
    } else if (rule.containsKey('domain_suffix')) {
      matched = (rule['domain_suffix'] as List).any(
        (suffix) => domain == suffix || domain.endsWith('.$suffix'),
      );
    } else if (rule.containsKey('domain')) {
      matched = (rule['domain'] as List).contains(domain);
    } else {
      matched = false;
    }
    return rule['invert'] == true ? !matched : matched;
  }

  final policy = config[section] as Map<String, dynamic>;
  for (final rule in (policy['rules'] as List).cast<Map<dynamic, dynamic>>()) {
    if (matches(rule)) {
      return (rule['outbound'] ??
              rule['server'] ??
              rule['rcode'] ??
              rule['action'])
          as String;
    }
  }
  return policy['final'] as String;
}

SingboxConfigBuilder _defaultBuilder(
  Subscription subscription, {
  String selectedProxyTag = '',
  bool useRussiaRouteData = false,
  bool omitRussiaWhitelist = false,
  bool omitRussiaBlockedIp = false,
  TrafficRulePreset trafficRulePreset = TrafficRulePreset.none,
  List<TrafficRuleOverride> trafficRuleOverrides = const [],
  bool markAllServersRussia = false,
  String urlTestUrl = 'https://www.gstatic.com/generate_204',
  int urlTestIntervalSeconds = 180,
  int urlTestTimeoutSeconds = 15,
  int urlTestConcurrency = 30,
  int urlTestUnavailableCheckIntervalSeconds = 5,
  bool urlTestStrictTolerance = true,
  bool experimentalFakeIpEnabled = false,
  TlsFragmentationMode tlsFragmentationMode = TlsFragmentationMode.disabled,
  bool allowUntrustedProxyCertificates = false,
  bool vpnInboundEnabled = false,
  bool vpnEnableIpv6 = false,
  TunImplementationPreference vpnTunImplementation =
      TunImplementationPreference.native,
  bool proxyInboundEnabled = false,
  String proxyMixedListen = '127.0.0.1',
  String proxyUsername = defaultProxyUsername,
  String proxyPassword = '',
  SplitRoutingMode splitRoutingMode = SplitRoutingMode.disabled,
  List<String> splitRoutingPackages = const <String>[],
  bool adBlockEnabled = false,
  bool blockLeaks = false,
  String? adBlockBlockRuleSetPath,
  String? adBlockAllowRuleSetPath,
  String dnsDirectResolver = 'udp://1.1.1.1',
  String dnsProxyResolver = 'https://dns.cloudflare.com/dns-query',
  bool dnsSecureOnly = false,
  bool dnsDirectThroughProxy = false,
  String? russiaAiServicesPath,
  String? russiaSocialServicesPath,
  LibboxCapabilities capabilities = LibboxCapabilities.bundledLegacy,
}) {
  return SingboxConfigBuilder(
    activeSubscription: subscription,
    selectedProxyTag: selectedProxyTag,
    vpnInboundEnabled: vpnInboundEnabled,
    vpnMtu: 3400,
    vpnStrictRoute: true,
    vpnEnableIpv6: vpnEnableIpv6,
    vpnTunImplementation: vpnTunImplementation,
    proxyInboundEnabled: proxyInboundEnabled,
    proxyMixedListen: proxyMixedListen,
    proxyMixedPort: 1080,
    proxyUsername: proxyUsername,
    proxyPassword: proxyPassword,
    dnsDirectResolver: dnsDirectResolver,
    dnsProxyResolver: dnsProxyResolver,
    dnsSecureOnly: dnsSecureOnly,
    dnsDirectThroughProxy: dnsDirectThroughProxy,
    urlTestUrl: urlTestUrl,
    urlTestIntervalSeconds: urlTestIntervalSeconds,
    urlTestTimeoutSeconds: urlTestTimeoutSeconds,
    urlTestConcurrency: urlTestConcurrency,
    urlTestUnavailableCheckIntervalSeconds:
        urlTestUnavailableCheckIntervalSeconds,
    blockLeaks: blockLeaks,
    adBlockEnabled: adBlockEnabled,
    adBlockBlockRuleSetPath: adBlockBlockRuleSetPath,
    adBlockAllowRuleSetPath: adBlockAllowRuleSetPath,
    useRussiaRouteData: useRussiaRouteData,
    russiaGeositeRuBlockedPath: useRussiaRouteData
        ? _russiaRuleSetPath('geosite-ru-blocked.srs')
        : null,
    russiaGeositeRuAvailableOnlyInsidePath: useRussiaRouteData
        ? _russiaRuleSetPath('geosite-ru-available-only-inside.srs')
        : null,
    russiaGeositeCategoryRuPath: useRussiaRouteData
        ? _russiaRuleSetPath('geosite-category-ru.srs')
        : null,
    russiaGeoipRuBlockedPath: useRussiaRouteData && !omitRussiaBlockedIp
        ? _russiaRuleSetPath('geoip-ru-blocked.srs')
        : null,
    russiaGeoipRuWhitelistPath: useRussiaRouteData && !omitRussiaWhitelist
        ? _russiaRuleSetPath('geoip-ru-whitelist.srs')
        : null,
    russiaGeoipRuPath: useRussiaRouteData
        ? _russiaRuleSetPath('geoip-ru.srs')
        : null,
    russiaCuratedDirectServicesPath: useRussiaRouteData
        ? _russiaRuleSetPath('geosite-ru-available-only-inside.srs')
        : null,
    russiaAiServicesPath: useRussiaRouteData
        ? russiaAiServicesPath ?? _russiaRuleSetPath('geosite-ru-blocked.srs')
        : russiaAiServicesPath,
    russiaSocialServicesPath: russiaSocialServicesPath,
    trafficRulePreset: trafficRulePreset,
    trafficRuleOverrides: trafficRuleOverrides,
    bypassLocalNetwork: true,
    splitRoutingMode: splitRoutingMode,
    splitRoutingPackages: splitRoutingPackages,
    logLevel: 'warning',
    tcpFastOpenEnabled: true,
    tcpMultiPathEnabled: false,
    tlsFragmentationMode: tlsFragmentationMode,
    allowUntrustedProxyCertificates: allowUntrustedProxyCertificates,
    interruptExistingConnections: true,
    urlTestStrictTolerance: urlTestStrictTolerance,
    experimentalFakeIpEnabled: experimentalFakeIpEnabled,
    markAllServersRussia: markAllServersRussia,
    capabilities: capabilities,
  );
}

String _russiaRuleSetPath(String fileName) {
  return '${Directory.current.path}/assets/route_data/russia/$fileName';
}

Map<String, dynamic> _xrayVlessOutbound(String tag, String server) {
  return {
    'protocol': 'vless',
    'tag': tag,
    'settings': {
      'vnext': [
        {
          'address': server,
          'port': 443,
          'users': [
            {'id': '$tag-uuid', 'encryption': 'none'},
          ],
        },
      ],
    },
  };
}
