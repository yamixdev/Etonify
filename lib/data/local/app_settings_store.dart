import 'dart:io' show File, InternetAddress, InternetAddressType, Platform;
import 'dart:math';
import 'dart:convert';
import 'package:meow_client/models/proxy_exclusion_rules.dart';
import 'package:meow_client/models/core_settings.dart';
import 'package:hive_ce_flutter/hive_flutter.dart';
import 'package:meow_client/core/platform/android_files_dir.dart';
import 'package:meow_client/data/local/hive_storage_diagnostics.dart';
import 'package:meow_client/data/routing/traffic_rule_override.dart';
import 'package:meow_client/data/routing/traffic_rule_preset.dart';
import 'package:meow_client/data/update/app_update_channel.dart';
import 'package:meow_client/logging/app_log_store.dart';

import 'package:meow_client/data/local/secure_hive_storage.dart';
import 'package:meow_client/platform/windows/desktop_preferences.dart';
import 'package:meow_client/core/platform/app_data_paths.dart';

enum AppThemePreference { system, light, dark, amoled }

enum HomeNavigationMode { panel, tabs }

enum BottomNavigationStyle { floating, docked }

enum TunImplementationPreference { native }

enum InboundConnectionMode { vpn, proxy }

enum SplitRoutingMode { disabled, proxySelected, bypassSelected }

enum AppUpdateInstallMode { ask, manual, auto }

enum NotificationTrafficDisplayMode { speed, total, both }

enum TlsFragmentationMode { disabled, record, fragment }

const int maxSplitRoutingPackageCount = 128;
const String defaultUrlTestUrl = 'http://cp.cloudflare.com/';
const int defaultUrlTestTimeoutSeconds = 5;
const String defaultDnsDirectPreset = 'yandex';
const String defaultDnsDirectResolver = 'udp://77.88.8.8';
const String sharedProxyDnsPreset = 'proxy_dns';
const String sharedProxyDnsResolver = 'proxy://resolver';
const String yandexDohResolver = 'https://common.dot.dns.yandex.net/dns-query';
const String defaultProxyUsername = 'etonify';
const int proxyUsernameMaxLength = 64;
const int proxyPasswordLength = 24;

bool isValidProxyUsername(String value) {
  final normalized = value.trim();
  return normalized.isNotEmpty &&
      normalized.length <= proxyUsernameMaxLength &&
      !RegExp(r'[\s:\x00-\x1F\x7F]').hasMatch(normalized);
}

String normalizeProxyUsername(String value) {
  final normalized = value.trim();
  return isValidProxyUsername(normalized) ? normalized : defaultProxyUsername;
}

bool isValidProxyPassword(String value) {
  final normalized = value.trim();
  return normalized.length >= 16 &&
      normalized.length <= 128 &&
      !RegExp(r'\s').hasMatch(normalized);
}

String generateProxyPassword([Random? random]) {
  const alphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789';
  final source = random ?? Random.secure();
  return List<String>.generate(
    proxyPasswordLength,
    (_) => alphabet[source.nextInt(alphabet.length)],
    growable: false,
  ).join();
}

String normalizeDnsResolverInput(String value) {
  final normalized = value.trim();
  if (normalized.isEmpty) {
    return normalized;
  }
  final lower = normalized.toLowerCase();
  if (lower == sharedProxyDnsResolver) return sharedProxyDnsResolver;
  if (lower.startsWith('udp://') ||
      lower.startsWith('tcp://') ||
      lower.startsWith('tls://') ||
      lower.startsWith('https://') ||
      lower == 'device://network') {
    return normalized;
  }
  if (RegExp(r'\s').hasMatch(normalized) ||
      normalized.contains('/') ||
      normalized.contains('?') ||
      normalized.contains('#') ||
      normalized.contains('@')) {
    return normalized;
  }

  final address = InternetAddress.tryParse(normalized);
  if (address?.type == InternetAddressType.IPv6) {
    return 'udp://[$normalized]';
  }

  final uri = Uri.tryParse('udp://$normalized');
  if (uri == null || uri.host.isEmpty || uri.path.isNotEmpty) {
    return normalized;
  }
  try {
    if (uri.hasPort) {
      uri.port;
    }
  } on FormatException {
    return normalized;
  }
  return 'udp://$normalized';
}

const defaultSecureDnsDirectResolver =
    'tls://1.1.1.1?server_name=one.one.one.one';
const defaultSecureDnsProxyResolver = 'https://dns.cloudflare.com/dns-query';

bool isEncryptedDnsResolver(String value) {
  final scheme = Uri.tryParse(
    normalizeDnsResolverInput(value),
  )?.scheme.toLowerCase();
  return scheme == 'tls' || scheme == 'https';
}

final RegExp _androidPackageNamePattern = RegExp(
  r'^[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z][A-Za-z0-9_]*)+$',
);

bool isAndroidPackageName(String value) {
  final normalized = value.trim();
  return normalized.length <= 255 &&
      _androidPackageNamePattern.hasMatch(normalized);
}

List<String> normalizeSplitRoutingPackages(Iterable<String> values) {
  final normalized = <String>[];
  final seen = <String>{};
  for (final package in values) {
    final value = package.trim();
    if (value.isEmpty ||
        value == 'com.etonify.meow_client' ||
        !isAndroidPackageName(value) ||
        !seen.add(value)) {
      continue;
    }
    normalized.add(value);
    if (normalized.length >= maxSplitRoutingPackageCount) {
      break;
    }
  }
  return normalized;
}

class AppSettingsState {
  const AppSettingsState({
    this.windowsModes = DesktopModePreferences.defaults,
    this.windowsPresentation = DesktopPresentationPreferences.defaults,
    this.windowsUnknown = const {},
    this.foreignPlatformNamespaces = const {},
    this.coreConfigSchemaVersion = 0,
    this.coreSettings = const CoreSettings(),
    this.coreSettingsNoticeAcknowledged = false,
    required this.onboardingCompleted,
    this.acceptedLegalVersion = '',
    this.acceptedLegalAtMillis,
    required this.activeProfileId,
    required this.selectedProxyTag,
    this.proxySort = 'source',
    this.proxyHideUnavailable = false,
    this.hideProxyChains = false,
    this.proxyExclusionsByProfile = const {},
    required this.localeCode,
    required this.themePreference,
    required this.accentColorHex,
    required this.hapticEnabled,
    this.statusNotificationEnabled = true,
    this.notificationTrafficDisplayMode = NotificationTrafficDisplayMode.speed,
    this.notificationTrafficRefreshSeconds = 2,
    required this.hideServerIp,
    this.sendHwidToProviders = true,
    this.hwidDefaultNoticeShown = true,
    required this.progressiveBlurEnabled,
    this.progressiveBlurConfigured = false,
    this.memoryLimitEnabled = false,
    this.memoryLimitWarningDismissed = false,
    this.updateInstallMode = AppUpdateInstallMode.ask,
    this.updateChannel = AppUpdateChannel.stable,
    this.tlsFragmentationMode = TlsFragmentationMode.disabled,
    this.allowUntrustedProxyCertificates = false,
    this.allowUntrustedSubscriptionCertificates = false,
    required this.vpnInboundEnabled,
    required this.vpnMtu,
    required this.vpnStrictRoute,
    required this.vpnTunImplementation,
    this.vpnEnableIpv6 = false,
    required this.proxyInboundEnabled,
    required this.proxyAllowLan,
    required this.proxyMixedListen,
    required this.proxyMixedPort,
    this.proxyUsername = defaultProxyUsername,
    this.proxyPassword = '',
    required this.dnsDirectPreset,
    required this.dnsDirectResolver,
    required this.dnsProxyPreset,
    required this.dnsProxyResolver,
    this.dnsSecureOnly = false,
    this.dnsDirectThroughProxy = false,
    required this.urlTestUrl,
    required this.urlTestIntervalSeconds,
    required this.urlTestTimeoutSeconds,
    required this.urlTestConcurrency,
    required this.urlTestUnavailableCheckIntervalSeconds,
    this.autoCheckServers = false,
    this.autoConnectOnLaunch = false,
    this.homeNavigationMode = HomeNavigationMode.panel,
    this.bottomNavigationStyle = BottomNavigationStyle.floating,
    this.autoCheckNoticeAcknowledged = false,
    required this.locationLookupLimit,
    required this.locationLookupTimeoutSeconds,
    required this.locationLookupConcurrency,
    required this.blockLeaks,
    required this.adBlockEnabled,
    required this.useRussiaRouteData,
    this.trafficRulePreset = TrafficRulePreset.none,
    this.trafficRuleOverrides = const <TrafficRuleOverride>[],
    required this.bypassLocalNetwork,
    required this.splitRoutingMode,
    required this.splitRoutingPackages,
    this.splitRoutingSchemaVersion = 0,
    this.splitRoutingResetPending = false,
    this.splitRoutingIncludedPackages = const [],
    this.splitRoutingExcludedPackages = const [],
    required this.singBoxLogLevel,
    required this.experimentalTcpFastOpen,
    required this.experimentalTcpMultiPath,
    required this.experimentalInterruptExistingConnections,
    required this.experimentalUrlTestStrictTolerance,
    this.experimentalFakeIpEnabled = false,
  });

  final DesktopModePreferences windowsModes;
  final DesktopPresentationPreferences windowsPresentation;
  final Map<String, Object?> windowsUnknown;
  final Map<String, Object?> foreignPlatformNamespaces;
  final int coreConfigSchemaVersion;
  final CoreSettings coreSettings;
  final bool coreSettingsNoticeAcknowledged;
  final bool onboardingCompleted;
  final String acceptedLegalVersion;
  final int? acceptedLegalAtMillis;
  final String activeProfileId;
  final String selectedProxyTag;
  final String proxySort;
  final bool proxyHideUnavailable;
  final bool hideProxyChains;
  final Map<String, ProxyExclusionRules> proxyExclusionsByProfile;
  final String localeCode;
  final AppThemePreference themePreference;
  final String accentColorHex; // e.g. "2D5BFF" or "default"
  final bool hapticEnabled;
  final bool statusNotificationEnabled;
  final NotificationTrafficDisplayMode notificationTrafficDisplayMode;
  final int notificationTrafficRefreshSeconds;
  final bool hideServerIp;
  final bool sendHwidToProviders;
  final bool hwidDefaultNoticeShown;
  final bool progressiveBlurEnabled;
  final bool progressiveBlurConfigured;
  final bool memoryLimitEnabled;
  final bool memoryLimitWarningDismissed;
  final AppUpdateInstallMode updateInstallMode;
  final AppUpdateChannel updateChannel;
  final TlsFragmentationMode tlsFragmentationMode;
  final bool allowUntrustedProxyCertificates;
  final bool allowUntrustedSubscriptionCertificates;
  final bool vpnInboundEnabled;
  final int vpnMtu;
  final bool vpnStrictRoute;
  final TunImplementationPreference vpnTunImplementation;
  final bool vpnEnableIpv6;
  final bool proxyInboundEnabled;
  final bool proxyAllowLan;
  final String proxyMixedListen;
  final int proxyMixedPort;
  final String proxyUsername;
  final String proxyPassword;
  final String dnsDirectPreset;
  final String dnsDirectResolver;
  final String dnsProxyPreset;
  final String dnsProxyResolver;
  final bool dnsSecureOnly;
  final bool dnsDirectThroughProxy;
  final String urlTestUrl;
  final int urlTestIntervalSeconds;
  final int urlTestTimeoutSeconds;
  final int urlTestConcurrency;
  final int urlTestUnavailableCheckIntervalSeconds;
  final bool autoCheckServers;
  final bool autoConnectOnLaunch;
  final HomeNavigationMode homeNavigationMode;
  final BottomNavigationStyle bottomNavigationStyle;
  final bool autoCheckNoticeAcknowledged;
  final int locationLookupLimit;
  final int locationLookupTimeoutSeconds;
  final int locationLookupConcurrency;
  final bool blockLeaks;
  final bool adBlockEnabled;
  final bool useRussiaRouteData;
  final TrafficRulePreset trafficRulePreset;
  final List<TrafficRuleOverride> trafficRuleOverrides;
  final bool bypassLocalNetwork;
  final SplitRoutingMode splitRoutingMode;
  final List<String> splitRoutingPackages;
  final int splitRoutingSchemaVersion;
  final bool splitRoutingResetPending;
  final List<String> splitRoutingIncludedPackages;
  final List<String> splitRoutingExcludedPackages;
  final String singBoxLogLevel;
  final bool experimentalTcpFastOpen;
  final bool experimentalTcpMultiPath;
  final bool experimentalInterruptExistingConnections;
  final bool experimentalUrlTestStrictTolerance;
  final bool experimentalFakeIpEnabled;

  AppSettingsState copyWith({
    DesktopModePreferences? windowsModes,
    DesktopPresentationPreferences? windowsPresentation,
    Map<String, Object?>? windowsUnknown,
    Map<String, Object?>? foreignPlatformNamespaces,
    int? coreConfigSchemaVersion,
    CoreSettings? coreSettings,
    bool? coreSettingsNoticeAcknowledged,
    bool? onboardingCompleted,
    String? acceptedLegalVersion,
    int? acceptedLegalAtMillis,
    String? activeProfileId,
    String? selectedProxyTag,
    String? proxySort,
    bool? proxyHideUnavailable,
    bool? hideProxyChains,
    Map<String, ProxyExclusionRules>? proxyExclusionsByProfile,
    String? localeCode,
    AppThemePreference? themePreference,
    String? accentColorHex,
    bool? hapticEnabled,
    bool? statusNotificationEnabled,
    NotificationTrafficDisplayMode? notificationTrafficDisplayMode,
    int? notificationTrafficRefreshSeconds,
    bool? hideServerIp,
    bool? sendHwidToProviders,
    bool? hwidDefaultNoticeShown,
    bool? progressiveBlurEnabled,
    bool? progressiveBlurConfigured,
    bool? memoryLimitEnabled,
    bool? memoryLimitWarningDismissed,
    AppUpdateInstallMode? updateInstallMode,
    AppUpdateChannel? updateChannel,
    TlsFragmentationMode? tlsFragmentationMode,
    bool? allowUntrustedProxyCertificates,
    bool? allowUntrustedSubscriptionCertificates,
    bool? vpnInboundEnabled,
    int? vpnMtu,
    bool? vpnStrictRoute,
    TunImplementationPreference? vpnTunImplementation,
    bool? vpnEnableIpv6,
    bool? proxyInboundEnabled,
    bool? proxyAllowLan,
    String? proxyMixedListen,
    int? proxyMixedPort,
    String? proxyUsername,
    String? proxyPassword,
    String? dnsDirectPreset,
    String? dnsDirectResolver,
    String? dnsProxyPreset,
    String? dnsProxyResolver,
    bool? dnsSecureOnly,
    bool? dnsDirectThroughProxy,
    String? urlTestUrl,
    int? urlTestIntervalSeconds,
    int? urlTestTimeoutSeconds,
    int? urlTestConcurrency,
    int? urlTestUnavailableCheckIntervalSeconds,
    bool? autoCheckServers,
    bool? autoConnectOnLaunch,
    HomeNavigationMode? homeNavigationMode,
    BottomNavigationStyle? bottomNavigationStyle,
    bool? autoCheckNoticeAcknowledged,
    int? locationLookupLimit,
    int? locationLookupTimeoutSeconds,
    int? locationLookupConcurrency,
    bool? blockLeaks,
    bool? adBlockEnabled,
    bool? useRussiaRouteData,
    TrafficRulePreset? trafficRulePreset,
    List<TrafficRuleOverride>? trafficRuleOverrides,
    bool? bypassLocalNetwork,
    SplitRoutingMode? splitRoutingMode,
    List<String>? splitRoutingPackages,
    int? splitRoutingSchemaVersion,
    bool? splitRoutingResetPending,
    List<String>? splitRoutingIncludedPackages,
    List<String>? splitRoutingExcludedPackages,
    String? singBoxLogLevel,
    bool? experimentalTcpFastOpen,
    bool? experimentalTcpMultiPath,
    bool? experimentalInterruptExistingConnections,
    bool? experimentalUrlTestStrictTolerance,
    bool? experimentalFakeIpEnabled,
  }) {
    return AppSettingsState(
      windowsModes: windowsModes ?? this.windowsModes,
      windowsPresentation: windowsPresentation ?? this.windowsPresentation,
      windowsUnknown: windowsUnknown ?? this.windowsUnknown,
      foreignPlatformNamespaces:
          foreignPlatformNamespaces ?? this.foreignPlatformNamespaces,
      coreConfigSchemaVersion:
          coreConfigSchemaVersion ?? this.coreConfigSchemaVersion,
      coreSettings: coreSettings ?? this.coreSettings,
      coreSettingsNoticeAcknowledged:
          coreSettingsNoticeAcknowledged ?? this.coreSettingsNoticeAcknowledged,
      onboardingCompleted: onboardingCompleted ?? this.onboardingCompleted,
      acceptedLegalVersion: acceptedLegalVersion ?? this.acceptedLegalVersion,
      acceptedLegalAtMillis:
          acceptedLegalAtMillis ?? this.acceptedLegalAtMillis,
      activeProfileId: activeProfileId ?? this.activeProfileId,
      selectedProxyTag: selectedProxyTag ?? this.selectedProxyTag,
      proxySort: proxySort ?? this.proxySort,
      proxyHideUnavailable: proxyHideUnavailable ?? this.proxyHideUnavailable,
      hideProxyChains: hideProxyChains ?? this.hideProxyChains,
      proxyExclusionsByProfile: proxyExclusionsByProfile == null
          ? this.proxyExclusionsByProfile
          : Map.unmodifiable(proxyExclusionsByProfile),
      localeCode: localeCode ?? this.localeCode,
      themePreference: themePreference ?? this.themePreference,
      accentColorHex: accentColorHex ?? this.accentColorHex,
      hapticEnabled: hapticEnabled ?? this.hapticEnabled,
      statusNotificationEnabled:
          statusNotificationEnabled ?? this.statusNotificationEnabled,
      notificationTrafficDisplayMode:
          notificationTrafficDisplayMode ?? this.notificationTrafficDisplayMode,
      notificationTrafficRefreshSeconds:
          notificationTrafficRefreshSeconds ??
          this.notificationTrafficRefreshSeconds,
      hideServerIp: hideServerIp ?? this.hideServerIp,
      sendHwidToProviders: sendHwidToProviders ?? this.sendHwidToProviders,
      hwidDefaultNoticeShown:
          hwidDefaultNoticeShown ?? this.hwidDefaultNoticeShown,
      progressiveBlurEnabled:
          progressiveBlurEnabled ?? this.progressiveBlurEnabled,
      progressiveBlurConfigured:
          progressiveBlurConfigured ?? this.progressiveBlurConfigured,
      memoryLimitEnabled: memoryLimitEnabled ?? this.memoryLimitEnabled,
      memoryLimitWarningDismissed:
          memoryLimitWarningDismissed ?? this.memoryLimitWarningDismissed,
      updateInstallMode: updateInstallMode ?? this.updateInstallMode,
      updateChannel: updateChannel ?? this.updateChannel,
      tlsFragmentationMode: tlsFragmentationMode ?? this.tlsFragmentationMode,
      allowUntrustedProxyCertificates:
          allowUntrustedProxyCertificates ??
          this.allowUntrustedProxyCertificates,
      allowUntrustedSubscriptionCertificates:
          allowUntrustedSubscriptionCertificates ??
          this.allowUntrustedSubscriptionCertificates,
      vpnInboundEnabled: vpnInboundEnabled ?? this.vpnInboundEnabled,
      vpnMtu: vpnMtu ?? this.vpnMtu,
      vpnStrictRoute: vpnStrictRoute ?? this.vpnStrictRoute,
      vpnTunImplementation: vpnTunImplementation ?? this.vpnTunImplementation,
      vpnEnableIpv6: vpnEnableIpv6 ?? this.vpnEnableIpv6,
      proxyInboundEnabled: proxyInboundEnabled ?? this.proxyInboundEnabled,
      proxyAllowLan: proxyAllowLan ?? this.proxyAllowLan,
      proxyMixedListen: proxyMixedListen ?? this.proxyMixedListen,
      proxyMixedPort: proxyMixedPort ?? this.proxyMixedPort,
      proxyUsername: proxyUsername ?? this.proxyUsername,
      proxyPassword: proxyPassword ?? this.proxyPassword,
      dnsDirectPreset: dnsDirectPreset ?? this.dnsDirectPreset,
      dnsDirectResolver: dnsDirectResolver ?? this.dnsDirectResolver,
      dnsProxyPreset: dnsProxyPreset ?? this.dnsProxyPreset,
      dnsProxyResolver: dnsProxyResolver ?? this.dnsProxyResolver,
      dnsSecureOnly: dnsSecureOnly ?? this.dnsSecureOnly,
      dnsDirectThroughProxy:
          dnsDirectThroughProxy ?? this.dnsDirectThroughProxy,
      urlTestUrl: urlTestUrl ?? this.urlTestUrl,
      urlTestIntervalSeconds:
          urlTestIntervalSeconds ?? this.urlTestIntervalSeconds,
      urlTestTimeoutSeconds:
          urlTestTimeoutSeconds ?? this.urlTestTimeoutSeconds,
      urlTestConcurrency: urlTestConcurrency ?? this.urlTestConcurrency,
      urlTestUnavailableCheckIntervalSeconds:
          urlTestUnavailableCheckIntervalSeconds ??
          this.urlTestUnavailableCheckIntervalSeconds,
      autoCheckServers: autoCheckServers ?? this.autoCheckServers,
      autoConnectOnLaunch: autoConnectOnLaunch ?? this.autoConnectOnLaunch,
      homeNavigationMode: homeNavigationMode ?? this.homeNavigationMode,
      bottomNavigationStyle:
          bottomNavigationStyle ?? this.bottomNavigationStyle,
      autoCheckNoticeAcknowledged:
          autoCheckNoticeAcknowledged ?? this.autoCheckNoticeAcknowledged,
      locationLookupLimit: locationLookupLimit ?? this.locationLookupLimit,
      locationLookupTimeoutSeconds:
          locationLookupTimeoutSeconds ?? this.locationLookupTimeoutSeconds,
      locationLookupConcurrency:
          locationLookupConcurrency ?? this.locationLookupConcurrency,
      blockLeaks: blockLeaks ?? this.blockLeaks,
      adBlockEnabled: adBlockEnabled ?? this.adBlockEnabled,
      useRussiaRouteData: useRussiaRouteData ?? this.useRussiaRouteData,
      trafficRulePreset: trafficRulePreset ?? this.trafficRulePreset,
      trafficRuleOverrides: trafficRuleOverrides ?? this.trafficRuleOverrides,
      bypassLocalNetwork: bypassLocalNetwork ?? this.bypassLocalNetwork,
      splitRoutingMode: splitRoutingMode ?? this.splitRoutingMode,
      splitRoutingPackages: splitRoutingPackages ?? this.splitRoutingPackages,
      splitRoutingSchemaVersion:
          splitRoutingSchemaVersion ?? this.splitRoutingSchemaVersion,
      splitRoutingResetPending:
          splitRoutingResetPending ?? this.splitRoutingResetPending,
      splitRoutingIncludedPackages:
          splitRoutingIncludedPackages ?? this.splitRoutingIncludedPackages,
      splitRoutingExcludedPackages:
          splitRoutingExcludedPackages ?? this.splitRoutingExcludedPackages,
      singBoxLogLevel: singBoxLogLevel ?? this.singBoxLogLevel,
      experimentalTcpFastOpen:
          experimentalTcpFastOpen ?? this.experimentalTcpFastOpen,
      experimentalTcpMultiPath:
          experimentalTcpMultiPath ?? this.experimentalTcpMultiPath,
      experimentalInterruptExistingConnections:
          experimentalInterruptExistingConnections ??
          this.experimentalInterruptExistingConnections,
      experimentalUrlTestStrictTolerance:
          experimentalUrlTestStrictTolerance ??
          this.experimentalUrlTestStrictTolerance,
      experimentalFakeIpEnabled:
          experimentalFakeIpEnabled ?? this.experimentalFakeIpEnabled,
    );
  }
}

abstract class AppSettingsStore {
  static const boxName = 'app_state_secure_v1';
  static const legacyBoxName = 'app_state';
  static const storageSchemaVersionKey = '__etonify_storage_schema_version__';
  static const storageSchemaVersion = 1;
  static const exportFormatVersion = 1;
  static const exportMinClientVersion = '0.2.0';

  /// Ceiling and default for concurrent URLTest probes. Builds before 0.3.7
  /// shipped `4` as both the default and a quarter of the old ceiling, so an
  /// upgraded install can hold that value without ever having opened the
  /// setting.
  static const defaultUrlTestConcurrency = 10;
  static const maximumUrlTestConcurrency = 10;
  static const _legacyDefaultUrlTestConcurrency = 4;

  /// Decide the one-shot rewrite of a stored URLTest concurrency, apart from
  /// storage I/O.
  ///
  /// Returns the replacement value, or `null` when the stored value must be
  /// kept. Once [alreadyMigrated] is set the stored number is trusted, so a
  /// user who later picks `4` deliberately keeps it.
  static int? migratedUrlTestConcurrency({
    required String? stored,
    required bool alreadyMigrated,
  }) {
    if (alreadyMigrated) return null;
    if (int.tryParse(stored?.trim() ?? '') !=
        _legacyDefaultUrlTestConcurrency) {
      return null;
    }
    return defaultUrlTestConcurrency;
  }

  static const _onboardingCompletedKey = 'onboarding_completed';
  static const _coreConfigSchemaVersionKey = 'core_config_schema_version';
  static const _coreSettingsKey = 'core_settings_v1';
  static const _coreSettingsNoticeKey = 'core_settings_notice_acknowledged';
  static const _acceptedLegalVersionKey = 'accepted_legal_version';
  static const _acceptedLegalAtMillisKey = 'accepted_legal_at_millis';
  static const _activeProfileIdKey = 'active_profile_id';
  static const _selectedProxyTagKey = 'selected_proxy_tag';
  static const _proxySortKey = 'proxy_sort';
  static const _proxyHideUnavailableKey = 'proxy_hide_unavailable';
  static const _hideProxyChainsKey = 'hide_proxy_chains';
  static const _proxyExclusionsByProfileKey = 'proxy_exclusions_by_profile';
  static const _localeCodeKey = 'locale_code';
  static const _themePreferenceKey = 'theme_preference';
  static const _accentColorHexKey = 'accent_color_hex';
  static const _hapticEnabledKey = 'haptic_enabled';
  static const _statusNotificationEnabledKey = 'status_notification_enabled';
  static const _notificationTrafficDisplayModeKey =
      'notification_traffic_display_mode';
  static const _notificationTrafficRefreshSecondsKey =
      'notification_traffic_refresh_seconds';
  static const _hideServerIpKey = 'hide_server_ip';
  static const _homeNavigationModeKey = 'home_navigation_mode';
  static const _bottomNavigationStyleKey = 'bottom_navigation_style';
  // Local consent: intentionally excluded from safeExportKeys.
  static const _sendHwidToProvidersKey = 'send_hwid_to_providers';
  static const _hwidDefaultNoticeShownKey = 'hwid_default_notice_shown';
  static const _progressiveBlurEnabledKey = 'progressive_blur_enabled';
  static const _performanceModeKey = 'performance_mode';
  static const _memoryLimitEnabledKey = 'memory_limit_enabled';
  static const _memoryLimitWarningDismissedKey =
      'memory_limit_warning_dismissed';
  static const _updateInstallModeKey = 'update_install_mode';
  static const _updateChannelKey = 'update_channel';
  static const _tlsFragmentationModeKey = 'tls_fragmentation_mode';
  static const _allowUntrustedProxyCertificatesKey =
      'allow_untrusted_proxy_certificates';
  static const _allowUntrustedSubscriptionCertificatesKey =
      'allow_untrusted_subscription_certificates';
  static const _vpnInboundEnabledKey = 'vpn_inbound_enabled';
  static const _vpnMtuKey = 'vpn_mtu';
  static const _vpnStrictRouteKey = 'vpn_strict_route';
  static const _vpnTunImplementationKey = 'vpn_tun_implementation';
  static const _vpnEnableIpv6Key = 'vpn_enable_ipv6';
  static const _proxyInboundEnabledKey = 'proxy_inbound_enabled';
  static const _proxyAllowLanKey = 'proxy_allow_lan';
  static const _proxyMixedListenKey = 'proxy_mixed_listen';
  static const _proxyMixedPortKey = 'proxy_mixed_port';
  static const _proxyUsernameKey = 'proxy_username';
  static const _proxyPasswordKey = 'proxy_password';
  static const _dnsDirectPresetKey = 'dns_direct_preset';
  static const _dnsDirectResolverKey = 'dns_direct_resolver';
  static const _dnsProxyPresetKey = 'dns_proxy_preset';
  static const _dnsProxyResolverKey = 'dns_proxy_resolver';
  static const _dnsPreferIpv6Key = 'dns_prefer_ipv6';
  static const _dnsSecureOnlyKey = 'dns_secure_only';
  static const _dnsDirectThroughProxyKey = 'dns_direct_through_proxy';
  static const _russiaDnsDirectResolverKey = 'russia_dns_direct_resolver';
  static const _urlTestUrlKey = 'urltest_url';
  static const _urlTestIntervalSecondsKey = 'urltest_interval_seconds';
  static const _urlTestTimeoutSecondsKey = 'urltest_timeout_seconds';
  static const _urlTestTimeoutDefaultMigratedKey =
      'urltest_timeout_default_migrated';
  static const _urlTestConcurrencyKey = 'urltest_concurrency';
  static const _urlTestUnavailableCheckIntervalSecondsKey =
      'urltest_unavailable_check_interval_seconds';
  // One-shot marker: intentionally excluded from safeExportKeys.
  static const _urlTestConcurrencyDefaultMigratedKey =
      'urltest_concurrency_default_migrated';
  static const _autoCheckServersKey = 'auto_check_servers';
  static const _autoConnectOnLaunchKey = 'auto_connect_on_launch';
  // Local acknowledgement: intentionally excluded from safeExportKeys.
  static const _autoCheckNoticeAcknowledgedKey =
      'auto_check_notice_acknowledged';
  static const _locationLookupLimitKey = 'location_lookup_limit';
  static const _locationLookupTimeoutSecondsKey =
      'location_lookup_timeout_seconds';
  static const _locationLookupConcurrencyKey = 'location_lookup_concurrency';
  static const _blockLeaksKey = 'block_leaks';
  static const _adBlockEnabledKey = 'ad_block_enabled';
  static const _useRussiaRouteDataKey = 'use_russia_route_data';
  static const _trafficRulePresetKey = 'traffic_rule_preset';
  static const _trafficRuleOverridesKey = 'traffic_rule_overrides';
  static const _bypassLocalNetworkKey = 'bypass_local_network';
  static const _splitRoutingModeKey = 'split_routing_mode';
  static const _splitRoutingPackagesKey = 'split_routing_packages';
  static const _splitRoutingSchemaKey = 'split_routing_schema';
  static const _splitRoutingResetPendingKey = 'split_routing_reset_pending';
  static const _splitRoutingIncludedKey = 'split_routing_included_packages';
  static const _splitRoutingExcludedKey = 'split_routing_excluded_packages';
  static const _singBoxLogLevelKey = 'singbox_log_level';
  static const _experimentalTcpFastOpenKey = 'experimental_tcp_fast_open';
  static const _experimentalTcpMultiPathKey = 'experimental_tcp_multi_path';
  static const _experimentalInterruptExistingConnectionsKey =
      'experimental_interrupt_existing_connections';
  static const _experimentalUrlTestStrictToleranceKey =
      'experimental_urltest_strict_tolerance';
  static const _experimentalFakeIpEnabledKey = 'experimental_fake_ip_enabled';

  Future<AppSettingsState> loadState();

  Future<void> saveState(AppSettingsState state);

  Future<void> close();

  static const Set<String> safeExportKeys = {
    'windows',
    'android',
    'linux',
    'macos',
    _coreSettingsKey,
    _localeCodeKey,
    _themePreferenceKey,
    _accentColorHexKey,
    _hapticEnabledKey,
    _statusNotificationEnabledKey,
    _notificationTrafficDisplayModeKey,
    _notificationTrafficRefreshSecondsKey,
    _hideServerIpKey,
    _homeNavigationModeKey,
    _bottomNavigationStyleKey,
    _proxySortKey,
    _proxyHideUnavailableKey,
    _hideProxyChainsKey,
    _memoryLimitEnabledKey,
    _memoryLimitWarningDismissedKey,
    _updateInstallModeKey,
    _updateChannelKey,
    _tlsFragmentationModeKey,
    _vpnInboundEnabledKey,
    _vpnMtuKey,
    _vpnStrictRouteKey,
    _vpnTunImplementationKey,
    _vpnEnableIpv6Key,
    _proxyInboundEnabledKey,
    _proxyAllowLanKey,
    _proxyMixedListenKey,
    _proxyMixedPortKey,
    _proxyUsernameKey,
    _dnsDirectPresetKey,
    _dnsDirectResolverKey,
    _dnsProxyPresetKey,
    _dnsProxyResolverKey,
    _dnsSecureOnlyKey,
    _dnsDirectThroughProxyKey,
    _russiaDnsDirectResolverKey,
    _urlTestUrlKey,
    _urlTestIntervalSecondsKey,
    _urlTestTimeoutSecondsKey,
    _urlTestTimeoutDefaultMigratedKey,
    _urlTestConcurrencyKey,
    _urlTestUnavailableCheckIntervalSecondsKey,
    _autoCheckServersKey,
    _autoConnectOnLaunchKey,
    _locationLookupLimitKey,
    _locationLookupTimeoutSecondsKey,
    _locationLookupConcurrencyKey,
    _blockLeaksKey,
    _adBlockEnabledKey,
    _useRussiaRouteDataKey,
    _trafficRulePresetKey,
    _trafficRuleOverridesKey,
    _bypassLocalNetworkKey,
    _splitRoutingModeKey,
    _splitRoutingPackagesKey,
    _splitRoutingIncludedKey,
    _splitRoutingExcludedKey,
    _singBoxLogLevelKey,
    _experimentalTcpFastOpenKey,
    _experimentalTcpMultiPathKey,
    _experimentalInterruptExistingConnectionsKey,
    _experimentalUrlTestStrictToleranceKey,
    _experimentalFakeIpEnabledKey,
  };

  Map<String, dynamic> stateToSafeExportMap(AppSettingsState state) {
    final map = stateToMap(state);
    return <String, dynamic>{
      for (final key in safeExportKeys)
        if (map.containsKey(key)) key: map[key],
    };
  }

  AppSettingsState mergeSafeImportMap(
    AppSettingsState current,
    Map<String, dynamic> imported,
  ) {
    final currentMap = stateToMap(current);
    final sanitized = <String, dynamic>{
      for (final entry in imported.entries)
        if (safeExportKeys.contains(entry.key)) entry.key: entry.value,
    };
    if (sanitized.containsKey(_proxySortKey) &&
        !sanitized.containsKey(_proxyHideUnavailableKey)) {
      sanitized[_proxyHideUnavailableKey] =
          sanitized[_proxySortKey]?.toString() == 'working' ? '1' : '0';
    }
    if (sanitized.containsKey(_urlTestTimeoutSecondsKey) &&
        !sanitized.containsKey(_urlTestTimeoutDefaultMigratedKey)) {
      sanitized[_urlTestTimeoutDefaultMigratedKey] = '0';
    }
    final merged = {...currentMap, ...sanitized};
    if (sanitized.containsKey(_useRussiaRouteDataKey) &&
        !sanitized.containsKey(_trafficRulePresetKey)) {
      merged.remove(_trafficRulePresetKey);
    }
    final mode = merged[_splitRoutingModeKey]?.toString();
    final bank = mode == 'proxy_selected'
        ? _splitRoutingIncludedKey
        : mode == 'bypass_selected'
        ? _splitRoutingExcludedKey
        : null;
    if (bank != null) {
      // Older backups only contained the active list. Never leave a stale bank
      // that differs from the list actually applied to Android.
      if (sanitized.containsKey(_splitRoutingPackagesKey) &&
          !sanitized.containsKey(bank)) {
        merged[bank] = sanitized[_splitRoutingPackagesKey];
      } else {
        merged[_splitRoutingPackagesKey] = merged[bank];
      }
    } else {
      merged[_splitRoutingPackagesKey] = '';
    }
    return mapState(merged);
  }

  AppSettingsState mapState(Map<String, dynamic> map) {
    bool boolValue(String key, {required bool defaultValue}) {
      final raw = map[key]?.toString();
      return raw == null ? defaultValue : raw == '1';
    }

    final exclusions = <String, ProxyExclusionRules>{};
    try {
      final raw = map[_proxyExclusionsByProfileKey];
      final decoded = raw is String ? jsonDecode(raw) : raw;
      if (decoded is Map) {
        for (final entry in decoded.entries) {
          if (entry.key is String && entry.value is Map) {
            exclusions[entry.key as String] = ProxyExclusionRules.fromMap(
              entry.value as Map,
            );
          }
        }
      }
    } on FormatException {
      // Missing/invalid old settings must not prevent startup.
    }
    final trafficRuleOverrides = _decodeTrafficRuleOverrides(
      map[_trafficRuleOverridesKey],
    );
    final storedPreset = map[_trafficRulePresetKey];
    final legacyRussiaRules = map[_useRussiaRouteDataKey]?.toString();
    final trafficRulePreset = storedPreset != null
        ? TrafficRulePreset.fromStorage(storedPreset)
        : legacyRussiaRules == null || legacyRussiaRules == '1'
        ? TrafficRulePreset.russianServicesDirect
        : TrafficRulePreset.none;
    final storedDirectPreset = map[_dnsDirectPresetKey]?.toString();
    final storedDirectResolver =
        _resolverValue(
          map[_dnsDirectResolverKey]?.toString(),
          '',
          allowSharedProxyDns: true,
        ) ??
        '';
    final legacyRussiaResolver =
        _resolverValue(map[_russiaDnsDirectResolverKey]?.toString(), '') ?? '';
    final directThroughProxy = boolValue(
      _dnsDirectThroughProxyKey,
      defaultValue: false,
    );
    // Keep an explicit direct resolver when merging the two old settings.
    final useLegacyRussiaResolver =
        trafficRulePreset == TrafficRulePreset.russianServicesDirect &&
        legacyRussiaResolver.isNotEmpty &&
        !(legacyRussiaResolver == 'device://network' && directThroughProxy) &&
        (storedDirectResolver.isEmpty ||
            (storedDirectResolver == 'udp://1.1.1.1' &&
                (storedDirectPreset == null ||
                    storedDirectPreset == 'cloudflare')));
    final directResolver = useLegacyRussiaResolver
        ? legacyRussiaResolver
        : storedDirectResolver.isEmpty
        ? defaultDnsDirectResolver
        : storedDirectResolver;
    final inferredDirectPreset = switch (directResolver) {
      sharedProxyDnsResolver => sharedProxyDnsPreset,
      defaultDnsDirectResolver => defaultDnsDirectPreset,
      yandexDohResolver => 'yandex_doh',
      'device://network' => 'device',
      'udp://1.1.1.1' => 'cloudflare',
      defaultSecureDnsDirectResolver => 'cloudflare_dot',
      defaultSecureDnsProxyResolver => 'cloudflare_doh',
      _ => 'custom',
    };
    final directPreset =
        storedDirectPreset == 'custom' &&
            !useLegacyRussiaResolver &&
            storedDirectResolver.isNotEmpty
        ? 'custom'
        : inferredDirectPreset;
    Map<String, Object?> stringMap(Object? raw) {
      if (raw is String) {
        try {
          raw = jsonDecode(raw);
        } on FormatException {
          return {};
        }
      }
      if (raw is! Map) return {};
      return {
        for (final entry in raw.entries)
          if (entry.key is String) entry.key as String: entry.value,
      };
    }

    final windows = stringMap(map['windows']);

    List<String> packageListValue(String key) {
      final raw = map[key]?.toString() ?? '';
      return normalizeSplitRoutingPackages(raw.split(RegExp(r'[\n,;]')));
    }

    // Performance modes were removed in 0.3.0 because they only changed a
    // handful of timers and made runtime behaviour harder to predict. Detect
    // the old Economy preset once so its generated values can be migrated to
    // the normal defaults instead of surviving as an invisible mode.
    final legacyEconomy = map[_performanceModeKey] == 'economy';
    final urlTestInterval = int.tryParse(
      map[_urlTestIntervalSecondsKey]?.toString() ?? '',
    );
    final urlTestTimeout = int.tryParse(
      map[_urlTestTimeoutSecondsKey]?.toString() ?? '',
    );
    final urlTestConcurrency = int.tryParse(
      map[_urlTestConcurrencyKey]?.toString() ?? '',
    );
    final unavailableCheckInterval = int.tryParse(
      map[_urlTestUnavailableCheckIntervalSecondsKey]?.toString() ?? '',
    );
    final notificationTrafficRefreshSeconds =
        (int.tryParse(
                  map[_notificationTrafficRefreshSecondsKey]?.toString() ?? '',
                ) ??
                2)
            .clamp(1, 10)
            .toInt();
    final normalizedUrlTestConcurrency =
        ((legacyEconomy &&
                    urlTestConcurrency == _legacyDefaultUrlTestConcurrency)
                ? defaultUrlTestConcurrency
                : urlTestConcurrency ?? defaultUrlTestConcurrency)
            .clamp(1, maximumUrlTestConcurrency);
    const defaultUnavailableCheckInterval = 120;
    final locationLookupConcurrency = int.tryParse(
      map[_locationLookupConcurrencyKey]?.toString() ?? '',
    );
    final locationLookupTimeout = int.tryParse(
      map[_locationLookupTimeoutSecondsKey]?.toString() ?? '',
    );

    return AppSettingsState(
      foreignPlatformNamespaces: Map<String, Object?>.unmodifiable({
        for (final key in ['android', 'linux', 'macos'])
          if (map[key] is Map) key: map[key],
      }),
      windowsModes: DesktopModePreferences.fromMap(stringMap(windows['modes'])),
      windowsPresentation: DesktopPresentationPreferences.fromMap(
        stringMap(windows['presentation']),
      ),
      windowsUnknown: Map<String, Object?>.unmodifiable({
        for (final entry in windows.entries)
          if (entry.key != 'modes' && entry.key != 'presentation')
            entry.key: entry.value,
      }),
      coreConfigSchemaVersion:
          int.tryParse(map[_coreConfigSchemaVersionKey]?.toString() ?? '') ?? 0,
      coreSettings: CoreSettings.decode(map[_coreSettingsKey]),
      coreSettingsNoticeAcknowledged: boolValue(
        _coreSettingsNoticeKey,
        defaultValue: false,
      ),
      onboardingCompleted: boolValue(
        _onboardingCompletedKey,
        defaultValue: false,
      ),
      acceptedLegalVersion:
          map[_acceptedLegalVersionKey]?.toString().trim() ?? '',
      acceptedLegalAtMillis: int.tryParse(
        map[_acceptedLegalAtMillisKey]?.toString() ?? '',
      ),
      activeProfileId: map[_activeProfileIdKey]?.toString() ?? '',
      selectedProxyTag: map[_selectedProxyTagKey]?.toString() ?? '',
      proxySort: switch (map[_proxySortKey]?.toString()) {
        'latency' => 'latency',
        'working' => 'latency',
        'name' => 'name',
        'country' => 'country',
        _ => 'source',
      },
      localeCode: map[_localeCodeKey]?.toString() ?? 'system',
      proxyExclusionsByProfile: Map.unmodifiable(exclusions),
      proxyHideUnavailable: map[_proxyHideUnavailableKey] == null
          ? map[_proxySortKey]?.toString() == 'working'
          : map[_proxyHideUnavailableKey]?.toString() == '1',
      hideProxyChains: boolValue(_hideProxyChainsKey, defaultValue: false),
      themePreference: switch (map[_themePreferenceKey]) {
        'system' => AppThemePreference.system,
        'dark' => AppThemePreference.dark,
        'light' => AppThemePreference.light,
        'amoled' => AppThemePreference.amoled,
        _ => AppThemePreference.system,
      },
      accentColorHex: map[_accentColorHexKey]?.toString() ?? 'default',
      hapticEnabled: boolValue(_hapticEnabledKey, defaultValue: true),
      statusNotificationEnabled: boolValue(
        _statusNotificationEnabledKey,
        defaultValue: true,
      ),
      notificationTrafficDisplayMode:
          switch (map[_notificationTrafficDisplayModeKey]) {
            'total' => NotificationTrafficDisplayMode.total,
            'both' => NotificationTrafficDisplayMode.both,
            _ => NotificationTrafficDisplayMode.speed,
          },
      notificationTrafficRefreshSeconds: notificationTrafficRefreshSeconds,
      hideServerIp: boolValue(_hideServerIpKey, defaultValue: false),
      homeNavigationMode: map[_homeNavigationModeKey] == 'tabs'
          ? HomeNavigationMode.tabs
          : HomeNavigationMode.panel,
      bottomNavigationStyle: map[_bottomNavigationStyleKey] == 'docked'
          ? BottomNavigationStyle.docked
          : BottomNavigationStyle.floating,
      sendHwidToProviders: boolValue(
        _sendHwidToProvidersKey,
        defaultValue: true,
      ),
      hwidDefaultNoticeShown: boolValue(
        _hwidDefaultNoticeShownKey,
        defaultValue: false,
      ),
      progressiveBlurEnabled: boolValue(
        _progressiveBlurEnabledKey,
        defaultValue: false,
      ),
      progressiveBlurConfigured: map.containsKey(_progressiveBlurEnabledKey),
      memoryLimitEnabled: boolValue(
        _memoryLimitEnabledKey,
        defaultValue: false,
      ),
      memoryLimitWarningDismissed: boolValue(
        _memoryLimitWarningDismissedKey,
        defaultValue: false,
      ),
      updateInstallMode: switch (map[_updateInstallModeKey]) {
        'manual' => AppUpdateInstallMode.manual,
        'auto' => AppUpdateInstallMode.auto,
        'ask' => AppUpdateInstallMode.ask,
        _ => AppUpdateInstallMode.ask,
      },
      updateChannel: switch (map[_updateChannelKey]) {
        'beta' => AppUpdateChannel.beta,
        _ => AppUpdateChannel.stable,
      },
      tlsFragmentationMode: switch (map[_tlsFragmentationModeKey]) {
        'record' => TlsFragmentationMode.record,
        'fragment' => TlsFragmentationMode.fragment,
        'disabled' => TlsFragmentationMode.disabled,
        _ => TlsFragmentationMode.disabled,
      },
      allowUntrustedProxyCertificates: boolValue(
        _allowUntrustedProxyCertificatesKey,
        defaultValue: false,
      ),
      allowUntrustedSubscriptionCertificates: boolValue(
        _allowUntrustedSubscriptionCertificatesKey,
        defaultValue: false,
      ),
      vpnInboundEnabled: boolValue(_vpnInboundEnabledKey, defaultValue: true),
      vpnMtu: _vpnMtuValue(map[_vpnMtuKey]),
      vpnStrictRoute: boolValue(_vpnStrictRouteKey, defaultValue: true),
      vpnTunImplementation: TunImplementationPreference.native,
      vpnEnableIpv6: boolValue(
        _vpnEnableIpv6Key,
        defaultValue: boolValue(_dnsPreferIpv6Key, defaultValue: false),
      ),
      proxyInboundEnabled: boolValue(
        _proxyInboundEnabledKey,
        defaultValue: false,
      ),
      proxyAllowLan: boolValue(_proxyAllowLanKey, defaultValue: false),
      proxyMixedListen:
          map[_proxyMixedListenKey]?.toString() ??
          (boolValue(_proxyAllowLanKey, defaultValue: false)
              ? '0.0.0.0'
              : '127.0.0.1'),
      proxyMixedPort:
          int.tryParse(map[_proxyMixedPortKey]?.toString() ?? '') ?? 1080,
      proxyUsername: normalizeProxyUsername(
        map[_proxyUsernameKey]?.toString() ?? '',
      ),
      proxyPassword: map[_proxyPasswordKey]?.toString() ?? '',
      dnsDirectPreset: directPreset,
      dnsDirectResolver: directResolver,
      dnsProxyPreset: map[_dnsProxyPresetKey]?.toString() ?? 'cloudflare',
      dnsProxyResolver:
          _resolverValue(
            map[_dnsProxyResolverKey]?.toString(),
            'https://dns.cloudflare.com/dns-query',
          ) ??
          'https://dns.cloudflare.com/dns-query',
      dnsSecureOnly: boolValue(_dnsSecureOnlyKey, defaultValue: false),
      dnsDirectThroughProxy:
          directThroughProxy && directResolver != 'device://network',
      urlTestUrl: _migrateUrlTestUrl(map[_urlTestUrlKey]?.toString()),
      urlTestIntervalSeconds:
          urlTestInterval == null ||
              const <int>{120, 180, 300, 900}.contains(urlTestInterval) ||
              (legacyEconomy && urlTestInterval == 3600)
          ? 1800
          : urlTestInterval,
      urlTestTimeoutSeconds:
          urlTestTimeout == null ||
              urlTestTimeout <= 0 ||
              (urlTestTimeout == 15 &&
                  map[_urlTestTimeoutDefaultMigratedKey]?.toString() != '1')
          ? defaultUrlTestTimeoutSeconds
          : urlTestTimeout,
      urlTestConcurrency: normalizedUrlTestConcurrency,
      urlTestUnavailableCheckIntervalSeconds:
          unavailableCheckInterval == null ||
              (legacyEconomy && unavailableCheckInterval == 10) ||
              const <int>{
                5,
                15,
                60,
                120,
                300,
              }.contains(unavailableCheckInterval)
          ? defaultUnavailableCheckInterval
          : unavailableCheckInterval.clamp(
              defaultUnavailableCheckInterval,
              3600,
            ),
      autoCheckServers: boolValue(_autoCheckServersKey, defaultValue: false),
      autoConnectOnLaunch: boolValue(
        _autoConnectOnLaunchKey,
        defaultValue: false,
      ),
      autoCheckNoticeAcknowledged: boolValue(
        _autoCheckNoticeAcknowledgedKey,
        defaultValue: false,
      ),
      locationLookupLimit: switch (int.tryParse(
        map[_locationLookupLimitKey]?.toString() ?? '',
      )) {
        null => 1,
        0 when legacyEconomy => 1,
        2 => 1,
        final value => value,
      },
      locationLookupTimeoutSeconds:
          locationLookupTimeout == null || locationLookupTimeout == 5
          ? 3
          : locationLookupTimeout,
      locationLookupConcurrency:
          locationLookupConcurrency == null ||
              locationLookupConcurrency == 2 ||
              locationLookupConcurrency == 3
          ? 1
          : locationLookupConcurrency,
      blockLeaks: boolValue(_blockLeaksKey, defaultValue: false),
      adBlockEnabled: boolValue(_adBlockEnabledKey, defaultValue: false),
      useRussiaRouteData:
          trafficRulePreset == TrafficRulePreset.russianServicesDirect,
      trafficRulePreset: trafficRulePreset,
      trafficRuleOverrides: trafficRuleOverrides,
      bypassLocalNetwork: boolValue(_bypassLocalNetworkKey, defaultValue: true),
      splitRoutingMode: switch (map[_splitRoutingModeKey]) {
        'proxy_selected' => SplitRoutingMode.proxySelected,
        'bypass_selected' => SplitRoutingMode.bypassSelected,
        'disabled' => SplitRoutingMode.disabled,
        _ => SplitRoutingMode.disabled,
      },
      splitRoutingPackages: packageListValue(_splitRoutingPackagesKey),
      splitRoutingSchemaVersion:
          int.tryParse(map[_splitRoutingSchemaKey]?.toString() ?? '') ?? 0,
      splitRoutingResetPending: boolValue(
        _splitRoutingResetPendingKey,
        defaultValue: false,
      ),
      splitRoutingIncludedPackages: packageListValue(_splitRoutingIncludedKey),
      splitRoutingExcludedPackages: packageListValue(_splitRoutingExcludedKey),
      singBoxLogLevel: map[_singBoxLogLevelKey]?.toString() ?? 'warning',
      experimentalTcpFastOpen: boolValue(
        _experimentalTcpFastOpenKey,
        defaultValue: true,
      ),
      experimentalTcpMultiPath: boolValue(
        _experimentalTcpMultiPathKey,
        defaultValue: false,
      ),
      experimentalInterruptExistingConnections: boolValue(
        _experimentalInterruptExistingConnectionsKey,
        defaultValue: true,
      ),
      experimentalUrlTestStrictTolerance: boolValue(
        _experimentalUrlTestStrictToleranceKey,
        defaultValue: true,
      ),
      experimentalFakeIpEnabled: boolValue(
        _experimentalFakeIpEnabledKey,
        defaultValue: false,
      ),
    );
  }

  int _vpnMtuValue(Object? rawValue) {
    final value = int.tryParse(rawValue?.toString() ?? '');
    if (value == null || value == 3400) {
      return 1500;
    }
    return value;
  }

  Map<String, dynamic> stateToMap(AppSettingsState state) {
    return {
      'windows': {
        ...state.windowsUnknown,
        'modes': state.windowsModes.toMap(),
        'presentation': state.windowsPresentation.toMap(),
      },
      for (final key in ['android', 'linux', 'macos'])
        if (state.foreignPlatformNamespaces.containsKey(key))
          key: state.foreignPlatformNamespaces[key],
      _coreConfigSchemaVersionKey: state.coreConfigSchemaVersion.toString(),
      _coreSettingsKey: jsonEncode(state.coreSettings.toMap()),
      _coreSettingsNoticeKey: state.coreSettingsNoticeAcknowledged ? '1' : '0',
      _onboardingCompletedKey: state.onboardingCompleted ? '1' : '0',
      _acceptedLegalVersionKey: state.acceptedLegalVersion,
      _acceptedLegalAtMillisKey: state.acceptedLegalAtMillis?.toString() ?? '',
      _activeProfileIdKey: state.activeProfileId,
      _selectedProxyTagKey: state.selectedProxyTag,
      _proxySortKey: state.proxySort,
      _proxyHideUnavailableKey: state.proxyHideUnavailable ? '1' : '0',
      _hideProxyChainsKey: state.hideProxyChains ? '1' : '0',
      _proxyExclusionsByProfileKey: jsonEncode({
        for (final entry in state.proxyExclusionsByProfile.entries)
          entry.key: entry.value.toMap(),
      }),
      _localeCodeKey: state.localeCode,
      _themePreferenceKey: state.themePreference.name,
      _accentColorHexKey: state.accentColorHex,
      _hapticEnabledKey: state.hapticEnabled ? '1' : '0',
      _statusNotificationEnabledKey: state.statusNotificationEnabled
          ? '1'
          : '0',
      _notificationTrafficDisplayModeKey:
          state.notificationTrafficDisplayMode.name,
      _notificationTrafficRefreshSecondsKey: state
          .notificationTrafficRefreshSeconds
          .toString(),
      _hideServerIpKey: state.hideServerIp ? '1' : '0',
      _homeNavigationModeKey: state.homeNavigationMode.name,
      _bottomNavigationStyleKey: state.bottomNavigationStyle.name,
      _sendHwidToProvidersKey: state.sendHwidToProviders ? '1' : '0',
      _hwidDefaultNoticeShownKey: state.hwidDefaultNoticeShown ? '1' : '0',
      _progressiveBlurEnabledKey: state.progressiveBlurEnabled ? '1' : '0',
      _memoryLimitEnabledKey: state.memoryLimitEnabled ? '1' : '0',
      _memoryLimitWarningDismissedKey: state.memoryLimitWarningDismissed
          ? '1'
          : '0',
      _updateInstallModeKey: state.updateInstallMode.name,
      _updateChannelKey: state.updateChannel.name,
      _tlsFragmentationModeKey: state.tlsFragmentationMode.name,
      _allowUntrustedProxyCertificatesKey: state.allowUntrustedProxyCertificates
          ? '1'
          : '0',
      _allowUntrustedSubscriptionCertificatesKey:
          state.allowUntrustedSubscriptionCertificates ? '1' : '0',
      _vpnInboundEnabledKey: state.vpnInboundEnabled ? '1' : '0',
      _vpnMtuKey: state.vpnMtu.toString(),
      _vpnStrictRouteKey: state.vpnStrictRoute ? '1' : '0',
      _vpnTunImplementationKey: state.vpnTunImplementation.name,
      _vpnEnableIpv6Key: state.vpnEnableIpv6 ? '1' : '0',
      _proxyInboundEnabledKey: state.proxyInboundEnabled ? '1' : '0',
      _proxyAllowLanKey: state.proxyAllowLan ? '1' : '0',
      _proxyMixedListenKey: state.proxyMixedListen,
      _proxyMixedPortKey: state.proxyMixedPort.toString(),
      _proxyUsernameKey: normalizeProxyUsername(state.proxyUsername),
      _proxyPasswordKey: state.proxyPassword,
      _dnsDirectPresetKey: state.dnsDirectPreset,
      _dnsDirectResolverKey: state.dnsDirectResolver,
      _dnsProxyPresetKey: state.dnsProxyPreset,
      _dnsProxyResolverKey: state.dnsProxyResolver,
      _dnsSecureOnlyKey: state.dnsSecureOnly ? '1' : '0',
      _dnsDirectThroughProxyKey: state.dnsDirectThroughProxy ? '1' : '0',
      _urlTestUrlKey: state.urlTestUrl,
      _urlTestIntervalSecondsKey: state.urlTestIntervalSeconds.toString(),
      _urlTestTimeoutSecondsKey: state.urlTestTimeoutSeconds.toString(),
      _urlTestTimeoutDefaultMigratedKey: '1',
      _urlTestConcurrencyKey: state.urlTestConcurrency.toString(),
      _urlTestUnavailableCheckIntervalSecondsKey: state
          .urlTestUnavailableCheckIntervalSeconds
          .toString(),
      _autoCheckServersKey: state.autoCheckServers ? '1' : '0',
      _autoConnectOnLaunchKey: state.autoConnectOnLaunch ? '1' : '0',
      _autoCheckNoticeAcknowledgedKey: state.autoCheckNoticeAcknowledged
          ? '1'
          : '0',
      _locationLookupLimitKey: state.locationLookupLimit.toString(),
      _locationLookupTimeoutSecondsKey: state.locationLookupTimeoutSeconds
          .toString(),
      _locationLookupConcurrencyKey: state.locationLookupConcurrency.toString(),
      _blockLeaksKey: state.blockLeaks ? '1' : '0',
      _adBlockEnabledKey: state.adBlockEnabled ? '1' : '0',
      _useRussiaRouteDataKey: state.useRussiaRouteData ? '1' : '0',
      _trafficRulePresetKey: state.trafficRulePreset.storageValue,
      _trafficRuleOverridesKey: jsonEncode([
        for (final rule in state.trafficRuleOverrides) rule.toJson(),
      ]),
      _bypassLocalNetworkKey: state.bypassLocalNetwork ? '1' : '0',
      _splitRoutingModeKey: switch (state.splitRoutingMode) {
        SplitRoutingMode.disabled => 'disabled',
        SplitRoutingMode.proxySelected => 'proxy_selected',
        SplitRoutingMode.bypassSelected => 'bypass_selected',
      },
      _splitRoutingPackagesKey: normalizeSplitRoutingPackages(
        state.splitRoutingPackages,
      ).join('\n'),
      _singBoxLogLevelKey: state.singBoxLogLevel,
      _splitRoutingSchemaKey: '${state.splitRoutingSchemaVersion}',
      _splitRoutingResetPendingKey: state.splitRoutingResetPending ? '1' : '0',
      _splitRoutingIncludedKey: normalizeSplitRoutingPackages(
        state.splitRoutingIncludedPackages,
      ).join('\n'),
      _splitRoutingExcludedKey: normalizeSplitRoutingPackages(
        state.splitRoutingExcludedPackages,
      ).join('\n'),
      _experimentalTcpFastOpenKey: state.experimentalTcpFastOpen ? '1' : '0',
      _experimentalTcpMultiPathKey: state.experimentalTcpMultiPath ? '1' : '0',
      _experimentalInterruptExistingConnectionsKey:
          state.experimentalInterruptExistingConnections ? '1' : '0',
      _experimentalUrlTestStrictToleranceKey:
          state.experimentalUrlTestStrictTolerance ? '1' : '0',
      _experimentalFakeIpEnabledKey: state.experimentalFakeIpEnabled
          ? '1'
          : '0',
    };
  }

  List<TrafficRuleOverride> _decodeTrafficRuleOverrides(Object? raw) {
    if (raw is String) {
      try {
        raw = jsonDecode(raw);
      } on FormatException {
        return const [];
      }
    }
    if (raw is! List) return const [];
    return List<TrafficRuleOverride>.unmodifiable(
      raw.map(TrafficRuleOverride.tryFromJson).whereType<TrafficRuleOverride>(),
    );
  }
}

class HiveAppSettingsStore extends AppSettingsStore {
  HiveAppSettingsStore._(this._box);

  final Box<dynamic> _box;
  static bool _hiveInitialized = false;

  /// Call once before [open], ideally in main() before runApp.
  static Future<void> initHive() async {
    if (_hiveInitialized) return;
    if (Platform.isAndroid) {
      final filesDir = await AndroidFilesDir.ensureInitialized();
      Hive.init('$filesDir/meow_hive');
    } else if (Platform.isWindows) {
      Hive.init(AppDataPaths.current.hiveRoot);
    } else {
      await Hive.initFlutter('meow_hive');
    }
    await SecureHiveStorage.init();
    _hiveInitialized = true;
  }

  static Future<HiveAppSettingsStore> open() async {
    // Safety: ensure Hive is initialized even if caller forgot.
    await initHive();

    // If the box is already open, just reuse it.
    if (Hive.isBoxOpen(AppSettingsStore.boxName)) {
      final box = Hive.box<dynamic>(AppSettingsStore.boxName);
      await HiveStorageDiagnostics.logBoxOnce(
        label: AppSettingsStore.boxName,
        box: box,
        openElapsed: Duration.zero,
      );
      return HiveAppSettingsStore._(box);
    }

    Box<dynamic>? openedBox;
    try {
      final stopwatch = Stopwatch()..start();
      final box = await Hive.openBox<dynamic>(
        AppSettingsStore.boxName,
        encryptionCipher: SecureHiveStorage.cipher,
        crashRecovery: !Platform.isWindows,
        compactionStrategy: shouldCompactAppSettingsBox,
      );
      openedBox = box;
      await _migrateLegacyBox(box);
      stopwatch.stop();
      await HiveStorageDiagnostics.logBoxOnce(
        label: AppSettingsStore.boxName,
        box: box,
        openElapsed: stopwatch.elapsed,
      );
      return HiveAppSettingsStore._(box);
    } catch (error, stackTrace) {
      if (openedBox?.isOpen == true) {
        try {
          await openedBox!.close();
        } catch (_) {
          /* Preserve the source failure. */
        }
      }
      AppLogStore.error(
        'settings storage',
        'Failed to open Hive settings box: $error\n$stackTrace',
      );
      rethrow;
    }
  }

  static Future<void> _migrateLegacyBox(Box<dynamic> secureBox) async {
    final storedVersion =
        (secureBox.get(AppSettingsStore.storageSchemaVersionKey) as num?)
            ?.toInt() ??
        0;
    if (storedVersion >= AppSettingsStore.storageSchemaVersion) {
      return;
    }

    if (!await Hive.boxExists(AppSettingsStore.legacyBoxName)) {
      await secureBox.put(
        AppSettingsStore.storageSchemaVersionKey,
        AppSettingsStore.storageSchemaVersion,
      );
      await secureBox.flush();
      return;
    }

    final legacyBox = Hive.isBoxOpen(AppSettingsStore.legacyBoxName)
        ? Hive.box<dynamic>(AppSettingsStore.legacyBoxName)
        : await Hive.openBox<dynamic>(
            AppSettingsStore.legacyBoxName,
            crashRecovery: !Platform.isWindows,
          );
    final journal = Platform.isWindows
        ? File('${AppDataPaths.current.stagingRoot}/settings-migration.json')
        : null;
    try {
      if (journal != null) {
        await journal.writeAsString(
          jsonEncode({
            'state': 'copying',
            'source': AppSettingsStore.legacyBoxName,
            'destination': AppSettingsStore.boxName,
            'sourceRetained': true,
          }),
          flush: true,
        );
      }
      if (legacyBox.isNotEmpty) {
        final legacyValues = Map<dynamic, dynamic>.from(legacyBox.toMap());
        final missingValues = <dynamic, dynamic>{
          for (final entry in legacyValues.entries)
            if (!secureBox.containsKey(entry.key)) entry.key: entry.value,
        };
        if (missingValues.isNotEmpty) {
          await secureBox.putAll(missingValues);
          await secureBox.flush();
        }
        if (missingValues.entries.any(
          (entry) => !_sameSettingsValue(secureBox.get(entry.key), entry.value),
        )) {
          throw StateError('Encrypted settings copy verification failed.');
        }
        if (legacyValues.keys.any((key) => !secureBox.containsKey(key))) {
          throw StateError('Encrypted settings migration was incomplete.');
        }
      }
    } finally {
      await legacyBox.close();
    }

    // Removal happens only after the encrypted copy was flushed and verified.
    if (!Platform.isWindows) {
      await Hive.deleteBoxFromDisk(AppSettingsStore.legacyBoxName);
    }
    await secureBox.put(
      AppSettingsStore.storageSchemaVersionKey,
      AppSettingsStore.storageSchemaVersion,
    );
    await secureBox.flush();
    if (journal != null) {
      await journal.writeAsString(
        jsonEncode({
          'state': 'copied',
          'source': AppSettingsStore.legacyBoxName,
          'destination': AppSettingsStore.boxName,
          'sourceRetained': true,
        }),
        flush: true,
      );
    }
  }

  @override
  Future<AppSettingsState> loadState() async {
    await _migrateUrlTestConcurrencyDefault();
    final raw = _box.toMap().map(
      (key, value) => MapEntry(key.toString(), value),
    );
    return mapState(raw);
  }

  /// Rewrites the pre-0.3.7 default probe concurrency exactly once. See
  /// [migratedUrlTestConcurrency] for the decision.
  Future<void> _migrateUrlTestConcurrencyDefault() async {
    await migrateUrlTestConcurrencyDefault(_box);
  }

  @override
  Future<void> saveState(AppSettingsState state) async {
    final map = stateToMap(state);
    final toPut = <String, dynamic>{};
    for (final entry in map.entries) {
      final current = _box.get(entry.key);
      if (!_sameSettingsValue(current, entry.value)) {
        toPut[entry.key] = entry.value;
      }
    }
    final shouldDeletePerfMode = _box.containsKey(
      AppSettingsStore._performanceModeKey,
    );
    if (shouldDeletePerfMode) {
      await _box.delete(AppSettingsStore._performanceModeKey);
    }
    if (toPut.isNotEmpty) {
      await _box.putAll(toPut);
    }
    final hasLegacyRussiaDns = _box.containsKey(
      AppSettingsStore._russiaDnsDirectResolverKey,
    );
    if (hasLegacyRussiaDns) {
      await _box.delete(AppSettingsStore._russiaDnsDirectResolverKey);
    }
    if (toPut.isNotEmpty || shouldDeletePerfMode || hasLegacyRussiaDns) {
      await _box.flush();
    }
  }

  @override
  Future<void> close() => _box.close();
}

// Hive reconstructs nested maps/lists on read; identity equality would turn
// content-identical Windows settings into a write and fsync on every save.
bool _sameSettingsValue(Object? first, Object? second) {
  if (identical(first, second)) return true;
  if (first is Map && second is Map) {
    if (first.length != second.length) return false;
    for (final entry in first.entries) {
      if (!second.containsKey(entry.key) ||
          !_sameSettingsValue(entry.value, second[entry.key])) {
        return false;
      }
    }
    return true;
  }
  if (first is List && second is List) {
    if (first.length != second.length) return false;
    for (var index = 0; index < first.length; index++) {
      if (!_sameSettingsValue(first[index], second[index])) return false;
    }
    return true;
  }
  return first == second;
}

final Expando<Future<void>> _urlTestMigrationInFlight = Expando<Future<void>>(
  'urltest concurrency migration',
);

/// Applies the one-time URLTest default migration to an already opened box.
Future<void> migrateUrlTestConcurrencyDefault(Box<dynamic> box) async {
  final inFlight = _urlTestMigrationInFlight[box];
  if (inFlight != null) {
    return inFlight;
  }
  final operation = _applyUrlTestConcurrencyDefaultMigration(box);
  _urlTestMigrationInFlight[box] = operation;
  try {
    await operation;
  } finally {
    if (identical(_urlTestMigrationInFlight[box], operation)) {
      _urlTestMigrationInFlight[box] = null;
    }
  }
}

Future<void> _applyUrlTestConcurrencyDefaultMigration(Box<dynamic> box) async {
  if (box.containsKey(AppSettingsStore._urlTestConcurrencyDefaultMigratedKey)) {
    return;
  }
  final replacement = AppSettingsStore.migratedUrlTestConcurrency(
    stored: box.get(AppSettingsStore._urlTestConcurrencyKey)?.toString(),
    alreadyMigrated: false,
  );
  if (replacement != null) {
    await box.put(AppSettingsStore._urlTestConcurrencyKey, '$replacement');
    await box.flush();
    AppLogStore.info(
      'settings storage',
      'migrated urltest concurrency '
          '${AppSettingsStore._legacyDefaultUrlTestConcurrency} -> '
          '$replacement',
    );
  }
  await box.put(AppSettingsStore._urlTestConcurrencyDefaultMigratedKey, '1');
}

/// Compacts settings box when at least 25 obsolete entries have accumulated
/// and deleted entries match or exceed active entries.
bool shouldCompactAppSettingsBox(int entries, int deletedEntries) =>
    deletedEntries >= 25 && deletedEntries >= entries;

class MemoryAppSettingsStore extends AppSettingsStore {
  MemoryAppSettingsStore([AppSettingsState? initialState])
    : _state =
          initialState ??
          const AppSettingsState(
            onboardingCompleted: false,
            activeProfileId: '',
            selectedProxyTag: '',
            localeCode: 'system',
            themePreference: AppThemePreference.system,
            accentColorHex: 'default',
            hapticEnabled: true,
            hideServerIp: false,
            progressiveBlurEnabled: false,
            progressiveBlurConfigured: false,
            memoryLimitEnabled: false,
            memoryLimitWarningDismissed: false,
            updateInstallMode: AppUpdateInstallMode.ask,
            vpnInboundEnabled: true,
            vpnMtu: 1500,
            vpnStrictRoute: true,
            vpnTunImplementation: TunImplementationPreference.native,
            vpnEnableIpv6: false,
            proxyInboundEnabled: false,
            proxyAllowLan: false,
            proxyMixedListen: '127.0.0.1',
            proxyMixedPort: 1080,
            dnsDirectPreset: defaultDnsDirectPreset,
            dnsDirectResolver: defaultDnsDirectResolver,
            dnsProxyPreset: 'cloudflare',
            dnsProxyResolver: 'https://dns.cloudflare.com/dns-query',
            urlTestUrl: defaultUrlTestUrl,
            urlTestIntervalSeconds: 1800,
            urlTestTimeoutSeconds: defaultUrlTestTimeoutSeconds,
            urlTestConcurrency: 10,
            urlTestUnavailableCheckIntervalSeconds: 120,
            locationLookupLimit: 2,
            locationLookupTimeoutSeconds: 3,
            locationLookupConcurrency: 2,
            blockLeaks: false,
            adBlockEnabled: false,
            useRussiaRouteData: false,
            trafficRulePreset: TrafficRulePreset.none,
            bypassLocalNetwork: true,
            splitRoutingMode: SplitRoutingMode.disabled,
            splitRoutingPackages: <String>[],
            singBoxLogLevel: 'warning',
            experimentalTcpFastOpen: true,
            experimentalTcpMultiPath: false,
            experimentalInterruptExistingConnections: true,
            experimentalUrlTestStrictTolerance: true,
          );

  AppSettingsState _state;

  @override
  Future<AppSettingsState> loadState() async => _state;

  @override
  Future<void> saveState(AppSettingsState state) async {
    _state = state;
  }

  @override
  Future<void> close() async {}
}

String _migrateUrlTestUrl(String? value) {
  final normalized = value?.trim() ?? '';
  if (normalized.isEmpty ||
      const <String>{
        'http://connectivitycheck.gstatic.com/generate_204',
        'https://connectivitycheck.gstatic.com/generate_204',
        'http://www.gstatic.com/generate_204',
        'https://www.gstatic.com/generate_204',
        'http://www.google.com/generate_204',
        'https://www.google.com/generate_204',
      }.contains(normalized)) {
    return defaultUrlTestUrl;
  }
  return normalized;
}

String? _resolverValue(
  String? value,
  String fallback, {
  bool allowSharedProxyDns = false,
}) {
  final normalized = normalizeDnsResolverInput(value ?? '');
  if (normalized.isEmpty) {
    return fallback;
  }
  final lower = normalized.toLowerCase();
  if ((allowSharedProxyDns && lower == sharedProxyDnsResolver) ||
      lower.startsWith('udp://') ||
      lower.startsWith('tcp://') ||
      lower.startsWith('tls://') ||
      lower.startsWith('https://') ||
      lower == 'device://network') {
    return normalized;
  }
  return fallback;
}
