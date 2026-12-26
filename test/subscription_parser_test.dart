import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:meow_client/data/subscription/parsers/clash_parser.dart';
import 'package:meow_client/data/subscription/parsers/link_parser.dart';
import 'package:meow_client/data/subscription/parsers/singbox_config_parser.dart';
import 'package:meow_client/data/subscription/parsers/sip008_parser.dart';
import 'package:meow_client/data/subscription/parsers/wireguard_config_parser.dart';
import 'package:meow_client/data/subscription/parsers/xray_config_parser.dart';
import 'package:meow_client/data/subscription/outbound_schema.dart';
import 'package:meow_client/data/subscription/subscription_parser.dart';

void main() {
  test('imports every entry in mixed JSON subscriptions', () {
    const uuid = '00000000-0000-4000-8000-000000000001';
    final document = [
      {
        'outbounds': [
          {
            'type': 'trojan',
            'tag': 'A',
            'server': 'a.example',
            'server_port': 443,
            'password': 'synthetic',
          },
        ],
      },
      'vless://$uuid@b.example:443#B',
      {
        'remarks': 'C',
        'outbounds': [
          null,
          {
            'protocol': 'vless',
            'tag': 'node',
            'settings': {'address': 'c.example', 'port': 443, 'id': uuid},
          },
        ],
      },
      'socks://d.example:1080#D',
    ];
    for (final raw in [
      jsonEncode(document),
      base64Encode(utf8.encode(jsonEncode(document))),
    ]) {
      final parsed = SubscriptionParser.parse(raw);
      expect(parsed.outbounds.map((node) => node['server']), [
        'a.example',
        'b.example',
        'c.example',
        'd.example',
      ]);
      expect(parsed.outbounds[2]['_source_scope'], 'xray-2');
      expect(parsed.warnings, isEmpty);
    }
  });

  test('accepts comments and case-insensitive Xray fields', () {
    const raw = '''
      // generated test config
      {
        "Remarks": "Synthetic",
        "OUTBOUNDS": [{
          "Protocol": "vless",
          "Settings": {
            # Xray accepts this comment style too
            "Address": "node.example", "Port": 443,
            "Id": "00000000-0000-4000-8000-000000000001"
          },
          /* keep URL and header values intact */
          "StreamSettings": {
            "Network": "ws",
            "WsSettings": {"Path": "/literal//suffix", "Headers": {"X-Case": "https://example.test/"}}
          }
        }]
      }
    ''';
    for (final content in [raw, base64Encode(utf8.encode(raw))]) {
      final parsed = SubscriptionParser.parse(content);
      final node = parsed.outbounds.single;
      expect(node['server'], 'node.example');
      expect(node['transport'], containsPair('path', '/literal//suffix'));
      expect(
        node['transport']['headers'],
        containsPair('X-Case', 'https://example.test/'),
      );
    }
  });

  test('keeps URL parameters and ignores commented links', () {
    final parsed = SubscriptionParser.parse('''
      // socks://ignored.example:1080
      VLESS://00000000-0000-4000-8000-000000000001@node.example:443?type=ws&path=https://example.test/header#One
      socks://second.example:1080#Two
    ''');
    expect(parsed.outbounds.map((node) => node['server']), [
      'node.example',
      'second.example',
    ]);
    expect(
      parsed.outbounds.first['transport']['path'],
      'https://example.test/header',
    );
  });

  test('legacy Firefox 120 is accepted and normalized for libbox', () {
    final outbound = <String, dynamic>{
      'type': 'trojan',
      'server': 'example.org',
      'server_port': 443,
      'password': 'test-secret',
      'tls': {
        'enabled': true,
        'utls': {'enabled': true, 'fingerprint': ' HelloFirefox_120 '},
      },
    };
    expect(ParsedOutboundSchema.validate(outbound), isNull);
    final runtime = Map<String, dynamic>.of(outbound);
    ParsedOutboundSchema.migrateTo114(runtime);
    expect(runtime['tls']['utls']['fingerprint'], 'firefox');
    expect(outbound['tls']['utls']['fingerprint'], ' HelloFirefox_120 ');

    outbound['tls']['utls']['fingerprint'] = 'unknown-client-hello';
    expect(
      ParsedOutboundSchema.validate(outbound, forRuntime: true),
      'unknown utls fingerprint: unknown-client-hello',
    );
  });

  group('explicit proxy port validation', () {
    for (final scheme in [
      'vless',
      'trojan',
      'hysteria2',
      'hy2',
      'hysteria',
      'hy',
      'tuic',
      'anytls',
    ]) {
      test('$scheme defaults only a missing port', () {
        for (final host in ['example.com', '[2001:db8::1]']) {
          expect(
            LinkParser.tryParse('$scheme://user@$host')?['server_port'],
            443,
          );
          for (final port in [1, 443, 8443, 65535]) {
            expect(
              LinkParser.tryParse('$scheme://user@$host:$port')?['server_port'],
              port,
            );
          }
          for (final port in ['0', '-1', '65536', '70000', 'abc', '443.5']) {
            expect(
              LinkParser.tryParse('$scheme://user@$host:$port'),
              isNull,
              reason: '$scheme must reject explicit port $port',
            );
          }
        }
      });
    }

    test('VMess rejects invalid values without truncation or defaulting', () {
      String link(Map<String, dynamic> fields) =>
          'vmess://${base64Encode(utf8.encode(jsonEncode({'add': 'example.com', 'id': '00000000-0000-0000-0000-000000000001', ...fields})))}';
      expect(LinkParser.tryParse(link({}))?['server_port'], 443);
      for (final port in [1, 65535, '8443', ' 443 ', 443.0]) {
        expect(LinkParser.tryParse(link({'port': port})), isNotNull);
      }
      for (final port in [
        null,
        '',
        'abc',
        false,
        0,
        -1,
        65536,
        '70000',
        443.5,
      ]) {
        expect(
          LinkParser.tryParse(link({'port': port})),
          isNull,
          reason: 'Invalid VMess port: $port',
        );
      }
    });

    test('invalid link does not discard valid neighbors in a subscription', () {
      final result = SubscriptionParser.parse(
        'vless://00000000-0000-0000-0000-000000000001@example.com:70000#Bad\n'
        'vless://00000000-0000-0000-0000-000000000002@example.com:8443#Good',
      );
      expect(result.outbounds, hasLength(1));
      expect(result.outbounds.single['server_port'], 8443);
    });
  });

  test('imports flat and legacy Xray VLESS TCP without dropping nodes', () {
    final result = SubscriptionParser.parse(
      jsonEncode([
        {
          'remarks': 'Finland TCP',
          'outbounds': [
            {
              'protocol': 'vless',
              'tag': 'proxy',
              'settings': {
                'address': 'fi.example',
                'port': 443,
                'id': '00000000-0000-0000-0000-000000000001',
                'encryption': 'none',
              },
              'streamSettings': {'network': 'tcp', 'security': 'none'},
            },
          ],
        },
        {
          'remarks': 'Finland legacy',
          'outbounds': [
            {
              'protocol': 'vless',
              'tag': 'proxy',
              'settings': {
                'vnext': [
                  {
                    'address': 'fi2.example',
                    'port': 8443,
                    'users': [
                      {
                        'id': '00000000-0000-0000-0000-000000000002',
                        'encryption': 'none',
                      },
                    ],
                  },
                ],
              },
              'streamSettings': {'network': 'raw', 'security': 'none'},
            },
          ],
        },
      ]),
    );
    expect(result.outbounds, hasLength(2));
    expect(result.outbounds.map((node) => node['_name']), [
      'Finland TCP',
      'Finland legacy',
    ]);
    expect(result.outbounds.map((node) => node['server']), [
      'fi.example',
      'fi2.example',
    ]);
    for (final node in result.outbounds) {
      expect(node['transport'], isNull);
      expect(node['tls'], isNull);
      expect(ParsedOutboundSchema.validate(node), isNull);
    }
  });

  test(
    'flat Xray VLESS preserves TLS and flow without merging legacy fields',
    () {
      final node = XrayConfigParser.parse(
        jsonEncode({
          'outbounds': [
            {
              'protocol': 'vless',
              'settings': {
                'address': 'flat.example',
                'port': 443,
                'id': 'flat-id',
                'encryption': 'none',
                'flow': 'xtls-rprx-vision',
                'vnext': [
                  {
                    'address': 'old.example',
                    'port': 80,
                    'users': [
                      {'id': 'old-id'},
                    ],
                  },
                ],
              },
              'streamSettings': {
                'network': 'tcp',
                'security': 'tls',
                'tlsSettings': {'serverName': 'tls.example'},
              },
            },
          ],
        }),
      ).single;
      expect(node['server'], 'flat.example');
      expect(node['uuid'], 'flat-id');
      expect(node['flow'], 'xtls-rprx-vision');
      expect(node['tls']['server_name'], 'tls.example');
    },
  );

  // ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
  // Link Parser Tests
  // ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

  group('LinkParser', () {
    test('parses VLESS link', () {
      const link =
          'vless://7c6a5b3e-4f1a-4d2b-8c9e-1a2b3c4d5e6f@server.com:443'
          '?type=ws&security=tls&sni=example.com&fp=chrome&flow=xtls-rprx-vision&packetEncoding=xudp'
          '&path=%2Fpath&host=example.com#My%20Server';

      final r = LinkParser.tryParse(link)!;
      expect(r['type'], 'vless');
      expect(r['server'], 'server.com');
      expect(r['server_port'], 443);
      expect(r['uuid'], '7c6a5b3e-4f1a-4d2b-8c9e-1a2b3c4d5e6f');
      expect(r['flow'], 'xtls-rprx-vision');
      expect(r['packet_encoding'], 'xudp');
      expect(r['tls']['enabled'], true);
      expect(r['tls']['server_name'], 'example.com');
      expect(r['tls']['utls']['fingerprint'], 'chrome');
      expect(r['transport']['type'], 'ws');
      expect(r['transport']['path'], '/path');
      expect(r['_name'], 'My Server');
    });

    test('parses VLESS link with Reality', () {
      const link =
          'vless://uuid@server.com:443'
          '?type=tcp&security=reality&sni=www.google.com'
          '&fp=chrome&pbk=publickey123&sid=ab01#Reality';

      final r = LinkParser.tryParse(link)!;
      expect(r['type'], 'vless');
      expect(r['tls']['enabled'], true);
      expect(r['tls']['reality']['enabled'], true);
      expect(r['tls']['reality']['public_key'], 'publickey123');
      expect(r['tls']['reality']['short_id'], 'ab01');
    });

    test('parses VLESS link with Reality spider_x', () {
      const link =
          'vless://uuid@server.com:443'
          '?type=tcp&security=reality&sni=www.google.com'
          '&fp=chrome&pbk=publickey123&sid=ab01&spx=%2Fassets%3Fed%3D2560#Reality';

      final r = LinkParser.tryParse(link)!;
      expect(r['tls']['reality']['spider_x'], '/assets?ed=2560');
    });

    test('uses interoperable ALPN defaults for VLESS XHTTP links', () {
      const link =
          'vless://uuid@server.com:443'
          '?type=xhttp&security=tls&sni=example.com#XHTTP';

      final r = LinkParser.tryParse(link)!;

      expect(r['transport']['type'], 'xhttp');
      expect(r['tls']['alpn'], ['h2', 'http/1.1']);
    });

    test('preserves explicit ALPN values for VLESS XHTTP links', () {
      const link =
          'vless://uuid@server.com:443'
          '?type=xhttp&security=tls&sni=example.com&alpn=h3%2Ch2#XHTTP';

      final r = LinkParser.tryParse(link)!;

      expect(r['tls']['alpn'], ['h3', 'h2']);
    });

    test('parses VLESS link encryption', () {
      const link =
          'vless://uuid@server.com:443'
          '?type=tcp&encryption=mlkem768x25519plus.native.0rtt.MDG42I0GTLyH5a6fuXipicFe-A_m-FHNYyJGkheQJTs#Encrypted';

      final r = LinkParser.tryParse(link)!;
      expect(
        r['encryption'],
        'mlkem768x25519plus.native.0rtt.MDG42I0GTLyH5a6fuXipicFe-A_m-FHNYyJGkheQJTs',
      );
    });

    test('reads the network parameter as a transport name', () {
      const link =
          'vless://uuid@server.com:443'
          '?network=grpc&serviceName=grpc-service#Grpc';

      final r = LinkParser.tryParse(link)!;
      expect(r['transport'], {'type': 'grpc', 'service_name': 'grpc-service'});
    });

    test('accepts Xray transport aliases', () {
      const raw =
          'vless://uuid@server.com:443'
          '?type=raw&security=tls#Raw';
      const websocket =
          'vless://uuid@server.com:443'
          '?type=websocket&path=%2Fws&host=ws.example#Ws';

      expect(LinkParser.tryParse(raw)!['transport'], isNull);
      expect(LinkParser.tryParse(websocket)!['transport'], {
        'type': 'ws',
        'path': '/ws',
        'headers': {'Host': 'ws.example'},
      });
    });

    test('imports TCP and RAW HTTP headers independently of HTTP/2', () {
      const server =
          'vless://00000000-0000-0000-0000-000000000001@server.example:443';
      final result = SubscriptionParser.parse(
        '$server?type=tcp&headerType=http&security=tls&alpn=http%2F1.1'
        '&host=cdn.example%2Cwww.example&path=%2Fnews#TCP\n'
        '$server?type=raw&headerType=http#RAW\n'
        '$server?type=h2&security=tls#HTTP2',
      );

      expect(result.outbounds, hasLength(3));
      expect(result.outbounds[0]['transport'], {
        'type': 'http',
        'raw_tcp': true,
        'host': ['cdn.example', 'www.example'],
        'path': '/news',
      });
      expect(result.outbounds[0]['tls']['alpn'], ['http/1.1']);
      expect(result.outbounds[1]['transport'], {
        'type': 'http',
        'raw_tcp': true,
      });
      expect(result.outbounds[2]['transport'], {'type': 'http'});
    });

    test('rejects unknown TCP header types and keeps plain TCP links', () {
      const server =
          'vless://00000000-0000-0000-0000-000000000001@server.example:443';
      final result = SubscriptionParser.parse(
        '$server?type=tcp&headerType=unknown#Unknown\n'
        '$server?type=raw&headerType=none#Plain',
      );

      expect(result.outbounds.single['_name'], 'Plain');
      expect(result.outbounds.single['transport'], isNull);
    });

    test('drops a link whose transport the core cannot express', () {
      const mkcp =
          'vless://uuid@server.com:443'
          '?type=mkcp&seed=secret#Mkcp';
      const unknown =
          'vless://uuid@server.com:443'
          '?type=xdrive#Unknown';

      expect(LinkParser.tryParse(mkcp), isNull);
      expect(LinkParser.tryParse(unknown), isNull);
      // A rejected link must not take its neighbours with it.
      final parsed = SubscriptionParser.parse(
        '$mkcp\nvless://uuid@example.com:443#Good',
      );
      expect(parsed.outbounds, hasLength(1));
      expect(parsed.outbounds.single['server'], 'example.com');
    });

    test('rejects invalid VLESS packet encoding during import validation', () {
      const outbound = {
        'type': 'vless',
        'tag': 'bad-vless',
        'server': 'server.com',
        'server_port': 443,
        'uuid': '7c6a5b3e-4f1a-4d2b-8c9e-1a2b3c4d5e6f',
        'packet_encoding': 'wat',
      };

      expect(
        ParsedOutboundSchema.validate(outbound),
        'invalid vless packet_encoding: wat',
      );
      expect(ParsedOutboundSchema.sanitize(outbound), isNull);
    });

    test('rejects Snowtun outbounds without client runtime integration', () {
      const outbound = {
        'type': 'snowtun',
        'tag': 'snowtun',
        'server': 'server.example',
        'server_port': 443,
        'conf_id': 'example',
        'xtun': {'enabled': true},
      };

      expect(
        ParsedOutboundSchema.validate(outbound),
        'unsupported outbound type: snowtun',
      );
      expect(ParsedOutboundSchema.sanitize(outbound), isNull);
    });

    test(
      'validates VLESS reality flow during import and startup validation',
      () {
        const baseOutbound = {
          'type': 'vless',
          'tag': 'vless',
          'server': 'server.com',
          'server_port': 443,
          'uuid': '7c6a5b3e-4f1a-4d2b-8c9e-1a2b3c4d5e6f',
          'tls': {
            'enabled': true,
            'utls': {'enabled': true, 'fingerprint': 'chrome'},
            'reality': {
              'enabled': true,
              'public_key': 'thwa3P0vSbbPNr0n94LqAzpFJGwTX3bpIlTyrIis7S8',
            },
          },
        };

        expect(
          ParsedOutboundSchema.validate({
            ...baseOutbound,
            'flow': 'xtls-rprx-vision',
          }),
          isNull,
        );
        expect(
          ParsedOutboundSchema.validate({...baseOutbound, 'flow': ''}),
          isNull,
        );
        expect(
          ParsedOutboundSchema.validate({
            ...baseOutbound,
            'flow': 'xtls-rprx-direct',
          }),
          'unsupported vless flow: xtls-rprx-direct',
        );
        expect(
          ParsedOutboundSchema.sanitize({
            ...baseOutbound,
            'flow': 'xtls-rprx-direct',
          }),
          isNull,
        );
      },
    );

    test(
      'rejects transport paths with invalid URL escapes during import validation',
      () {
        const baseOutbound = {
          'type': 'vless',
          'tag': 'bad-path',
          'server': 'server.com',
          'server_port': 443,
          'uuid': '7c6a5b3e-4f1a-4d2b-8c9e-1a2b3c4d5e6f',
        };

        final invalidWsPath = {
          ...baseOutbound,
          'transport': {'type': 'ws', 'path': '/api/%zz'},
        };
        final invalidXhttpPath = {
          ...baseOutbound,
          'transport': {'type': 'xhttp', 'path': '/api?ed=%'},
        };

        expect(
          ParsedOutboundSchema.validate(invalidWsPath),
          'invalid ws path: invalid URL escape "%zz"',
        );
        expect(ParsedOutboundSchema.sanitize(invalidWsPath), isNull);
        expect(
          ParsedOutboundSchema.validate(invalidXhttpPath),
          'invalid xhttp path: invalid URL escape "%"',
        );
        expect(ParsedOutboundSchema.sanitize(invalidXhttpPath), isNull);
      },
    );

    test('validates more sing-box init constraints before startup', () {
      expect(
        ParsedOutboundSchema.validate(const {
          'type': 'vmess',
          'tag': 'bad-vmess',
          'server': 'server.com',
          'server_port': 443,
          'uuid': 'test-uuid',
          'packet_encoding': 'wat',
        }),
        'invalid vmess packet_encoding: wat',
      );
      expect(
        ParsedOutboundSchema.validate(const {
          'type': 'tuic',
          'tag': 'bad-tuic',
          'server': 'server.com',
          'server_port': 443,
          'uuid': 'test-uuid',
        }),
        'invalid tuic uuid: test-uuid',
      );
      expect(
        ParsedOutboundSchema.validate(const {
          'type': 'tuic',
          'tag': 'bad-tuic',
          'server': 'server.com',
          'server_port': 443,
          'uuid': '7c6a5b3e-4f1a-4d2b-8c9e-1a2b3c4d5e6f',
          'udp_over_stream': true,
          'udp_relay_mode': 'quic',
        }),
        'udp_over_stream is conflict with udp_relay_mode',
      );
      expect(
        ParsedOutboundSchema.validate(const {
          'type': 'hysteria2',
          'tag': 'bad-hy2',
          'server': 'server.com',
          'server_port': 443,
          'tls': {'enabled': true},
          'obfs': {'type': 'salamander'},
        }),
        'missing hysteria2 obfs password',
      );
      expect(
        ParsedOutboundSchema.validate(const {
          'type': 'wireguard',
          'tag': 'bad-wg',
          'private_key': 'broken',
          'address': ['10.0.0.2/32'],
        }),
        'unsupported outbound type: wireguard',
      );
    });

    test('validates reality short_id and utls fingerprint before startup', () {
      const baseOutbound = {
        'type': 'vless',
        'tag': 'bad-reality',
        'server': 'server.com',
        'server_port': 443,
        'uuid': '7c6a5b3e-4f1a-4d2b-8c9e-1a2b3c4d5e6f',
        'tls': {
          'enabled': true,
          'utls': {'enabled': true, 'fingerprint': 'chrome'},
          'reality': {
            'enabled': true,
            'public_key': 'thwa3P0vSbbPNr0n94LqAzpFJGwTX3bpIlTyrIis7S8',
          },
        },
      };

      expect(
        ParsedOutboundSchema.validate({
          ...baseOutbound,
          'tls': {
            'enabled': true,
            'utls': {'enabled': true, 'fingerprint': 'chrome'},
            'reality': {
              'enabled': true,
              'public_key': 'thwa3P0vSbbPNr0n94LqAzpFJGwTX3bpIlTyrIis7S8',
              'short_id': 'xyz',
            },
          },
        }),
        'invalid reality short_id',
      );
      expect(
        ParsedOutboundSchema.validate({
          ...baseOutbound,
          'tls': {
            'enabled': true,
            'utls': {'enabled': true, 'fingerprint': 'chrome'},
            'reality': {
              'enabled': true,
              'public_key': 'thwa3P0vSbbPNr0n94LqAzpFJGwTX3bpIlTyrIis7S8',
              'short_id': 'ab01,cd02',
            },
          },
        }),
        isNull,
      );
      expect(
        ParsedOutboundSchema.validate({
          ...baseOutbound,
          'tls': {
            'enabled': true,
            'utls': {'enabled': true, 'fingerprint': 'potato'},
            'reality': {
              'enabled': true,
              'public_key': 'thwa3P0vSbbPNr0n94LqAzpFJGwTX3bpIlTyrIis7S8',
            },
          },
        }),
        'unknown utls fingerprint: potato',
      );
      final sanitized = ParsedOutboundSchema.sanitize({
        ...baseOutbound,
        'tls': {
          'enabled': true,
          'utls': {'enabled': true, 'fingerprint': 'QQ'},
          'reality': {
            'enabled': true,
            'public_key': 'thwa3P0vSbbPNr0n94LqAzpFJGwTX3bpIlTyrIis7S8',
            'short_id': 'ab01,cd02',
          },
        },
      });
      expect(sanitized?['tls']['utls']['fingerprint'], 'qq');
      expect(sanitized?['tls']['reality']['short_id'], 'ab01');
    });

    test('keeps QUIC SNI and ALPN while removing unsupported uTLS', () {
      const quicOutbounds = [
        {
          'type': 'hysteria2',
          'tag': 'hy2',
          'server': 'hy2.example.com',
          'server_port': 443,
          'tls': {
            'enabled': true,
            'server_name': 'front.hy2.example',
            'alpn': 'h3, h2',
            'utls': {'enabled': true, 'fingerprint': 'chrome'},
          },
        },
        {
          'type': 'tuic',
          'tag': 'tuic',
          'server': 'tuic.example.com',
          'server_port': 443,
          'uuid': '7c6a5b3e-4f1a-4d2b-8c9e-1a2b3c4d5e6f',
          'tls': {
            'enabled': true,
            'server_name': 'front.tuic.example',
            'alpn': ['h3', 'h3'],
            'utls': {'enabled': true, 'fingerprint': 'chrome'},
          },
        },
        {
          'type': 'naive',
          'tag': 'naive-quic',
          'server': 'naive.example.com',
          'server_port': 443,
          'quic': true,
          'tls': {
            'enabled': true,
            'server_name': 'front.naive.example',
            'alpn': ['h3'],
            'utls': {'enabled': true, 'fingerprint': 'chrome'},
          },
        },
        {
          'type': 'vless',
          'tag': 'vless-quic',
          'server': 'vless.example.com',
          'server_port': 443,
          'uuid': '7c6a5b3e-4f1a-4d2b-8c9e-1a2b3c4d5e6f',
          'transport': {'type': 'quic'},
          'tls': {
            'enabled': true,
            'server_name': 'front.vless.example',
            'alpn': ['h3'],
            'utls': {'enabled': true, 'fingerprint': 'chrome'},
          },
        },
      ];

      for (final outbound in quicOutbounds) {
        final sanitized = ParsedOutboundSchema.sanitize(outbound);
        final tls = (sanitized?['tls'] as Map?)?.cast<String, dynamic>();
        expect(
          tls,
          isNotNull,
          reason: 'TLS is retained for ${outbound['tag']}',
        );
        expect(tls!['server_name'], startsWith('front.'));
        expect(tls.containsKey('utls'), isFalse);
        if (outbound['type'] == 'naive') {
          expect(tls.containsKey('alpn'), isFalse);
        } else {
          expect(tls['alpn'], isNotEmpty);
        }
      }

      final hy2 = ParsedOutboundSchema.sanitize(quicOutbounds.first)!;
      expect(hy2['tls']['alpn'], ['h3', 'h2']);
    });

    test('validates VLESS encryption during import and startup validation', () {
      const baseOutbound = {
        'type': 'vless',
        'tag': 'vless',
        'server': 'server.com',
        'server_port': 443,
        'uuid': '7c6a5b3e-4f1a-4d2b-8c9e-1a2b3c4d5e6f',
      };
      const encrypted =
          'mlkem768x25519plus.native.0rtt.MDG42I0GTLyH5a6fuXipicFe-A_m-FHNYyJGkheQJTs';
      const structuredEncrypted =
          'mlkem768x25519plus.native.0rtt.100-111-1111.75-0-111.50-0-3333.'
          'MDG42I0GTLyH5a6fuXipicFe-A_m-FHNYyJGkheQJTs';

      expect(
        ParsedOutboundSchema.validate({...baseOutbound, 'encryption': 'none'}),
        isNull,
      );
      expect(
        ParsedOutboundSchema.validate({
          ...baseOutbound,
          'encryption': encrypted,
        }),
        isNull,
      );
      expect(
        ParsedOutboundSchema.validate({
          ...baseOutbound,
          'encryption': structuredEncrypted,
        }),
        isNull,
      );
      expect(
        ParsedOutboundSchema.validate({...baseOutbound, 'encryption': 'auto'}),
        'invalid vless encryption: auto',
      );
      expect(
        ParsedOutboundSchema.sanitize({...baseOutbound, 'encryption': 'auto'}),
        isNull,
      );
    });

    test('rejects structured VLESS encryption the core cannot decode', () {
      const baseOutbound = {
        'type': 'vless',
        'tag': 'invalid-encryption',
        'server': 'server.com',
        'server_port': 443,
        'uuid': '7c6a5b3e-4f1a-4d2b-8c9e-1a2b3c4d5e6f',
      };
      const invalid =
          'mlkem768x25519plus.native.0rtt.100-111-1111.'
          'aaaaaaaaaaaaaaaaaaaa.notakey';

      expect(
        ParsedOutboundSchema.validate({...baseOutbound, 'encryption': invalid}),
        'invalid vless encryption: $invalid',
      );
      expect(
        ParsedOutboundSchema.sanitize({...baseOutbound, 'encryption': invalid}),
        isNull,
      );
    });

    test('rejects VLESS encryption padding that the core parser rejects', () {
      const key = 'MDG42I0GTLyH5a6fuXipicFe-A_m-FHNYyJGkheQJTs';
      for (final padding in [
        'not-padding',
        '99-35-35',
        '100-1-20',
        '100-35-35.100-0-5001',
      ]) {
        expect(
          ParsedOutboundSchema.isValidVlessEncryption(
            'mlkem768x25519plus.native.1rtt.$padding.$key',
          ),
          isFalse,
          reason: padding,
        );
      }
    });

    test('parses VMess link', () {
      final vmessJson = base64Encode(
        utf8.encode(
          jsonEncode({
            'v': '2',
            'ps': 'Test VMess',
            'add': 'vmess.server.com',
            'port': '443',
            'id': 'test-uuid-1234',
            'aid': '0',
            'scy': 'auto',
            'net': 'ws',
            'type': 'none',
            'host': 'ws.host.com',
            'path': '/ws-path',
            'tls': 'tls',
            'sni': 'sni.host.com',
            'fp': 'chrome',
            'alpn': 'h2,http/1.1',
          }),
        ),
      );

      final r = LinkParser.tryParse('vmess://$vmessJson')!;
      expect(r['type'], 'vmess');
      expect(r['server'], 'vmess.server.com');
      expect(r['server_port'], 443);
      expect(r['uuid'], 'test-uuid-1234');
      expect(r['security'], 'auto');
      expect(r['alter_id'], 0);
      expect(r['tls']['enabled'], true);
      expect(r['tls']['server_name'], 'sni.host.com');
      expect(r['tls']['alpn'], ['h2', 'http/1.1']);
      expect(r['transport']['type'], 'ws');
      expect(r['transport']['path'], '/ws-path');
      expect(r['_name'], 'Test VMess');
    });

    test('parses Trojan link', () {
      const link =
          'trojan://my-password@trojan.server.com:443'
          '?security=tls&sni=trojan.sni.com&type=grpc'
          '&serviceName=my-grpc-service&fp=firefox#Trojan%20Node';

      final r = LinkParser.tryParse(link)!;
      expect(r['type'], 'trojan');
      expect(r['server'], 'trojan.server.com');
      expect(r['server_port'], 443);
      expect(r['password'], 'my-password');
      expect(r['tls']['enabled'], true);
      expect(r['tls']['server_name'], 'trojan.sni.com');
      expect(r['transport']['type'], 'grpc');
      expect(r['transport']['service_name'], 'my-grpc-service');
      expect(r['_name'], 'Trojan Node');
    });

    test('parses SOCKS link with base64 userinfo credentials', () {
      const link =
          'socks5://VzBzbTRTOkJETEx0Vw==@178.171.42.39:9909#178.171.42.39%3A9909';

      final r = LinkParser.tryParse(link)!;
      expect(r['type'], 'socks');
      expect(r['server'], '178.171.42.39');
      expect(r['server_port'], 9909);
      expect(r['version'], '5');
      expect(r['username'], 'W0sm4S');
      expect(r['password'], 'BDLLtW');
      expect(r['_name'], '178.171.42.39:9909');
    });

    test('parses SS SIP002 link', () {
      final userInfo = base64Encode(utf8.encode('aes-256-gcm:mypassword'));
      final link = 'ss://$userInfo@ss.server.com:8388#SS%20Node';

      final r = LinkParser.tryParse(link)!;
      expect(r['type'], 'shadowsocks');
      expect(r['server'], 'ss.server.com');
      expect(r['server_port'], 8388);
      expect(r['method'], 'aes-256-gcm');
      expect(r['password'], 'mypassword');
      expect(r['_name'], 'SS Node');
    });

    test('parses SS legacy link', () {
      final encoded = base64Encode(
        utf8.encode('chacha20-ietf-poly1305:password123@legacy.com:8388'),
      );
      final link = 'ss://$encoded#Legacy';

      final r = LinkParser.tryParse(link)!;
      expect(r['type'], 'shadowsocks');
      expect(r['server'], 'legacy.com');
      expect(r['server_port'], 8388);
      expect(r['method'], 'chacha20-ietf-poly1305');
      expect(r['password'], 'password123');
    });

    test('parses SSR link', () {
      final inner =
          'server.com:8388:auth_aes128_md5:aes-256-cfb:tls1.2_ticket_auth:'
          '${base64Encode(utf8.encode('password123'))}/?'
          'remarks=${base64Encode(utf8.encode('SSR Node'))}'
          '&obfsparam=${base64Encode(utf8.encode('param1'))}';
      final encoded = base64Encode(
        utf8.encode(inner),
      ).replaceAll('+', '-').replaceAll('/', '_');
      final link = 'ssr://$encoded';

      final r = LinkParser.tryParse(link)!;
      expect(r['type'], 'shadowsocksr');
      expect(r['server'], 'server.com');
      expect(r['server_port'], 8388);
      expect(r['method'], 'aes-256-cfb');
      expect(r['password'], 'password123');
      expect(r['protocol'], 'auth_aes128_md5');
      expect(r['obfs'], 'tls1.2_ticket_auth');
      expect(r['_name'], 'SSR Node');
    });

    test('parses SOCKS proxy links', () {
      const link = 'socks5://user:p%40ss@socks.server.com:1080#SOCKS%20Node';

      final r = LinkParser.tryParse(link)!;
      expect(r['type'], 'socks');
      expect(r['server'], 'socks.server.com');
      expect(r['server_port'], 1080);
      expect(r['version'], '5');
      expect(r['username'], 'user');
      expect(r['password'], 'p@ss');
      expect(r['_name'], 'SOCKS Node');
    });

    test('parses SOCKS4 proxy links', () {
      const link = 'socks4://legacy.socks.com:1080#SOCKS4';

      final r = LinkParser.tryParse(link)!;
      expect(r['type'], 'socks');
      expect(r['server'], 'legacy.socks.com');
      expect(r['server_port'], 1080);
      expect(r['version'], '4');
    });

    test('parses HTTP proxy links', () {
      const link = 'http://user:p%40ss@proxy.server.com:8080#HTTP%20Proxy';

      final r = LinkParser.tryParse(link)!;
      expect(r['type'], 'http');
      expect(r['server'], 'proxy.server.com');
      expect(r['server_port'], 8080);
      expect(r['username'], 'user');
      expect(r['password'], 'p@ss');
      expect(r['_name'], 'HTTP Proxy');
      expect(r.containsKey('tls'), isFalse);
    });

    test('parses HTTPS proxy links with TLS', () {
      const link = 'https://secure.proxy.com:443#HTTPS%20Proxy';

      final r = LinkParser.tryParse(link)!;
      expect(r['type'], 'http');
      expect(r['server'], 'secure.proxy.com');
      expect(r['server_port'], 443);
      expect(r['tls']['enabled'], true);
      expect(r['_name'], 'HTTPS Proxy');
    });

    test('parses NaiveProxy HTTPS links', () {
      const link =
          'naive+https://user:p%40ss@naive.server.com'
          '?sni=front.example&extra-headers=Foo%3A%20bar%0D%0ABaz%3A%20qux'
          '#Naive%20HTTPS';

      final r = LinkParser.tryParse(link)!;
      expect(r['type'], 'naive');
      expect(r['server'], 'naive.server.com');
      expect(r['server_port'], 443);
      expect(r['username'], 'user');
      expect(r['password'], 'p@ss');
      expect(r['tls']['enabled'], true);
      expect(r['tls']['server_name'], 'front.example');
      expect(r['extra_headers'], {'Foo': 'bar', 'Baz': 'qux'});
      expect(r['_name'], 'Naive HTTPS');
    });

    test('parses NaiveProxy QUIC links', () {
      const link =
          'naive+quic://user:pass@naive.server.com:443'
          '?quic_congestion_control=BBR#Naive%20QUIC';

      final r = LinkParser.tryParse(link)!;
      expect(r['type'], 'naive');
      expect(r['quic'], true);
      expect(r['quic_congestion_control'], 'BBR');
    });

    test('parses Hysteria2 link', () {
      const link =
          'hy2://myauth@hy2.server.com:443'
          '?sni=sni.hy2.com&obfs=salamander&obfs-password=obfs123#Hy2%20Node';

      final r = LinkParser.tryParse(link)!;
      expect(r['type'], 'hysteria2');
      expect(r['server'], 'hy2.server.com');
      expect(r['server_port'], 443);
      expect(r['password'], 'myauth');
      expect(r['tls']['enabled'], true);
      expect(r['tls']['server_name'], 'sni.hy2.com');
      expect(r['obfs']['type'], 'salamander');
      expect(r['obfs']['password'], 'obfs123');
      expect(r['_name'], 'Hy2 Node');
    });

    test('parses Hysteria v1 link', () {
      const link =
          'hysteria://hy.server.com:443'
          '?auth=myauth&peer=sni.hy.com&insecure=1'
          '&upmbps=100&downmbps=200&alpn=h3'
          '&obfsParam=obfs-secret#Hy1%20Node';

      final r = LinkParser.tryParse(link)!;
      expect(r['type'], 'hysteria');
      expect(r['server'], 'hy.server.com');
      expect(r['auth_string'], 'myauth');
      expect(r['up_mbps'], 100);
      expect(r['down_mbps'], 200);
      expect(r['obfs'], 'obfs-secret');
      expect(r['tls']['insecure'], true);
      expect(r['tls']['server_name'], 'sni.hy.com');
    });

    test('parses TUIC link', () {
      const link =
          'tuic://uuid123:password456@tuic.server.com:443'
          '?congestion_control=bbr&alpn=h3&sni=tuic.sni.com'
          '&udp_relay_mode=native#TUIC%20Node';

      final r = LinkParser.tryParse(link)!;
      expect(r['type'], 'tuic');
      expect(r['server'], 'tuic.server.com');
      expect(r['server_port'], 443);
      expect(r['uuid'], 'uuid123');
      expect(r['password'], 'password456');
      expect(r['congestion_control'], 'bbr');
      expect(r['udp_relay_mode'], 'native');
      expect(r['tls']['server_name'], 'tuic.sni.com');
      expect(r['tls']['alpn'], ['h3']);
    });

    test('parses AnyTLS link', () {
      const link =
          'anytls://mypassword@anytls.server.com:443'
          '?sni=sni.anytls.com&fp=chrome#AnyTLS%20Node';

      final r = LinkParser.tryParse(link)!;
      expect(r['type'], 'anytls');
      expect(r['server'], 'anytls.server.com');
      expect(r['server_port'], 443);
      expect(r['password'], 'mypassword');
      expect(r['tls']['enabled'], true);
      expect(r['tls']['server_name'], 'sni.anytls.com');
      expect(r['tls']['utls']['fingerprint'], 'chrome');
      expect(r['_name'], 'AnyTLS Node');
    });

    test('returns null for invalid links', () {
      expect(LinkParser.tryParse(''), isNull);
      expect(LinkParser.tryParse('# comment'), isNull);
      expect(LinkParser.tryParse('https://google.com'), isNull);
      expect(LinkParser.tryParse('garbage'), isNull);
    });
  });

  // ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
  // SIP008 Parser Tests
  // ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

  group('Sip008Parser', () {
    test('parses SIP008 JSON', () {
      final content = jsonEncode({
        'version': 1,
        'servers': [
          {
            'id': 'uuid-1',
            'remarks': 'Japan SS',
            'server': 'jp.example.com',
            'server_port': 8388,
            'method': 'aes-256-gcm',
            'password': 'pass123',
          },
          {
            'remarks': 'US SS',
            'server': 'us.example.com',
            'server_port': 8389,
            'method': 'chacha20-ietf-poly1305',
            'password': 'pass456',
          },
        ],
      });

      expect(Sip008Parser.canParse(content), isTrue);
      final results = Sip008Parser.parse(content);
      expect(results.length, 2);
      expect(results[0]['type'], 'shadowsocks');
      expect(results[0]['server'], 'jp.example.com');
      expect(results[0]['_name'], 'Japan SS');
      expect(results[1]['server'], 'us.example.com');
    });
  });

  // ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
  // Sing-box Config Parser Tests
  // ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

  group('SingboxConfigParser', () {
    test('extracts proxy outbounds from sing-box config', () {
      final content = jsonEncode({
        'outbounds': [
          {
            'type': 'vless',
            'tag': 'vless-proxy',
            'server': 'a.com',
            'server_port': 443,
            'uuid': '11111111-1111-1111-1111-111111111111',
          },
          {'type': 'direct', 'tag': 'direct'},
          {
            'type': 'vmess',
            'tag': 'vmess-proxy',
            'server': 'b.com',
            'server_port': 443,
            'uuid': '22222222-2222-2222-2222-222222222222',
          },
          {'type': 'block', 'tag': 'block'},
          {'type': 'selector', 'tag': 'select'},
        ],
      });

      expect(SingboxConfigParser.canParse(content), isTrue);
      final results = SingboxConfigParser.parse(content);
      expect(results.length, 2);
      expect(results[0]['type'], 'vless');
      expect(results[0]['_name'], 'vless-proxy');
      expect(results[1]['type'], 'vmess');
    });
  });

  // ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
  // Xray Config Parser Tests
  // ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

  group('XrayConfigParser', () {
    Map<String, dynamic> outbound(
      String tag,
      Map<String, dynamic> streamSettings,
    ) => {
      'protocol': 'vless',
      'tag': tag,
      'settings': {
        'address': '$tag.example',
        'port': 443,
        'id': '00000000-0000-0000-0000-000000000001',
      },
      'streamSettings': streamSettings,
    };

    test('ignores an unavailable matcher covered by the same next route', () {
      final result = SubscriptionParser.parse(
        jsonEncode({
          'outbounds': [outbound('proxy', {})],
          'routing': {
            'rules': [
              {
                'domain': ['geosite:provider-data'],
                'outboundTag': 'proxy',
              },
              {'network': 'tcp,udp', 'outboundTag': 'proxy'},
            ],
          },
        }),
      );
      expect(result.warnings, isEmpty);
      final config = result.groups.single.config;
      expect(config['_xray_profile_rules'], [
        {'outbound': 'proxy'},
      ]);
    });

    test('Xray retains distinct destinations when simplifying auto rules', () {
      for (final (network, expectedError) in [('tcp', false), ('udp', true)]) {
        final result = SubscriptionParser.parse(
          jsonEncode({
            'outbounds': [outbound('a', {}), outbound('b', {})],
            'routing': {
              'rules': [
                {
                  'domain': ['geosite:custom'],
                  'network': network,
                  'outboundTag': 'a',
                },
                {'network': 'udp', 'outboundTag': 'b'},
              ],
            },
          }),
        );
        final config = result.groups.single.config;
        if (expectedError) {
          expect(
            config['_xray_profile_unsupported'],
            'unsupported domain route data',
          );
        } else {
          expect(result.warnings, isEmpty);
          expect(config['_xray_profile_rules'], [
            {
              'network': ['udp'],
              'outbound': 'b',
            },
          ]);
        }
      }
    });

    test('Xray only flattens loopback routes with a fixed destination', () {
      for (final scenario in ['pool', 'conditional', 'cycle']) {
        final result = SubscriptionParser.parse(
          jsonEncode({
            'outbounds': [
              outbound('node', {}),
              {
                'protocol': 'loopback',
                'tag': 'dispatch',
                'settings': {'inboundTag': 'internal'},
              },
            ],
            'routing': {
              'rules': [
                {
                  'inboundTag': ['internal'],
                  'port': scenario == 'conditional' ? '443' : '0-65535',
                  if (scenario == 'cycle')
                    'outboundTag': 'dispatch'
                  else
                    'balancerTag': 'pool',
                },
                {
                  'network': ['Tcp', 'Udp'],
                  'outboundTag': 'dispatch',
                },
              ],
              'balancers': [
                {
                  'tag': 'pool',
                  'selector': ['node'],
                },
              ],
            },
          }),
        );
        final profile = result.groups.singleWhere((g) => g.type == 'profile');
        if (scenario == 'pool') {
          expect(result.warnings, isEmpty);
          expect(profile.config['_xray_profile_rules'], [
            {'outbound': 'pool', '_balancer': true},
          ]);
        } else {
          expect(
            profile.config['_xray_profile_unsupported'],
            'unsupported Xray loopback route',
          );
        }
      }
    });

    test('Xray source IP does not require destination DNS resolution', () {
      final result = SubscriptionParser.parse(
        jsonEncode({
          'outbounds': [outbound('a', {}), outbound('b', {})],
          'routing': {
            'domainStrategy': 'IPOnDemand',
            'rules': [
              {
                'ruleTag': 'lan',
                'sourceIP': ['192.0.2.0/24'],
                'outboundTag': 'b',
              },
            ],
          },
        }),
      );
      expect(result.warnings, isEmpty);
      expect(result.groups.single.config['_xray_profile_rules'], [
        {
          'source_ip_cidr': ['192.0.2.0/24'],
          'outbound': 'b',
        },
      ]);
    });

    test('imports dotless domain rules and Xray leastLoad defaults', () {
      final result = SubscriptionParser.parse(
        jsonEncode({
          'outbounds': [outbound('proxy', {})],
          'routing': {
            'rules': [
              {
                'domain': ['dotless:', 'dotless:local'],
                'balancerTag': 'auto',
              },
            ],
            'balancers': [
              {
                'tag': 'auto',
                'selector': ['proxy'],
                'strategy': {
                  'type': 'leastLoad',
                  'settings': {
                    'baselines': ['0s', '1s', '500ms', '2s'],
                    'expected': -1,
                    'maxRTT': '+.5s',
                    'tolerance': 1.5,
                  },
                },
              },
            ],
          },
        }),
      );
      expect(result.warnings, isEmpty);
      final profile = result.groups.singleWhere(
        (group) => group.type == 'profile',
      );
      expect(profile.config['_xray_profile_rules'], [
        {
          'domain_regex': [r'^[^.]*$', r'^[^.]*local[^.]*$'],
          'outbound': 'auto',
          '_balancer': true,
        },
      ]);
      final balancer = result.groups.singleWhere(
        (group) => group.type == 'leastload',
      );
      expect(balancer.config['_xray_balancer_options'], {
        'baselines': ['1s', '2s'],
        'expected': 0,
        'max_rtt': '+.5s',
        'tolerance': 1.0,
      });
    });

    test('accepts the legacy interval field alongside Xray finalmask', () {
      final result = SubscriptionParser.parse(
        jsonEncode({
          'outbounds': [
            outbound('legacy', {
              'finalmask': {
                'tcp': [
                  {
                    'type': 'fragment',
                    'settings': {
                      'packets': 'tlshello',
                      'length': '10-20',
                      'interval': '10-20',
                    },
                  },
                ],
              },
            }),
          ],
        }),
      );
      expect(result.warnings, isEmpty);
      expect(result.outbounds.single['xray_fragment'], {
        'tls_hello': true,
        'lengths': [
          [10, 20],
        ],
      });
    });

    test('accepts empty and reversed Xray fragment ranges', () {
      final result = SubscriptionParser.parse(
        jsonEncode({
          'outbounds': [
            outbound('masked', {
              'finalmask': {
                'tcp': [
                  {
                    'type': 'fragment',
                    'settings': {
                      'packets': 'tlshello',
                      'lengths': ['', '40-10'],
                      'delays': ['', 5],
                      'maxSplit': '',
                    },
                  },
                ],
              },
            }),
          ],
        }),
      );
      expect(result.warnings, isEmpty);
      expect(result.outbounds.single['xray_fragment'], {
        'tls_hello': true,
        'lengths': [
          [0, 0],
          [10, 40],
        ],
        'delays': [
          [0, 0],
          [5, 5],
        ],
        'max_split': [0, 0],
      });
    });

    test('imports a balancer scoped to implicit app inbounds', () {
      final result = SubscriptionParser.parse(
        jsonEncode({
          'remarks': 'Synthetic profile',
          'outbounds': [
            outbound('candidate-1', {}),
            outbound('candidate-2', {}),
          ],
          'routing': {
            'rules': [
              {
                'inboundTag': ['socks', 'http'],
                'balancerTag': 'auto',
              },
            ],
            'balancers': [
              {
                'tag': 'auto',
                'selector': ['candidate-'],
              },
            ],
          },
        }),
      );
      expect(result.warnings, isEmpty);
      final profile = result.groups.singleWhere(
        (group) => group.type == 'profile',
      );
      expect(profile.config['_xray_profile_rules'], [
        {'outbound': 'auto', '_balancer': true},
      ]);
    });

    test('keeps nodes when an inbound rule cannot be translated', () {
      for (final tag in [
        <String, String>{'custom': 'http'},
        'fallback-in',
      ]) {
        final result = SubscriptionParser.parse(
          jsonEncode({
            'remarks': 'Synthetic profile',
            'outbounds': [
              outbound('candidate-1', {}),
              outbound('candidate-2', {}),
            ],
            'routing': {
              'rules': [
                {'inboundTag': tag, 'outboundTag': 'candidate-2'},
              ],
            },
          }),
        );
        expect(result.outbounds, hasLength(2));
        expect(
          result.warnings.single,
          anyOf(
            contains('routing condition'),
            contains('inbound routing scope'),
          ),
        );
      }
    });

    test(
      'rejects conditional or cyclic loopback fallbacks without dropping nodes',
      () {
        for (final cyclic in [false, true]) {
          final result = SubscriptionParser.parse(
            jsonEncode({
              'outbounds': [
                outbound('candidate-1', {}),
                outbound('candidate-2', {}),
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
                    if (!cyclic) 'domain': ['domain:example.org'],
                    'balancerTag': cyclic ? 'primary' : 'reserve',
                  },
                  {'network': 'tcp,udp', 'balancerTag': 'primary'},
                ],
                'balancers': [
                  {
                    'tag': 'primary',
                    'selector': ['candidate-1'],
                    'fallbackTag': 'retry',
                  },
                  {
                    'tag': 'reserve',
                    'selector': ['candidate-2'],
                  },
                ],
              },
            }),
          );
          expect(result.outbounds, hasLength(2));
          expect(
            result.warnings.single,
            contains('unsupported Xray loopback fallback'),
          );
        }
      },
    );

    test(
      'keeps manual selection for declared inbounds with unknown app scope',
      () {
        final result = SubscriptionParser.parse(
          jsonEncode({
            'inbounds': [
              {'tag': 'forwarder', 'protocol': 'dokodemo-door'},
            ],
            'outbounds': [
              outbound('candidate-1', {}),
              outbound('candidate-2', {}),
            ],
            'routing': {
              'rules': [
                {
                  'inboundTag': ['forwarder'],
                  'outboundTag': 'candidate-2',
                },
              ],
            },
          }),
        );
        expect(result.outbounds, hasLength(2));
        expect(
          result.warnings.single,
          contains('unsupported inbound routing scope'),
        );
        final profile = result.groups.singleWhere(
          (group) => group.type == 'profile',
        );
        expect(profile.config['_xray_profile_unsupported'], isNotNull);
      },
    );

    test('accepts an empty dialerProxy without creating a detour', () {
      final result = SubscriptionParser.parse(
        jsonEncode({
          'outbounds': [
            outbound('direct', {
              'sockopt': {'dialerProxy': ''},
            }),
            outbound('invalid', {
              'sockopt': {'dialerProxy': 123},
            }),
          ],
        }),
      );

      expect(result.outbounds.single['_name'], 'direct');
      expect(result.outbounds.single.containsKey('detour'), isFalse);
      expect(result.warnings.single, contains('Invalid Xray proxy chain tag'));
    });

    test(
      'accepts inert QUIC settings on TCP and rejects active QUIC masks',
      () {
        final result = SubscriptionParser.parse(
          jsonEncode({
            'outbounds': [
              outbound('empty', {'finalmask': <String, dynamic>{}}),
              outbound('empty-lists', {
                'finalMask': {
                  'tcp': <Object>[],
                  'udp': <Object>[],
                  'quicParams': null,
                },
              }),
              outbound('masked', {
                'finalmask': {
                  'tcp': [
                    {'type': 'fragment'},
                  ],
                },
              }),
              outbound('quic', {
                'finalmask': {'quicParams': <String, dynamic>{}},
              }),
              outbound('http3', {
                'network': 'xhttp',
                'security': 'tls',
                'tlsSettings': {
                  'alpn': ['h3'],
                },
                'finalmask': {
                  'quicParams': {'congestion': 'bbr'},
                },
              }),
            ],
          }),
        );

        expect(result.outbounds.map((node) => node['_name']), [
          'empty',
          'empty-lists',
          'quic',
        ]);
        expect(
          result.warnings,
          everyElement(contains('Xray finalmask is unsupported')),
        );
        expect(result.warnings, hasLength(2));
      },
    );

    test(
      'converts Xray Hysteria2 Salamander and BBR without losing authentication',
      () {
        Map<String, dynamic> hysteria(String tag, Map<String, dynamic> mask) =>
            {
              'tag': tag,
              'protocol': 'hysteria',
              'settings': {'address': '$tag.example', 'port': 443},
              'streamSettings': {
                'network': 'hysteria',
                'security': 'tls',
                'hysteriaSettings': {'version': 2, 'auth': 'node-auth'},
                'finalmask': {
                  'quicParams': {'congestion': 'bbr', 'debug': false},
                  'udp': [
                    {'type': 'salamander', 'settings': mask},
                  ],
                },
              },
            };
        final result = SubscriptionParser.parse(
          jsonEncode({
            'outbounds': [
              hysteria('plain', {'password': 'mask-password'}),
              hysteria('padded', {
                'password': 'mask-password',
                'packetSize': '80-150',
              }),
            ],
          }),
        );
        expect(result.outbounds.single['obfs'], {
          'type': 'salamander',
          'password': 'mask-password',
        });
        expect(result.outbounds.single['password'], 'node-auth');
        expect(result.outbounds.single['bbr_profile'], 'standard');
        expect(
          result.warnings.single,
          contains('Xray finalmask is unsupported'),
        );
      },
    );

    test('uses the nonempty REALITY password in preference to publicKey', () {
      const newKey = 'thwa3P0vSbbPNr0n94LqAzpFJGwTX3bpIlTyrIis7S8';
      const oldKey = 'z0S7qx_G_rb8nATkZmCJpPC-hiQPNmqkXGkSmKM5fXY';
      final result = SubscriptionParser.parse(
        jsonEncode({
          'outbounds': [
            for (final (tag, settings) in [
              ('password', {'password': newKey}),
              ('both', {'password': newKey, 'publicKey': oldKey}),
              ('fallback', {'password': '', 'publicKey': oldKey}),
              ('legacy', {'publicKey': oldKey}),
            ])
              outbound(tag, {
                'security': 'reality',
                'realitySettings': {'fingerprint': 'chrome', ...settings},
              }),
          ],
        }),
      );

      expect(
        result.outbounds.map(
          (outbound) => outbound['tls']['reality']['public_key'],
        ),
        [newKey, newKey, oldKey, oldKey],
      );
    });

    test('imports TCP REALITY with the Xray UDP/443 Vision spelling', () {
      const key = 'thwa3P0vSbbPNr0n94LqAzpFJGwTX3bpIlTyrIis7S8';
      final fromJson = outbound('raw', {
        'network': 'raw',
        'security': 'reality',
        'realitySettings': {'serverName': 'cover.example', 'password': key},
      });
      (fromJson['settings'] as Map)['flow'] = 'xtls-rprx-vision-udp443';
      final cases = [
        jsonEncode({
          'outbounds': [fromJson],
        }),
        'vless://00000000-0000-0000-0000-000000000001@raw.example:443'
            '?type=tcp&security=reality&flow=xtls-rprx-vision-udp443'
            '&sni=cover.example&pbk=$key',
      ];
      for (final content in cases) {
        final result = SubscriptionParser.parse(content);
        final node = result.outbounds.single;
        expect(node['flow'], 'xtls-rprx-vision');
        expect(node['transport'], isNull);
        expect(node['tls']['reality']['public_key'], key);
        expect(node['tls']['utls']['enabled'], isTrue);
      }
    });

    test('skips unknown transports and retains the reason across isolates', () {
      final result = SubscriptionParser.parse(
        jsonEncode({
          'outbounds': [
            outbound('unsupported', {'network': 'xdrive'}),
            outbound('raw', {'network': 'tcp'}),
          ],
        }),
      );

      expect(result.outbounds.single['_name'], 'raw');
      expect(
        ParseResult.fromMap(result.toMap()).warnings.single,
        contains('xdrive'),
      );
    });

    test('uses Xray XHTTP settings precedence and retains sessionID keys', () {
      final result = SubscriptionParser.parse(
        jsonEncode({
          'outbounds': [
            outbound('top', {
              'network': 'xhttp',
              'xhttpSettings': {
                'xPaddingBytes': '100-300',
                'sessionIDPlacement': 'header',
                'sessionIDKey': 'X-Session-Test',
                'xmux': {'maxConnections': 2},
              },
            }),
            outbound('extra', {
              'network': 'splithttp',
              'splithttpSettings': {'mode': 'stream-one'},
              'xhttpSettings': {
                'host': 'top.example',
                'mode': 'packet-up',
                'headers': {'X-Source': 'top'},
                'xmux': {'maxConnections': 4},
                'extra': {
                  'host': 'other.example',
                  'path': '/discard',
                  'mode': 'stream-up',
                  'headers': {'X-Source': 'extra'},
                  'xmux': {'maxConcurrency': '1-2'},
                },
              },
            }),
            outbound('unsupported', {
              'network': 'xhttp',
              'xhttpSettings': {
                'extra': {
                  'downloadSettings': {'network': 'xhttp'},
                },
              },
            }),
          ],
        }),
      );

      expect(result.warnings.single, contains('downloadSettings'));
      final top = result.outbounds[0]['transport'] as Map;
      expect(top['mode'], 'auto');
      expect(top['x_padding_bytes'], '100-300');
      expect(top['session_placement'], 'header');
      expect(top['session_key'], 'X-Session-Test');
      expect(top['xmux'], {'max_connections': 2});
      final extra = result.outbounds[1]['transport'] as Map;
      expect(extra['mode'], 'packet-up');
      expect(extra['host'], 'top.example');
      expect(extra['path'], isNull);
      expect(extra['headers'], {'X-Source': 'extra'});
      expect(extra['xmux'], {'max_concurrency': '1-2'});
    });

    test(
      'honors Xray RAW alias precedence and imports HTTP request options',
      () {
        final result = SubscriptionParser.parse(
          jsonEncode({
            'outbounds': [
              outbound('raw', {
                'method': 'raw',
                'network': 'ws',
                'rawSettings': {
                  'header': {
                    'type': 'http',
                    'request': {
                      'method': 'POST',
                      'path': ['/news', '/updates'],
                      'headers': {
                        'host': 'cdn.example,www.example',
                        'X-Client': ['test'],
                      },
                    },
                  },
                },
                'tcpSettings': {
                  'header': {'type': 'none'},
                },
              }),
              outbound('legacy', {
                'network': 'tcp',
                'tcpSettings': {
                  'header': {
                    'type': 'http',
                    'request': {'path': '/legacy'},
                  },
                },
              }),
              outbound('plain', {
                'network': 'raw',
                'rawSettings': <String, dynamic>{},
                'tcpSettings': {
                  'header': {'type': 'http'},
                },
              }),
            ],
          }),
        );

        expect(result.outbounds, hasLength(3));
        expect(result.outbounds[0]['transport'], {
          'type': 'http',
          'raw_tcp': true,
          'method': 'POST',
          'path': '/news',
          'host': ['cdn.example', 'www.example'],
          'headers': {
            'X-Client': ['test'],
          },
        });
        expect(result.outbounds[1]['transport'], {
          'type': 'http',
          'raw_tcp': true,
          'path': '/legacy',
          'host': ['www.baidu.com', 'www.bing.com'],
          'headers': {
            'Connection': ['keep-alive'],
          },
        });
        expect(result.outbounds[2]['transport'], isNull);
      },
    );

    test('rejects unknown Xray RAW headers without dropping valid nodes', () {
      final result = SubscriptionParser.parse(
        jsonEncode({
          'outbounds': [
            outbound('unknown', {
              'network': 'raw',
              'rawSettings': {
                'header': {'type': 'unknown'},
              },
            }),
            outbound('plain', {'network': 'raw'}),
          ],
        }),
      );

      expect(result.outbounds.single['_name'], 'plain');
      expect(result.outbounds.single['transport'], isNull);
    });

    test('converts Xray VLESS outbound to sing-box format', () {
      final content = jsonEncode({
        'outbounds': [
          {
            'protocol': 'vless',
            'tag': 'my-vless',
            'settings': {
              'vnext': [
                {
                  'address': 'xray.server.com',
                  'port': 443,
                  'users': [
                    {
                      'id': 'my-uuid',
                      'encryption': 'none',
                      'flow': 'xtls-rprx-vision',
                    },
                  ],
                },
              ],
            },
            'streamSettings': {
              'network': 'tcp',
              'security': 'tls',
              'tlsSettings': {
                'serverName': 'xray.sni.com',
                'fingerprint': 'chrome',
                'alpn': ['h2'],
              },
            },
          },
          {'protocol': 'freedom', 'tag': 'direct'},
        ],
      });

      expect(XrayConfigParser.canParse(content), isTrue);
      final results = XrayConfigParser.parse(content);
      expect(results.length, 1);

      final r = results[0];
      expect(r['type'], 'vless');
      expect(r['server'], 'xray.server.com');
      expect(r['server_port'], 443);
      expect(r['uuid'], 'my-uuid');
      expect(r['flow'], 'xtls-rprx-vision');
      expect(r['encryption'], 'none');
      expect(r['tls']['enabled'], true);
      expect(r['tls']['server_name'], 'xray.sni.com');
      expect(r['_name'], 'my-vless');
    });

    test('parses JSON array of Xray configs', () {
      final content = jsonEncode([
        {
          'outbounds': [
            {
              'protocol': 'vless',
              'tag': 'node-1',
              'settings': {
                'vnext': [
                  {
                    'address': 'one.example',
                    'port': 443,
                    'users': [
                      {'id': 'uuid-1', 'encryption': 'none'},
                    ],
                  },
                ],
              },
              'streamSettings': {
                'network': 'tcp',
                'security': 'reality',
                'realitySettings': {
                  'serverName': 'www.vk.com',
                  'publicKey': 'hOKJ1Zm_GHspM0qZYvk4lzHN8Rcpb1P4qjaKs7cJWj4',
                  'shortId': '8ed8c97a90673736',
                  'fingerprint': 'qq',
                  'spiderX': '/',
                },
              },
            },
          ],
        },
        {
          'outbounds': [
            {
              'protocol': 'vless',
              'tag': 'node-2',
              'settings': {
                'vnext': [
                  {
                    'address': 'two.example',
                    'port': 8443,
                    'users': [
                      {'id': 'uuid-2', 'encryption': 'none'},
                    ],
                  },
                ],
              },
              'streamSettings': {
                'network': 'tcp',
                'security': 'reality',
                'realitySettings': {
                  'serverName': 'max.ru',
                  'publicKey': 'pGFgy_rrpU51v3IFm-dYHOJskMDJO0kCAkIIHJdUSF8',
                  'shortId': 'f3e8b2b1',
                  'fingerprint': 'qq',
                  'spiderX': '/',
                },
              },
            },
          ],
        },
      ]);

      expect(XrayConfigParser.canParse(content), isTrue);
      final results = XrayConfigParser.parse(content);
      expect(results.length, 2);
      expect(results[0]['tls']['reality']['spider_x'], '/');
      expect(results[1]['tls']['reality']['spider_x'], '/');
      expect(results[0]['server'], 'one.example');
      expect(results[1]['server'], 'two.example');
    });

    test('uses remarks as name for single-proxy xray configs', () {
      final content = jsonEncode({
        'remarks': '⚡ 🇷🇺 Россия Москва',
        'outbounds': [
          {
            'protocol': 'vless',
            'tag': 'NODE-1',
            'settings': {
              'vnext': [
                {
                  'address': 'one.example',
                  'port': 443,
                  'users': [
                    {'id': 'uuid-1', 'encryption': 'none'},
                  ],
                },
              ],
            },
          },
          {'protocol': 'freedom', 'tag': 'direct'},
        ],
      });

      final results = XrayConfigParser.parse(content);
      expect(results.length, 1);
      expect(results.first['_name'], '⚡ 🇷🇺 Россия Москва');
    });

    test('converts Xray Hysteria2 outbound to sing-box format', () {
      final content = jsonEncode({
        'outbounds': [
          {
            'protocol': 'hysteria',
            'tag': 'hy2-node',
            'settings': {
              'version': 2,
              'address': 'hy2.example.com',
              'port': 8443,
            },
            'streamSettings': {
              'network': 'hysteria',
              'security': 'tls',
              'tlsSettings': {
                'serverName': 'sni.hy2.example.com',
                'alpn': ['h3'],
                'allowInsecure': true,
              },
              'hysteriaSettings': {'auth': 'secret-pass'},
            },
          },
        ],
      });

      expect(XrayConfigParser.canParse(content), isTrue);
      final results = XrayConfigParser.parse(content);
      expect(results.length, 1);

      final r = results.first;
      expect(r['type'], 'hysteria2');
      expect(r['server'], 'hy2.example.com');
      expect(r['server_port'], 8443);
      expect(r['password'], 'secret-pass');
      expect(r['tls']['enabled'], true);
      expect(r['tls']['server_name'], 'sni.hy2.example.com');
      expect(r['tls']['alpn'], ['h3']);
      expect(r['tls']['insecure'], true);
      expect(r['_name'], 'hy2-node');
    });

    test(
      'converts Astracat-style Xray Hysteria2 outbound to sing-box format',
      () {
        final content = jsonEncode({
          'outbounds': [
            {
              'tag': 'proxy',
              'protocol': 'hysteria',
              'settings': {
                'address': 'nl2.astracat.ru',
                'port': 443,
                'version': 2,
              },
              'streamSettings': {
                'network': 'hysteria',
                'hysteriaSettings': {
                  'version': 2,
                  'auth': '0de99f86-bc7a-4770-82e0-97c0c544ed0a',
                },
                'security': 'tls',
                'tlsSettings': {
                  'serverName': 'nl2.astracat.ru',
                  'fingerprint': 'chrome',
                  'alpn': ['h3'],
                },
              },
            },
          ],
        });

        final results = XrayConfigParser.parse(content);
        expect(results.length, 1);

        final r = results.first;
        expect(r['type'], 'hysteria2');
        expect(r['server'], 'nl2.astracat.ru');
        expect(r['server_port'], 443);
        expect(r['password'], '0de99f86-bc7a-4770-82e0-97c0c544ed0a');
        expect(r['tls']['enabled'], true);
        expect(r['tls']['server_name'], 'nl2.astracat.ru');
        expect(r['tls']['alpn'], ['h3']);
        expect(r['tls']['utls'], {'enabled': true, 'fingerprint': 'chrome'});
        expect(r['_name'], 'proxy');
      },
    );
  });

  group('SubscriptionParser', () {
    test('forces h2 alpn for grpc transport in xray configs', () {
      final content = jsonEncode({
        'outbounds': [
          {
            'protocol': 'trojan',
            'tag': 'proxy',
            'settings': {
              'servers': [
                {
                  'address': 'usa1.astracat.ru',
                  'port': 443,
                  'password': 'secret',
                },
              ],
            },
            'streamSettings': {
              'network': 'grpc',
              'grpcSettings': {'serviceName': 'PushNotificationService'},
              'security': 'tls',
              'tlsSettings': {
                'serverName': 'usa1.astracat.ru',
                'fingerprint': 'chrome',
                'alpn': ['h3'],
              },
            },
          },
        ],
      });

      final result = SubscriptionParser.parse(content);
      expect(result.outbounds, hasLength(1));
      expect(result.outbounds.first['transport']['type'], 'grpc');
      expect(result.outbounds.first['tls']['alpn'], ['h2']);
    });

    test('forces h2 alpn for grpc transport in sing-box configs', () {
      final content = jsonEncode({
        'outbounds': [
          {
            'type': 'trojan',
            'tag': 'proxy',
            'server': 'usa1.astracat.ru',
            'server_port': 443,
            'password': 'secret',
            'transport': {
              'type': 'grpc',
              'service_name': 'PushNotificationService',
            },
            'tls': {
              'enabled': true,
              'server_name': 'usa1.astracat.ru',
              'alpn': ['h3'],
            },
          },
        ],
      });

      final result = SubscriptionParser.parse(content);
      expect(result.outbounds, hasLength(1));
      expect(result.outbounds.first['transport']['type'], 'grpc');
      expect(result.outbounds.first['tls']['alpn'], ['h2']);
    });

    test('drops empty transport headers in xray configs', () {
      final content = jsonEncode({
        'outbounds': [
          {
            'protocol': 'trojan',
            'tag': 'proxy',
            'settings': {
              'servers': [
                {
                  'address': 'tr1.astracat.ru',
                  'port': 443,
                  'password': 'secret',
                },
              ],
            },
            'streamSettings': {
              'network': 'ws',
              'wsSettings': {
                'path': '/api/v2/monitoring/status',
                'headers': {
                  'Host': '',
                  'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64)',
                },
              },
              'security': 'tls',
              'tlsSettings': {'serverName': 'tr1.astracat.ru'},
            },
          },
        ],
      });

      final result = SubscriptionParser.parse(content);
      expect(result.outbounds, hasLength(1));
      expect(result.outbounds.first['transport']['headers'], {
        'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64)',
      });
    });

    test('drops empty transport headers in sing-box configs', () {
      final content = jsonEncode({
        'outbounds': [
          {
            'type': 'trojan',
            'tag': 'proxy',
            'server': 'tr1.astracat.ru',
            'server_port': 443,
            'password': 'secret',
            'transport': {
              'type': 'ws',
              'path': '/api/v2/monitoring/status',
              'headers': {'Host': '', 'User-Agent': 'Mozilla/5.0'},
            },
            'tls': {'enabled': true, 'server_name': 'tr1.astracat.ru'},
          },
        ],
      });

      final result = SubscriptionParser.parse(content);
      expect(result.outbounds, hasLength(1));
      expect(result.outbounds.first['transport']['headers'], {
        'User-Agent': 'Mozilla/5.0',
      });
    });

    test('drops empty top-level headers in http outbounds', () {
      final content = jsonEncode({
        'outbounds': [
          {
            'type': 'http',
            'tag': 'proxy',
            'server': 'proxy.example',
            'server_port': 443,
            'path': '/api',
            'headers': {'Host': '', 'X-Test': ' ok '},
            'tls': {'enabled': true, 'server_name': ' proxy.example '},
          },
        ],
      });

      final result = SubscriptionParser.parse(content);
      expect(result.outbounds, hasLength(1));
      expect(result.outbounds.first['headers'], {'X-Test': 'ok'});
      expect(result.outbounds.first['tls']['server_name'], 'proxy.example');
    });

    test('drops unknown xhttp extra parameters from share links', () {
      final extra = Uri.encodeComponent(
        jsonEncode({
          'speed': 'true',
          'host': 'ignored.example',
          'path': '/ignored',
          'mode': 'packet-up',
          'noSSEHeader': true,
          'xPaddingBytes': '100-1000',
          'xmux': {'maxConcurrency': '16-32', 'speed': true},
        }),
      );
      final content =
          'vless://test-uuid@1.1.1.1:29731?encryption=none&type=xhttp&path=%2Fapi%2Fv1%2Fdata&mode=stream-up&extra=$extra&security=reality&sni=yastatic.net&fp=chrome&pbk=thwa3P0vSbbPNr0n94LqAzpFJGwTX3bpIlTyrIis7S8#xhttp';

      final result = SubscriptionParser.parse(content);
      expect(result.outbounds, hasLength(1));

      final transport = result.outbounds.first['transport'] as Map;
      expect(transport['type'], 'xhttp');
      expect(transport.containsKey('speed'), isFalse);
      expect(transport['path'], '/api/v1/data');
      expect(transport['mode'], 'stream-up');
      expect(transport['host'], isNull);
      expect(transport['no_sse_header'], isTrue);
      expect(transport['x_padding_bytes'], '100-1000');
      expect(transport['xmux'], {'max_concurrency': '16-32'});
    });

    test('an XHTTP link cannot silently lose separate download settings', () {
      final extra = Uri.encodeComponent(
        jsonEncode({
          'downloadSettings': {'network': 'xhttp'},
        }),
      );
      final result = SubscriptionParser.parse(
        'vless://00000000-0000-0000-0000-000000000001@edge.example:443'
        '?type=xhttp&extra=$extra',
      );
      expect(result.outbounds, isEmpty);
      expect(result.warnings.single, contains('downloadSettings'));
    });

    test('preserves Xray auto xhttp mode from share links', () {
      const content =
          'vless://8b53c90b-7523-422f-963b-2be108685376@2.27.13.230:8443?encryption=mlkem768x25519plus.native.0rtt.MDG42I0GTLyH5a6fuXipicFe-A_m-FHNYyJGkheQJTs&fp=chrome&host=fonts.gstatic.com&mode=auto&path=%2Fcss2&pbk=z0S7qx_G_rb8nATkZmCJpPC-hiQPNmqkXGkSmKM5fXY&security=reality&sid=e63ca6d5&sni=aws.amazon.com&spx=%2Fewh6P1O3aLaR0D3&type=xhttp#Xhttp';

      final result = SubscriptionParser.parse(content);
      expect(result.outbounds, hasLength(1));

      final outbound = result.outbounds.first;
      final transport = outbound['transport'] as Map;
      expect(
        outbound['encryption'],
        'mlkem768x25519plus.native.0rtt.MDG42I0GTLyH5a6fuXipicFe-A_m-FHNYyJGkheQJTs',
      );
      expect(outbound['tls']['reality']['spider_x'], '/ewh6P1O3aLaR0D3');
      expect(transport['type'], 'xhttp');
      expect(transport['mode'], 'auto');
      expect(transport['host'], 'fonts.gstatic.com');
      expect(transport['path'], '/css2');
    });

    test('preserves XHTTP extra settings from Xray JSON configs', () {
      final content = jsonEncode({
        'outbounds': [
          {
            'protocol': 'vless',
            'tag': 'xhttp-extra',
            'settings': {
              'vnext': [
                {
                  'address': 'cdn.example.com',
                  'port': 8443,
                  'users': [
                    {'id': 'test-uuid', 'encryption': 'none'},
                  ],
                },
              ],
            },
            'streamSettings': {
              'network': 'xhttp',
              'security': 'tls',
              'tlsSettings': {'serverName': 'origin.example.com'},
              'xhttpSettings': {
                'host': 'cdn.example.com',
                'path': '/api',
                'mode': 'auto',
                'extra': {
                  'noSSEHeader': true,
                  'noGRPCHeader': true,
                  'xPaddingBytes': '100-1000',
                  'uplinkDataPlacement': 'body',
                  'uplinkChunkSize': 4096,
                  'sessionTable': 'header',
                  'sessionLength': {'from': 8, 'to': 16},
                  'scMaxEachPostBytes': {'from': 100000, 'to': 200000},
                  'scMinPostsIntervalMs': {'from': 20, 'to': 40},
                  'serverMaxHeaderBytes': 8192,
                  'xmux': {
                    'maxConcurrency': '16-32',
                    'hMaxRequestTimes': 650,
                    'hKeepAlivePeriod': 30,
                  },
                },
              },
            },
          },
        ],
      });

      final result = SubscriptionParser.parse(content);
      expect(result.outbounds, hasLength(1));
      final transport = result.outbounds.single['transport'] as Map;
      expect(transport, {
        'type': 'xhttp',
        'host': 'cdn.example.com',
        'path': '/api',
        'mode': 'auto',
        'no_sse_header': true,
        'no_grpc_header': true,
        'x_padding_bytes': '100-1000',
        'uplink_data_placement': 'body',
        'uplink_chunk_size': 4096,
        'session_table': 'header',
        'session_length': {'from': 8, 'to': 16},
        'sc_max_each_post_bytes': {'from': 100000, 'to': 200000},
        'sc_min_posts_interval_ms': {'from': 20, 'to': 40},
        'server_max_header_bytes': 8192,
        'xmux': {
          'max_concurrency': '16-32',
          'h_max_request_times': 650,
          'h_keep_alive_period': 30,
        },
      });
    });

    test('drops invalid outbounds during parsing', () {
      final content = jsonEncode({
        'outbounds': [
          {
            'type': 'vless',
            'tag': 'broken',
            'server': '1.1.1.1',
            'server_port': 443,
            'uuid': 'test-uuid',
            'tls': {
              'enabled': true,
              'reality': {'enabled': true, 'public_key': 'broken-key'},
            },
          },
        ],
      });

      final result = SubscriptionParser.parse(content);
      expect(result.outbounds, isEmpty);
    });
  });

  // ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
  // WireGuard Config Parser Tests
  // ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

  group('WireGuardConfigParser', () {
    test('reports WireGuard configs as unsupported subscription entries', () {
      const content = '''
[Interface]
PrivateKey = yGXGKezPjPNbRfHAJNmkDDT4hPsYRFJ+/GIOQ1kzIXM=
Address = 10.0.0.2/32

[Peer]
PublicKey = bmXOC+F1FxEMF9dyiK2H5/1SUtzH0JuVo51h2wPfgyo=
AllowedIPs = 0.0.0.0/0
Endpoint = wg.server.com:51820
''';

      final result = SubscriptionParser.parse(content);

      expect(result.format, SubscriptionFormat.wireguardConfig);
      expect(result.outbounds, isEmpty);
      expect(result.unsupportedWireGuardCount, 1);
      expect(ParseResult.fromMap(result.toMap()).unsupportedWireGuardCount, 1);
    });

    test('keeps supported entries and counts WireGuard in mixed configs', () {
      final result = SubscriptionParser.parse(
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
      );

      expect(result.outbounds, hasLength(1));
      expect(result.outbounds.single['type'], 'vless');
      expect(result.unsupportedWireGuardCount, 1);
    });

    test('parses WireGuard .conf', () {
      const content = '''
[Interface]
PrivateKey = yGXGKezPjPNbRfHAJNmkDDT4hPsYRFJ+/GIOQ1kzIXM=
Address = 10.0.0.2/32, fd00::2/128
DNS = 1.1.1.1
MTU = 1280

[Peer]
PublicKey = bmXOC+F1FxEMF9dyiK2H5/1SUtzH0JuVo51h2wPfgyo=
PresharedKey = e6OeLbqRHGEhDi1n3dRNqHQO3RKSIWJgc9jX7WFR2EU=
AllowedIPs = 0.0.0.0/0, ::/0
Endpoint = wg.server.com:51820
PersistentKeepalive = 25
''';

      expect(WireGuardConfigParser.canParse(content), isTrue);
      final results = WireGuardConfigParser.parse(content);
      expect(results.length, 1);

      final r = results[0];
      expect(r['type'], 'wireguard');
      expect(r['private_key'], 'yGXGKezPjPNbRfHAJNmkDDT4hPsYRFJ+/GIOQ1kzIXM=');
      expect(r['address'], ['10.0.0.2/32', 'fd00::2/128']);
      expect(r['mtu'], 1280);
      expect(r['peers'][0]['address'], 'wg.server.com');
      expect(r['peers'][0]['port'], 51820);
      expect(
        r['peers'][0]['public_key'],
        'bmXOC+F1FxEMF9dyiK2H5/1SUtzH0JuVo51h2wPfgyo=',
      );
      expect(
        r['peers'][0]['pre_shared_key'],
        'e6OeLbqRHGEhDi1n3dRNqHQO3RKSIWJgc9jX7WFR2EU=',
      );
      expect(r['peers'][0]['persistent_keepalive_interval'], 25);
    });

    test('preserves every peer and bracketed IPv6 endpoints', () {
      const content = '''
[Interface]
PrivateKey = yGXGKezPjPNbRfHAJNmkDDT4hPsYRFJ+/GIOQ1kzIXM=
Address = 10.0.0.2/32

[Peer]
PublicKey = bmXOC+F1FxEMF9dyiK2H5/1SUtzH0JuVo51h2wPfgyo=
AllowedIPs = 0.0.0.0/0
Endpoint = wg-one.example:51820

[Peer]
PublicKey = bmXOC+F1FxEMF9dyiK2H5/1SUtzH0JuVo51h2wPfgyo=
AllowedIPs = ::/0
Endpoint = [2001:db8::1]:51821
PersistentKeepalive = 15
''';

      final result = WireGuardConfigParser.parse(content).single;
      final peers = (result['peers'] as List).cast<Map<String, dynamic>>();

      expect(peers, hasLength(2));
      expect(peers[0]['address'], 'wg-one.example');
      expect(peers[0]['port'], 51820);
      expect(peers[1]['address'], '2001:db8::1');
      expect(peers[1]['port'], 51821);
      expect(peers[1]['persistent_keepalive_interval'], 15);
    });

    test('rejects WireGuard from the supported outbound schema', () {
      final sanitized = ParsedOutboundSchema.sanitize({
        'type': 'wireguard',
        'private_key': 'yGXGKezPjPNbRfHAJNmkDDT4hPsYRFJ+/GIOQ1kzIXM=',
        'address': ['10.0.0.2/32'],
        'peers': [
          {
            'address': 'wg.example.com',
            'port': 51820,
            'public_key': 'bmXOC+F1FxEMF9dyiK2H5/1SUtzH0JuVo51h2wPfgyo=',
            'allowed_ips': ['0.0.0.0/0'],
            'persistent_keepalive_interval': '25s',
          },
        ],
      });

      expect(sanitized, isNull);
    });
  });

  // ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
  // Clash Parser Tests
  // ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

  group('ClashParser', () {
    test('parses Clash YAML proxies', () {
      const content = '''
proxies:
  - name: "VLESS Node"
    type: vless
    server: clash.server.com
    port: 443
    uuid: "test-uuid"
    tls: true
    servername: clash.sni.com
    client-fingerprint: chrome
    network: ws
    ws-opts:
      path: /ws
      headers:
        Host: ws.host.com
    flow: xtls-rprx-vision

  - name: "SS Node"
    type: ss
    server: ss.clash.com
    port: 8388
    cipher: aes-256-gcm
    password: sspass123
''';

      expect(ClashParser.canParse(content), isTrue);
      final results = ClashParser.parse(content);
      expect(results.length, 2);

      final vless = results[0];
      expect(vless['type'], 'vless');
      expect(vless['server'], 'clash.server.com');
      expect(vless['uuid'], 'test-uuid');
      expect(vless['flow'], 'xtls-rprx-vision');
      expect(vless['tls']['enabled'], true);
      expect(vless['transport']['type'], 'ws');
      expect(vless['transport']['path'], '/ws');

      final ss = results[1];
      expect(ss['type'], 'shadowsocks');
      expect(ss['method'], 'aes-256-gcm');
      expect(ss['password'], 'sspass123');
    });

    test('parses Clash YAML AnyTLS with intervals and metadata', () {
      const content = '''
proxies:
  - name: "AnyTLS Node"
    type: anytls
    server: anytls.server.com
    port: 443
    password: "anytlspassword"
    idle-session-check-interval: 30
    idle-session-timeout: 60
    min-idle-session: 2
    client-metadata: "my-client-meta"
    sni: sni.anytls.com
''';
      final results = ClashParser.parse(content);
      expect(results.length, 1);
      final anytls = results.first;
      expect(anytls['type'], 'anytls');
      expect(anytls['server'], 'anytls.server.com');
      expect(anytls['server_port'], 443);
      expect(anytls['password'], 'anytlspassword');
      expect(anytls['idle_session_check_interval'], '30s');
      expect(anytls['idle_session_timeout'], '60s');
      expect(anytls['min_idle_session'], 2);
      expect(anytls['client_metadata'], 'my-client-meta');
      expect(anytls['tls']['enabled'], true);
      expect(anytls['tls']['server_name'], 'sni.anytls.com');
    });

    test('parses Clash YAML AnyTLS without default client_metadata', () {
      const content = '''
proxies:
  - name: "AnyTLS Default"
    type: anytls
    server: anytls.server.com
    port: 443
    password: "anytlspassword"
''';
      final results = ClashParser.parse(content);
      expect(results.length, 1);
      final anytls = results.first;
      expect(anytls.containsKey('client_metadata'), isFalse);
    });

    test('parses Clash YAML NaiveProxy HTTPS and QUIC', () {
      const content = '''
proxies:
  - name: "Naive HTTPS"
    type: naive
    server: naive.server.com
    port: 443
    username: naiveuser
    password: naivepass
    sni: front.naive.com

  - name: "Naive QUIC"
    type: naive
    server: naive-quic.server.com
    port: 443
    username: quicuser
    password: quicpass
    quic: true
    sni: quic.naive.com
''';
      final results = ClashParser.parse(content);
      expect(results.length, 2);

      final httpsNode = results[0];
      expect(httpsNode['type'], 'naive');
      expect(httpsNode['server'], 'naive.server.com');
      expect(httpsNode['server_port'], 443);
      expect(httpsNode['username'], 'naiveuser');
      expect(httpsNode['password'], 'naivepass');
      expect(httpsNode['tls']['enabled'], true);
      expect(httpsNode['tls']['server_name'], 'front.naive.com');
      expect(httpsNode.containsKey('quic'), isFalse);

      final quicNode = results[1];
      expect(quicNode['type'], 'naive');
      expect(quicNode['server'], 'naive-quic.server.com');
      expect(quicNode['server_port'], 443);
      expect(quicNode['username'], 'quicuser');
      expect(quicNode['password'], 'quicpass');
      expect(quicNode['quic'], true);
      expect(quicNode['tls']['enabled'], true);
      expect(quicNode['tls']['server_name'], 'quic.naive.com');
    });

    test('sanitizes NaiveProxy TLS strictly stripping incompatible fields', () {
      final config = {
        'type': 'naive',
        'server': 'naive.server.com',
        'server_port': 443,
        'username': 'user',
        'password': 'pass',
        'tls': {
          'enabled': true,
          'server_name': 'sni.example.com',
          'insecure': true,
          'disable_sni': true,
          'alpn': ['h2', 'http/1.1'],
          'min_version': '1.2',
          'max_version': '1.3',
          'cipher_suites': ['TLS_AES_128_GCM_SHA256'],
          'curve_preferences': ['P-256'],
          'client_certificate': ['cert-data'],
          'client_key': ['key-data'],
          'fragment': true,
          'record_fragment': true,
          'kernel_tx': true,
          'kernel_rx': true,
          'handshake_timeout': '10s',
          'utls': {'enabled': true, 'fingerprint': 'chrome'},
          'reality': {'enabled': true, 'public_key': 'abc'},
          'certificate': ['ca-cert'],
          'ech': {
            'enabled': true,
            'config': ['ech-config'],
          },
        },
      };

      final sanitized = ParsedOutboundSchema.sanitize(config);
      expect(sanitized, isNotNull);
      final tls = sanitized!['tls'] as Map<String, dynamic>;

      // Strictly kept fields
      expect(tls['enabled'], true);
      expect(tls['server_name'], 'sni.example.com');
      expect(tls['certificate'], ['ca-cert']);
      expect(tls['ech'], {
        'enabled': true,
        'config': ['ech-config'],
      });

      // Stripped fields that sing-box Naive rejects
      expect(tls.containsKey('insecure'), isFalse);
      expect(tls.containsKey('disable_sni'), isFalse);
      expect(tls.containsKey('alpn'), isFalse);
      expect(tls.containsKey('min_version'), isFalse);
      expect(tls.containsKey('max_version'), isFalse);
      expect(tls.containsKey('cipher_suites'), isFalse);
      expect(tls.containsKey('curve_preferences'), isFalse);
      expect(tls.containsKey('client_certificate'), isFalse);
      expect(tls.containsKey('client_key'), isFalse);
      expect(tls.containsKey('fragment'), isFalse);
      expect(tls.containsKey('record_fragment'), isFalse);
      expect(tls.containsKey('kernel_tx'), isFalse);
      expect(tls.containsKey('kernel_rx'), isFalse);
      expect(tls.containsKey('handshake_timeout'), isFalse);
      expect(tls.containsKey('utls'), isFalse);
      expect(tls.containsKey('reality'), isFalse);
    });

    test(
      'sanitizes AnyTLS preserving client_metadata and stripping tcp_fast_open',
      () {
        final config = {
          'type': 'anytls',
          'server': 'anytls.server.com',
          'server_port': 443,
          'password': 'pass',
          'client_metadata': 'custom_meta_payload',
          'idle_session_check_interval': '20s',
          'idle_session_timeout': '45s',
          'min_idle_session': 3,
          'tcp_fast_open': true,
          'tls': {'enabled': true, 'server_name': 'anytls.server.com'},
        };

        final sanitized = ParsedOutboundSchema.sanitize(config);
        expect(sanitized, isNotNull);
        expect(sanitized!['client_metadata'], 'custom_meta_payload');
        expect(sanitized['idle_session_check_interval'], '20s');
        expect(sanitized['idle_session_timeout'], '45s');
        expect(sanitized['min_idle_session'], 3);
        expect(sanitized.containsKey('tcp_fast_open'), isFalse);
      },
    );

    test('parses AnyTLS link with metadata and session options', () {
      const link =
          'anytls://mypass@anytls.server.com:8443'
          '?sni=sni.anytls.com&client-metadata=app-v1&idle-session-check-interval=25'
          '&idle-session-timeout=50&min-idle-session=1#AnyTLS%20Custom';

      final r = LinkParser.tryParse(link)!;
      expect(r['type'], 'anytls');
      expect(r['server'], 'anytls.server.com');
      expect(r['server_port'], 8443);
      expect(r['password'], 'mypass');
      expect(r['client_metadata'], 'app-v1');
      expect(r['idle_session_check_interval'], '25s');
      expect(r['idle_session_timeout'], '50s');
      expect(r['min_idle_session'], 1);
      expect(r['tls']['server_name'], 'sni.anytls.com');
      expect(r['_name'], 'AnyTLS Custom');
    });
  });

  // ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
  // SubscriptionParser (format detection) Tests
  // ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

  group('SubscriptionParser', () {
    test('detects base64-encoded links', () {
      final raw = [
        'vless://uuid@server.com:443?type=tcp&security=tls#Node1',
        'trojan://pass@trojan.com:443?security=tls#Node2',
      ].join('\n');
      final b64 = base64Encode(utf8.encode(raw));

      final result = SubscriptionParser.parse(b64);
      expect(result.format, SubscriptionFormat.base64Links);
      expect(result.outbounds.length, 2);
      expect(result.outbounds[0]['type'], 'vless');
      expect(result.outbounds[1]['type'], 'trojan');
    });

    test('detects raw links', () {
      const raw =
          'vless://uuid@server.com:443?type=tcp&security=tls#Node1\n'
          'trojan://pass@trojan.com:443?security=tls#Node2\n';

      final result = SubscriptionParser.parse(raw);
      expect(result.format, SubscriptionFormat.rawLinks);
      expect(result.outbounds.length, 2);
    });

    test('detects raw SOCKS and HTTP proxy links', () {
      const raw =
          'socks5://user:pass@socks.server.com:1080#Socks\n'
          'http://proxy.server.com:8080#Http\n';

      final result = SubscriptionParser.parse(raw);
      expect(result.format, SubscriptionFormat.rawLinks);
      expect(result.outbounds.length, 2);
      expect(result.outbounds[0]['type'], 'socks');
      expect(result.outbounds[1]['type'], 'http');
    });

    test('detects raw NaiveProxy links', () {
      const raw =
          'naive+https://user:pass@naive.server.com:443?sni=front.example#Naive\n';

      final result = SubscriptionParser.parse(raw);
      expect(result.format, SubscriptionFormat.rawLinks);
      expect(result.outbounds.length, 1);
      expect(result.outbounds[0]['type'], 'naive');
      expect(result.outbounds[0]['tls']['server_name'], 'front.example');
    });

    test('detects base64-encoded SOCKS and HTTP proxy links', () {
      const raw =
          'socks4://legacy.socks.com:1080#Socks4\n'
          'https://secure.proxy.com:443#Https\n';
      final b64 = base64Encode(utf8.encode(raw));

      final result = SubscriptionParser.parse(b64);
      expect(result.format, SubscriptionFormat.base64Links);
      expect(result.outbounds.length, 2);
      expect(result.outbounds[0]['type'], 'socks');
      expect(result.outbounds[1]['type'], 'http');
      expect(result.outbounds[1]['tls']['enabled'], true);
    });

    test('splits concatenated raw links on one line', () {
      const raw =
          'vless://uuid1@one.example:443?type=tcp&security=tls#Node1 '
          'vless://uuid2@two.example:443?type=tcp&security=reality&pbk=thwa3P0vSbbPNr0n94LqAzpFJGwTX3bpIlTyrIis7S8&sni=google.com#Node2';

      final result = SubscriptionParser.parse(raw);
      expect(result.format, SubscriptionFormat.rawLinks);
      expect(result.outbounds.length, 2);
      expect(result.outbounds[0]['server'], 'one.example');
      expect(result.outbounds[1]['server'], 'two.example');
    });

    test('parses Husi-style proxy chains', () {
      const raw =
          'vless://3a1a58e6-e167-4d9f-8b60-34fee9ee51e9@144.31.94.151:443'
          '?encryption=none&flow=xtls-rprx-vision&security=reality'
          '&sni=kinopoisk.ru&fp=chrome'
          '&pbk=mhvT7-nUtXaWrw1Xf7JmBsB0Twj4-alH73mgsN4PZz0'
          '&sid=29f847c151f96091#%D0%90%D0%B2%D1%81%D1%82%D1%80%D0%B8%D1%8F%E2%9A%A1%F0%9F%A4%96%C2%B7%20TCP'
          ' -> socks5://VzBzbTRTOkJETEx0Vw==@178.171.42.39:9909#178.171.42.39%3A9909';

      final result = SubscriptionParser.parse(raw);
      expect(result.format, SubscriptionFormat.rawLinks);
      expect(result.outbounds.length, 2);
      expect(result.outbounds[0]['type'], 'vless');
      expect(result.outbounds[0]['_group_only'], true);
      expect(result.outbounds[0]['_source_tag'], 'hop-0');
      expect(result.outbounds[1]['type'], 'socks');
      expect(result.outbounds[1]['_detour_source_tag'], 'hop-0');
      expect(result.outbounds[1]['username'], 'W0sm4S');
      expect(result.outbounds[1]['password'], 'BDLLtW');
      expect(result.outbounds[1]['_name'], contains('178.171.42.39:9909'));
    });

    test('detects sing-box config', () {
      final raw = jsonEncode({
        'outbounds': [
          {
            'type': 'vless',
            'tag': 'proxy',
            'server': 'a.com',
            'server_port': 443,
            'uuid': '11111111-1111-1111-1111-111111111111',
          },
        ],
      });
      final result = SubscriptionParser.parse(raw);
      expect(result.format, SubscriptionFormat.singboxConfig);
      expect(result.outbounds.length, 1);
    });

    test(
      'drops tls.utls for hysteria2 outbounds during subscription parsing',
      () {
        final raw = jsonEncode({
          'outbounds': [
            {
              'type': 'hysteria2',
              'tag': 'hy2-node',
              'server': 'hy2.example.com',
              'server_port': 443,
              'tls': {
                'enabled': true,
                'server_name': 'sni.hy2.example.com',
                'utls': {'enabled': true, 'fingerprint': 'chrome'},
              },
            },
          ],
        });

        final result = SubscriptionParser.parse(raw);
        expect(result.format, SubscriptionFormat.singboxConfig);
        expect(result.outbounds.length, 1);
        expect(result.outbounds.first['type'], 'hysteria2');
        expect(
          result.outbounds.first['tls']['server_name'],
          'sni.hy2.example.com',
        );
        expect(result.outbounds.first['tls'].containsKey('utls'), isFalse);
      },
    );

    test('detects JSON array of xray configs', () {
      final raw = jsonEncode([
        {
          'outbounds': [
            {
              'protocol': 'vless',
              'tag': 'proxy',
              'settings': {
                'vnext': [
                  {
                    'address': 'array.example',
                    'port': 443,
                    'users': [
                      {'id': 'uuid', 'encryption': 'none'},
                    ],
                  },
                ],
              },
            },
          ],
        },
      ]);
      final result = SubscriptionParser.parse(raw);
      expect(result.format, SubscriptionFormat.xrayConfig);
      expect(result.outbounds.length, 1);
      expect(result.outbounds.first['server'], 'array.example');
    });

    test('parses Astracat-style array of xray configs with remarks names', () {
      final raw = jsonEncode([
        {
          'outbounds': [
            {
              'tag': 'proxy',
              'protocol': 'trojan',
              'settings': {
                'servers': [
                  {
                    'address': 'si.astracat.ru',
                    'port': 443,
                    'password': 'secret-1',
                  },
                ],
              },
              'streamSettings': {
                'network': 'grpc',
                'grpcSettings': {'serviceName': 'PushNotificationService'},
                'security': 'tls',
                'tlsSettings': {
                  'serverName': 'si.astracat.ru',
                  'fingerprint': 'chrome',
                  'alpn': ['h2'],
                },
              },
            },
            {'tag': 'direct', 'protocol': 'freedom'},
            {'tag': 'block', 'protocol': 'blackhole'},
          ],
          'remarks': '🇸🇬🚀Сингапур 40 гб/с',
        },
        {
          'outbounds': [
            {
              'tag': 'proxy',
              'protocol': 'hysteria',
              'settings': {
                'address': 'nl2.astracat.ru',
                'port': 443,
                'version': 2,
              },
              'streamSettings': {
                'network': 'hysteria',
                'hysteriaSettings': {
                  'version': 2,
                  'auth': '0de99f86-bc7a-4770-82e0-97c0c544ed0a',
                },
                'security': 'tls',
                'tlsSettings': {
                  'serverName': 'nl2.astracat.ru',
                  'fingerprint': 'chrome',
                  'alpn': ['h3'],
                },
              },
            },
            {'tag': 'direct', 'protocol': 'freedom'},
            {'tag': 'block', 'protocol': 'blackhole'},
          ],
          'remarks': '🇳🇱🚀Нидерланды 10 гб/c BeastSpeed',
        },
      ]);

      final result = SubscriptionParser.parse(raw);

      expect(result.format, SubscriptionFormat.xrayConfig);
      expect(result.outbounds.length, 2);

      final trojan = result.outbounds[0];
      expect(trojan['type'], 'trojan');
      expect(trojan['server'], 'si.astracat.ru');
      expect(trojan['_name'], '🇸🇬🚀Сингапур 40 гб/с');

      final hysteria2 = result.outbounds[1];
      expect(hysteria2['type'], 'hysteria2');
      expect(hysteria2['server'], 'nl2.astracat.ru');
      expect(hysteria2['password'], '0de99f86-bc7a-4770-82e0-97c0c544ed0a');
      expect(hysteria2['_name'], '🇳🇱🚀Нидерланды 10 гб/c BeastSpeed');
    });

    test('extracts body metadata from base64 links', () {
      final raw = [
        '#profile-title: My VPN',
        '#subscription-userinfo: upload=100; download=200; total=1000; expire=9999999',
        '#support-url: https://t.me/test',
        'vless://uuid@server.com:443?type=tcp&security=tls#Node1',
      ].join('\n');
      final b64 = base64Encode(utf8.encode(raw));

      final result = SubscriptionParser.parse(b64);
      expect(result.format, SubscriptionFormat.base64Links);
      expect(result.bodyMeta['profile-title'], 'My VPN');
      expect(
        result.bodyMeta['subscription-userinfo'],
        'upload=100; download=200; total=1000; expire=9999999',
      );
      expect(result.bodyMeta['support-url'], 'https://t.me/test');
    });

    test('returns unknown for empty/garbage', () {
      expect(SubscriptionParser.parse('').format, SubscriptionFormat.unknown);
      expect(
        SubscriptionParser.parse('just some text').format,
        SubscriptionFormat.unknown,
      );
    });

    test('singbox config parser normalizes string ports to integers', () {
      final config = jsonEncode({
        'outbounds': [
          {
            'type': 'vless',
            'tag': 'vless-string-port',
            'server': 'example.com',
            'server_port': '8443',
            'uuid': '00000000-0000-0000-0000-000000000001',
          },
        ],
      });
      final outbounds = SingboxConfigParser.parse(config);
      expect(outbounds, hasLength(1));
      expect(outbounds.first['server_port'], 8443);
      expect(outbounds.first['server_port'], isA<int>());
    });

    test('link parser defaults to port 443 when no explicit port is in uri', () {
      final vlessUri =
          'vless://00000000-0000-0000-0000-000000000001@example.com?security=reality#TestVless';
      final vlessNode = LinkParser.tryParse(vlessUri);
      expect(vlessNode, isNotNull);
      expect(vlessNode!['server_port'], 443);
      expect(vlessNode['server_port'], isA<int>());

      final trojanUri = 'trojan://secret@example.com?security=tls#TestTrojan';
      final trojanNode = LinkParser.tryParse(trojanUri);
      expect(trojanNode, isNotNull);
      expect(trojanNode!['server_port'], 443);

      final hy2Uri = 'hysteria2://secret@example.com#TestHy2';
      final hy2Node = LinkParser.tryParse(hy2Uri);
      expect(hy2Node, isNotNull);
      expect(hy2Node!['server_port'], 443);

      final tuicUri = 'tuic://uuid:password@example.com#TestTuic';
      final tuicNode = LinkParser.tryParse(tuicUri);
      expect(tuicNode, isNotNull);
      expect(tuicNode!['server_port'], 443);
    });

    test('parses HTML dashboard with embedded DATA object and proxy links', () {
      const html = '''
<!DOCTYPE html>
<html>
<head><title>My Proxy Dashboard</title></head>
<body>
<div id="app"></div>
<script>
const DATA = {
  "profileTitle": "PinkVPN",
  "userinfo": {"upload": 1024, "download": 2048, "total": 1048576, "expire": 1800000000},
  "links": [
    "vless://827a0eb0-21bf-4bce-96ef-0a7bac5d68f5@fin.pinkmoon.pro:443?type=tcp&security=reality&sni=fin.pinkmoon.pro&pbk=DS9mX6cMb5wvwFzga8yN2NLbs7soXM7038_P23yPKwk&sid=8ffa160e608bf539#Finland",
    "ss://Y2hhY2hhMjAtaWV0Zi1wb2x5MTMwNTpGQ1BBaGhjOV9EQlY2alNKRUUyZm9YalBoNTc2QXB3cQ@pol3.pinkmoon.pro:1234#Poland"
  ],
  "configs": []
};
</script>
</body>
</html>
''';

      expect(SubscriptionParser.canParseHtml(html), isTrue);
      final result = SubscriptionParser.parse(html);
      expect(result.format, SubscriptionFormat.htmlPage);
      expect(result.outbounds, hasLength(2));
      expect(result.outbounds[0]['server'], 'fin.pinkmoon.pro');
      expect(result.outbounds[0]['_name'], 'Finland');
      expect(result.outbounds[1]['server'], 'pol3.pinkmoon.pro');
      expect(result.outbounds[1]['_name'], 'Poland');
      expect(result.bodyMeta['profile-title'], 'PinkVPN');
      expect(
        result.bodyMeta['subscription-userinfo'],
        'upload=1024; download=2048; total=1048576; expire=1800000000',
      );
    });

    test(
      'parses HTML page with proxy links inside body and extracts title',
      () {
        const html = '''
<!DOCTYPE html>
<html>
<head><title>Free Proxies</title></head>
<body>
<p>Here is your proxy:</p>
<a href="vless://00000000-0000-0000-0000-000000000001@example.com:443?type=tcp&security=tls#TestNode">Connect</a>
</body>
</html>
''';

        expect(SubscriptionParser.canParseHtml(html), isTrue);
        final result = SubscriptionParser.parse(html);
        expect(result.format, SubscriptionFormat.htmlPage);
        expect(result.outbounds, hasLength(1));
        expect(result.outbounds[0]['server'], 'example.com');
        expect(result.bodyMeta['profile-title'], 'Free Proxies');
      },
    );

    test('keeps distinct HTML nodes sharing address, port, and name', () {
      const html = '''
<!DOCTYPE html><html><body>
<a href="vless://00000000-0000-0000-0000-000000000001@example.com:443?security=tls#Same">First</a>
<a href="vless://00000000-0000-0000-0000-000000000002@example.com:443?security=tls#Same">Second</a>
</body></html>
''';

      final result = SubscriptionParser.parse(html);
      expect(result.format, SubscriptionFormat.htmlPage);
      expect(result.outbounds, hasLength(2));
      expect(
        result.outbounds.map((outbound) => outbound['uuid']),
        containsAll(<String>[
          '00000000-0000-0000-0000-000000000001',
          '00000000-0000-0000-0000-000000000002',
        ]),
      );
    });

    test('decodes HTML entities inside embedded proxy links', () {
      const html = '''
<!DOCTYPE html><html><body>
<a href="vless://00000000-0000-0000-0000-000000000001@example.com:443?security=tls&amp;type=ws&amp;path=%2Fsocket#Node">Connect</a>
</body></html>
''';

      final result = SubscriptionParser.parse(html);
      expect(result.format, SubscriptionFormat.htmlPage);
      expect(result.outbounds, hasLength(1));
      expect(result.outbounds.single['transport']['type'], 'ws');
      expect(result.outbounds.single['transport']['path'], '/socket');
    });

    test('HTML parser rejects error or login pages without proxy links', () {
      const errorHtml = '''
<!DOCTYPE html>
<html>
<head><title>404 Not Found</title></head>
<body>
<h1>Page not found</h1>
</body>
</html>
''';

      expect(SubscriptionParser.canParseHtml(errorHtml), isFalse);
      final result = SubscriptionParser.parse(errorHtml);
      expect(result.format, SubscriptionFormat.unknown);
      expect(result.outbounds, isEmpty);
    });
  });
}
