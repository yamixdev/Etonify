import 'package:flutter/foundation.dart';
import 'package:meow_client/core/lowest_proxy_groups.dart';
import 'package:meow_client/l10n/generated/app_localizations.dart';
import 'package:meow_client/models/app_view_models.dart';
import 'package:meow_client/models/proxy_runtime_visual_state.dart';
import 'package:meow_client/models/server_connection_info.dart';

String homeProxyTitle(
  AppProxySummary proxy,
  AppLocalizations l10n,
  ServerConnectionInfo info,
) {
  bool hasServerName(String value) =>
      value.isNotEmpty && value.toLowerCase() != 'proxy';

  final label = proxy.displayName.trim();
  var selected = proxy.selectedChildName?.trim() ?? '';
  final protocol = info.protocol.trim().isNotEmpty
      ? info.protocol.trim()
      : proxy.type.toUpperCase();
  final fallback = [
    if (protocol.isNotEmpty && protocol != 'URLTEST') protocol,
    if (proxy.countryCode.isNotEmpty) proxy.countryCode,
  ].join(' · ');
  final confirmedName = info.name.trim();
  final serverLabel = hasServerName(confirmedName)
      ? confirmedName
      : fallback.isEmpty
      ? l10n.selectedProxyLabel
      : fallback;
  if (!isLowestProxyTag(proxy.tag)) {
    if (proxy.isGroup && hasServerName(selected) && selected != label) {
      return hasServerName(label) ? '$label · $selected' : selected;
    }
    if (proxy.isGroup &&
        selected.toLowerCase() == 'proxy' &&
        hasServerName(label) &&
        (hasServerName(confirmedName) || fallback.isNotEmpty)) {
      return '$label · $serverLabel';
    }
    return hasServerName(label) ? label : serverLabel;
  }
  final prefix = '${lowestProxyBaseLabel(proxy.tag)} · ';
  if (selected.isEmpty && label.startsWith(prefix)) {
    selected = label.substring(prefix.length).trim();
  }
  if (selected.toLowerCase() == 'proxy') selected = serverLabel;
  return selected.isEmpty
      ? l10n.proxyLowestName
      : '${l10n.proxyLowestName} · $selected';
}

@immutable
class HomeViewState {
  const HomeViewState({
    required this.connected,
    required this.connecting,
    required this.resolvingProxy,
    required this.connectionStatusLabel,
    required this.activeProfile,
    required this.activeProxy,
    required this.hideServerIp,
    required this.hapticEnabled,
    required this.speedBytesPerSecond,
    required this.trafficBytes,
    required this.brandName,
    required this.versionLabel,
    this.prereleaseVersion = false,
    this.runtimeStates,
    this.trafficListenable,
    this.activeProfileRefreshing = false,
    this.showActiveProfileRefreshAction = false,
    this.serverConnectionInfo = const ServerConnectionInfo(),
    this.serverConnectionListenable,
  });

  final bool connected;
  final bool connecting;
  final bool resolvingProxy;
  final String connectionStatusLabel;
  final AppProfileSummary? activeProfile;
  final AppProxySummary? activeProxy;
  final ProxyRuntimeVisualStore? runtimeStates;
  final bool hideServerIp;
  final bool hapticEnabled;
  final double speedBytesPerSecond;
  final double trafficBytes;
  final ValueListenable<TrafficUiSnapshot>? trafficListenable;
  final bool activeProfileRefreshing;
  final bool showActiveProfileRefreshAction;
  final ServerConnectionInfo serverConnectionInfo;
  final ValueListenable<ServerConnectionInfo>? serverConnectionListenable;
  final String brandName;
  final String versionLabel;
  final bool prereleaseVersion;
}

@immutable
class HomeViewActions {
  const HomeViewActions({
    required this.toggleConnection,
    required this.refreshLatency,
    required this.openSubscriptions,
    required this.addSubscription,
    required this.openSettings,
    required this.openChangelog,
    this.openTrafficDashboard,
    this.refreshActiveProxyIp,
    this.refreshActiveSubscription,
    this.openProxies,
    this.openProxyGroup,
    this.openServerInfo,
  });

  final VoidCallback toggleConnection;
  final VoidCallback refreshLatency;
  final VoidCallback openSubscriptions;
  final VoidCallback addSubscription;
  final VoidCallback openSettings;
  final VoidCallback openChangelog;
  final VoidCallback? openTrafficDashboard;
  final VoidCallback? refreshActiveProxyIp;
  final Future<void> Function()? refreshActiveSubscription;
  final VoidCallback? openProxies;
  final ValueChanged<String>? openProxyGroup;
  final VoidCallback? openServerInfo;
}
