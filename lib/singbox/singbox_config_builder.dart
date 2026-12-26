import 'dart:io';
import 'dart:math';

import 'package:meow_client/core/lowest_proxy_groups.dart'
    show isLowestProxyTag, lowestProxyTag;
import 'package:meow_client/core/proxy_selection_catalog.dart';
import 'package:meow_client/data/local/app_settings_store.dart';
import 'package:meow_client/data/routing/traffic_rule_override.dart';
import 'package:meow_client/data/routing/traffic_rule_preset.dart';
import 'package:meow_client/data/subscription/outbound_support.dart';
import 'package:meow_client/data/subscription/outbound_schema.dart';
import 'package:meow_client/data/subscription/parsers/xray_finalmask.dart';
import 'package:meow_client/models/subscription.dart';
import 'package:meow_client/models/xray_provider_profile.dart';
import 'package:meow_client/models/core_settings.dart';
import 'package:meow_client/singbox/core_settings_config.dart';
import 'package:meow_client/singbox/libbox_capabilities.dart';
import 'package:meow_client/platform/windows/desktop_preferences.dart';
import 'package:meow_client/platform/windows/windows_config_policy.dart';

class SingboxConfigBuilder {
  /// Apply at the runtime boundary, after cached/background Android-compatible
  /// composition, using current Windows modes rather than cached preferences.
  static Map<String, Object?> adaptForWindows(
    Map<String, Object?> config,
    DesktopModePreferences modes,
  ) => WindowsConfigPolicy.apply(config, modes);

  // Etonify downloads rule data and OTA files with Dart's HttpClient. In
  // include-package split routing, the app itself would otherwise bypass the
  // selected VPN. This is an internal TUN entry only and is never shown as a
  // user-selected application. Core outbound sockets are VpnService.protect()-ed
  // by MeowVpnPlatformInterface, so they do not loop back into this TUN.
  static const _applicationPackageName = 'com.etonify.meow_client';
  static const List<String> _russiaDirectDomainSuffixes = [
    'ru',
    'su',
    'рф',
    'xn--p1ai',
  ];
  static const int _urltestInterruptDelayThresholdMs = 300;
  static final RegExp _ipv4LiteralPattern = RegExp(
    r'^\d{1,3}(?:\.\d{1,3}){3}$',
  );
  static final RegExp _ipv6LiteralPattern = RegExp(r'^[\da-fA-F:]+$');

  const SingboxConfigBuilder({
    required this.activeSubscription,
    this.coreSettings = const CoreSettings(),
    required this.selectedProxyTag,
    this.excludedOutboundTags = const <String>{},
    required this.vpnInboundEnabled,
    required this.vpnMtu,
    required this.vpnStrictRoute,
    this.vpnEnableIpv6 = false,
    required this.vpnTunImplementation,
    required this.proxyInboundEnabled,
    required this.proxyMixedListen,
    required this.proxyMixedPort,
    this.proxyUsername = defaultProxyUsername,
    this.proxyPassword = '',
    required this.dnsDirectResolver,
    required this.dnsProxyResolver,
    this.dnsSecureOnly = false,
    this.dnsDirectThroughProxy = false,
    required this.urlTestUrl,
    required this.urlTestIntervalSeconds,
    required this.urlTestTimeoutSeconds,
    required this.urlTestConcurrency,
    required this.urlTestUnavailableCheckIntervalSeconds,
    required this.blockLeaks,
    required this.adBlockEnabled,
    this.adBlockBlockRuleSetPath,
    this.adBlockAllowRuleSetPath,
    required this.useRussiaRouteData,
    this.russiaGeositeRuBlockedPath,
    this.russiaGeositeRuAvailableOnlyInsidePath,
    this.russiaGeositeCategoryRuPath,
    this.russiaGeoipRuBlockedPath,
    this.russiaGeoipRuWhitelistPath,
    this.russiaGeoipRuPath,
    this.russiaCuratedDirectServicesPath,
    this.russiaAiServicesPath,
    this.russiaSocialServicesPath,
    this.trafficRulePreset = TrafficRulePreset.none,
    this.trafficRuleOverrides = const <TrafficRuleOverride>[],
    required this.bypassLocalNetwork,
    required this.splitRoutingMode,
    required this.splitRoutingPackages,
    required this.logLevel,
    required this.tcpFastOpenEnabled,
    required this.tcpMultiPathEnabled,
    required this.tlsFragmentationMode,
    this.allowUntrustedProxyCertificates = false,
    required this.interruptExistingConnections,
    required this.urlTestStrictTolerance,
    this.experimentalFakeIpEnabled = false,
    required this.markAllServersRussia,
    this.capabilities = LibboxCapabilities.bundledLegacy,
  });

  final Subscription? activeSubscription;
  final CoreSettings coreSettings;
  final String selectedProxyTag;
  final Set<String> excludedOutboundTags;
  final bool vpnInboundEnabled;
  final int vpnMtu;
  final bool vpnStrictRoute;
  final bool vpnEnableIpv6;
  final TunImplementationPreference vpnTunImplementation;
  final bool proxyInboundEnabled;
  final String proxyMixedListen;
  final int proxyMixedPort;
  final String proxyUsername;
  final String proxyPassword;
  final String dnsDirectResolver;
  final String dnsProxyResolver;
  final bool dnsSecureOnly;
  final bool dnsDirectThroughProxy;
  final String urlTestUrl;
  final int urlTestIntervalSeconds;
  final int urlTestTimeoutSeconds;
  final int urlTestConcurrency;
  final int urlTestUnavailableCheckIntervalSeconds;
  final bool blockLeaks;
  final bool adBlockEnabled;
  final String? adBlockBlockRuleSetPath;
  final String? adBlockAllowRuleSetPath;
  final bool useRussiaRouteData;
  final String? russiaGeositeRuBlockedPath;
  final String? russiaGeositeRuAvailableOnlyInsidePath;
  final String? russiaGeositeCategoryRuPath;
  final String? russiaGeoipRuBlockedPath;
  final String? russiaGeoipRuWhitelistPath;
  final String? russiaGeoipRuPath;
  final String? russiaCuratedDirectServicesPath;
  final String? russiaAiServicesPath;
  final String? russiaSocialServicesPath;
  final TrafficRulePreset trafficRulePreset;
  final List<TrafficRuleOverride> trafficRuleOverrides;
  final bool bypassLocalNetwork;
  final SplitRoutingMode splitRoutingMode;
  final List<String> splitRoutingPackages;
  final String logLevel;
  final bool tcpFastOpenEnabled;
  final bool tcpMultiPathEnabled;
  final TlsFragmentationMode tlsFragmentationMode;
  final bool allowUntrustedProxyCertificates;
  final bool interruptExistingConnections;
  final bool urlTestStrictTolerance;
  final bool experimentalFakeIpEnabled;
  final bool markAllServersRussia;
  final LibboxCapabilities capabilities;

  Map<String, dynamic> build() {
    return buildPlan().config;
  }

  SingboxBuildPlan buildPlan() {
    if (proxyInboundEnabled &&
        (!isValidProxyUsername(proxyUsername) ||
            !isValidProxyPassword(proxyPassword))) {
      throw StateError('Local proxy requires valid access credentials');
    }
    final visible = filterProxyDependencies(
      _visibleOutbounds(),
      activeSubscription?.groups ?? const [],
    );
    final outbounds = visible.outbounds;
    final outboundTags = outbounds
        .map((outbound) => outbound.tag)
        .toList(growable: false);
    final visibleGroups = visible.groups;
    final visibleOutboundTags = outboundTags.toSet();
    final serviceOutbounds = providerDirectOutbounds(visibleGroups);
    final availableGroupTargets = {
      ...visibleOutboundTags,
      ...serviceOutbounds.keys,
      ...visibleGroups.map((group) => group.tag),
    };
    final unsupportedCostBalancers = _unsupportedCostBalancers(
      visibleGroups,
      capabilities,
    );
    final xraySourceTags = <String, String>{
      for (final outbound in outbounds)
        if (outbound.config[xraySourceOutboundTagKey]
            case final String sourceTag)
          outbound.tag: sourceTag,
    };
    final groupOutbounds = {
      for (final group in visibleGroups)
        group.tag: _buildProxyGroupOutbound(
          group,
          visibleOutboundTags,
          availableGroupTargets,
          unsupportedCostBalancers,
          xraySourceTags,
        ),
    };
    final blockedTags = _userExclusionTags();
    final usableProxyTags = visibleOutboundTags.difference(blockedTags);
    final configuredGroups =
        activeSubscription?.groups ?? const <SubscriptionGroup>[];
    final providerProfiles = configuredGroups.where(
      (group) => group.config[xrayProfileKey] == true,
    );
    final reachable = providerProfiles.isEmpty
        ? const <String>{}
        : _proxyReachableTags(usableProxyTags, groupOutbounds);
    final unavailableProfiles = {
      for (final group in providerProfiles)
        if (!reachable.contains(group.tag)) group.tag,
    };
    final selectionCatalog = ProxySelectionCatalog(outbounds, visibleGroups);
    final automaticCandidates = selectionCatalog.automaticCandidates
        .where(
          (tag) =>
              !unavailableProfiles.contains(tag) && !blockedTags.contains(tag),
        )
        .toList(growable: false);
    final selectableOutboundTags = selectionCatalog.standaloneOutbounds
        .map((outbound) => outbound.tag)
        .toList(growable: false);
    final requestedTrafficRulePreset =
        trafficRulePreset == TrafficRulePreset.none && useRussiaRouteData
        ? TrafficRulePreset.russianServicesDirect
        : trafficRulePreset;
    final russiaRuleSets = <String, String?>{
      if (requestedTrafficRulePreset ==
          TrafficRulePreset.russianServicesDirect) ...{
        'ru-geosite-ru-blocked': russiaGeositeRuBlockedPath,
        'ru-geoip-ru-blocked': russiaGeoipRuBlockedPath,
        'ru-geosite-ru-available-only-inside':
            russiaGeositeRuAvailableOnlyInsidePath,
        'ru-geosite-category-ru': russiaGeositeCategoryRuPath,
        'ru-direct-services': russiaCuratedDirectServicesPath,
        'ru-geoip-ru-whitelist': russiaGeoipRuWhitelistPath,
        'ru-geoip-ru': russiaGeoipRuPath,
      },
    }..removeWhere((_, path) => !_validRuleSetPath(path));
    // Both exclusion lists are needed before sending Russian traffic direct.
    final russiaRouteDataActive =
        russiaRuleSets.containsKey('ru-geosite-ru-blocked') &&
        russiaRuleSets.containsKey('ru-geoip-ru-blocked');
    final russiaCuratedDirectServicesActive =
        russiaRouteDataActive &&
        russiaRuleSets.containsKey('ru-direct-services');
    final russiaInsideActive =
        russiaRouteDataActive &&
        russiaRuleSets.containsKey('ru-geosite-ru-available-only-inside');
    final russiaDomainsActive =
        russiaRouteDataActive &&
        russiaRuleSets.containsKey('ru-geosite-category-ru');
    final russiaDirectIpSets = [
      if (russiaRouteDataActive)
        for (final tag in ['ru-geoip-ru-whitelist', 'ru-geoip-ru'])
          if (russiaRuleSets.containsKey(tag)) tag,
    ];
    final aiServicesActive =
        requestedTrafficRulePreset == TrafficRulePreset.aiViaVpn &&
        _validRuleSetPath(russiaAiServicesPath);
    final socialServicesActive =
        requestedTrafficRulePreset == TrafficRulePreset.socialViaVpn &&
        _validRuleSetPath(russiaSocialServicesPath);
    final activeTrafficRulePreset = switch (requestedTrafficRulePreset) {
      TrafficRulePreset.russianServicesDirect when russiaRouteDataActive =>
        TrafficRulePreset.russianServicesDirect,
      TrafficRulePreset.aiViaVpn when aiServicesActive =>
        TrafficRulePreset.aiViaVpn,
      TrafficRulePreset.socialViaVpn when socialServicesActive =>
        TrafficRulePreset.socialViaVpn,
      _ => TrafficRulePreset.none,
    };
    final trafficRuleUsesDirectDefault =
        trafficRulePresetDefinitionFor(activeTrafficRulePreset)?.defaultRoute ==
        TrafficRuleDefaultRoute.direct;
    final groupTags = selectionCatalog.groups
        .map((group) => group.tag)
        .where((tag) => !unavailableProfiles.contains(tag))
        .toList(growable: false);
    final manualTags = selectionCatalog.manualSelectionTags.difference(
      unavailableProfiles,
    );
    final chainOutbounds = _visibleProxyChainOutbounds(
      visibleOutbounds: outbounds,
      selectionCatalog: selectionCatalog,
      selectableBaseTags: <String>{
        ...groupTags,
        ...selectableOutboundTags,
        ...manualTags,
      },
    );
    final chainTags = chainOutbounds
        .map((outbound) => outbound['tag']?.toString() ?? '')
        .where((tag) => tag.isNotEmpty)
        .toList(growable: false);
    final selectableTags = <String>{
      ...groupTags,
      ...chainTags,
      ...selectableOutboundTags,
      ...manualTags,
      if (automaticCandidates.length > 1) lowestProxyTag,
    }.toList(growable: false);
    final hasProxies = outboundTags.isNotEmpty;
    final normalizedSplitRoutingPackages = _normalizedSplitRoutingPackages();
    final tunSplitActive =
        vpnInboundEnabled &&
        splitRoutingMode != SplitRoutingMode.disabled &&
        normalizedSplitRoutingPackages.isNotEmpty;
    // Android installs the VPN DNS address system-wide. FakeIP is therefore
    // intentionally limited to the full-TUN mode: excluded split-tunnel apps
    // must never receive an address that only the Etonify core can resolve.
    final fakeIpActive =
        experimentalFakeIpEnabled &&
        vpnInboundEnabled &&
        splitRoutingMode == SplitRoutingMode.disabled;
    final fakeIpQueryTypes = ['A', if (vpnEnableIpv6) 'AAAA'];
    final fakeIpNeedsGeoIp =
        fakeIpActive && hasProxies && russiaDirectIpSets.isNotEmpty;
    final tunIncludePackages =
        splitRoutingMode == SplitRoutingMode.proxySelected && vpnInboundEnabled
        ? <String>{
            ...normalizedSplitRoutingPackages,
            _applicationPackageName,
          }.toList(growable: false)
        : const <String>[];
    final tunExcludePackages =
        splitRoutingMode == SplitRoutingMode.bypassSelected && tunSplitActive
        ? normalizedSplitRoutingPackages
        : const <String>[];
    final adBlockActive =
        adBlockEnabled && _validRuleSetPath(adBlockBlockRuleSetPath);
    final adBlockAllowActive =
        adBlockActive && _validRuleSetPath(adBlockAllowRuleSetPath);
    final configuredSelection = blockedTags.contains(selectedProxyTag)
        ? activeSubscription?.concreteServerTags
                  .where(usableProxyTags.contains)
                  .firstOrNull ??
              ''
        : selectedProxyTag;
    final aliases = proxySelectionAliases(configuredGroups);
    final explicitProfileUnavailable =
        unavailableProfiles.contains(configuredSelection) ||
        unavailableProfiles.contains(aliases[configuredSelection]);
    final preferred =
        isLowestProxyTag(configuredSelection) && automaticCandidates.length == 1
        ? automaticCandidates.single
        : selectionCatalog.resolveSelection(configuredSelection);
    final selectorDefault = explicitProfileUnavailable
        ? xrayProfileRejectTag
        : !hasProxies
        ? 'direct'
        : selectableTags.contains(configuredSelection)
        ? configuredSelection
        : selectableTags.contains(preferred)
        ? preferred
        : selectableTags.firstOrNull ?? xrayProfileRejectTag;
    final proxyOutboundIndexes = <int, String>{};
    final proxyStartIndex = hasProxies
        ? 1 + visibleGroups.length + chainOutbounds.length
        : 1;
    for (var i = 0; i < outbounds.length; i++) {
      proxyOutboundIndexes[proxyStartIndex + i] = outbounds[i].tag;
    }

    final routeFinal = trafficRuleUsesDirectDefault
        ? 'direct'
        : hasProxies
        ? 'select'
        : 'direct';
    final sharedDirectDns =
        normalizeDnsResolverInput(dnsDirectResolver) == sharedProxyDnsResolver;
    final directDnsTag = sharedDirectDns ? 'dns-remote' : 'dns-direct';
    final dnsFinal = hasProxies && !trafficRuleUsesDirectDefault
        ? 'dns-remote'
        : directDnsTag;
    final dnsRemoteDetour = hasProxies ? 'select' : 'direct';
    final dnsDirectDetour = dnsDirectThroughProxy && hasProxies
        ? dnsRemoteDetour
        : 'direct';
    final effectiveDnsProxyResolver = _effectiveSecureDnsResolver(
      dnsProxyResolver,
      defaultSecureDnsProxyResolver,
    );
    final effectiveDnsDirectResolver = _effectiveSecureDnsResolver(
      dnsDirectResolver,
      normalizeDnsResolverInput(dnsDirectResolver) == defaultDnsDirectResolver
          ? yandexDohResolver
          : defaultSecureDnsDirectResolver,
    );

    final routeRulesBeforePreset = <Map<String, Object>>[
      {'action': 'sniff'},
      // Recognized STUN must not fall through to the port-based DNS rule.
      if (blockLeaks) {'protocol': 'stun', 'action': 'reject'},
      {
        'type': 'logical',
        'mode': 'or',
        'rules': [
          {'protocol': 'dns'},
          {'port': 53},
        ],
        'action': 'hijack-dns',
      },
      if (vpnInboundEnabled)
        {
          'inbound': 'tun-in',
          'network': 'icmp',
          'ip_cidr': '172.19.0.2/32',
          'action': 'reject',
          'method': 'drop',
        },
      if (bypassLocalNetwork) {'ip_is_private': true, 'outbound': 'direct'},
      if (adBlockActive)
        {..._adBlockRejectionMatch(adBlockAllowActive), 'action': 'reject'},
    ];
    final dnsRulesBeforePreset = <Map<String, Object>>[
      if (adBlockActive)
        {
          ..._adBlockRejectionMatch(adBlockAllowActive),
          'action': 'predefined',
          'rcode': 'NXDOMAIN',
        },
    ];
    final overridesByRouteIndex = <int, TrafficRuleOverride>{};
    final overridesByDnsIndex = <int, TrafficRuleOverride>{};
    for (final rule in trafficRuleOverrides) {
      if (!rule.enabled) continue;
      final field = switch (rule.matchType) {
        TrafficRuleMatchType.domain => 'domain',
        TrafficRuleMatchType.domainSuffix => 'domain_suffix',
        TrafficRuleMatchType.ipCidr => 'ip_cidr',
      };
      final useProxy = rule.action == TrafficRuleAction.vpn;
      final reject =
          rule.action == TrafficRuleAction.block || (useProxy && !hasProxies);
      overridesByRouteIndex[routeRulesBeforePreset.length] = rule;
      routeRulesBeforePreset.add({
        field: [rule.value],
        if (reject)
          'action': 'reject'
        else
          'outbound': useProxy ? 'select' : 'direct',
      });

      // CIDRs match the connection's destination. DNS cannot decide them from
      // a question name, and a DNS lookup must not reorder these route rules.
      if (rule.matchType == TrafficRuleMatchType.ipCidr) continue;
      overridesByDnsIndex[dnsRulesBeforePreset.length] = rule;
      dnsRulesBeforePreset.add({
        field: [rule.value],
        'action': reject ? 'reject' : 'route',
        if (!reject) 'server': useProxy ? 'dns-remote' : directDnsTag,
      });
    }

    final plan = SingboxBuildPlan(
      config: {
        'log': {'level': logLevel},
        if (blockedTags.isNotEmpty || fakeIpActive)
          'experimental': {
            if (blockedTags.isNotEmpty)
              'url_test_excluded_tags': blockedTags.toList()..sort(),
            if (fakeIpActive)
              'cache_file': {'enabled': true, 'store_fakeip': true},
          },
        if (_supportsLegacyUrlTestConfigExtensions)
          'global': {
            'urltest_concurrency_limit': _urltestConcurrency(
              activeSubscription?.urlTestConfig.concurrency ??
                  urlTestConcurrency,
            ),
          },
        'dns': {
          'servers': [
            _buildDnsServer(
              tag: 'dns-remote',
              value: effectiveDnsProxyResolver,
              detour: dnsRemoteDetour,
            ),
            if (!sharedDirectDns)
              _buildDnsServer(
                tag: directDnsTag,
                value: effectiveDnsDirectResolver,
                detour: dnsDirectDetour,
              ),
            if (fakeIpActive)
              <String, Object>{
                'type': 'fakeip',
                'tag': 'dns-fakeip',
                'inet4_range': '198.18.0.0/15',
                if (vpnEnableIpv6) 'inet6_range': 'fc00::/18',
              },
            const <String, Object>{'type': 'local', 'tag': 'dns-local'},
          ],
          if (russiaRouteDataActive ||
              aiServicesActive ||
              socialServicesActive ||
              dnsRulesBeforePreset.isNotEmpty ||
              fakeIpActive)
            'rules': [
              ...dnsRulesBeforePreset,
              if (russiaRouteDataActive)
                {
                  'rule_set': 'ru-geosite-ru-blocked',
                  'action': 'route',
                  'server': dnsFinal,
                },
              if (russiaRouteDataActive)
                {
                  'domain_suffix': _russiaDirectDomainSuffixes,
                  'action': 'route',
                  'server': directDnsTag,
                },
              if (russiaCuratedDirectServicesActive)
                {
                  'rule_set': 'ru-direct-services',
                  'action': 'route',
                  'server': directDnsTag,
                },
              if (russiaInsideActive)
                {
                  'rule_set': 'ru-geosite-ru-available-only-inside',
                  'action': 'route',
                  'server': directDnsTag,
                },
              if (russiaDomainsActive)
                {
                  'rule_set': 'ru-geosite-category-ru',
                  'action': 'route',
                  'server': directDnsTag,
                },
              if (aiServicesActive)
                {
                  'rule_set': 'ai-services',
                  'action': 'route',
                  'server': hasProxies ? 'dns-remote' : directDnsTag,
                },
              if (socialServicesActive)
                {
                  'rule_set': 'social-services',
                  'action': 'route',
                  'server': hasProxies ? 'dns-remote' : directDnsTag,
                },
              if (fakeIpNeedsGeoIp) ...[
                {
                  'query_type': fakeIpQueryTypes,
                  'action': 'evaluate',
                  'server': dnsFinal,
                },
                {
                  'match_response': true,
                  'rule_set': russiaDirectIpSets,
                  'action': 'respond',
                },
              ],
              // Keep explicit DNS rules above this catch-all. FakeIP must not
              // become the default resolver because the core itself also
              // resolves proxy endpoints and bootstrap hostnames.
              if (fakeIpActive)
                {
                  'query_type': fakeIpQueryTypes,
                  'action': 'route',
                  'server': 'dns-fakeip',
                },
            ],
          'final': dnsFinal,
          'cache_capacity': 4096,
          if (vpnInboundEnabled)
            'strategy': vpnEnableIpv6 ? 'prefer_ipv4' : 'ipv4_only',
        },
        'inbounds': [
          if (vpnInboundEnabled)
            {
              'type': 'tun',
              'tag': 'tun-in',
              'address': [
                '172.19.0.1/30',
                if (vpnEnableIpv6) 'fdfe:dcba:9876::1/126',
              ],
              'mtu': max(vpnMtu, 1280),
              'auto_route': true,
              'strict_route': vpnStrictRoute,
              if (tunIncludePackages.isNotEmpty)
                'include_package': tunIncludePackages,
              if (tunExcludePackages.isNotEmpty)
                'exclude_package': tunExcludePackages,
            },
          if (proxyInboundEnabled)
            {
              'type': 'mixed',
              'tag': 'mixed-in',
              'listen': proxyMixedListen,
              'listen_port': proxyMixedPort,
              'users': [
                {'username': proxyUsername, 'password': proxyPassword},
              ],
            },
        ],
        'outbounds': [
          if (hasProxies || selectorDefault == xrayProfileRejectTag)
            {
              'type': 'selector',
              'tag': 'select',
              'outbounds': [
                ...selectableTags,
                if (selectorDefault == xrayProfileRejectTag)
                  xrayProfileRejectTag,
              ],
              'default': selectorDefault,
              'interrupt_exist_connections': interruptExistingConnections,
            }
          else
            {
              'type': 'selector',
              'tag': 'select',
              'outbounds': ['direct'],
              'default': 'direct',
            },
          if (hasProxies) ...groupOutbounds.values,
          ...chainOutbounds,
          ...outbounds.map(_buildProxyOutbound),
          if (automaticCandidates.length > 1)
            _urlTestOutbound(lowestProxyTag, automaticCandidates),
          ...serviceOutbounds.values,
          if (selectorDefault == xrayProfileRejectTag ||
              visibleGroups.any(
                (group) => group.config[xrayProfileKey] == true,
              ))
            {'type': 'block', 'tag': xrayProfileRejectTag},
          {
            'type': 'direct',
            'tag': 'direct',
            // A domain passed directly by a local SOCKS/HTTP client may
            // reach this outbound without a previous intercepted DNS query.
            if (sharedDirectDns && hasProxies) 'domain_resolver': directDnsTag,
            'tcp_fast_open': tcpFastOpenEnabled,
            'tcp_multi_path': tcpMultiPathEnabled,
          },
        ],
        'route': {
          'auto_detect_interface': true,
          // Proxy endpoint hostnames must be resolved before a proxy exists.
          // Using the user-selected direct resolver here makes startup depend
          // on public UDP/DoT reachability and can create a bootstrap failure.
          // Android's current network DNS is the reliable bootstrap resolver;
          // user DNS choices still handle routed application queries above.
          'default_domain_resolver': 'dns-local',
          if (russiaRouteDataActive ||
              aiServicesActive ||
              socialServicesActive ||
              adBlockActive)
            'rule_set': [
              if (russiaRouteDataActive)
                for (final entry in russiaRuleSets.entries)
                  {
                    'type': 'local',
                    'tag': entry.key,
                    'format': 'binary',
                    'path': entry.value,
                  },
              if (aiServicesActive)
                {
                  'type': 'local',
                  'tag': 'ai-services',
                  'format': 'binary',
                  'path': russiaAiServicesPath,
                },
              if (socialServicesActive)
                {
                  'type': 'local',
                  'tag': 'social-services',
                  'format': 'binary',
                  'path': russiaSocialServicesPath,
                },
              if (adBlockAllowActive)
                {
                  'type': 'local',
                  'tag': 'adblock-allow',
                  'path': adBlockAllowRuleSetPath,
                },
              if (adBlockActive)
                {
                  'type': 'local',
                  'tag': 'adblock-block',
                  'path': adBlockBlockRuleSetPath,
                },
            ],
          'rules': [
            ...routeRulesBeforePreset,
            if (aiServicesActive)
              {
                'rule_set': 'ai-services',
                'outbound': hasProxies ? 'select' : 'direct',
              },
            if (socialServicesActive)
              {
                'rule_set': 'social-services',
                'outbound': hasProxies ? 'select' : 'direct',
              },
            if (russiaRouteDataActive)
              {
                'rule_set': ['ru-geosite-ru-blocked', 'ru-geoip-ru-blocked'],
                'outbound': hasProxies ? 'select' : 'direct',
              },
            if (russiaRouteDataActive)
              {
                'domain_suffix': _russiaDirectDomainSuffixes,
                'outbound': 'direct',
              },
            if (russiaInsideActive)
              {
                'rule_set': 'ru-geosite-ru-available-only-inside',
                'outbound': 'direct',
              },
            if (russiaDomainsActive)
              {'rule_set': 'ru-geosite-category-ru', 'outbound': 'direct'},
            if (russiaCuratedDirectServicesActive)
              {'rule_set': 'ru-direct-services', 'outbound': 'direct'},
            if (russiaDirectIpSets.isNotEmpty)
              {'rule_set': russiaDirectIpSets, 'outbound': 'direct'},
          ],
          'final': routeFinal,
        },
      },
      proxyOutboundTagsByIndex: proxyOutboundIndexes,
      visibleProxyOutboundCount: outbounds.length,
      soleAutomaticCandidateTag: automaticCandidates.singleOrNull,
      trafficRuleOverridesByRouteIndex: Map.unmodifiable(overridesByRouteIndex),
      trafficRuleOverridesByDnsIndex: Map.unmodifiable(overridesByDnsIndex),
      // Only concrete outbounds included in this exact config can produce a
      // terminal URLTest event. Selector/urltest group tags resolve to one of
      // these leaves in the core and must not keep a Flutter session pending.
      urlTestOutboundTags: List<String>.unmodifiable(<String>{
        ...selectableOutboundTags,
        for (final group in visibleGroups) ...group.outboundTags,
        ...chainTags,
      }),
    );
    applyCoreSettings(
      plan.config,
      coreSettings,
      profileId: activeSubscription?.id ?? '',
      multiplexEligibleTags: selectableOutboundTags.toSet(),
    );
    return plan;
  }

  Map<String, Object> _adBlockRejectionMatch(bool hasAllowRules) {
    if (!hasAllowRules) {
      return {'rule_set': 'adblock-block'};
    }
    return {
      'type': 'logical',
      'mode': 'and',
      'rules': [
        {'rule_set': 'adblock-block'},
        {'rule_set': 'adblock-allow', 'invert': true},
      ],
    };
  }

  bool _validRuleSetPath(String? path) {
    final normalized = path?.trim();
    if (normalized == null || normalized.isEmpty) {
      return false;
    }
    try {
      final file = File(normalized);
      return file.existsSync() && file.lengthSync() > 4;
    } on FileSystemException {
      return false;
    }
  }

  List<String> _normalizedSplitRoutingPackages() {
    return normalizeSplitRoutingPackages(splitRoutingPackages);
  }

  List<Outbound> _visibleOutbounds() {
    final subscription = activeSubscription;
    if (subscription == null) {
      return const [];
    }
    if (subscription.concreteServerTags
            .difference(_userExclusionTags())
            .isEmpty &&
        _userExclusionTags().isNotEmpty) {
      throw StateError('No eligible proxy servers remain after exclusions.');
    }
    return subscription.outbounds
        .where((outbound) => !outbound.info.deleted)
        .where((outbound) => isSupportedOutboundConfig(outbound.config))
        .where((outbound) => !excludedOutboundTags.contains(outbound.tag))
        .where(_isUsableOutbound)
        .toList(growable: false);
  }

  Set<String> _userExclusionTags() => {
    for (final node in activeSubscription?.outbounds ?? const <Outbound>[])
      if (node.config['_excluded_by_user'] == true) node.tag,
    for (final group
        in activeSubscription?.groups ?? const <SubscriptionGroup>[])
      if (group.config['_direct_outbounds']
          case final Map<dynamic, dynamic> direct)
        for (final entry in direct.entries)
          if (entry.value is Map &&
              (entry.value as Map<dynamic, dynamic>)['_excluded_by_user'] ==
                  true)
            entry.key.toString(),
  };

  bool _isUsableOutbound(Outbound outbound) =>
      isUsableOutbound(outbound, capabilities);

  /// Whether this outbound can be included in the config for the current core.
  static bool isUsableOutbound(
    Outbound outbound,
    LibboxCapabilities capabilities,
  ) {
    if (!isSupportedOutboundConfig(outbound.config)) {
      return false;
    }
    if (_outboundCompatibilityError(outbound.config) != null) {
      return false;
    }
    if (outboundCapabilityError(outbound.config, capabilities) != null) {
      return false;
    }
    return _hasValidServer(outbound.config);
  }

  static String? outboundCapabilityError(
    Map<String, dynamic> config,
    LibboxCapabilities capabilities,
  ) {
    if (!capabilities.isCompatible) return 'Incompatible libbox';
    if (config.containsKey(xrayFragmentKey) &&
        !capabilities.supportsXrayTcpFragment) {
      return 'Xray TCP fragment requires an updated core';
    }
    final type = config['type']?.toString().trim().toLowerCase() ?? '';
    if (type == 'vless') {
      final rawEncryption = config['encryption']?.toString().trim() ?? '';
      if (rawEncryption.isNotEmpty && rawEncryption.toLowerCase() != 'none') {
        if ((!capabilities.isLegacyContract &&
                !capabilities.supportsVlessEncryption) ||
            !capabilities.supportsVlessEncryptionValue(rawEncryption)) {
          return 'Unsupported VLESS encryption';
        }
      }
    }

    final transport = config['transport'];
    if (transport is! Map) return null;
    final transportType =
        transport['type']?.toString().trim().toLowerCase() ?? '';
    final transportMode = transport['mode']?.toString().trim() ?? '';
    final supported = switch (transportType) {
      'xhttp' => capabilities.supportsXHttp,
      'splithttp' => capabilities.supportsSplitHttpAlias,
      _ => true,
    };
    if (!capabilities.isLegacyContract && !supported) {
      return 'Unsupported transport: $transportType';
    }
    if ((transportType == 'xhttp' || transportType == 'splithttp') &&
        capabilities.apiVersion >= 2 &&
        !capabilities.supportsXHttpMode(transportMode)) {
      return 'Unsupported XHTTP mode: $transportMode';
    }
    return null;
  }

  /// Check if the outbound has a valid server address (valid IP or FQDN).
  /// Filters out garbage like `server: "admin"` that can't be resolved
  /// and poisons the entire urltest group.
  static bool _hasValidServer(Map<String, dynamic> config) {
    final server = outboundServerAddress(config);
    if (server.isEmpty) return false;
    // IPv4/IPv6 literal — always ok
    if (_looksLikeIp(server)) return true;
    // Domain must have at least one dot (FQDN)
    return server.contains('.');
  }

  /// Resolve the server address the core uses, including provider fallbacks.
  static String outboundServerAddress(Map<String, dynamic> config) {
    final rawServer = config['server'];
    final current = rawServer is String ? rawServer.trim() : '';
    if (current.isNotEmpty && current != '0.0.0.0') return current;

    final tls = config['tls'];
    if (tls is Map) {
      final name = tls['server_name'];
      if (name is String && name.trim().isNotEmpty) return name.trim();
    }

    final transport = config['transport'];
    if (transport is Map) {
      final headers = transport['headers'];
      if (headers is Map) {
        final hostHeader = (headers['Host'] ?? headers['host']) as Object?;
        final host = switch (hostHeader) {
          final String v => v.trim(),
          final List<dynamic> v when v.isNotEmpty => v.first.toString().trim(),
          _ => '',
        };
        if (host.isNotEmpty) return host;
      }
    }
    return '';
  }

  static bool _looksLikeIp(String value) {
    if (_ipv4LiteralPattern.hasMatch(value)) {
      return InternetAddress.tryParse(value)?.type == InternetAddressType.IPv4;
    }

    final unwrapped =
        value.length >= 2 && value.startsWith('[') && value.endsWith(']')
        ? value.substring(1, value.length - 1)
        : value;
    if (!unwrapped.contains(':') || !_ipv6LiteralPattern.hasMatch(unwrapped)) {
      return false;
    }
    return InternetAddress.tryParse(unwrapped)?.type ==
        InternetAddressType.IPv6;
  }

  Map<String, dynamic> _buildProxyOutbound(Outbound outbound) {
    final config = Map<String, dynamic>.from(outbound.config);
    config.removeWhere((key, _) => key.startsWith('_'));
    _normalizeStableOutboundSchema(config);
    final domainResolver = config['domain_resolver'];
    if (domainResolver is Map) {
      config['domain_resolver'] = Map<String, dynamic>.from(domainResolver)
        ..['server'] = 'dns-local';
    } else if (domainResolver != null) {
      config['domain_resolver'] = 'dns-local';
    }
    _normalizeServerAddress(config);
    _ensureRealityUtls(
      config,
      supportsSpiderX: _supportsCoreConfigExtension(
        capabilities.supportsRealitySpiderX,
      ),
    );
    _applyGlobalTlsCertificatePolicy(config, allowUntrustedProxyCertificates);
    _applyTlsFragmentation(config, tlsFragmentationMode);
    config['tag'] = outbound.tag;
    if (_supportsTcpFastOpen(config)) {
      config['tcp_fast_open'] = tcpFastOpenEnabled;
    } else {
      config.remove('tcp_fast_open');
    }
    config['tcp_multi_path'] = tcpMultiPathEnabled;
    return config;
  }

  static Map<String, dynamic>? buildProxyChainOutboundConfig({
    required SubscriptionProxyChain chain,
    required Outbound target,
    required bool vpnInboundEnabled,
    required bool tcpFastOpenEnabled,
    required bool tcpMultiPathEnabled,
    required TlsFragmentationMode tlsFragmentationMode,
    bool allowUntrustedProxyCertificates = false,
    bool supportsRealitySpiderX = true,
  }) {
    final tag = chain.tag.trim();
    final detourTag = chain.detourTag.trim();
    if (tag.isEmpty ||
        detourTag.isEmpty ||
        target.type == 'direct' ||
        !isSupportedOutboundConfig(target.config)) {
      return null;
    }
    final config = Map<String, dynamic>.from(target.config);
    config['tag'] = tag;
    config['detour'] = detourTag;
    config.remove('domain_resolver');
    _normalizeStableOutboundSchema(config);
    _normalizeServerAddress(config);
    _ensureRealityUtls(config, supportsSpiderX: supportsRealitySpiderX);
    _applyGlobalTlsCertificatePolicy(config, allowUntrustedProxyCertificates);
    _applyTlsFragmentation(config, tlsFragmentationMode);
    if (_supportsTcpFastOpen(config)) {
      config['tcp_fast_open'] = tcpFastOpenEnabled;
    } else {
      config.remove('tcp_fast_open');
    }
    config['tcp_multi_path'] = tcpMultiPathEnabled;
    return config;
  }

  List<Map<String, dynamic>> _visibleProxyChainOutbounds({
    required List<Outbound> visibleOutbounds,
    required ProxySelectionCatalog selectionCatalog,
    required Set<String> selectableBaseTags,
  }) {
    final subscription = activeSubscription;
    if (subscription == null || subscription.proxyChains.isEmpty) {
      return const [];
    }
    final outboundByTag = {
      for (final outbound in visibleOutbounds) outbound.tag: outbound,
    };
    final result = <Map<String, dynamic>>[];
    final seen = <String>{};
    final aliases = proxySelectionAliases(selectionCatalog.groups);
    for (final chain in subscription.proxyChains) {
      final tag = chain.tag.trim();
      final target = _targetOutboundForChain(chain, outboundByTag);
      final savedDetour = chain.detourTag.trim();
      final detour = isLowestProxyTag(savedDetour)
          ? selectionCatalog.defaultTag
          : aliases[savedDetour] ?? savedDetour;
      if (tag.isEmpty ||
          excludedOutboundTags.contains(tag) ||
          target == null ||
          !seen.add(tag) ||
          !selectableBaseTags.contains(detour)) {
        continue;
      }
      final config = buildProxyChainOutboundConfig(
        chain: chain.copyWith(detourTag: detour),
        target: target,
        vpnInboundEnabled: vpnInboundEnabled,
        tcpFastOpenEnabled: tcpFastOpenEnabled,
        tcpMultiPathEnabled: tcpMultiPathEnabled,
        tlsFragmentationMode: tlsFragmentationMode,
        allowUntrustedProxyCertificates: allowUntrustedProxyCertificates,
        supportsRealitySpiderX: _supportsCoreConfigExtension(
          capabilities.supportsRealitySpiderX,
        ),
      );
      if (config != null) {
        result.add(config);
      }
    }
    return result;
  }

  Outbound? _targetOutboundForChain(
    SubscriptionProxyChain chain,
    Map<String, Outbound> outboundByTag,
  ) {
    final targetSubscriptionId = chain.targetSubscriptionId.trim();
    final activeSubscriptionId = activeSubscription?.id ?? '';
    if (targetSubscriptionId.isNotEmpty &&
        targetSubscriptionId != activeSubscriptionId) {
      return _snapshotOutboundFor(chain);
    }
    final targetTag = chain.targetTag.trim();
    if (excludedOutboundTags.contains(targetTag)) return null;
    final target = outboundByTag[targetTag];
    if (target != null || activeSubscription?.sources.isNotEmpty == true) {
      return target;
    }
    return _snapshotOutboundFor(chain);
  }

  Outbound? _snapshotOutboundFor(SubscriptionProxyChain chain) {
    if (chain.targetConfig.isEmpty) {
      return null;
    }
    final targetTag = chain.targetTag.trim();
    if (targetTag.isEmpty) {
      return null;
    }
    final config = Map<String, dynamic>.from(chain.targetConfig);
    config['tag'] = targetTag;
    final outbound = Outbound(
      tag: targetTag,
      name: chain.targetName.trim().isEmpty ? targetTag : chain.targetName,
      config: config,
    );
    return _isUsableOutbound(outbound) ? outbound : null;
  }

  Map<String, dynamic> _buildProxyGroupOutbound(
    SubscriptionGroup group,
    Set<String> visibleOutboundTags,
    Set<String> availableGroupTargets,
    Set<String> unsupportedCostBalancers,
    Map<String, String> xraySourceTags,
  ) {
    if (group.config[xrayProfileKey] == true) {
      if (_xrayProfileTargets(group).any(unsupportedCostBalancers.contains)) {
        return _fixedProfileOutbound(group.tag, xrayProfileRejectTag);
      }
      return _buildXrayProfileOutbound(group, availableGroupTargets);
    }
    if (group.config[xrayProfileBalancerKey] == true) {
      if (unsupportedCostBalancers.contains(group.tag)) {
        return _fixedProfileOutbound(group.tag, xrayProfileRejectTag);
      }
      return _buildXrayBalancerOutbound(
        group,
        visibleOutboundTags,
        availableGroupTargets,
        xraySourceTags,
      );
    }
    if (group.config['type'] == 'selector' ||
        group.config['type'] == 'urltest') {
      final config = Map<String, dynamic>.from(group.config)
        ..removeWhere((key, _) => key.startsWith('_'))
        ..['tag'] = group.tag;
      config['outbounds'] = (config['outbounds'] as List)
          .whereType<String>()
          .where(availableGroupTargets.contains)
          .toList();
      if (!(config['outbounds'] as List).contains(config['default'])) {
        config.remove('default');
      }
      return config;
    }
    final memberTags = group.outboundTags
        .where(visibleOutboundTags.contains)
        .toList(growable: false);
    return _urlTestOutbound(
      group.tag,
      memberTags,
      method: group.urlTestConfig.method,
    );
  }

  Map<String, dynamic> _urlTestOutbound(
    String tag,
    List<String> memberTags, {
    String? method,
  }) {
    return {
      'type': 'urltest',
      'tag': tag,
      'outbounds': memberTags,
      if (_supportsLegacyUrlTestConfigExtensions)
        ...?_urltestMethodEntry(method),
      'url': activeSubscription?.urlTestConfig.url ?? urlTestUrl,
      'interval': _urltestInterval(
        activeSubscription?.urlTestConfig.intervalSeconds ??
            urlTestIntervalSeconds,
      ),
      'idle_timeout': _urltestInterval(
        activeSubscription?.urlTestConfig.intervalSeconds ??
            urlTestIntervalSeconds,
      ),
      if (_supportsLegacyUrlTestConfigExtensions)
        'timeout': _urltestTimeout(
          activeSubscription?.urlTestConfig.timeoutSeconds ??
              urlTestTimeoutSeconds,
        ),
      if (_supportsLegacyUrlTestConfigExtensions)
        'concurrency': _urltestConcurrency(
          activeSubscription?.urlTestConfig.concurrency ?? urlTestConcurrency,
        ),
      if (_supportsLegacyUrlTestConfigExtensions)
        'unavailable_check_interval': _urltestUnavailableInterval(
          activeSubscription?.urlTestConfig.unavailableCheckIntervalSeconds ??
              urlTestUnavailableCheckIntervalSeconds,
        ),
      'tolerance': _urltestTolerance(),
      'interrupt_exist_connections': false,
      if (_supportsLegacyUrlTestConfigExtensions)
        'interrupt_delay_threshold': _urltestInterruptDelayThresholdMs,
    };
  }

  Map<String, dynamic> _buildXrayProfileOutbound(
    SubscriptionGroup group,
    Set<String> availableGroupTargets,
  ) {
    String resolve(Object? tag) =>
        tag is String && availableGroupTargets.contains(tag)
        ? tag
        : xrayProfileRejectTag;
    if (group.config[xrayProfileUnsupportedKey] != null) {
      return _fixedProfileOutbound(group.tag, xrayProfileRejectTag);
    }
    var fallback = resolve(group.config[xrayProfileDefaultKey]);
    final rules = <Map<String, dynamic>>[];
    for (final input
        in (group.config[xrayProfileRulesKey] as List? ?? const [])) {
      final rule = Map<String, dynamic>.from(input as Map);
      final target = resolve(rule['outbound']);
      if (rule.length == 1) {
        fallback = target;
        break;
      }
      rules.add({...rule, 'outbound': target});
    }
    if (rules.isEmpty) return _fixedProfileOutbound(group.tag, fallback);
    if (!capabilities.supportsProviderProfiles) {
      return _fixedProfileOutbound(group.tag, xrayProfileRejectTag);
    }
    return {
      'type': xrayProfileType,
      'tag': group.tag,
      'default': fallback,
      'rules': rules,
    };
  }

  static Set<String> _proxyReachableTags(
    Set<String> usableProxyTags,
    Map<String, Map<String, dynamic>> groupOutbounds,
  ) {
    final parents = <String, List<String>>{};
    for (final MapEntry(key: tag, value: group) in groupOutbounds.entries) {
      final targets = <String>{
        if (group['outbounds'] case final List<dynamic> members)
          ...members.whereType<String>(),
        if (group['fallback'] case final String fallback) fallback,
        if (group['default'] case final String defaultTag) defaultTag,
        if (group['rules'] case final List<dynamic> rules)
          for (final rule in rules.whereType<Map<String, dynamic>>())
            if (rule['outbound'] case final String outbound) outbound,
      };
      for (final target in targets) {
        parents.putIfAbsent(target, () => []).add(tag);
      }
    }
    final reachable = {...usableProxyTags};
    final pending = usableProxyTags.toList();
    while (pending.isNotEmpty) {
      for (final parent in parents[pending.removeLast()] ?? const <String>[]) {
        if (reachable.add(parent)) pending.add(parent);
      }
    }
    return reachable;
  }

  Map<String, dynamic> _buildXrayBalancerOutbound(
    SubscriptionGroup group,
    Set<String> visibleOutboundTags,
    Set<String> availableGroupTargets,
    Map<String, String> xraySourceTags,
  ) {
    if (group.config[xrayProfileUnsupportedKey] != null) {
      return _fixedProfileOutbound(group.tag, xrayProfileRejectTag);
    }
    final members = group.config[xrayProfileFallbackOnlyKey] == true
        ? <String>[]
        : group.outboundTags.where(visibleOutboundTags.contains).toList();
    final fallback = group.fallbackOutboundTags
        .where(availableGroupTargets.contains)
        .firstOrNull;
    if (members.isEmpty) {
      return _fixedProfileOutbound(group.tag, fallback ?? xrayProfileRejectTag);
    }
    final settings = group.config[xrayProfileBalancerOptionsKey];
    final url = group.urlTestConfig.url;
    final interval = group.urlTestConfig.intervalSeconds;
    if (!capabilities.supportsProviderProfiles) {
      if (!_hasCompatibleLegacyXrayBalancer(group)) {
        return _fixedProfileOutbound(group.tag, xrayProfileRejectTag);
      }
      return {
        'type': 'urltest',
        'tag': group.tag,
        'outbounds': members,
        if (url?.isNotEmpty == true) 'url': url,
        if (interval != null) 'interval': _urltestInterval(interval),
      };
    }
    return {
      'type': xrayProfileBalancerType,
      'tag': group.tag,
      'outbounds': members,
      'strategy': group.type,
      'fallback': ?fallback,
      if (url?.isNotEmpty == true) 'url': url,
      if (interval != null) 'interval': _urltestInterval(interval),
      if (settings is Map) ...Map<String, dynamic>.from(settings),
      if (_hasBalancerCosts(group))
        'source_tags': {
          for (final member in members)
            if (xraySourceTags[member] case final String sourceTag)
              member: sourceTag,
        },
    };
  }

  static bool _hasCompatibleLegacyXrayBalancer(SubscriptionGroup group) =>
      group.fallbackOutboundTags.isEmpty && group.type == 'leastping';

  static bool _hasBalancerCosts(SubscriptionGroup group) {
    final options = group.config[xrayProfileBalancerOptionsKey];
    return options is Map &&
        options['costs'] is List &&
        (options['costs'] as List).isNotEmpty;
  }

  static Set<String> _unsupportedCostBalancers(
    Iterable<SubscriptionGroup> groups,
    LibboxCapabilities capabilities,
  ) {
    if (capabilities.supportsProviderProfiles &&
        capabilities.supportsProviderBalancerCosts) {
      return const {};
    }
    return {
      for (final group in groups)
        if (group.config[xrayProfileBalancerKey] == true &&
            group.config[xrayProfileFallbackOnlyKey] != true &&
            _hasBalancerCosts(group))
          group.tag,
    };
  }

  static Iterable<Object?> _xrayProfileTargets(SubscriptionGroup group) sync* {
    final rules = (group.config[xrayProfileRulesKey] as List? ?? const [])
        .whereType<Map<dynamic, dynamic>>();
    for (final rule in rules) {
      yield rule['outbound'];
      if (rule.length == 1) return;
    }
    yield group.config[xrayProfileDefaultKey];
  }

  /// An explicit selection should surface an error rather than fall through
  /// to an unrelated profile on older cores or unsupported routing options.
  static String? xrayProfileCompatibilityError(
    Subscription subscription,
    String tag,
    LibboxCapabilities capabilities,
  ) {
    final group = providerProfileForSelection(subscription.groups, tag);
    if (group == null) return null;
    if (group.config[xrayProfileUnsupportedKey] case final String error) {
      return error;
    }
    final rules = (group.config[xrayProfileRulesKey] as List? ?? const [])
        .whereType<Map<dynamic, dynamic>>();
    final possibleTargets = _xrayProfileTargets(group);
    final unsupportedCosts = _unsupportedCostBalancers(
      subscription.groups,
      capabilities,
    );
    if (possibleTargets.any(unsupportedCosts.contains)) {
      return 'Provider balancer costs require a newer VPN core';
    }
    final liveProxyTargets = {
      for (final outbound in subscription.outbounds)
        if (!outbound.info.deleted) outbound.tag,
      for (final candidate in subscription.groups)
        if (candidate.config[xrayProfileBalancerKey] == true &&
            candidate.config[xrayProfileUnsupportedKey] == null)
          candidate.tag,
    };
    if (!possibleTargets.any(liveProxyTargets.contains)) {
      return 'Profile has no usable proxy route';
    }
    if (!capabilities.supportsProviderProfiles) {
      if (rules.any((rule) => rule.length > 1)) {
        return 'Profile routing requires a newer VPN core';
      }
      final target =
          rules.firstOrNull?['outbound'] ?? group.config[xrayProfileDefaultKey];
      final balancer = subscription.groups
          .where(
            (candidate) =>
                candidate.tag == target &&
                candidate.config[xrayProfileBalancerKey] == true,
          )
          .firstOrNull;
      if (balancer != null &&
          balancer.config[xrayProfileFallbackOnlyKey] != true &&
          !_hasCompatibleLegacyXrayBalancer(balancer)) {
        return 'Provider balancer requires a newer VPN core';
      }
    }
    return null;
  }

  Map<String, dynamic> _fixedProfileOutbound(String tag, String target) => {
    'type': 'selector',
    'tag': tag,
    'outbounds': [target],
    'default': target,
  };

  bool _supportsCoreConfigExtension(bool advertised) =>
      capabilities.isLegacyContract || advertised;

  // The old bundled core exposed URLTest tuning as custom JSON fields. The
  // versioned Etonify core exposes the same controls through URLTestWithOptions
  // while intentionally retaining the upstream sing-box config schema.
  bool get _supportsLegacyUrlTestConfigExtensions =>
      capabilities.isLegacyContract;

  String _urltestInterval(int? seconds) {
    final safeSeconds = seconds == null || seconds <= 0 ? 180 : seconds;
    return '${safeSeconds}s';
  }

  String _urltestTimeout(int? seconds) {
    final safeSeconds = seconds == null || seconds <= 0 ? 15 : seconds;
    return '${safeSeconds}s';
  }

  int _urltestConcurrency(int? value) {
    return (value == null || value <= 0 ? 10 : value).clamp(1, 10);
  }

  String _urltestUnavailableInterval(int? seconds) {
    final safeSeconds = (seconds == null || seconds <= 0 ? 120 : seconds).clamp(
      120,
      3600,
    );
    return '${safeSeconds}s';
  }

  int _urltestTolerance() {
    return urlTestStrictTolerance ? 1 : 50;
  }

  String? _urltestMethod(String? value) {
    final method = value?.trim();
    if (method == null || method.isEmpty) {
      return null;
    }
    return method;
  }

  Map<String, dynamic>? _urltestMethodEntry(String? value) {
    final method = _urltestMethod(value);
    return method == null ? null : {'method': method};
  }

  String _normalizedResolver(String value, String fallback) {
    final trimmed = value.trim();
    return trimmed.isEmpty ? fallback : trimmed;
  }

  String _effectiveSecureDnsResolver(String value, String fallback) {
    final normalized = _normalizedResolver(value, fallback);
    if (!dnsSecureOnly || isEncryptedDnsResolver(normalized)) {
      return normalized;
    }
    return fallback;
  }

  Map<String, dynamic> _buildDnsServer({
    required String tag,
    required String value,
    String? detour,
  }) {
    final trimmed = normalizeDnsResolverInput(value);
    if (trimmed == 'device://network') {
      if (detour != null && detour != 'direct') {
        throw FormatException('System DNS cannot use proxy detour for $tag');
      }
      return {'type': 'local', 'tag': tag};
    }
    if (trimmed.isEmpty) {
      throw FormatException('DNS resolver is empty for $tag');
    }

    final uri = Uri.tryParse(trimmed);
    if (uri == null || uri.scheme.isEmpty) {
      throw FormatException('Unsupported DNS resolver "$trimmed" for $tag');
    }

    switch (uri.scheme) {
      case 'udp':
      case 'tcp':
        if (uri.host.isEmpty) {
          throw FormatException('DNS resolver host is empty for $tag');
        }
        return {
          'type': uri.scheme,
          'tag': tag,
          'server': uri.host,
          'server_port': uri.hasPort ? uri.port : 53,
          ..._dnsDialFields(server: uri.host, detour: detour),
        };
      case 'tls':
        if (uri.host.isEmpty) {
          throw FormatException('DNS resolver host is empty for $tag');
        }
        final serverName = uri.queryParameters['server_name']?.trim();
        return {
          'type': 'tls',
          'tag': tag,
          'server': uri.host,
          'server_port': uri.hasPort ? uri.port : 853,
          if (serverName?.isNotEmpty == true)
            'tls': {'enabled': true, 'server_name': serverName},
          ..._dnsDialFields(server: uri.host, detour: detour),
        };
      case 'https':
        if (uri.host.isEmpty) {
          throw FormatException('DNS resolver host is empty for $tag');
        }
        return {
          'type': 'https',
          'tag': tag,
          'server': uri.host,
          'server_port': uri.hasPort ? uri.port : 443,
          if (uri.path.isNotEmpty && uri.path != '/') 'path': uri.path,
          ..._dnsDialFields(server: uri.host, detour: detour),
        };
      default:
        throw FormatException('Unsupported DNS resolver "$trimmed" for $tag');
    }
  }

  Map<String, String> _dnsDialFields({required String server, String? detour}) {
    final fields = <String, String>{};
    final normalizedDetour = _normalizeDnsDetour(detour);
    if (normalizedDetour != null) {
      fields['detour'] = normalizedDetour;
    }
    if (InternetAddress.tryParse(server) == null) {
      // A DNS server addressed by hostname still needs an independent
      // bootstrap resolver, even when its requests use a proxy detour.
      fields['domain_resolver'] = 'dns-local';
    }
    return fields;
  }

  String? _normalizeDnsDetour(String? detour) {
    final trimmed = detour?.trim();
    if (trimmed == null || trimmed.isEmpty || trimmed == 'direct') {
      return null;
    }
    return trimmed;
  }

  static void _ensureRealityUtls(
    Map<String, dynamic> config, {
    required bool supportsSpiderX,
  }) {
    final tls = config['tls'];
    if (tls is! Map) {
      return;
    }
    final tlsMap = Map<String, dynamic>.from(tls);
    final reality = tlsMap['reality'];
    if (reality is Map && reality['enabled'] == true) {
      final realityMap = Map<String, dynamic>.from(reality);
      if (!supportsSpiderX) {
        realityMap.remove('spider_x');
      }
      final shortId = _normalizeRealityShortId(realityMap['short_id']);
      if (shortId != null) {
        realityMap['short_id'] = shortId;
      }
      tlsMap['reality'] = realityMap;
      final utls = tlsMap['utls'];
      if (utls is! Map || utls['enabled'] != true) {
        tlsMap['utls'] = const {'enabled': true, 'fingerprint': 'chrome'};
      } else {
        final utlsMap = Map<String, dynamic>.from(utls);
        final fingerprint = (utlsMap['fingerprint'] as String?)?.trim() ?? '';
        if (fingerprint.isEmpty) {
          utlsMap['fingerprint'] = 'chrome';
        } else {
          utlsMap['fingerprint'] = fingerprint.toLowerCase();
        }
        tlsMap['utls'] = utlsMap;
      }
      tlsMap.remove('alpn');
      tlsMap['enabled'] = true;
      config['tls'] = tlsMap;
    }
  }

  static void _applyTlsFragmentation(
    Map<String, dynamic> config,
    TlsFragmentationMode mode,
  ) {
    if (mode == TlsFragmentationMode.disabled ||
        config.containsKey(xrayFragmentKey)) {
      return;
    }
    final tls = config['tls'];
    if (tls is! Map || tls['enabled'] != true) {
      return;
    }
    final tlsMap = Map<String, dynamic>.from(tls);
    switch (mode) {
      case TlsFragmentationMode.disabled:
        break;
      case TlsFragmentationMode.record:
        tlsMap.remove('fragment');
        tlsMap.remove('fragment_fallback_delay');
        tlsMap['record_fragment'] = true;
      case TlsFragmentationMode.fragment:
        tlsMap.remove('record_fragment');
        tlsMap['fragment'] = true;
        tlsMap['fragment_fallback_delay'] = '300ms';
    }
    config['tls'] = tlsMap;
  }

  static void _applyGlobalTlsCertificatePolicy(
    Map<String, dynamic> config,
    bool allowUntrustedCertificates,
  ) {
    if (!allowUntrustedCertificates) {
      return;
    }
    final tls = config['tls'];
    if (tls is! Map || tls['enabled'] != true) {
      return;
    }
    final tlsMap = Map<String, dynamic>.from(tls);
    tlsMap['insecure'] = true;
    config['tls'] = tlsMap;
  }

  static String? _normalizeRealityShortId(dynamic value) {
    if (value is! String) {
      return null;
    }
    for (final candidate in value.split(',')) {
      final normalized = candidate.trim();
      if (normalized.isEmpty) {
        return '';
      }
      if (_isValidRealityShortId(normalized)) {
        return normalized.toLowerCase();
      }
      return null;
    }
    return null;
  }

  static bool _isValidRealityShortId(String value) {
    if (value.length.isOdd || value.length > 16) {
      return false;
    }
    for (var i = 0; i < value.length; i++) {
      final code = value.codeUnitAt(i);
      final isHex =
          (code >= 0x30 && code <= 0x39) ||
          (code >= 0x41 && code <= 0x46) ||
          (code >= 0x61 && code <= 0x66);
      if (!isHex) {
        return false;
      }
    }
    return true;
  }

  static void _normalizeServerAddress(Map<String, dynamic> config) {
    final rawServer = config['server'];
    final currentServer = rawServer is String ? rawServer.trim() : '';
    if (currentServer.isNotEmpty && currentServer != '0.0.0.0') {
      return;
    }

    final address = outboundServerAddress(config);
    if (address.isNotEmpty) config['server'] = address;
  }

  static void _normalizeStableOutboundSchema(Map<String, dynamic> config) {
    ParsedOutboundSchema.migrateTo114(config);
    _normalizeXrayTlsFingerprint(config);
    final type = config['type']?.toString().trim().toLowerCase();
    if (type == 'vless') {
      // `none` is the upstream/default VLESS mode and is omitted from the
      // strict sing-box schema. Etonify's non-default encryption extension is
      // preserved after capability filtering in _isUsableOutbound().
      final encryption = config['encryption']?.toString().trim() ?? '';
      if (encryption.isEmpty || encryption.toLowerCase() == 'none') {
        config.remove('encryption');
      } else {
        config['encryption'] = encryption;
      }
    }
  }

  static void _normalizeXrayTlsFingerprint(Map<String, dynamic> config) {
    final tls = config['tls'];
    if (tls is! Map) {
      return;
    }
    final tlsMap = Map<String, dynamic>.from(tls);
    final reality = tlsMap['reality'];
    if (reality is Map && reality['enabled'] == true) {
      return;
    }
    final utls = tlsMap['utls'];
    if (utls is! Map || utls['enabled'] != true) {
      return;
    }
    final fingerprint = utls['fingerprint']?.toString().trim().toLowerCase();
    if (fingerprint != 'unsafe' && fingerprint != 'hellogolang') {
      return;
    }
    tlsMap.remove('utls');
    config['tls'] = tlsMap;
  }

  static String? _outboundCompatibilityError(Map<String, dynamic> config) {
    final tls = config['tls'];
    if (tls is! Map) {
      return null;
    }
    final reality = tls['reality'];
    if (reality is! Map || reality['enabled'] != true) {
      return null;
    }
    final utls = tls['utls'];
    if (utls is! Map || utls['enabled'] != true) {
      return null;
    }
    final fingerprint = utls['fingerprint']?.toString().trim().toLowerCase();
    if (fingerprint == 'unsafe' || fingerprint == 'hellogolang') {
      return 'Reality does not support the Xray $fingerprint fingerprint';
    }
    return null;
  }

  static bool _supportsTcpFastOpen(Map<String, dynamic> config) {
    return config['type']?.toString().trim().toLowerCase() != 'anytls';
  }
}

class SingboxBuildPlan {
  const SingboxBuildPlan({
    required this.config,
    required this.proxyOutboundTagsByIndex,
    required this.visibleProxyOutboundCount,
    this.soleAutomaticCandidateTag,
    this.urlTestOutboundTags = const <String>[],
    this.trafficRuleOverridesByRouteIndex = const {},
    this.trafficRuleOverridesByDnsIndex = const {},
  });

  final Map<String, dynamic> config;
  final Map<int, String> proxyOutboundTagsByIndex;
  final int visibleProxyOutboundCount;

  /// The single eligible automatic candidate when there is no URLTest group.
  final String? soleAutomaticCandidateTag;
  final List<String> urlTestOutboundTags;
  final Map<int, TrafficRuleOverride> trafficRuleOverridesByRouteIndex;
  final Map<int, TrafficRuleOverride> trafficRuleOverridesByDnsIndex;
}
