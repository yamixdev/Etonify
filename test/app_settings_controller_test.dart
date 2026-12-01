import 'package:flutter_test/flutter_test.dart';
import 'package:meow_client/app/app_settings_controller.dart';
import 'package:meow_client/data/local/app_settings_store.dart';
import 'package:meow_client/data/routing/traffic_rule_preset.dart';
import 'package:meow_client/data/update/app_update_channel.dart';
import 'package:meow_client/features/settings/settings_dns_page.dart';
import 'package:meow_client/data/subscription/subscription_fetcher.dart';

void main() {
  test(
    'bottom navigation style applies saved state without runtime restart',
    () async {
      final store = MemoryAppSettingsStore();
      final controller = AppSettingsController();
      controller.applyState(
        (await store.loadState()).copyWith(
          bottomNavigationStyle: BottomNavigationStyle.docked,
        ),
      );
      expect(controller.bottomNavigationStyle, BottomNavigationStyle.docked);
      final change = controller.setBottomNavigationStyle(
        BottomNavigationStyle.floating,
      );
      expect(change.changed, isTrue);
      expect(change.restartRuntime, isFalse);
      expect(
        controller
            .toState(
              onboardingCompleted: false,
              acceptedLegalVersion: '',
              acceptedLegalAtMillis: null,
              activeProfileId: '',
              selectedProxyTag: '',
            )
            .bottomNavigationStyle,
        BottomNavigationStyle.floating,
      );
      expect(
        controller
            .setBottomNavigationStyle(BottomNavigationStyle.floating)
            .changed,
        isFalse,
      );
    },
  );
  test(
    'split routing applies mode and both lists as one validated restart',
    () {
      final controller = AppSettingsController();
      final change = controller.setSplitRoutingSettings(
        mode: SplitRoutingMode.proxySelected,
        included: ['com.google.android.youtube'],
        excluded: ['org.telegram.messenger'],
      );
      expect(change.forceFullServiceRestart, isTrue);
      expect(controller.splitRoutingPackages, ['com.google.android.youtube']);
      expect(controller.splitRoutingExcludedPackages, [
        'org.telegram.messenger',
      ]);
      expect(
        () => controller.setSplitRoutingSettings(
          mode: SplitRoutingMode.proxySelected,
          included: [],
          excluded: [],
        ),
        throwsStateError,
      );
      expect(controller.splitRoutingPackages, ['com.google.android.youtube']);
      final noChange = controller.setSplitRoutingSettings(
        mode: SplitRoutingMode.proxySelected,
        included: ['com.google.android.youtube'],
        excluded: ['org.telegram.messenger'],
      );
      expect(noChange.changed, isFalse);
    },
  );
  test('split routing modes retain independent application selections', () {
    final controller = AppSettingsController();
    controller.setSplitRoutingMode(SplitRoutingMode.proxySelected);
    controller.setSplitRoutingPackages(['com.google.android.youtube']);
    controller.setSplitRoutingMode(SplitRoutingMode.bypassSelected);
    expect(controller.splitRoutingPackages, isEmpty);
    controller.setSplitRoutingPackages(['org.telegram.messenger']);
    controller.setSplitRoutingMode(SplitRoutingMode.proxySelected);
    expect(controller.splitRoutingPackages, ['com.google.android.youtube']);
    controller.setSplitRoutingMode(SplitRoutingMode.disabled);
    expect(controller.splitRoutingPackages, isEmpty);
    controller.setSplitRoutingMode(SplitRoutingMode.bypassSelected);
    expect(controller.splitRoutingPackages, ['org.telegram.messenger']);
  });
  test('auto-connect is opt-in and changing it does not restart VPN', () {
    final controller = AppSettingsController();
    expect(controller.autoConnectOnLaunch, isFalse);

    final change = controller.setAutoConnectOnLaunch(true);
    expect(change.changed, isTrue);
    expect(change.configReason, isNull);
    expect(controller.autoConnectOnLaunch, isTrue);
    expect(controller.setAutoConnectOnLaunch(true).changed, isFalse);
  });
  test('HWID switch updates request policy without restarting the core', () {
    addTearDown(() => SubscriptionFetcher.configureHwidSharing(false));
    final controller = AppSettingsController();
    expect(controller.sendHwidToProviders, isTrue);
    expect(controller.setSendHwidToProviders(true).changed, isFalse);

    final changeFalse = controller.setSendHwidToProviders(false);
    expect(changeFalse.changed, isTrue);
    expect(changeFalse.configReason, isNull);
    expect(SubscriptionFetcher.shouldSendHwid(null), isFalse);

    final changeTrue = controller.setSendHwidToProviders(true);
    expect(changeTrue.changed, isTrue);
    expect(changeTrue.configReason, isNull);
    expect(SubscriptionFetcher.shouldSendHwid(null), isTrue);

    expect(controller.hwidDefaultNoticeShown, isFalse);
    final ackChange = controller.acknowledgeHwidDefaultNotice();
    expect(ackChange.changed, isTrue);
    expect(ackChange.configReason, isNull);
    expect(controller.hwidDefaultNoticeShown, isTrue);
    expect(controller.acknowledgeHwidDefaultNotice().changed, isFalse);
  });
  test('URLTest fallbacks use the stable runtime defaults', () {
    final controller = AppSettingsController();

    final intervalChange = controller.setUrlTestIntervalSeconds(0);
    final concurrencyChange = controller.setUrlTestConcurrency(0);
    final unavailableChange = controller
        .setUrlTestUnavailableCheckIntervalSeconds(0);

    expect(intervalChange.changed, isFalse);
    expect(concurrencyChange.changed, isFalse);
    expect(unavailableChange.changed, isFalse);
    expect(
      controller.urlTestIntervalSeconds,
      appSettingsStandardUrlTestIntervalSeconds,
    );
    expect(
      controller.urlTestConcurrency,
      appSettingsStandardUrlTestConcurrency,
    );
    expect(
      controller.urlTestUnavailableCheckIntervalSeconds,
      appSettingsStandardUrlTestUnavailableCheckIntervalSeconds,
    );
  });

  test('URLTest timeout reset uses five seconds and keeps custom choices', () {
    final controller = AppSettingsController();
    expect(controller.urlTestTimeoutSeconds, 5);
    expect(controller.urlTestUrl, 'http://cp.cloudflare.com/');
    expect(controller.setUrlTestTimeoutSeconds(15).changed, isTrue);
    expect(controller.urlTestTimeoutSeconds, 15);
    expect(controller.setUrlTestTimeoutSeconds(0).changed, isTrue);
    expect(controller.urlTestTimeoutSeconds, 5);
  });

  test('notification status can be changed without a config rebuild', () {
    final controller = AppSettingsController();

    final change = controller.setStatusNotificationEnabled(false);

    expect(change.changed, isTrue);
    expect(change.configReason, isNull);
    expect(controller.statusNotificationEnabled, isFalse);
  });

  test('update channel changes without restarting the VPN runtime', () {
    final controller = AppSettingsController();

    final change = controller.setUpdateChannel(AppUpdateChannel.beta);

    expect(change.changed, isTrue);
    expect(change.restartRuntime, isFalse);
    expect(change.configReason, isNull);
    expect(controller.updateChannel, AppUpdateChannel.beta);
  });

  test('notification traffic display can change without a config rebuild', () {
    final controller = AppSettingsController();

    final change = controller.setNotificationTrafficDisplayMode(
      NotificationTrafficDisplayMode.both,
    );

    expect(change.changed, isTrue);
    expect(change.configReason, isNull);
    expect(
      controller.notificationTrafficDisplayMode,
      NotificationTrafficDisplayMode.both,
    );
  });

  test(
    'notification traffic refresh is bounded and needs no config rebuild',
    () {
      final controller = AppSettingsController();

      final change = controller.setNotificationTrafficRefreshSeconds(99);

      expect(change.changed, isTrue);
      expect(change.configReason, isNull);
      expect(controller.notificationTrafficRefreshSeconds, 10);
      expect(
        controller.setNotificationTrafficRefreshSeconds(-1).changed,
        isTrue,
      );
      expect(controller.notificationTrafficRefreshSeconds, 1);
    },
  );

  test('DNS preset updates resolver together with preset', () {
    final controller = AppSettingsController();

    final change = controller.setDnsDirectPreset('cloudflare_doh');

    expect(change.changed, isTrue);
    expect(change.configReason, 'dns direct preset changed');
    expect(controller.dnsDirectPreset, 'cloudflare_doh');
    expect(
      controller.dnsDirectResolver,
      'https://dns.cloudflare.com/dns-query',
    );
  });

  test(
    'switching DNS presets to custom keeps effective DNS without restart',
    () {
      final controller = AppSettingsController();

      final directChange = controller.setDnsDirectPreset('custom');
      final proxyChange = controller.setDnsProxyPreset('custom');

      expect(directChange.changed, isTrue);
      expect(directChange.configReason, isNull);
      expect(proxyChange.changed, isTrue);
      expect(proxyChange.configReason, isNull);
      expect(controller.dnsDirectResolver, 'udp://1.1.1.1');
      expect(
        controller.dnsProxyResolver,
        'https://dns.cloudflare.com/dns-query',
      );
    },
  );

  test('plain DNS address defaults to UDP', () {
    final controller = AppSettingsController();

    final directChange = controller.setDnsDirectResolver(' 1.1.1.1 ');
    final proxyChange = controller.setDnsProxyResolver('dns.google:5353');

    expect(directChange.changed, isFalse);
    expect(controller.dnsDirectResolver, 'udp://1.1.1.1');
    expect(proxyChange.changed, isTrue);
    expect(controller.dnsProxyResolver, 'udp://dns.google:5353');
    expect(
      AppSettingsController.normalizedRussiaDnsDirectResolver('77.88.8.1'),
      'udp://77.88.8.1',
    );
    expect(normalizeDnsResolverInput('8.8.8.8:5353'), 'udp://8.8.8.8:5353');
    expect(
      normalizeDnsResolverInput('2606:4700:4700::1111'),
      'udp://[2606:4700:4700::1111]',
    );
    expect(
      normalizeDnsResolverInput('[2606:4700:4700::1111]:5353'),
      'udp://[2606:4700:4700::1111]:5353',
    );
    expect(normalizeDnsResolverInput('tcp://8.8.8.8'), 'tcp://8.8.8.8');
  });

  test('DNS settings keep implicit UDP out of the editable field', () {
    expect(dnsResolverFieldText('udp://1.1.1.1'), '1.1.1.1');
    expect(dnsResolverFieldText('tcp://1.1.1.1'), 'tcp://1.1.1.1');
    expect(dnsResolverProtocolLabel('1.1.1.1'), 'UDP');
    expect(dnsResolverProtocolLabel('tcp://1.1.1.1'), 'TCP');
    expect(dnsResolverProtocolLabel('tls://1.1.1.1'), 'TLS');
    expect(dnsResolverProtocolLabel('https://dns.example/dns-query'), 'HTTPS');
  });

  test('split routing changes require a full VPN service restart', () {
    final controller = AppSettingsController();

    final modeChange = controller.setSplitRoutingMode(
      SplitRoutingMode.bypassSelected,
    );
    final packagesChange = controller.setSplitRoutingPackages(const [
      'com.example.app',
    ]);

    expect(modeChange.changed, isTrue);
    expect(modeChange.forceFullServiceRestart, isTrue);
    expect(packagesChange.changed, isTrue);
    expect(packagesChange.forceFullServiceRestart, isTrue);
  });

  test('dataplane routing changes require a full VPN service restart', () {
    final controller = AppSettingsController();

    final blockLeaks = controller.setBlockLeaks(!controller.blockLeaks);
    final bypassLan = controller.setBypassLocalNetwork(
      !controller.bypassLocalNetwork,
    );

    expect(blockLeaks.forceFullServiceRestart, isTrue);
    expect(bypassLan.forceFullServiceRestart, isTrue);
  });

  test('adblock changes reload the core and refresh the offline config', () {
    final controller = AppSettingsController();
    for (final enabled in [true, false]) {
      final change = controller.setAdBlockEnabled(enabled);
      expect(change.runtimeImpact, SettingsRuntimeImpact.safeCoreRestart);
      expect(change.refreshCachedConfig, isTrue);
    }
  });

  test('FakeIP is limited to full VPN TUN and restarts the service', () {
    final controller = AppSettingsController();

    final enabled = controller.setExperimentalFakeIpEnabled(true);
    expect(enabled.changed, isTrue);
    expect(enabled.forceFullServiceRestart, isTrue);
    expect(controller.experimentalFakeIpEnabled, isTrue);

    controller.setSplitRoutingMode(SplitRoutingMode.proxySelected);
    expect(controller.experimentalFakeIpEnabled, isFalse);
    expect(controller.setExperimentalFakeIpEnabled(true).changed, isFalse);

    controller.setSplitRoutingMode(SplitRoutingMode.disabled);
    controller.setExperimentalFakeIpEnabled(true);
    controller.setVpnInboundEnabled(false);
    expect(controller.experimentalFakeIpEnabled, isFalse);
  });

  test('toState keeps external runtime selection fields supplied by app', () {
    final controller = AppSettingsController()
      ..setLocale('ru')
      ..setTlsFragmentationMode(TlsFragmentationMode.record);

    final state = controller.toState(
      onboardingCompleted: true,
      acceptedLegalVersion: '0.2.0',
      acceptedLegalAtMillis: 42,
      activeProfileId: 'sub-1',
      selectedProxyTag: 'vless-1',
    );

    expect(state.onboardingCompleted, isTrue);
    expect(state.acceptedLegalVersion, '0.2.0');
    expect(state.acceptedLegalAtMillis, 42);
    expect(state.activeProfileId, 'sub-1');
    expect(state.selectedProxyTag, 'vless-1');
    expect(state.localeCode, 'ru');
    expect(state.tlsFragmentationMode, TlsFragmentationMode.record);
    expect(state.experimentalFakeIpEnabled, isFalse);
  });

  test('TLS security overrides have separate runtime effects', () {
    final controller = AppSettingsController();

    final proxy = controller.setAllowUntrustedProxyCertificates(true);
    final subscription = controller.setAllowUntrustedSubscriptionCertificates(
      true,
    );

    expect(proxy.changed, isTrue);
    expect(proxy.configReason, isNotNull);
    expect(proxy.restartRuntime, isTrue);
    expect(subscription.changed, isTrue);
    expect(subscription.configReason, isNull);
    expect(controller.allowUntrustedProxyCertificates, isTrue);
    expect(controller.allowUntrustedSubscriptionCertificates, isTrue);
  });

  test('connection mode never leaves the runtime without an inbound', () {
    final controller = AppSettingsController();

    final proxyChange = controller.setInboundConnectionMode(
      InboundConnectionMode.proxy,
    );
    expect(proxyChange.forceFullServiceRestart, isTrue);
    expect(controller.vpnInboundEnabled, isFalse);
    expect(controller.proxyInboundEnabled, isTrue);

    controller.setProxyInboundEnabled(false);
    expect(controller.vpnInboundEnabled, isTrue);
    expect(controller.proxyInboundEnabled, isFalse);
  });

  test('enabling any local proxy creates a strong per-install password', () {
    final controller = AppSettingsController();

    controller.setProxyInboundEnabled(true);

    expect(controller.proxyMixedListen, '127.0.0.1');
    expect(controller.proxyUsername, defaultProxyUsername);
    expect(isValidProxyPassword(controller.proxyPassword), isTrue);
    expect(controller.proxyPassword.length, proxyPasswordLength);

    final usernameChange = controller.setProxyUsername('sergey');
    expect(usernameChange.changed, isTrue);
    expect(usernameChange.restartRuntime, isTrue);
    expect(controller.proxyUsername, 'sergey');
    expect(controller.setProxyUsername('bad username').changed, isFalse);
  });

  test('proxy sorting changes persist without restarting runtime', () {
    final controller = AppSettingsController();

    final change = controller.setProxySort('working');

    expect(change.changed, isTrue);
    expect(change.restartRuntime, isFalse);
    expect(controller.proxySort, 'latency');
    expect(controller.proxyHideUnavailable, isTrue);
    controller.setProxySort('name');
    expect(controller.proxyHideUnavailable, isTrue);
    final filter = controller.setProxyHideUnavailable(false);
    expect(filter.changed, isTrue);
    expect(filter.restartRuntime, isFalse);
    expect(controller.proxySort, 'name');
    expect(controller.proxyHideUnavailable, isFalse);
  });

  test('secure DNS policy upgrades and keeps every resolver encrypted', () {
    final controller = AppSettingsController();

    final change = controller.setDnsSecureOnly(true);

    expect(change.changed, isTrue);
    expect(change.restartRuntime, isTrue);
    expect(controller.dnsDirectPreset, 'cloudflare_dot');
    expect(controller.dnsDirectResolver, defaultSecureDnsDirectResolver);
    expect(controller.dnsProxyPreset, 'cloudflare_doh');
    expect(controller.dnsProxyResolver, defaultSecureDnsProxyResolver);
    expect(controller.russiaDnsDirectResolver, defaultSecureDnsDirectResolver);

    controller.setDnsDirectResolver('udp://8.8.8.8');
    controller.setDnsProxyResolver('device://network');
    expect(controller.dnsDirectResolver, defaultSecureDnsDirectResolver);
    expect(controller.dnsProxyResolver, defaultSecureDnsProxyResolver);
  });

  test('direct DNS proxy detour is an independent runtime setting', () {
    final controller = AppSettingsController();

    final change = controller.setDnsDirectThroughProxy(true);

    expect(change.changed, isTrue);
    expect(change.restartRuntime, isTrue);
    expect(controller.dnsDirectThroughProxy, isTrue);
    expect(controller.dnsSecureOnly, isFalse);
  });

  test('traffic rules keep one active preset and reload the core', () {
    final controller = AppSettingsController();

    final aiChange = controller.setTrafficRulePreset(
      TrafficRulePreset.aiViaVpn,
    );
    expect(aiChange.changed, isTrue);
    expect(aiChange.runtimeImpact, SettingsRuntimeImpact.safeCoreRestart);
    expect(controller.trafficRulePreset, TrafficRulePreset.aiViaVpn);
    expect(controller.useRussiaRouteData, isFalse);

    final russianChange = controller.setRussiaRouteDataEnabled(true);
    expect(russianChange.changed, isTrue);
    expect(
      controller.trafficRulePreset,
      TrafficRulePreset.russianServicesDirect,
    );
    expect(controller.useRussiaRouteData, isTrue);
  });

  test('autoCheckServers toggle changes state without restarting VPN', () {
    final controller = AppSettingsController();
    expect(controller.autoCheckServers, isFalse);
    expect(controller.autoCheckNoticeAcknowledged, isFalse);

    final change = controller.setAutoCheckServers(true);
    expect(change.changed, isTrue);
    expect(change.restartRuntime, isFalse);
    expect(change.forceFullServiceRestart, isFalse);
    expect(controller.autoCheckServers, isTrue);

    final noop = controller.setAutoCheckServers(true);
    expect(noop.changed, isFalse);

    final noticeChange = controller.acknowledgeAutoCheckNotice();
    expect(noticeChange.changed, isTrue);
    expect(noticeChange.restartRuntime, isFalse);
    expect(controller.autoCheckNoticeAcknowledged, isTrue);
  });

  test('accent color keeps the sentinel and exactly six hex digits', () {
    expect(
      AppSettingsController.normalizeAccentColorHex('default'),
      equals('default'),
    );
    expect(
      AppSettingsController.normalizeAccentColorHex('2D5BFF'),
      equals('2D5BFF'),
    );
    expect(
      AppSettingsController.normalizeAccentColorHex('2d5bff'),
      equals('2d5bff'),
    );
    expect(
      AppSettingsController.normalizeAccentColorHex('dynamic-2'),
      equals('default'),
    );
    expect(
      AppSettingsController.normalizeAccentColorHex('dynamic-3'),
      equals('default'),
    );
  });

  test('a malformed accent hex falls back instead of truncating', () {
    // Eight digits used to survive normalization and reach the theme, where
    // `0xFF000000 | int.tryParse(value, radix: 16)` folded the surplus byte
    // into a color nobody picked.
    expect(
      AppSettingsController.normalizeAccentColorHex('2D5BFF00'),
      equals('default'),
    );
    expect(
      AppSettingsController.normalizeAccentColorHex('#2D5BFF'),
      equals('default'),
    );
    expect(
      AppSettingsController.normalizeAccentColorHex('2D5BF'),
      equals('default'),
    );
    expect(
      AppSettingsController.normalizeAccentColorHex('ZZZZZZ'),
      equals('default'),
    );
    expect(
      AppSettingsController.normalizeAccentColorHex(''),
      equals('default'),
    );
    expect(
      AppSettingsController.normalizeAccentColorHex(' 2D5BFF'),
      equals('default'),
    );
  });

  test('setAccentColor refuses to store a malformed value', () {
    final controller = AppSettingsController();
    expect(controller.setAccentColor('E91E63').changed, isTrue);
    expect(controller.accentColorHex, equals('E91E63'));

    expect(controller.setAccentColor('2D5BFF00').changed, isTrue);
    expect(controller.accentColorHex, equals('default'));
    expect(controller.setAccentColor('nonsense').changed, isFalse);
  });
}
