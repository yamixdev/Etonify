import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:meow_client/data/subscription/parsers/xray_finalmask.dart';
import 'package:meow_client/data/subscription/subscription_parser.dart';
import 'package:meow_client/data/subscription/subscription_store.dart';
import 'package:meow_client/features/subscriptions/subscription_server_catalog.dart';
import 'package:meow_client/models/subscription.dart';
import 'package:meow_client/models/xray_provider_profile.dart';
import 'package:meow_client/singbox/libbox_capabilities.dart';
import 'package:meow_client/singbox/singbox_config_builder.dart';

void main() {
  test('keeps Xray group membership and export in mixed JSON', () {
    const uuid = '00000000-0000-4000-8000-000000000001';
    final raw = jsonEncode([
      'socks://standalone.example:1080#Standalone',
      {
        'Remarks': 'Mixed profile',
        'OUTBOUNDS': [
          for (final tag in ['node-a', 'node-b'])
            {
              'Protocol': 'vless',
              'Tag': tag,
              'Settings': {'Address': '$tag.example', 'Port': 443, 'Id': uuid},
            },
        ],
        'Routing': {
          'Rules': [
            {'Network': 'tcp,udp', 'BalancerTag': 'auto'},
          ],
          'Balancers': [
            {
              'Tag': 'auto',
              'Selector': ['node-'],
              'Strategy': {'Type': 'leastPing'},
            },
          ],
        },
      },
    ]);
    final parsed = SubscriptionParser.parse(raw);
    final payload = SubscriptionStore.buildSubscriptionPayloadForTest(parsed);
    final subscription = Subscription(
      id: 'mixed-export',
      name: 'Synthetic subscription',
      url: 'file:///synthetic.json',
      rawContent: raw,
      outbounds: payload.outbounds.map(Outbound.fromMap).toList(),
      groups: payload.groups.map(SubscriptionGroup.fromMap).toList(),
    );
    expect(payload.warnings, isEmpty);
    expect(subscription.outbounds.map((node) => node.server), [
      'standalone.example',
      'node-a.example',
      'node-b.example',
    ]);
    final profile = subscription.groups.singleWhere(
      (group) => group.config[xrayProfileKey] == true,
    );
    expect(profile.outboundTags, hasLength(2));
    final exported = SubscriptionServerCatalog(
      subscription,
    ).exportGroup(profile.tag);
    expect(exported['remarks'], 'Mixed profile');
    expect(exported['outbounds'], hasLength(2));
  });

  test('preserves TCP FinalMask in imported outbounds and checks the core', () {
    const uuid = '00000000-0000-4000-8000-000000000001';
    const mask = {
      'tcp': [
        {
          'type': 'fragment',
          'settings': {
            'packets': 'tlshello',
            'lengths': ['1-3', 8],
            'delays': [0, 1],
            'maxSplit': '4',
          },
        },
      ],
      'quicParams': <String, dynamic>{},
    };
    final parsed = SubscriptionParser.parse(
      jsonEncode({
        'outbounds': [
          for (final (name, network) in [('one', 'raw'), ('two', 'grpc')])
            {
              'protocol': 'vless',
              'tag': name,
              'settings': {'address': '$name.example', 'port': 443, 'id': uuid},
              'streamSettings': {'network': network, 'finalmask': mask},
            },
        ],
      }),
    );
    expect(parsed.warnings, isEmpty);
    final payload = SubscriptionStore.buildSubscriptionPayloadForTest(parsed);
    expect(payload.warnings, isEmpty);
    expect(payload.outbounds, hasLength(2));
    const expected = {
      'tls_hello': true,
      'lengths': [
        [1, 3],
        [8, 8],
      ],
      'delays': [
        [0, 0],
        [1, 1],
      ],
      'max_split': [4, 4],
    };
    final updatedCore = LibboxCapabilities.parseOrLegacy(
      '{"api_version":1,"supports_xray_tcp_fragment":true}',
    );
    for (final outbound in payload.outbounds.map(Outbound.fromMap)) {
      expect(outbound.config[xrayFragmentKey], expected);
      expect(
        SingboxConfigBuilder.outboundCapabilityError(
          outbound.config,
          updatedCore,
        ),
        isNull,
      );
      expect(
        SingboxConfigBuilder.outboundCapabilityError(
          outbound.config,
          LibboxCapabilities.parseOrLegacy('{"api_version":1}'),
        ),
        contains('fragment'),
      );
    }
    final encoded = Uri.encodeQueryComponent(encodeXrayLinkFragment(expected)!);
    final links =
        'vless://$uuid@one.example:443?fm=$encoded#One\n'
        'trojan://synthetic@two.example:443?fragment=1-3,,tlshello,4#Two';
    final linked = SubscriptionParser.parse(base64.encode(utf8.encode(links)));
    expect(linked.warnings, isEmpty);
    expect(linked.outbounds.map((node) => node[xrayFragmentKey]), [
      expected,
      {
        'tls_hello': true,
        'lengths': [
          [1, 3],
        ],
        'max_split': [4, 4],
      },
    ]);
  });

  test(
    'uses the sing-box parser for wrapped JSON and the link parser for lists',
    () {
      String wrap(String value) => base64.encode(utf8.encode(value));
      const uuid = '00000000-0000-4000-8000-000000000001';
      final singBox = SubscriptionParser.parse(
        wrap(
          jsonEncode({
            'outbounds': [
              {
                'type': 'vless',
                'tag': 'one',
                'server': 'one.example',
                'server_port': 443,
                'uuid': uuid,
              },
            ],
          }),
        ),
      );
      final links = SubscriptionParser.parse(
        wrap(
          'vless://$uuid@one.example:443#First\n'
          'trojan://synthetic@two.example:443#Second',
        ),
      );

      expect(singBox.format, SubscriptionFormat.singboxConfig);
      expect(singBox.outbounds.single['server'], 'one.example');
      expect(links.format, SubscriptionFormat.base64Links);
      expect(links.outbounds.map((node) => node['type']), ['vless', 'trojan']);
    },
  );

  test('imports an Xray subscription with mixed transports and routing', () {
    const node = {
      'protocol': 'vless',
      'tag': 'primary-01',
      'settings': {
        'address': 'vless.example',
        'port': 443,
        'id': '00000000-0000-4000-8000-000000000001',
      },
    };
    const direct = {
      'tag': 'direct',
      'protocol': 'freedom',
      'settings': {'domainStrategy': 'UseIPv4'},
    };
    const block = {'tag': 'block', 'protocol': 'blackhole'};
    final rawJson = jsonEncode([
      {
        'remarks': 'Balanced profile',
        'outbounds': [node, direct, block],
        'observatory': {
          'subjectSelector': ['primary'],
          'probeUrl': 'https://probe.example/generate_204',
          'probeInterval': '1m',
        },
        'routing': {
          'balancers': [
            {
              'tag': 'auto',
              'selector': ['primary'],
              'strategy': {
                'type': 'leastLoad',
                'settings': {
                  'expected': 1,
                  'costs': [
                    {'match': 'primary-01', 'value': 0},
                  ],
                },
              },
            },
          ],
          'rules': [
            {
              'domain': ['domain:destination.example'],
              'balancerTag': 'auto',
            },
            {
              'protocol': ['quic'],
              'outboundTag': 'block',
            },
            {
              'domain': ['geosite:category-ru'],
              'outboundTag': 'direct',
            },
            {'network': 'tcp,udp', 'balancerTag': 'auto'},
          ],
        },
      },
      {
        'remarks': 'QUIC transport profile',
        'outbounds': [
          {
            'tag': 'quic-node',
            'protocol': 'hysteria',
            'settings': {'address': 'hysteria.example', 'port': 443},
            'streamSettings': {
              'network': 'hysteria',
              'security': 'tls',
              'hysteriaSettings': {'version': 2, 'auth': 'synthetic-auth'},
              'finalmask': {
                'udp': [
                  {
                    'type': 'salamander',
                    'settings': {'password': 'synthetic-mask'},
                  },
                ],
                'quicParams': {'congestion': 'bbr', 'debug': false},
              },
            },
          },
          direct,
          block,
        ],
        'routing': {
          'rules': [
            {
              'protocol': ['quic'],
              'outboundTag': 'block',
            },
            {
              'domain': ['geosite:category-ru'],
              'outboundTag': 'direct',
            },
          ],
        },
      },
    ]);
    final wrapped = base64Url.encode(utf8.encode(rawJson)).replaceAll('=', '');
    final parsed = SubscriptionParser.parse(wrapped);
    final plain = SubscriptionParser.parse(rawJson);
    expect(parsed.format, SubscriptionFormat.xrayConfig);
    expect(parsed.toMap(), plain.toMap());
    final payload = SubscriptionStore.buildSubscriptionPayloadForTest(parsed);
    final subscription = Subscription(
      id: 'xray-subscription-test',
      name: 'Synthetic subscription',
      url: 'file:///synthetic.json',
      rawContent: wrapped,
      outbounds: payload.outbounds.map(Outbound.fromMap).toList(),
      groups: payload.groups.map(SubscriptionGroup.fromMap).toList(),
    );
    final capabilities = LibboxCapabilities.parseOrLegacy(
      '{"api_version":1,"supports_provider_profiles":true,'
      '"supports_provider_balancer_costs":true}',
    );

    expect(parsed.warnings, isEmpty);
    expect(payload.warnings, isEmpty);
    final profiles = subscription.groups.where(
      (group) => group.config[xrayProfileKey] == true,
    );
    expect(profiles.map((group) => group.name), [
      'Balanced profile',
      'QUIC transport profile',
    ]);
    for (final group in profiles) {
      expect(
        SingboxConfigBuilder.xrayProfileCompatibilityError(
          subscription,
          group.tag,
          capabilities,
        ),
        isNull,
      );
    }
    expect(
      SubscriptionServerCatalog(subscription).exportGroup(profiles.first.tag),
      (jsonDecode(rawJson) as List).first,
    );
    final hysteria = subscription.outbounds.singleWhere(
      (outbound) => outbound.config['type'] == 'hysteria2',
    );
    expect(hysteria.config['bbr_profile'], 'standard');
    expect(hysteria.config['obfs'], {
      'type': 'salamander',
      'password': 'synthetic-mask',
    });
  });
}
