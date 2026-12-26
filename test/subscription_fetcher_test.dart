import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:meow_client/data/subscription/subscription_failure.dart';
import 'package:meow_client/data/subscription/subscription_fetcher.dart';
import 'package:meow_client/data/subscription/subscription_parser.dart';
import 'package:meow_client/data/subscription/subscription_store.dart';
import 'package:meow_client/models/subscription.dart';
import 'package:meow_client/logging/app_log_store.dart';

void main() {
  tearDown(() => SubscriptionFetcher.configureHwidSharing(false));

  test(
    'global consent applies to ordinary subscriptions and remains reversible',
    () async {
      addTearDown(() => SubscriptionFetcher.configureHwidSharing(true));
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);
      final ids = <String?>[];
      server.listen((request) async {
        ids.add(request.headers.value('x-hwid'));
        request.response.write('vless://uuid@example.com:443#Node');
        await request.response.close();
      });
      const info = SubscriptionInfo(customHwid: '0123456789abcdef');
      final url = 'http://${server.address.host}:${server.port}/sub';
      // HWID sharing is now enabled by default.
      await SubscriptionFetcher.fetch(url, requestInfo: info);
      SubscriptionFetcher.configureHwidSharing(false);
      await SubscriptionFetcher.fetch(url, requestInfo: info);
      SubscriptionFetcher.configureHwidSharing(true);
      await SubscriptionFetcher.fetch(url, requestInfo: info);
      SubscriptionFetcher.configureHwidSharing(false);
      await SubscriptionFetcher.fetch(url, requestInfo: info);
      await SubscriptionFetcher.fetch(
        url,
        requestInfo: info.copyWith(requireHwid: true),
      );
      expect(ids, [
        '0123456789abcdef',
        null,
        '0123456789abcdef',
        null,
        '0123456789abcdef',
      ]);
    },
  );

  test(
    'device headers use stable identity and only the documented device fields',
    () {
      const device = {
        'androidId': '0123456789abcdef',
        'os': 'Android',
        'osVersion': '15',
        'model': 'Pixel 9',
        'locale': 'ru-RU',
      };
      expect(SubscriptionFetcher.deviceHeaders(device), {
        'X-HWID': '0123456789abcdef',
        'X-Device-Os': 'Android',
        'X-Ver-Os': '15',
        'X-Device-Model': 'Pixel 9',
      });
      expect(
        SubscriptionFetcher.deviceHeaders(
          device,
          customHwid: 'custom-id-123',
        )['X-HWID'],
        'custom-id-123',
      );
      expect(
        () =>
            SubscriptionFetcher.deviceHeaders(device, customHwid: 'bad\r\nid'),
        throwsA(isA<SubscriptionHwidException>()),
      );
      expect(
        () => SubscriptionFetcher.deviceHeaders(const {}),
        throwsA(isA<SubscriptionHwidException>()),
      );
    },
  );
  group('SubscriptionFetcher', () {
    tearDown(
      () => SubscriptionFetcher.configureAppVersion(
        SubscriptionFetcher.fallbackAppVersion,
      ),
    );

    test('redacts subscription path credentials from diagnostics', () async {
      AppLogStore.clear();
      addTearDown(AppLogStore.clear);
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((request) async {
        request.response.write('vless://uuid@example.com:443#Fixture');
        await request.response.close();
      });
      const pathCredential = 'syntheticPathCredential78234';
      const queryCredential = 'syntheticQueryCredential78234';
      await SubscriptionFetcher.fetch(
        'http://127.0.0.1:${server.port}/sub/$pathCredential?key=$queryCredential',
      );
      final report = AppLogStore.dumpForExport();
      expect(report, contains('fetch start host=127.0.0.1'));
      expect(report, isNot(contains(pathCredential)));
      expect(report, isNot(contains(queryCredential)));
    });

    test(
      'verified subscription fetch respects total operation timeout',
      () async {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        final release = Completer<void>();
        final requested = Completer<void>();
        addTearDown(() async {
          if (!release.isCompleted) release.complete();
          await server.close(force: true);
        });
        server.listen((request) async {
          requested.complete();
          await release.future;
          try {
            request.response.write('vless://uuid@example.com:443#Fixture');
            await request.response.close();
          } catch (_) {
            // The timed-out client is expected to close the connection.
          }
        });
        final fetch = SubscriptionFetcher.fetch(
          'http://127.0.0.1:${server.port}/sub',
          operationTimeout: const Duration(seconds: 1),
        );
        final outcome = expectLater(fetch, throwsA(isA<TimeoutException>()));
        final releaseTimer = Timer(
          const Duration(seconds: 3),
          () => release.complete(),
        );
        try {
          await outcome;
          expect(requested.isCompleted, isTrue);
          expect(release.isCompleted, isFalse);
        } finally {
          releaseTimer.cancel();
        }
      },
    );

    test(
      'exhausted operation timeout does not start a subscription fetch',
      () async {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));
        var requests = 0;
        server.listen((request) async {
          requests++;
          request.response.write('vless://uuid@example.com:443#Fixture');
          await request.response.close();
        });
        await expectLater(
          SubscriptionFetcher.fetch(
            'http://127.0.0.1:${server.port}/sub',
            operationTimeout: Duration.zero,
          ),
          throwsA(isA<TimeoutException>()),
        );
        expect(requests, 0);
      },
    );

    test('derives user agent from the installed app version', () {
      SubscriptionFetcher.configureAppVersion('v0.3.7');
      expect(SubscriptionFetcher.defaultUserAgent, 'Happ/3.24.1 Etonify/0.3.7');
    });

    test('keeps insecure TLS opt-in on the scoped app client', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);
      server.listen((request) async {
        request.response.write(
          'vless://uuid@server.com:443?type=tcp&security=tls#Node1',
        );
        await request.response.close();
      });
      final attempts = <(SubscriptionFetchRoute, bool)>[];

      final result = await SubscriptionFetcher.fetch(
        'http://${server.address.host}:${server.port}/sub',
        allowInsecureTls: true,
        onRouteAttempt: (route, fallback) => attempts.add((route, fallback)),
      );

      expect(result.parseResult.outbounds, hasLength(1));
      expect(attempts, const [(SubscriptionFetchRoute.app, false)]);
    });

    test('uses current Etonify user agent by default', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);

      late String? userAgent;
      server.listen((request) async {
        userAgent = request.headers.value('user-agent');
        request.response.write(
          'vless://uuid@server.com:443?type=tcp&security=tls#Node1',
        );
        await request.response.close();
      });

      await SubscriptionFetcher.fetch(
        'http://${server.address.host}:${server.port}/sub',
      );

      expect(userAgent, SubscriptionFetcher.defaultUserAgent);
    });

    test('permits literal loopback HTTP subscription URLs', () {
      for (final uri in <Uri>[
        Uri.parse('http://localhost/sub'),
        Uri.parse('http://127.0.0.1/sub'),
        Uri.parse('http://[::1]/sub'),
      ]) {
        expect(
          () => SubscriptionFetcher.validateRequestSecurityForTest(uri),
          returnsNormally,
        );
      }
    });

    test('strips custom and credential headers on cross-origin redirect', () {
      final redirected =
          SubscriptionFetcher.headersForCrossOriginRedirectForTest({
            'User-Agent': 'Etonify/test',
            'Accept': '*/*',
            'Authorization': 'Bearer secret',
            'X-HWID': 'device-id',
            'X-Custom': 'provider-value',
          });

      expect(redirected, {'User-Agent': 'Etonify/test', 'Accept': '*/*'});
    });

    test('rejects all remote HTTP subscription URLs', () {
      expect(
        () => SubscriptionFetcher.validateRequestSecurityForTest(
          Uri.parse('http://example.com/sub'),
        ),
        throwsA(isA<HttpException>()),
      );
    });

    test('rejects malformed UTF-8 subscription responses', () {
      expect(
        () => SubscriptionFetcher.decodeResponseUtf8ForTest(const [0xc3, 0x28]),
        throwsA(
          isA<SubscriptionContentException>().having(
            (error) => error.kind,
            'kind',
            SubscriptionContentFailureKind.invalidContent,
          ),
        ),
      );
    });

    test('decodes profile-title with base64 prefix', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);

      server.listen((request) async {
        request.response.headers.set(
          'profile-title',
          'base64:${base64Encode(utf8.encode('MeowVPN Premium'))}',
        );
        request.response.write(
          'vless://uuid@server.com:443?type=tcp&security=tls#Node1',
        );
        await request.response.close();
      });

      final result = await SubscriptionFetcher.fetch(
        'http://${server.address.host}:${server.port}/sub',
      );

      expect(result.headerInfo.title, 'MeowVPN Premium');
      expect(result.parseResult.outbounds, isNotEmpty);
    });

    test('falls back to content-disposition filename', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);

      server.listen((request) async {
        request.response.headers.set(
          'content-disposition',
          'attachment; filename="MyProfile"',
        );
        request.response.write(
          'vless://uuid@server.com:443?type=tcp&security=tls#Node1',
        );
        await request.response.close();
      });

      final result = await SubscriptionFetcher.fetch(
        'http://${server.address.host}:${server.port}/sub',
      );

      expect(result.headerInfo.title, 'MyProfile');
    });

    test('parses encoded filename and mixed metadata separators', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);

      server.listen((request) async {
        request.response.headers.set(
          'content-disposition',
          "attachment; filename*=UTF-8''%D0%9C%D1%8F%D1%83",
        );
        request.response.headers.set(
          'subscription-userinfo',
          'upload=1; download=2&total=3; expire=4',
        );
        request.response.write(
          'vless://uuid@server.com:443?type=tcp&security=tls#Node1',
        );
        await request.response.close();
      });

      final result = await SubscriptionFetcher.fetch(
        'http://${server.address.host}:${server.port}/sub',
      );

      expect(result.headerInfo.title, 'Мяу');
      expect(result.headerInfo.upload, 1);
      expect(result.headerInfo.download, 2);
      expect(result.headerInfo.total, 3);
      expect(result.headerInfo.expire, 4);
    });

    test('rejects oversized responses before parsing', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);

      server.listen((request) async {
        final chunk = List<int>.filled(64 * 1024, 65);
        var remaining = 16 * 1024 * 1024 + 1;
        try {
          while (remaining > 0) {
            final take = remaining < chunk.length ? remaining : chunk.length;
            request.response.add(chunk.take(take).toList(growable: false));
            await request.response.flush();
            remaining -= take;
          }
        } catch (_) {
          // The client is expected to stop reading as soon as the cap is hit.
        } finally {
          await request.response.close();
        }
      });

      await expectLater(
        SubscriptionFetcher.fetch(
          'http://${server.address.host}:${server.port}/sub',
        ),
        throwsA(
          isA<SubscriptionContentException>().having(
            (error) => error.kind,
            'kind',
            SubscriptionContentFailureKind.responseTooLarge,
          ),
        ),
      );
    });

    test('preserves the HTTP status returned by the provider', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);

      server.listen((request) async {
        request.response.statusCode = HttpStatus.badGateway;
        await request.response.close();
      });

      await expectLater(
        SubscriptionFetcher.fetch(
          'http://${server.address.host}:${server.port}/sub',
        ),
        throwsA(
          isA<SubscriptionHttpStatusException>().having(
            (error) => error.statusCode,
            'statusCode',
            HttpStatus.badGateway,
          ),
        ),
      );
    });

    test('rejects an empty successful response', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);

      server.listen((request) async {
        request.response.statusCode = HttpStatus.ok;
        await request.response.close();
      });

      await expectLater(
        SubscriptionFetcher.fetch(
          'http://${server.address.host}:${server.port}/sub',
        ),
        throwsA(
          isA<SubscriptionContentException>().having(
            (error) => error.kind,
            'kind',
            SubscriptionContentFailureKind.emptyResponse,
          ),
        ),
      );
    });

    test(
      'rejects a provider device-limit response before importing it',
      () async {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(server.close);

        server.listen((request) async {
          request.response.headers.set('x-hwid-max-devices-reached', 'true');
          request.response.write(
            'vless://uuid@server.com:443?type=tcp&security=tls#Fallback',
          );
          await request.response.close();
        });

        await expectLater(
          SubscriptionFetcher.fetch(
            'http://${server.address.host}:${server.port}/sub',
          ),
          throwsA(
            isA<SubscriptionContentException>().having(
              (error) => error.kind,
              'kind',
              SubscriptionContentFailureKind.deviceLimitReached,
            ),
          ),
        );
      },
    );

    test('rejects an HWID-required response before importing it', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);

      server.listen((request) async {
        request.response.statusCode = HttpStatus.notFound;
        request.response.headers.set('x-hwid-not-supported', 'true');
        request.response.write(
          'vless://uuid@server.com:443?type=tcp&security=tls#Fallback',
        );
        await request.response.close();
      });

      await expectLater(
        SubscriptionFetcher.fetch(
          'http://${server.address.host}:${server.port}/sub',
        ),
        throwsA(
          isA<SubscriptionContentException>().having(
            (error) => error.kind,
            'kind',
            SubscriptionContentFailureKind.hwidRequired,
          ),
        ),
      );
    });

    test('does not import a single device-limit marker as a proxy', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);

      server.listen((request) async {
        request.response.write(
          'vless://uuid@server.com:443?type=tcp&security=tls#limit-of-devices-reached',
        );
        await request.response.close();
      });

      await expectLater(
        SubscriptionFetcher.fetch(
          'http://${server.address.host}:${server.port}/sub',
        ),
        throwsA(
          isA<SubscriptionContentException>().having(
            (error) => error.kind,
            'kind',
            SubscriptionContentFailureKind.deviceLimitReached,
          ),
        ),
      );
    });

    test('rejects an HTML error page returned with HTTP 200', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);

      server.listen((request) async {
        request.response.statusCode = HttpStatus.ok;
        request.response.headers.contentType = ContentType.html;
        request.response.write(
          '<!doctype html><html><body>Provider error</body></html>',
        );
        await request.response.close();
      });

      await expectLater(
        SubscriptionFetcher.fetch(
          'http://${server.address.host}:${server.port}/sub',
        ),
        throwsA(
          isA<SubscriptionContentException>().having(
            (error) => error.kind,
            'kind',
            SubscriptionContentFailureKind.htmlResponse,
          ),
        ),
      );
    });

    test(
      'parses an HTML landing page containing proxy links or DATA object',
      () async {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(server.close);

        server.listen((request) async {
          request.response.statusCode = HttpStatus.ok;
          request.response.headers.contentType = ContentType.html;
          request.response.write('''
<!doctype html><html><body>
<script>
const DATA = {
  "profileTitle": "PinkVPN",
  "links": ["vless://00000000-0000-0000-0000-000000000001@fin.pinkmoon.pro:443?type=tcp&security=tls#Finland"]
};
</script>
</body></html>''');
          await request.response.close();
        });

        final result = await SubscriptionFetcher.fetch(
          'http://${server.address.host}:${server.port}/sub',
        );
        expect(result.parseResult.format, SubscriptionFormat.htmlPage);
        expect(result.parseResult.outbounds, hasLength(1));
        expect(
          result.parseResult.outbounds.first['server'],
          'fin.pinkmoon.pro',
        );
        expect(result.headerInfo.title, 'PinkVPN');
      },
    );

    test('parses unicode domains in subscription urls', () {
      final uri = SubscriptionFetcher.parseRequestUriForTest(
        'https://стасян.рф/sub.txt',
      );

      expect(uri.scheme, 'https');
      expect(uri.host, 'xn--80a0akbd4f.xn--p1ai');
      expect(uri.path, '/sub.txt');
    });

    test('extracts country from leading emoji in outbound name', () {
      final parsed = SubscriptionStore.extractCountryFromNameForTest(
        '🇩🇪   Germany Premium  ',
      );

      expect(parsed.countryCode, 'DE');
      expect(parsed.name, 'Germany Premium');
    });

    test('extracts european union flag from outbound name', () {
      final parsed = SubscriptionStore.extractCountryFromNameForTest(
        '🇪🇺 Europe Relay',
      );

      expect(parsed.countryCode, 'EU');
      expect(parsed.name, 'Europe Relay');
    });

    test('extracts country from leading english country/city name', () {
      final parsedCountry = SubscriptionStore.extractCountryFromNameForTest(
        'Germany Premium',
      );
      final parsedCity = SubscriptionStore.extractCountryFromNameForTest(
        'Amsterdam Fast 01',
      );

      expect(parsedCountry.countryCode, 'DE');
      expect(parsedCountry.name, 'Germany Premium');
      expect(parsedCity.countryCode, 'NL');
      expect(parsedCity.name, 'Amsterdam Fast 01');
    });

    test('extracts country from leading russian country/city name', () {
      final parsedCountry = SubscriptionStore.extractCountryFromNameForTest(
        'Финляндия Premium',
      );
      final parsedCity = SubscriptionStore.extractCountryFromNameForTest(
        'Москва 01',
      );

      expect(parsedCountry.countryCode, 'FI');
      expect(parsedCountry.name, 'Финляндия Premium');
      expect(parsedCity.countryCode, 'RU');
      expect(parsedCity.name, 'Москва 01');
    });

    test('extracts country from common location abbreviations', () {
      final parsedMsk = SubscriptionStore.extractCountryFromNameForTest(
        'msk Premium',
      );
      final parsedNyc = SubscriptionStore.extractCountryFromNameForTest(
        'nyc Edge 01',
      );
      final parsedFra = SubscriptionStore.extractCountryFromNameForTest(
        'fra ws 02',
      );
      final parsedHkg = SubscriptionStore.extractCountryFromNameForTest(
        'hkg relay',
      );

      expect(parsedMsk.countryCode, 'RU');
      expect(parsedNyc.countryCode, 'US');
      expect(parsedFra.countryCode, 'DE');
      expect(parsedHkg.countryCode, 'HK');
    });

    test('extracts country from flag with leading decorative emoji', () {
      final parsedRu = SubscriptionStore.extractCountryFromNameForTest(
        '⚡ 🇷🇺 Россия Москва',
      );
      final parsedFi = SubscriptionStore.extractCountryFromNameForTest(
        '✈️🇫🇮 Финляндия',
      );

      expect(parsedRu.countryCode, 'RU');
      expect(parsedRu.name, '⚡ Россия Москва');
      expect(parsedFi.countryCode, 'FI');
      expect(parsedFi.name, '✈️ Финляндия');
    });

    test('skips outbounds with invalid reality public key during import', () {
      final outbounds = SubscriptionStore.buildOutboundsForTest([
        {
          'type': 'vless',
          'server': 'example.com',
          'server_port': 443,
          'tls': {
            'enabled': true,
            'reality': {'enabled': true, 'public_key': 'broken'},
          },
          '_name': 'Broken Reality',
        },
      ]);

      expect(outbounds, isEmpty);
    });

    test('skips outbounds with unsupported reality flow during import', () {
      final outbounds = SubscriptionStore.buildOutboundsForTest([
        {
          'type': 'vless',
          'server': 'example.com',
          'server_port': 443,
          'uuid': '7c6a5b3e-4f1a-4d2b-8c9e-1a2b3c4d5e6f',
          'flow': 'xtls-rprx-direct',
          'tls': {
            'enabled': true,
            'reality': {
              'enabled': true,
              'public_key': 'thwa3P0vSbbPNr0n94LqAzpFJGwTX3bpIlTyrIis7S8',
            },
          },
          '_name': 'Broken Reality Flow',
        },
      ]);

      expect(outbounds, isEmpty);
    });

    test(
      'skips outbounds with invalid transport URL escapes during import',
      () {
        final outbounds = SubscriptionStore.buildOutboundsForTest([
          {
            'type': 'vless',
            'server': 'example.com',
            'server_port': 443,
            'uuid': '7c6a5b3e-4f1a-4d2b-8c9e-1a2b3c4d5e6f',
            'transport': {'type': 'ws', 'path': '/api/%zz'},
            '_name': 'Broken WS Path',
          },
        ]);

        expect(outbounds, isEmpty);
      },
    );

    test('skips unsupported shadowsocks methods during import', () {
      final outbounds = SubscriptionStore.buildOutboundsForTest([
        {
          'type': 'shadowsocks',
          'server': 'example.com',
          'server_port': 443,
          'method': 'chacha20-poly1305',
          'password': 'secret',
          '_name': 'Broken SS',
        },
      ]);

      expect(outbounds, isEmpty);
    });
  });
}
