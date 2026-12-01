import 'package:flutter/foundation.dart' show listEquals;
import 'package:material_ui/material_ui.dart';
import 'package:meow_client/data/local/app_settings_store.dart';
import 'package:meow_client/data/routing/traffic_rule_override.dart';
import 'package:meow_client/data/routing/traffic_rule_preset.dart';
import 'package:meow_client/data/subscription/subscription_fetcher.dart';
import 'package:meow_client/data/update/app_update_channel.dart';
import 'package:meow_client/models/core_settings.dart';
import 'package:meow_client/models/proxy_exclusion_rules.dart';
import 'package:meow_client/platform/windows/desktop_preferences.dart';

const int appSettingsDefaultUrlTestTimeoutSeconds =
    defaultUrlTestTimeoutSeconds;
const int appSettingsDefaultLocationLookupTimeoutSeconds = 3;
const int appSettingsStandardUrlTestIntervalSeconds = 1800;
const int appSettingsStandardUrlTestConcurrency = 10;
const int appSettingsStandardUrlTestUnavailableCheckIntervalSeconds = 120;
const int appSettingsStandardLocationLookupLimit = 1;
const int appSettingsStandardLocationLookupConcurrency = 1;

enum SettingsRuntimeImpact {
  uiOnly,
  runtimeFlags,
  safeCoreRestart,
  fullServiceRestart,
}

class AppSettingsImpactRegistry {
  const AppSettingsImpactRegistry._();

  static const _fullServiceRestartReasons = <String>{
    'core settings changed',
    'vpn inbound changed',
    'vpn mtu changed',
    'vpn strict route changed',
    'vpn tun implementation changed',
    'proxy inbound changed',
    'proxy allow lan changed',
    'proxy port changed',
    'inbound connection mode changed',
    'proxy credentials changed',
    'block leaks changed',
    'bypass local network changed',
    'split routing mode changed',
    'split routing packages changed',
    'split routing settings changed',
    'experimental fakeip changed',
  };

  static SettingsRuntimeImpact resolve(AppSettingsChange change) {
    if (change.configReason case final reason?) {
      return _fullServiceRestartReasons.contains(reason)
          ? SettingsRuntimeImpact.fullServiceRestart
          : SettingsRuntimeImpact.safeCoreRestart;
    }
    if (change.syncRuntimeFlags) {
      return SettingsRuntimeImpact.runtimeFlags;
    }
    return SettingsRuntimeImpact.uiOnly;
  }
}

class AppSettingsChange {
  const AppSettingsChange({
    required this.changed,
    this.configReason,
    this.refreshCachedConfig = false,
    this.refreshTheme = false,
    this.publishTraffic = false,
    this.syncRuntimeFlags = false,
    this.scheduleLocationRefresh = false,
    this.pumpLocationLookupWaiters = false,
  });

  const AppSettingsChange.none() : this(changed: false);

  final bool changed;
  final String? configReason;
  final bool refreshCachedConfig;
  final bool refreshTheme;
  final bool publishTraffic;
  final bool syncRuntimeFlags;
  final bool scheduleLocationRefresh;
  final bool pumpLocationLookupWaiters;

  SettingsRuntimeImpact get runtimeImpact =>
      AppSettingsImpactRegistry.resolve(this);
  bool get restartRuntime =>
      runtimeImpact == SettingsRuntimeImpact.safeCoreRestart ||
      runtimeImpact == SettingsRuntimeImpact.fullServiceRestart;
  bool get forceFullServiceRestart =>
      runtimeImpact == SettingsRuntimeImpact.fullServiceRestart;
}

class AppSettingsController {
  // Pass through the separate desktop namespace at this shared save boundary.
  DesktopModePreferences windowsModes = DesktopModePreferences.defaults;
  DesktopPresentationPreferences windowsPresentation =
      DesktopPresentationPreferences.defaults;
  Map<String, Object?> windowsUnknown = const {};
  int coreConfigSchemaVersion = 0;
  CoreSettings coreSettings = const CoreSettings();
  bool coreSettingsNoticeAcknowledged = false;

  AppSettingsChange setCoreSettings(CoreSettings value) {
    if (coreSettings == value) return const AppSettingsChange(changed: false);
    coreSettings = CoreSettings.fromMap(value.toMap());
    return const AppSettingsChange(
      changed: true,
      configReason: 'core settings changed',
    );
  }

  AppSettingsChange acknowledgeCoreSettingsNotice() {
    final changed = !coreSettingsNoticeAcknowledged;
    coreSettingsNoticeAcknowledged = true;
    return AppSettingsChange(changed: changed);
  }

  bool hwidDefaultNoticeShown = false;

  AppSettingsChange acknowledgeHwidDefaultNotice() {
    final changed = !hwidDefaultNoticeShown;
    hwidDefaultNoticeShown = true;
    return AppSettingsChange(changed: changed);
  }

  String localeCode = 'system';
  AppThemePreference themePreference = AppThemePreference.system;
  String accentColorHex = 'default';
  bool memoryLimitEnabled = false;
  bool memoryLimitWarningDismissed = false;
  AppUpdateInstallMode updateInstallMode = AppUpdateInstallMode.ask;
  AppUpdateChannel updateChannel = AppUpdateChannel.stable;
  TlsFragmentationMode tlsFragmentationMode = TlsFragmentationMode.disabled;
  bool allowUntrustedProxyCertificates = false;
  bool allowUntrustedSubscriptionCertificates = false;
  bool hapticEnabled = true;
  bool statusNotificationEnabled = true;
  NotificationTrafficDisplayMode notificationTrafficDisplayMode =
      NotificationTrafficDisplayMode.speed;
  int notificationTrafficRefreshSeconds = 2;
  bool hideServerIp = false;
  HomeNavigationMode homeNavigationMode = HomeNavigationMode.panel;
  BottomNavigationStyle bottomNavigationStyle = BottomNavigationStyle.floating;
  bool sendHwidToProviders = true;
  String proxySort = 'source';
  bool proxyHideUnavailable = false;
  bool hideProxyChains = false;
  Map<String, ProxyExclusionRules> proxyExclusionsByProfile = const {};
  bool progressiveBlurEnabled = false;
  bool vpnInboundEnabled = true;
  int vpnMtu = 1500;
  bool vpnStrictRoute = true;
  TunImplementationPreference vpnTunImplementation =
      TunImplementationPreference.native;
  bool vpnEnableIpv6 = false;
  bool proxyInboundEnabled = false;
  bool proxyAllowLan = false;
  String proxyMixedListen = '127.0.0.1';
  int proxyMixedPort = 1080;
  String proxyUsername = defaultProxyUsername;
  String proxyPassword = '';
  String dnsDirectPreset = 'cloudflare';
  String dnsDirectResolver = 'udp://1.1.1.1';
  String dnsProxyPreset = 'cloudflare';
  String dnsProxyResolver = 'https://dns.cloudflare.com/dns-query';
  bool dnsSecureOnly = false;
  bool dnsDirectThroughProxy = false;
  String russiaDnsDirectResolver = defaultRussiaDnsDirectResolver;
  String urlTestUrl = defaultUrlTestUrl;
  int urlTestIntervalSeconds = appSettingsStandardUrlTestIntervalSeconds;
  int urlTestTimeoutSeconds = appSettingsDefaultUrlTestTimeoutSeconds;
  int urlTestConcurrency = appSettingsStandardUrlTestConcurrency;
  int urlTestUnavailableCheckIntervalSeconds =
      appSettingsStandardUrlTestUnavailableCheckIntervalSeconds;
  bool autoCheckServers = false;
  bool autoConnectOnLaunch = false;
  bool autoCheckNoticeAcknowledged = false;
  int locationLookupLimit = appSettingsStandardLocationLookupLimit;
  int locationLookupTimeoutSeconds =
      appSettingsDefaultLocationLookupTimeoutSeconds;
  int locationLookupConcurrency = appSettingsStandardLocationLookupConcurrency;
  bool blockLeaks = false;
  bool adBlockEnabled = false;
  bool useRussiaRouteData = false;
  TrafficRulePreset trafficRulePreset = TrafficRulePreset.none;
  List<TrafficRuleOverride> _trafficRuleOverrides = const [];
  List<TrafficRuleOverride> get trafficRuleOverrides => _trafficRuleOverrides;
  bool bypassLocalNetwork = true;
  SplitRoutingMode splitRoutingMode = SplitRoutingMode.disabled;
  List<String> splitRoutingPackages = const <String>[];
  List<String> splitRoutingIncludedPackages = const [];
  List<String> splitRoutingExcludedPackages = const [];
  int splitRoutingSchemaVersion = 0;
  bool splitRoutingResetPending = false;
  String singBoxLogLevel = 'warning';
  bool experimentalTcpFastOpen = true;
  bool experimentalTcpMultiPath = false;
  bool experimentalInterruptExistingConnections = true;
  bool experimentalUrlTestStrictTolerance = true;
  bool experimentalFakeIpEnabled = false;

  ThemeMode get themeMode => switch (themePreference) {
    AppThemePreference.dark => ThemeMode.dark,
    AppThemePreference.amoled => ThemeMode.dark,
    AppThemePreference.system => ThemeMode.system,
    AppThemePreference.light => ThemeMode.light,
  };

  InboundConnectionMode get inboundConnectionMode => vpnInboundEnabled
      ? InboundConnectionMode.vpn
      : InboundConnectionMode.proxy;

  AppSettingsState toState({
    required bool onboardingCompleted,
    required String acceptedLegalVersion,
    required int? acceptedLegalAtMillis,
    required String activeProfileId,
    required String selectedProxyTag,
  }) {
    return AppSettingsState(
      windowsModes: windowsModes,
      windowsPresentation: windowsPresentation,
      windowsUnknown: windowsUnknown,
      coreConfigSchemaVersion: coreConfigSchemaVersion,
      coreSettings: coreSettings,
      coreSettingsNoticeAcknowledged: coreSettingsNoticeAcknowledged,
      onboardingCompleted: onboardingCompleted,
      acceptedLegalVersion: acceptedLegalVersion,
      acceptedLegalAtMillis: acceptedLegalAtMillis,
      activeProfileId: activeProfileId,
      selectedProxyTag: selectedProxyTag,
      proxySort: proxySort,
      proxyHideUnavailable: proxyHideUnavailable,
      hideProxyChains: hideProxyChains,
      proxyExclusionsByProfile: proxyExclusionsByProfile,
      localeCode: localeCode,
      themePreference: themePreference,
      accentColorHex: accentColorHex,
      hapticEnabled: hapticEnabled,
      statusNotificationEnabled: statusNotificationEnabled,
      notificationTrafficDisplayMode: notificationTrafficDisplayMode,
      notificationTrafficRefreshSeconds: notificationTrafficRefreshSeconds,
      hideServerIp: hideServerIp,
      homeNavigationMode: homeNavigationMode,
      bottomNavigationStyle: bottomNavigationStyle,
      sendHwidToProviders: sendHwidToProviders,
      hwidDefaultNoticeShown: hwidDefaultNoticeShown,
      progressiveBlurEnabled: progressiveBlurEnabled,
      progressiveBlurConfigured: true,
      memoryLimitEnabled: memoryLimitEnabled,
      memoryLimitWarningDismissed: memoryLimitWarningDismissed,
      updateInstallMode: updateInstallMode,
      updateChannel: updateChannel,
      tlsFragmentationMode: tlsFragmentationMode,
      allowUntrustedProxyCertificates: allowUntrustedProxyCertificates,
      allowUntrustedSubscriptionCertificates:
          allowUntrustedSubscriptionCertificates,
      vpnInboundEnabled: vpnInboundEnabled,
      vpnMtu: vpnMtu,
      vpnStrictRoute: vpnStrictRoute,
      vpnTunImplementation: vpnTunImplementation,
      vpnEnableIpv6: vpnEnableIpv6,
      proxyInboundEnabled: proxyInboundEnabled,
      proxyAllowLan: proxyAllowLan,
      proxyMixedListen: proxyMixedListen,
      proxyMixedPort: proxyMixedPort,
      proxyUsername: proxyUsername,
      proxyPassword: proxyPassword,
      dnsDirectPreset: dnsDirectPreset,
      dnsDirectResolver: dnsDirectResolver,
      dnsProxyPreset: dnsProxyPreset,
      dnsProxyResolver: dnsProxyResolver,
      dnsSecureOnly: dnsSecureOnly,
      dnsDirectThroughProxy: dnsDirectThroughProxy,
      russiaDnsDirectResolver: russiaDnsDirectResolver,
      urlTestUrl: urlTestUrl,
      urlTestIntervalSeconds: urlTestIntervalSeconds,
      urlTestTimeoutSeconds: urlTestTimeoutSeconds,
      urlTestConcurrency: urlTestConcurrency,
      urlTestUnavailableCheckIntervalSeconds:
          urlTestUnavailableCheckIntervalSeconds,
      autoCheckServers: autoCheckServers,
      autoConnectOnLaunch: autoConnectOnLaunch,
      autoCheckNoticeAcknowledged: autoCheckNoticeAcknowledged,
      locationLookupLimit: locationLookupLimit,
      locationLookupTimeoutSeconds: locationLookupTimeoutSeconds,
      locationLookupConcurrency: locationLookupConcurrency,
      blockLeaks: blockLeaks,
      adBlockEnabled: adBlockEnabled,
      useRussiaRouteData: useRussiaRouteData,
      trafficRulePreset: trafficRulePreset,
      trafficRuleOverrides: trafficRuleOverrides,
      bypassLocalNetwork: bypassLocalNetwork,
      splitRoutingMode: splitRoutingMode,
      splitRoutingPackages: splitRoutingPackages,
      splitRoutingIncludedPackages: splitRoutingIncludedPackages,
      splitRoutingExcludedPackages: splitRoutingExcludedPackages,
      splitRoutingSchemaVersion: splitRoutingSchemaVersion,
      splitRoutingResetPending: splitRoutingResetPending,
      singBoxLogLevel: singBoxLogLevel,
      experimentalTcpFastOpen: experimentalTcpFastOpen,
      experimentalTcpMultiPath: experimentalTcpMultiPath,
      experimentalInterruptExistingConnections:
          experimentalInterruptExistingConnections,
      experimentalUrlTestStrictTolerance: experimentalUrlTestStrictTolerance,
      experimentalFakeIpEnabled: experimentalFakeIpEnabled,
    );
  }

  void applyState(
    AppSettingsState state, {
    bool progressiveBlurEnabledOverride = false,
  }) {
    windowsModes = state.windowsModes;
    proxyExclusionsByProfile = state.proxyExclusionsByProfile;
    windowsPresentation = state.windowsPresentation;
    windowsUnknown = state.windowsUnknown;
    coreConfigSchemaVersion = state.coreConfigSchemaVersion;
    coreSettings = state.coreSettings;
    coreSettingsNoticeAcknowledged = state.coreSettingsNoticeAcknowledged;
    localeCode = state.localeCode;
    themePreference = state.themePreference;
    accentColorHex = normalizeAccentColorHex(state.accentColorHex);
    hapticEnabled = state.hapticEnabled;
    statusNotificationEnabled = state.statusNotificationEnabled;
    notificationTrafficDisplayMode = state.notificationTrafficDisplayMode;
    notificationTrafficRefreshSeconds = state.notificationTrafficRefreshSeconds;
    hideServerIp = state.hideServerIp;
    homeNavigationMode = state.homeNavigationMode;
    bottomNavigationStyle = state.bottomNavigationStyle;
    sendHwidToProviders = state.sendHwidToProviders;
    hwidDefaultNoticeShown = state.hwidDefaultNoticeShown;
    SubscriptionFetcher.configureHwidSharing(sendHwidToProviders);
    proxySort =
        const {'source', 'latency', 'name', 'country'}.contains(state.proxySort)
        ? state.proxySort
        : state.proxySort == 'working'
        ? 'latency'
        : 'source';
    proxyHideUnavailable =
        state.proxyHideUnavailable || state.proxySort == 'working';
    hideProxyChains = state.hideProxyChains;
    progressiveBlurEnabled = progressiveBlurEnabledOverride;
    memoryLimitEnabled = state.memoryLimitEnabled;
    memoryLimitWarningDismissed = state.memoryLimitWarningDismissed;
    updateInstallMode = state.updateInstallMode;
    updateChannel = state.updateChannel;
    tlsFragmentationMode = state.tlsFragmentationMode;
    allowUntrustedProxyCertificates = state.allowUntrustedProxyCertificates;
    allowUntrustedSubscriptionCertificates =
        state.allowUntrustedSubscriptionCertificates;
    vpnInboundEnabled = state.vpnInboundEnabled;
    vpnMtu = state.vpnMtu;
    vpnStrictRoute = state.vpnStrictRoute;
    vpnTunImplementation = state.vpnTunImplementation;
    vpnEnableIpv6 = state.vpnEnableIpv6;
    proxyInboundEnabled = state.proxyInboundEnabled;
    if (!vpnInboundEnabled && !proxyInboundEnabled) {
      vpnInboundEnabled = true;
    }
    proxyAllowLan = state.proxyAllowLan;
    proxyMixedListen = proxyAllowLan ? '0.0.0.0' : '127.0.0.1';
    proxyMixedPort = state.proxyMixedPort;
    proxyUsername = normalizeProxyUsername(state.proxyUsername);
    proxyPassword = state.proxyPassword.trim();
    if (!isValidProxyPassword(proxyPassword)) {
      proxyPassword = generateProxyPassword();
    }
    dnsDirectPreset = state.dnsDirectPreset;
    dnsDirectResolver = state.dnsDirectResolver;
    dnsProxyPreset = state.dnsProxyPreset;
    dnsProxyResolver = state.dnsProxyResolver;
    dnsSecureOnly = state.dnsSecureOnly;
    dnsDirectThroughProxy = state.dnsDirectThroughProxy;
    russiaDnsDirectResolver = normalizedRussiaDnsDirectResolver(
      state.russiaDnsDirectResolver,
    );
    _enforceSecureDnsResolvers();
    urlTestUrl = normalizedUrlTestUrl(state.urlTestUrl);
    urlTestIntervalSeconds = state.urlTestIntervalSeconds;
    urlTestTimeoutSeconds = state.urlTestTimeoutSeconds;
    urlTestConcurrency = state.urlTestConcurrency;
    urlTestUnavailableCheckIntervalSeconds =
        state.urlTestUnavailableCheckIntervalSeconds;
    autoCheckServers = state.autoCheckServers;
    autoConnectOnLaunch = state.autoConnectOnLaunch;
    autoCheckNoticeAcknowledged = state.autoCheckNoticeAcknowledged;
    locationLookupLimit = state.locationLookupLimit.clamp(0, 50).toInt();
    locationLookupTimeoutSeconds = state.locationLookupTimeoutSeconds
        .clamp(2, 30)
        .toInt();
    locationLookupConcurrency = state.locationLookupConcurrency
        .clamp(1, 60)
        .toInt();
    blockLeaks = state.blockLeaks;
    adBlockEnabled = state.adBlockEnabled;
    trafficRulePreset =
        state.trafficRulePreset == TrafficRulePreset.none &&
            state.useRussiaRouteData
        ? TrafficRulePreset.russianServicesDirect
        : state.trafficRulePreset;
    _trafficRuleOverrides = List.unmodifiable(state.trafficRuleOverrides);
    // Kept only for the legacy config builder call while profiles migrate.
    // The persisted source of truth is now trafficRulePreset.
    useRussiaRouteData =
        trafficRulePreset == TrafficRulePreset.russianServicesDirect;
    bypassLocalNetwork = state.bypassLocalNetwork;
    splitRoutingMode = state.splitRoutingMode;
    splitRoutingPackages = List<String>.from(state.splitRoutingPackages);
    splitRoutingIncludedPackages = List<String>.from(
      state.splitRoutingIncludedPackages,
    );
    splitRoutingExcludedPackages = List<String>.from(
      state.splitRoutingExcludedPackages,
    );
    if (splitRoutingMode == SplitRoutingMode.proxySelected &&
        splitRoutingIncludedPackages.isEmpty) {
      splitRoutingIncludedPackages = List<String>.from(splitRoutingPackages);
    }
    if (splitRoutingMode == SplitRoutingMode.bypassSelected &&
        splitRoutingExcludedPackages.isEmpty) {
      splitRoutingExcludedPackages = List<String>.from(splitRoutingPackages);
    }
    splitRoutingSchemaVersion = state.splitRoutingSchemaVersion;
    splitRoutingResetPending = state.splitRoutingResetPending;
    singBoxLogLevel = state.singBoxLogLevel;
    experimentalTcpFastOpen = state.experimentalTcpFastOpen;
    experimentalTcpMultiPath = state.experimentalTcpMultiPath;
    experimentalInterruptExistingConnections =
        state.experimentalInterruptExistingConnections;
    experimentalUrlTestStrictTolerance =
        state.experimentalUrlTestStrictTolerance;
    experimentalFakeIpEnabled =
        state.experimentalFakeIpEnabled &&
        vpnInboundEnabled &&
        splitRoutingMode == SplitRoutingMode.disabled;
  }

  AppSettingsChange setLocale(String value) {
    final normalized = value == 'system' ? 'system' : value;
    if (localeCode == normalized) {
      return const AppSettingsChange.none();
    }
    localeCode = normalized;
    return const AppSettingsChange(changed: true);
  }

  AppSettingsChange setThemePreference(AppThemePreference value) {
    if (themePreference == value) {
      return const AppSettingsChange.none();
    }
    themePreference = value;
    return const AppSettingsChange(changed: true);
  }

  AppSettingsChange setHapticEnabled(bool value) {
    if (hapticEnabled == value) {
      return const AppSettingsChange.none();
    }
    hapticEnabled = value;
    return const AppSettingsChange(changed: true);
  }

  AppSettingsChange setStatusNotificationEnabled(bool value) {
    if (statusNotificationEnabled == value) {
      return const AppSettingsChange.none();
    }
    statusNotificationEnabled = value;
    return const AppSettingsChange(changed: true);
  }

  AppSettingsChange setNotificationTrafficDisplayMode(
    NotificationTrafficDisplayMode value,
  ) {
    if (notificationTrafficDisplayMode == value) {
      return const AppSettingsChange.none();
    }
    notificationTrafficDisplayMode = value;
    return const AppSettingsChange(changed: true);
  }

  AppSettingsChange setNotificationTrafficRefreshSeconds(int value) {
    final normalized = value.clamp(1, 10).toInt();
    if (notificationTrafficRefreshSeconds == normalized) {
      return const AppSettingsChange.none();
    }
    notificationTrafficRefreshSeconds = normalized;
    return const AppSettingsChange(changed: true);
  }

  AppSettingsChange setHideServerIp(bool value) {
    if (hideServerIp == value) {
      return const AppSettingsChange.none();
    }
    hideServerIp = value;
    return const AppSettingsChange(changed: true, publishTraffic: true);
  }

  AppSettingsChange setSendHwidToProviders(bool value) {
    if (sendHwidToProviders == value) return const AppSettingsChange.none();
    sendHwidToProviders = value;
    SubscriptionFetcher.configureHwidSharing(value);
    return const AppSettingsChange(changed: true);
  }

  AppSettingsChange setProxySort(String value) {
    final legacyWorking = value == 'working';
    final normalized =
        const {
          'source',
          'latency',
          'working',
          'name',
          'country',
        }.contains(value)
        ? (legacyWorking ? 'latency' : value)
        : 'source';
    if (proxySort == normalized && (!legacyWorking || proxyHideUnavailable)) {
      return const AppSettingsChange.none();
    }
    proxySort = normalized;
    if (legacyWorking) proxyHideUnavailable = true;
    return const AppSettingsChange(changed: true);
  }

  AppSettingsChange setProxyHideUnavailable(bool value) {
    if (proxyHideUnavailable == value) return const AppSettingsChange.none();
    proxyHideUnavailable = value;
    return const AppSettingsChange(changed: true);
  }

  AppSettingsChange setHideProxyChains(bool value) {
    if (hideProxyChains == value) return const AppSettingsChange.none();
    hideProxyChains = value;
    return const AppSettingsChange(changed: true);
  }

  AppSettingsChange setAccentColor(String value) {
    final normalized = normalizeAccentColorHex(value);
    if (accentColorHex == normalized) {
      return const AppSettingsChange.none();
    }
    accentColorHex = normalized;
    return const AppSettingsChange(changed: true, refreshTheme: true);
  }

  AppSettingsChange setMemoryLimitEnabled(
    bool value, {
    bool warningDismissed = false,
  }) {
    if (memoryLimitEnabled == value &&
        (!warningDismissed || memoryLimitWarningDismissed)) {
      return const AppSettingsChange.none();
    }
    memoryLimitEnabled = value;
    if (warningDismissed) {
      memoryLimitWarningDismissed = true;
    }
    return const AppSettingsChange(changed: true, syncRuntimeFlags: true);
  }

  AppSettingsChange setUpdateInstallMode(AppUpdateInstallMode value) {
    if (updateInstallMode == value) {
      return const AppSettingsChange.none();
    }
    updateInstallMode = value;
    return const AppSettingsChange(changed: true);
  }

  AppSettingsChange setUpdateChannel(AppUpdateChannel value) {
    if (updateChannel == value) {
      return const AppSettingsChange.none();
    }
    updateChannel = value;
    return const AppSettingsChange(changed: true);
  }

  AppSettingsChange setVpnInboundEnabled(bool value) {
    final disableFakeIp = !value && experimentalFakeIpEnabled;
    if (vpnInboundEnabled == value && !disableFakeIp) {
      return const AppSettingsChange.none();
    }
    vpnInboundEnabled = value;
    if (disableFakeIp) {
      experimentalFakeIpEnabled = false;
    }
    if (!vpnInboundEnabled && !proxyInboundEnabled) {
      proxyInboundEnabled = true;
    }
    return const AppSettingsChange(
      changed: true,
      configReason: 'vpn inbound changed',
    );
  }

  AppSettingsChange setVpnMtu(int value) {
    if (vpnMtu == value) {
      return const AppSettingsChange.none();
    }
    vpnMtu = value;
    return const AppSettingsChange(
      changed: true,
      configReason: 'vpn mtu changed',
    );
  }

  AppSettingsChange setVpnStrictRoute(bool value) {
    if (vpnStrictRoute == value) {
      return const AppSettingsChange.none();
    }
    vpnStrictRoute = value;
    return const AppSettingsChange(
      changed: true,
      configReason: 'vpn strict route changed',
    );
  }

  AppSettingsChange setVpnTunImplementation(TunImplementationPreference value) {
    if (vpnTunImplementation == value) {
      return const AppSettingsChange.none();
    }
    vpnTunImplementation = value;
    return const AppSettingsChange(
      changed: true,
      configReason: 'vpn tun implementation changed',
    );
  }

  AppSettingsChange setProxyInboundEnabled(bool value) {
    if (proxyInboundEnabled == value) {
      return const AppSettingsChange.none();
    }
    proxyInboundEnabled = value;
    if (proxyInboundEnabled && !isValidProxyUsername(proxyUsername)) {
      proxyUsername = defaultProxyUsername;
    }
    if (proxyInboundEnabled && !isValidProxyPassword(proxyPassword)) {
      proxyPassword = generateProxyPassword();
    }
    if (!proxyInboundEnabled && !vpnInboundEnabled) {
      vpnInboundEnabled = true;
    }
    return const AppSettingsChange(
      changed: true,
      configReason: 'proxy inbound changed',
    );
  }

  AppSettingsChange setProxyAllowLan(bool value) {
    if (proxyAllowLan == value) {
      return const AppSettingsChange.none();
    }
    proxyAllowLan = value;
    proxyMixedListen = value ? '0.0.0.0' : '127.0.0.1';
    if (value && !isValidProxyUsername(proxyUsername)) {
      proxyUsername = defaultProxyUsername;
    }
    if (value && !isValidProxyPassword(proxyPassword)) {
      proxyPassword = generateProxyPassword();
    }
    return const AppSettingsChange(
      changed: true,
      configReason: 'proxy allow lan changed',
    );
  }

  AppSettingsChange setProxyMixedPort(int value) {
    if (proxyMixedPort == value) {
      return const AppSettingsChange.none();
    }
    proxyMixedPort = value;
    return const AppSettingsChange(
      changed: true,
      configReason: 'proxy port changed',
    );
  }

  AppSettingsChange setInboundConnectionMode(InboundConnectionMode value) {
    final nextVpnEnabled = value == InboundConnectionMode.vpn;
    final nextProxyEnabled = value == InboundConnectionMode.proxy;
    if (vpnInboundEnabled == nextVpnEnabled &&
        proxyInboundEnabled == nextProxyEnabled) {
      return const AppSettingsChange.none();
    }
    vpnInboundEnabled = nextVpnEnabled;
    proxyInboundEnabled = nextProxyEnabled;
    if (proxyInboundEnabled && !isValidProxyUsername(proxyUsername)) {
      proxyUsername = defaultProxyUsername;
    }
    if (proxyInboundEnabled && !isValidProxyPassword(proxyPassword)) {
      proxyPassword = generateProxyPassword();
    }
    return const AppSettingsChange(
      changed: true,
      configReason: 'inbound connection mode changed',
    );
  }

  AppSettingsChange regenerateProxyPassword() {
    proxyPassword = generateProxyPassword();
    return AppSettingsChange(
      changed: true,
      configReason: proxyInboundEnabled ? 'proxy credentials changed' : null,
    );
  }

  AppSettingsChange setProxyUsername(String value) {
    final normalized = value.trim();
    if (!isValidProxyUsername(normalized) || proxyUsername == normalized) {
      return const AppSettingsChange.none();
    }
    proxyUsername = normalized;
    return AppSettingsChange(
      changed: true,
      configReason: proxyInboundEnabled ? 'proxy credentials changed' : null,
    );
  }

  AppSettingsChange setProxyPassword(String value) {
    final normalized = value.trim();
    if (!isValidProxyPassword(normalized) || proxyPassword == normalized) {
      return const AppSettingsChange.none();
    }
    proxyPassword = normalized;
    return AppSettingsChange(
      changed: true,
      configReason: proxyInboundEnabled ? 'proxy credentials changed' : null,
    );
  }

  AppSettingsChange setDnsDirectPreset(String value) {
    if (value == 'device' && dnsDirectThroughProxy) {
      return const AppSettingsChange.none();
    }
    if (dnsDirectPreset == value) {
      return const AppSettingsChange.none();
    }
    final previousResolver = dnsDirectResolver;
    dnsDirectPreset = value;
    syncDnsPresetValue(isDirect: true);
    _enforceSecureDnsResolvers();
    return AppSettingsChange(
      changed: true,
      configReason: dnsDirectResolver == previousResolver
          ? null
          : 'dns direct preset changed',
    );
  }

  AppSettingsChange setDnsDirectResolver(String value) {
    final requested = normalizeDnsResolverInput(value);
    if (requested == 'device://network' && dnsDirectThroughProxy) {
      return const AppSettingsChange.none();
    }
    final normalized = dnsSecureOnly && !isEncryptedDnsResolver(requested)
        ? defaultSecureDnsDirectResolver
        : requested;
    if (dnsDirectResolver == normalized) {
      return const AppSettingsChange.none();
    }
    dnsDirectResolver = normalized;
    return const AppSettingsChange(
      changed: true,
      configReason: 'dns direct resolver changed',
    );
  }

  AppSettingsChange setDnsProxyPreset(String value) {
    if (value == 'device') return const AppSettingsChange.none();
    if (dnsProxyPreset == value) {
      return const AppSettingsChange.none();
    }
    final previousResolver = dnsProxyResolver;
    dnsProxyPreset = value;
    syncDnsPresetValue(isDirect: false);
    _enforceSecureDnsResolvers();
    return AppSettingsChange(
      changed: true,
      configReason: dnsProxyResolver == previousResolver
          ? null
          : 'dns proxy preset changed',
    );
  }

  AppSettingsChange setDnsProxyResolver(String value) {
    final requested = normalizeDnsResolverInput(value);
    if (requested == 'device://network') return const AppSettingsChange.none();
    final normalized = dnsSecureOnly && !isEncryptedDnsResolver(requested)
        ? defaultSecureDnsProxyResolver
        : requested;
    if (dnsProxyResolver == normalized) {
      return const AppSettingsChange.none();
    }
    dnsProxyResolver = normalized;
    return const AppSettingsChange(
      changed: true,
      configReason: 'dns proxy resolver changed',
    );
  }

  AppSettingsChange setVpnEnableIpv6(bool value) {
    if (vpnEnableIpv6 == value) {
      return const AppSettingsChange.none();
    }
    vpnEnableIpv6 = value;
    return const AppSettingsChange(
      changed: true,
      configReason: 'vpn ipv6 support changed',
    );
  }

  AppSettingsChange setDnsSecureOnly(bool value) {
    if (dnsSecureOnly == value) {
      return const AppSettingsChange.none();
    }
    dnsSecureOnly = value;
    _enforceSecureDnsResolvers();
    return const AppSettingsChange(
      changed: true,
      configReason: 'secure DNS policy changed',
    );
  }

  AppSettingsChange setDnsDirectThroughProxy(bool value) {
    if (value &&
        normalizeDnsResolverInput(dnsDirectResolver) == 'device://network') {
      return const AppSettingsChange.none();
    }
    if (dnsDirectThroughProxy == value) {
      return const AppSettingsChange.none();
    }
    dnsDirectThroughProxy = value;
    return const AppSettingsChange(
      changed: true,
      configReason: 'direct DNS detour changed',
    );
  }

  AppSettingsChange setRussiaDnsDirectResolver(String value) {
    final normalized = normalizedRussiaDnsDirectResolver(value);
    if (russiaDnsDirectResolver == normalized) {
      return const AppSettingsChange.none();
    }
    russiaDnsDirectResolver = normalized;
    return const AppSettingsChange(
      changed: true,
      configReason: 'russia dns direct resolver changed',
    );
  }

  AppSettingsChange setUrlTestUrl(String value) {
    final normalized = normalizedUrlTestUrl(value);
    if (urlTestUrl == normalized) {
      return const AppSettingsChange.none();
    }
    urlTestUrl = normalized;
    return const AppSettingsChange(
      changed: true,
      configReason: 'urltest url changed',
    );
  }

  AppSettingsChange setUrlTestIntervalSeconds(int value) {
    final normalized = value <= 0
        ? appSettingsStandardUrlTestIntervalSeconds
        : value;
    if (urlTestIntervalSeconds == normalized) {
      return const AppSettingsChange.none();
    }
    urlTestIntervalSeconds = normalized;
    return const AppSettingsChange(
      changed: true,
      configReason: 'urltest interval changed',
    );
  }

  AppSettingsChange setUrlTestTimeoutSeconds(int value) {
    final normalized = value <= 0
        ? appSettingsDefaultUrlTestTimeoutSeconds
        : value;
    if (urlTestTimeoutSeconds == normalized) {
      return const AppSettingsChange.none();
    }
    urlTestTimeoutSeconds = normalized;
    return const AppSettingsChange(
      changed: true,
      configReason: 'urltest timeout changed',
    );
  }

  AppSettingsChange setUrlTestConcurrency(int value) {
    const fallback = appSettingsStandardUrlTestConcurrency;
    final normalized = (value <= 0 ? fallback : value).clamp(1, 10);
    if (urlTestConcurrency == normalized) {
      return const AppSettingsChange.none();
    }
    urlTestConcurrency = normalized;
    return const AppSettingsChange(
      changed: true,
      configReason: 'urltest concurrency changed',
    );
  }

  AppSettingsChange setUrlTestUnavailableCheckIntervalSeconds(int value) {
    const fallback = appSettingsStandardUrlTestUnavailableCheckIntervalSeconds;
    final normalized = (value <= 0 ? fallback : value).clamp(120, 3600);
    if (urlTestUnavailableCheckIntervalSeconds == normalized) {
      return const AppSettingsChange.none();
    }
    urlTestUnavailableCheckIntervalSeconds = normalized;
    return const AppSettingsChange(
      changed: true,
      configReason: 'urltest unavailable check interval changed',
    );
  }

  AppSettingsChange setAutoCheckServers(bool value) {
    if (autoCheckServers == value) {
      return const AppSettingsChange.none();
    }
    autoCheckServers = value;
    return const AppSettingsChange(changed: true);
  }

  AppSettingsChange setAutoConnectOnLaunch(bool value) {
    if (autoConnectOnLaunch == value) {
      return const AppSettingsChange.none();
    }
    autoConnectOnLaunch = value;
    return const AppSettingsChange(changed: true);
  }

  AppSettingsChange setHomeNavigationMode(HomeNavigationMode value) {
    if (homeNavigationMode == value) return const AppSettingsChange.none();
    homeNavigationMode = value;
    return const AppSettingsChange(changed: true);
  }

  AppSettingsChange setBottomNavigationStyle(BottomNavigationStyle value) {
    if (bottomNavigationStyle == value) return const AppSettingsChange.none();
    bottomNavigationStyle = value;
    return const AppSettingsChange(changed: true);
  }

  AppSettingsChange acknowledgeAutoCheckNotice() {
    final changed = !autoCheckNoticeAcknowledged;
    autoCheckNoticeAcknowledged = true;
    return AppSettingsChange(changed: changed);
  }

  AppSettingsChange setLocationLookupLimit(int value) {
    final normalized = value.clamp(0, 50).toInt();
    if (locationLookupLimit == normalized) {
      return const AppSettingsChange.none();
    }
    locationLookupLimit = normalized;
    return const AppSettingsChange(
      changed: true,
      scheduleLocationRefresh: true,
    );
  }

  AppSettingsChange setLocationLookupTimeoutSeconds(int value) {
    final normalized = value.clamp(2, 30).toInt();
    if (locationLookupTimeoutSeconds == normalized) {
      return const AppSettingsChange.none();
    }
    locationLookupTimeoutSeconds = normalized;
    return const AppSettingsChange(
      changed: true,
      scheduleLocationRefresh: true,
    );
  }

  AppSettingsChange setLocationLookupConcurrency(int value) {
    final normalized = value.clamp(1, 60).toInt();
    if (locationLookupConcurrency == normalized) {
      return const AppSettingsChange.none();
    }
    locationLookupConcurrency = normalized;
    return const AppSettingsChange(
      changed: true,
      pumpLocationLookupWaiters: true,
      scheduleLocationRefresh: true,
    );
  }

  AppSettingsChange setBlockLeaks(bool value) {
    if (blockLeaks == value) {
      return const AppSettingsChange.none();
    }
    blockLeaks = value;
    return const AppSettingsChange(
      changed: true,
      configReason: 'block leaks changed',
    );
  }

  AppSettingsChange setAdBlockEnabled(bool value) {
    if (adBlockEnabled == value) {
      return const AppSettingsChange.none();
    }
    adBlockEnabled = value;
    return const AppSettingsChange(
      changed: true,
      configReason: 'adblock changed',
      refreshCachedConfig: true,
    );
  }

  AppSettingsChange setRussiaRouteDataEnabled(bool value) {
    return setTrafficRulePreset(
      value ? TrafficRulePreset.russianServicesDirect : TrafficRulePreset.none,
    );
  }

  AppSettingsChange setTrafficRulePreset(TrafficRulePreset value) {
    if (trafficRulePreset == value) {
      return const AppSettingsChange.none();
    }
    trafficRulePreset = value;
    useRussiaRouteData = value == TrafficRulePreset.russianServicesDirect;
    return const AppSettingsChange(
      changed: true,
      configReason: 'traffic rule preset changed',
    );
  }

  AppSettingsChange setTrafficRuleOverrides(List<TrafficRuleOverride> value) {
    if (listEquals(trafficRuleOverrides, value)) {
      return const AppSettingsChange.none();
    }
    _trafficRuleOverrides = List.unmodifiable(value);
    return const AppSettingsChange(
      changed: true,
      configReason: 'traffic rule overrides changed',
    );
  }

  AppSettingsChange setBypassLocalNetwork(bool value) {
    if (bypassLocalNetwork == value) {
      return const AppSettingsChange.none();
    }
    bypassLocalNetwork = value;
    return const AppSettingsChange(
      changed: true,
      configReason: 'bypass local network changed',
    );
  }

  AppSettingsChange setSplitRoutingMode(SplitRoutingMode value) {
    final disableFakeIp =
        value != SplitRoutingMode.disabled && experimentalFakeIpEnabled;
    if (splitRoutingMode == value && !disableFakeIp) {
      return const AppSettingsChange.none();
    }
    splitRoutingMode = value;
    splitRoutingPackages = switch (value) {
      SplitRoutingMode.disabled => const [],
      SplitRoutingMode.proxySelected => List<String>.from(
        splitRoutingIncludedPackages,
      ),
      SplitRoutingMode.bypassSelected => List<String>.from(
        splitRoutingExcludedPackages,
      ),
    };
    if (disableFakeIp) {
      experimentalFakeIpEnabled = false;
    }
    return const AppSettingsChange(
      changed: true,
      configReason: 'split routing mode changed',
    );
  }

  AppSettingsChange setSplitRoutingSettings({
    required SplitRoutingMode mode,
    required List<String> included,
    required List<String> excluded,
  }) {
    final nextIncluded = normalizeSplitRoutingPackages(included);
    final nextExcluded = normalizeSplitRoutingPackages(excluded);
    final active = switch (mode) {
      SplitRoutingMode.disabled => const <String>[],
      SplitRoutingMode.proxySelected => nextIncluded,
      SplitRoutingMode.bypassSelected => nextExcluded,
    };
    if (mode != SplitRoutingMode.disabled && active.isEmpty) {
      throw StateError(
        'Select at least one application before enabling split routing',
      );
    }
    if (splitRoutingMode == mode &&
        splitRoutingIncludedPackages.join('\n') == nextIncluded.join('\n') &&
        splitRoutingExcludedPackages.join('\n') == nextExcluded.join('\n')) {
      return const AppSettingsChange.none();
    }
    final runtimeChanged =
        splitRoutingMode != mode ||
        splitRoutingPackages.join('\n') != active.join('\n');
    splitRoutingIncludedPackages = nextIncluded;
    splitRoutingExcludedPackages = nextExcluded;
    splitRoutingMode = mode;
    splitRoutingPackages = active;
    splitRoutingSchemaVersion = 1;
    if (mode != SplitRoutingMode.disabled) experimentalFakeIpEnabled = false;
    return AppSettingsChange(
      changed: true,
      configReason: runtimeChanged ? 'split routing settings changed' : null,
    );
  }

  AppSettingsChange setSplitRoutingPackages(List<String> value) {
    final normalized = normalizeSplitRoutingPackages(value);
    if (splitRoutingPackages.join('\n') == normalized.join('\n')) {
      return const AppSettingsChange.none();
    }
    splitRoutingPackages = normalized;
    if (splitRoutingMode == SplitRoutingMode.proxySelected) {
      splitRoutingIncludedPackages = normalized;
    } else if (splitRoutingMode == SplitRoutingMode.bypassSelected) {
      splitRoutingExcludedPackages = normalized;
    }
    return const AppSettingsChange(
      changed: true,
      configReason: 'split routing packages changed',
    );
  }

  AppSettingsChange setSingBoxLogLevel(String value) {
    final normalized = value.trim().toLowerCase();
    if (normalized.isEmpty || singBoxLogLevel == normalized) {
      return const AppSettingsChange.none();
    }
    singBoxLogLevel = normalized;
    return const AppSettingsChange(changed: true);
  }

  AppSettingsChange setExperimentalTcpFastOpen(bool value) {
    if (experimentalTcpFastOpen == value) {
      return const AppSettingsChange.none();
    }
    experimentalTcpFastOpen = value;
    return const AppSettingsChange(
      changed: true,
      configReason: 'experimental tcp fast open changed',
    );
  }

  AppSettingsChange setExperimentalTcpMultiPath(bool value) {
    if (experimentalTcpMultiPath == value) {
      return const AppSettingsChange.none();
    }
    experimentalTcpMultiPath = value;
    return const AppSettingsChange(
      changed: true,
      configReason: 'experimental tcp multipath changed',
    );
  }

  AppSettingsChange setExperimentalInterruptExistingConnections(bool value) {
    if (experimentalInterruptExistingConnections == value) {
      return const AppSettingsChange.none();
    }
    experimentalInterruptExistingConnections = value;
    return const AppSettingsChange(
      changed: true,
      configReason: 'experimental interrupt existing connections changed',
    );
  }

  AppSettingsChange setExperimentalUrlTestStrictTolerance(bool value) {
    if (experimentalUrlTestStrictTolerance == value) {
      return const AppSettingsChange.none();
    }
    experimentalUrlTestStrictTolerance = value;
    return const AppSettingsChange(
      changed: true,
      configReason: 'experimental urltest strict tolerance changed',
    );
  }

  AppSettingsChange setExperimentalFakeIpEnabled(bool value) {
    final normalized =
        value &&
        vpnInboundEnabled &&
        splitRoutingMode == SplitRoutingMode.disabled;
    if (experimentalFakeIpEnabled == normalized) {
      return const AppSettingsChange.none();
    }
    experimentalFakeIpEnabled = normalized;
    return const AppSettingsChange(
      changed: true,
      configReason: 'experimental fakeip changed',
    );
  }

  AppSettingsChange setTlsFragmentationMode(TlsFragmentationMode value) {
    if (tlsFragmentationMode == value) {
      return const AppSettingsChange.none();
    }
    tlsFragmentationMode = value;
    return const AppSettingsChange(
      changed: true,
      configReason: 'tls fragmentation mode changed',
    );
  }

  AppSettingsChange setAllowUntrustedProxyCertificates(bool value) {
    if (allowUntrustedProxyCertificates == value) {
      return const AppSettingsChange.none();
    }
    allowUntrustedProxyCertificates = value;
    return const AppSettingsChange(
      changed: true,
      configReason: 'proxy TLS certificate verification changed',
    );
  }

  AppSettingsChange setAllowUntrustedSubscriptionCertificates(bool value) {
    if (allowUntrustedSubscriptionCertificates == value) {
      return const AppSettingsChange.none();
    }
    allowUntrustedSubscriptionCertificates = value;
    return const AppSettingsChange(changed: true);
  }

  void syncDnsPresetValue({required bool isDirect}) {
    const directPresets = {
      'device': 'device://network',
      'cloudflare': 'udp://1.1.1.1',
      'cloudflare_dot': defaultSecureDnsDirectResolver,
      'cloudflare_doh': 'https://dns.cloudflare.com/dns-query',
    };
    const proxyPresets = {
      'device': 'device://network',
      'cloudflare': 'udp://1.1.1.1',
      'cloudflare_dot': defaultSecureDnsDirectResolver,
      'cloudflare_doh': 'https://dns.cloudflare.com/dns-query',
    };
    final preset = isDirect ? dnsDirectPreset : dnsProxyPreset;
    if (preset == 'custom') {
      return;
    }
    final value = isDirect ? directPresets[preset] : proxyPresets[preset];
    if (value == null) {
      return;
    }
    if (isDirect) {
      dnsDirectResolver = value;
    } else {
      dnsProxyResolver = value;
    }
  }

  void _enforceSecureDnsResolvers() {
    if (!dnsSecureOnly) {
      return;
    }
    if (!isEncryptedDnsResolver(dnsDirectResolver) ||
        dnsDirectPreset == 'device' ||
        dnsDirectPreset == 'cloudflare') {
      dnsDirectPreset = 'cloudflare_dot';
      dnsDirectResolver = defaultSecureDnsDirectResolver;
    }
    if (!isEncryptedDnsResolver(dnsProxyResolver) ||
        dnsProxyPreset == 'device' ||
        dnsProxyPreset == 'cloudflare') {
      dnsProxyPreset = 'cloudflare_doh';
      dnsProxyResolver = defaultSecureDnsProxyResolver;
    }
    if (!isEncryptedDnsResolver(russiaDnsDirectResolver)) {
      russiaDnsDirectResolver = defaultSecureDnsDirectResolver;
    }
  }

  /// Stored accents are either the sentinel or six hex digits with no marker.
  ///
  /// Anything else has to be rejected here rather than at the theme, which
  /// parses the value with `int.tryParse(..., radix: 16)` and would fold
  /// surplus digits into a different color instead of failing.
  static String normalizeAccentColorHex(String value) => switch (value) {
    'dynamic-2' || 'dynamic-3' => 'default',
    _ when _accentColorHexPattern.hasMatch(value) => value,
    _ => 'default',
  };

  static final RegExp _accentColorHexPattern = RegExp(r'^[0-9a-fA-F]{6}$');

  static String normalizedUrlTestUrl(String value) {
    final normalized = value.trim();
    return normalized.isEmpty ? defaultUrlTestUrl : normalized;
  }

  static String normalizedRussiaDnsDirectResolver(String value) {
    final normalized = normalizeDnsResolverInput(value);
    return normalized.isEmpty ? defaultRussiaDnsDirectResolver : normalized;
  }
}
