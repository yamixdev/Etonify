import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:meow_client/logging/app_log_store.dart';

void main() {
  group('AppLogStore', () {
    tearDown(AppLogStore.clear);

    test('logs sing-box config summary without secrets', () {
      AppLogStore.config('test', {
        'inbounds': [
          {'type': 'tun', 'tag': 'tun-in'},
        ],
        'outbounds': [
          {
            'type': 'vless',
            'tag': 'secret-tag',
            'server': 'secret.example',
            'uuid': '11111111-1111-1111-1111-111111111111',
            'password': 'super-secret',
            'tls': {
              'server_name': 'hidden.example',
              'reality': {'public_key': 'secret-public-key'},
            },
          },
        ],
        'route': {
          'rules': [
            {'outbound': 'secret-tag'},
          ],
        },
      });

      final dump = AppLogStore.dump();
      expect(dump, contains('config summary: 1 outbounds'));
      expect(dump, contains('vless=1'));
      expect(dump, isNot(contains('secret-tag')));
      expect(dump, isNot(contains('secret.example')));
      expect(dump, isNot(contains('11111111-1111-1111-1111-111111111111')));
      expect(dump, isNot(contains('super-secret')));
      expect(dump, isNot(contains('hidden.example')));
      expect(dump, isNot(contains('secret-public-key')));
    });

    test('redacts secrets before logs are stored and exported', () {
      AppLogStore.info(
        'subscription',
        'vless://11111111-1111-4111-8111-111111111111@example.com:443'
            '?token=super-secret&uuid=11111111-1111-4111-8111-111111111111 '
            'https://api.example/private/subscription/path?token=super-secret '
            '"password":"plain" Authorization: BearerToken X-HWID=device-id',
      );

      final dump = AppLogStore.dump();
      expect(dump, contains('vless://<redacted>'));
      expect(dump, contains('https://api.example/<redacted>'));
      expect(dump, contains('"password":"<redacted>"'));
      expect(dump, contains('Authorization=<redacted>'));
      expect(dump, isNot(contains('super-secret')));
      expect(dump, isNot(contains('BearerToken')));
      expect(dump, isNot(contains('device-id')));
      expect(dump, isNot(contains('private/subscription/path')));
      expect(dump, isNot(contains('11111111-1111-4111-8111-111111111111')));
    });

    test('normalizes native ANSI log messages', () {
      expect(
        AppLogStore.normalizeMessage('\u001b[31mERROR\u001b[0m failed'),
        'ERROR failed',
      );
      expect(AppLogStore.normalizeMessage('[32mINFO[0m ready'), 'INFO ready');
    });

    test('exports bounded older warnings and errors with recent logs', () {
      AppLogStore.warning('old-warning', 'Early warning');
      AppLogStore.error('old-error', 'Authorization: Bearer private-token');
      for (var index = 0; index < 130; index++) {
        AppLogStore.info('recent', 'Message $index');
      }

      expect(AppLogStore.entries.value, hasLength(120));
      expect(AppLogStore.dump(), isNot(contains('old-warning')));
      final export = AppLogStore.dumpForExport();
      expect(export, contains('# Earlier warnings and errors'));
      expect(export, contains('old-warning'));
      expect(export, contains('old-error'));
      expect(export, contains('Message 129'));
      expect(export, isNot(contains('private-token')));
      AppLogStore.clear();
      expect(AppLogStore.dumpForExport(), isNot(contains('old-warning')));
    });

    test('retains the last profile rejection through a burst of timeouts', () {
      AppLogStore.warning(AppLogStore.profileCompatibility, 'first reason');
      AppLogStore.warning(AppLogStore.profileCompatibility, 'last reason');
      expect(
        'last reason'.allMatches(AppLogStore.dumpForExport()),
        hasLength(1),
      );
      for (var index = 0; index < 200; index++) {
        AppLogStore.error('sing-box', 'timeout $index');
      }
      final export = AppLogStore.dumpForExport();
      expect(export, contains('last reason'));
      expect(export, isNot(contains('first reason')));
      AppLogStore.clear();
      expect(AppLogStore.dumpForExport(), isNot(contains('last reason')));
    });

    test('counts encoded JSON bytes without materializing the full JSON', () {
      final config = <String, dynamic>{
        'name': 'Россия "VPN"',
        'enabled': true,
        'nullable': null,
        'values': <Object>[1, 2.5, 'line\nnext', r'c:\vpn'],
        'nested': <String, dynamic>{'emoji': '🐈'},
      };

      expect(
        AppLogStore.jsonUtf8LengthForTest(config),
        utf8.encode(jsonEncode(config)).length,
      );
    });
  });
}
