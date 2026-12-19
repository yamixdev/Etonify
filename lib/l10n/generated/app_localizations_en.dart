// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for English (`en`).
class AppLocalizationsEn extends AppLocalizations {
  AppLocalizationsEn([String locale = 'en']) : super(locale);

  @override
  String get homeTabTitle => 'Home';

  @override
  String get generalAppearanceTitle => 'Appearance';

  @override
  String get generalAppearanceSummary =>
      'Language, theme, accent and home navigation';

  @override
  String get generalStartupTitle => 'Startup and controls';

  @override
  String get generalStartupSummary =>
      'Automatic connection, VPN tile and vibration';

  @override
  String get generalBackgroundTitle => 'Background activity';

  @override
  String get generalBackgroundSummary =>
      'Battery optimization and subscription updates';

  @override
  String get generalPrivacyTitle => 'Privacy';

  @override
  String get generalPrivacySummary =>
      'Server addresses and device identification';

  @override
  String get homeNavigationTitle => 'Home navigation';

  @override
  String get navigationGalleryTitle => 'Navigation';

  @override
  String get navigationGalleryDocked => 'Bottom navigation';

  @override
  String get navigationGalleryFloating => 'Floating navigation';

  @override
  String get navigationExperimentalBadge => 'Experimental';

  @override
  String get homeNavigationPanel => 'Sliding panel';

  @override
  String get homeNavigationTabs => 'Bottom tabs';

  @override
  String get bottomNavigationStyleTitle => 'Bottom bar style';

  @override
  String get bottomNavigationStyleFloating => 'Floating';

  @override
  String get bottomNavigationStyleDocked => 'Docked';

  @override
  String get coreConfigActive => 'Active';

  @override
  String get coreConfigUntrackedDescription =>
      'The core is running. This app session has no record of its configuration startup.';

  @override
  String get experimentalNetworkSection => 'Network';

  @override
  String get experimentalSelectionSection => 'Server selection';

  @override
  String get experimentalMemorySection => 'Memory';

  @override
  String get subscriptionCustomInterval => 'Custom interval';

  @override
  String get subscriptionIntervalValue => 'Interval';

  @override
  String get subscriptionIntervalHours => 'Hours';

  @override
  String get subscriptionIntervalDays => 'Days';

  @override
  String get subscriptionIntervalError =>
      'Enter a whole number from 1 hour to 365 days.';

  @override
  String get subscriptionShareGroup => 'Share group';

  @override
  String get subscriptionShareFailed =>
      'Could not share the server or group. A required proxy may be unavailable. Refresh the profile and try again.';

  @override
  String get subscriptionGroupAutomatic => 'Auto-select';

  @override
  String get subscriptionGroupSelector => 'Server group';

  @override
  String get subscriptionExportJson => 'Export JSON';

  @override
  String get subscriptionAllServers => 'All servers';

  @override
  String get subscriptionShowGroupMembers => 'Show servers inside groups';

  @override
  String get subscriptionProviderProfileUnsupported =>
      'The VPN core cannot apply the routing rules of this profile.';

  @override
  String get subscriptionProviderManualNodeHint =>
      'This profile has unsupported routing or balancing rules. Choose a server to connect manually using Etonify’s routing rules.';

  @override
  String get subscriptionAdvancedSettings => 'Advanced settings';

  @override
  String get subscriptionSearchServers => 'Search by name, protocol or address';

  @override
  String get subscriptionClearSearch => 'Clear search';

  @override
  String get subscriptionNoServersFound => 'No servers found';

  @override
  String get subscriptionServersLoadFailed =>
      'Could not load the server list. Try again.';

  @override
  String get subscriptionExportFailed => 'Could not export the profile.';

  @override
  String get subscriptionServersChanged =>
      'This server was removed from the profile. Reopen the list.';

  @override
  String get subscriptionRefreshInterval => 'Refresh interval';

  @override
  String get subscriptionMoveUp => 'Move up';

  @override
  String get subscriptionLocalFile => 'Imported file';

  @override
  String get subscriptionCopy => 'Copy';

  @override
  String get subscriptionErrorOffline =>
      'No network connection. Connect to Wi-Fi or mobile data and try again.';

  @override
  String get subscriptionBackgroundTitle =>
      'Update subscriptions in the background';

  @override
  String get subscriptionBackgroundDescription =>
      'Only subscriptions with auto-update enabled. Changes apply the next time you open the app.';

  @override
  String get autoConnectOnLaunchTitle => 'Connect on launch';

  @override
  String get autoConnectOnLaunchDescription =>
      'Start the VPN with the last selected server when the app opens.';

  @override
  String get quickSettingsTileTitle => 'Add VPN tile to Quick Settings';

  @override
  String get quickSettingsTileDescription =>
      'Connect or disconnect without opening the app.';

  @override
  String get quickSettingsTileManualHint =>
      'Edit Quick Settings and drag the Etonify tile into place.';

  @override
  String get quickSettingsTileAlreadyAdded =>
      'The Etonify tile is already added.';

  @override
  String get quickSettingsTileAddFailed =>
      'Could not add the tile. Try adding it from Quick Settings edit mode.';

  @override
  String get subscriptionReportTitle => 'Subscription updates';

  @override
  String get subscriptionReportEmpty => 'No automatic updates yet.';

  @override
  String get subscriptionReportDetails => 'Details';

  @override
  String get subscriptionReportSuccess => 'Updated';

  @override
  String get subscriptionReportBackground => 'Downloaded in the background';

  @override
  String subscriptionReportSummary(int success, int failed) {
    return 'Profiles updated: $success. Errors: $failed.';
  }

  @override
  String get subscriptionBackgroundSaveError =>
      'Could not schedule background updates. Try again.';

  @override
  String get coreSettingsNatIndependent => 'Independent of destination';

  @override
  String get coreSettingsNatAddress => 'By address';

  @override
  String get coreSettingsNatAddressPort => 'By address and port';

  @override
  String get coreSettingsChooseServer => 'Choose a server';

  @override
  String get coreSettingsMuxConnections => 'Maximum connections';

  @override
  String get coreSettingsMuxMinStreams => 'Streams before a new connection';

  @override
  String get coreSettingsTitle => 'Core settings';

  @override
  String get coreSettingsNoticeTitle => 'Before changing these settings';

  @override
  String get coreSettingsNotice =>
      'These parameters usually do not need changing. Unsuitable values can interrupt connections or increase battery and data use. Change one parameter at a time. Use the reset button at the top right to restore defaults.';

  @override
  String get coreSettingsContinue => 'Continue';

  @override
  String get coreSettingsDefault => 'Default';

  @override
  String get coreSettingsOff => 'Off';

  @override
  String get coreSettingsOn => 'On';

  @override
  String get coreSettingsManual => 'Manual';

  @override
  String get coreSettingsAuto => 'Auto';

  @override
  String get coreSettingsApply => 'Apply';

  @override
  String get coreSettingsApplying => 'Checking and applying…';

  @override
  String get coreSettingsFailed =>
      'Could not apply settings. Previous settings are retained. Check the log, or wait for the current connection operation to finish.';

  @override
  String get coreSettingsSaved => 'Core settings applied';

  @override
  String get coreSettingsReset => 'Reset core settings';

  @override
  String get coreSettingsResetBody =>
      'Reset only this section? Subscriptions, DNS, routing and other settings will not change. The VPN may reconnect.';

  @override
  String get coreSettingsDiscard => 'Discard changes?';

  @override
  String get coreSettingsDiscardBody => 'Changes have not been applied.';

  @override
  String get coreSettingsDiscardAction => 'Discard';

  @override
  String get coreSettingsNetwork => 'Network';

  @override
  String get coreSettingsStrategy => 'Network strategy';

  @override
  String get coreSettingsStrategyHelp =>
      'Default keeps the core behavior. Hybrid tries available networks in parallel; it does not combine their speeds and may use cellular data. Fallback tries a backup network after a delay. A provider\'s explicit network or interface settings take priority. Android must make the networks available.';

  @override
  String get coreSettingsPrimaryNetwork => 'Preferred network';

  @override
  String get coreSettingsFallbackNetwork => 'Fallback network';

  @override
  String get coreSettingsNetworkHelp =>
      'Auto lets the core choose. Selecting a network does not turn Wi-Fi or cellular data on. Do not select the same explicit network for both roles.';

  @override
  String get coreSettingsCellular => 'Cellular';

  @override
  String get coreSettingsFallbackDelay => 'Fallback delay, ms';

  @override
  String get coreSettingsFallbackDelayHelp =>
      'How long to wait before trying the backup network. 0 keeps the core default.';

  @override
  String get coreSettingsConnections => 'Connections';

  @override
  String get coreSettingsConnectTimeout => 'Connection timeout, s';

  @override
  String get coreSettingsConnectTimeoutHelp =>
      'Maximum time for a socket connection to a proxy. Not the URLTest timeout. 0 preserves the subscription or core default. Manual values override applicable proxy dial settings; detour hops use their transport owner\'s settings.';

  @override
  String get coreSettingsKeepAliveHelp =>
      'TCP keepalive checks idle TCP connections. It is not a speed boost and does not affect QUIC. Default preserves provider settings. Short intervals may increase battery use.';

  @override
  String get coreSettingsKeepAlivePeriod => 'Idle time before checks, s';

  @override
  String get coreSettingsKeepAliveInterval => 'Check interval, s';

  @override
  String get coreSettingsUdpFragment => 'UDP fragmentation';

  @override
  String get coreSettingsUdpFragmentHelp =>
      'Allow or prohibit IP fragmentation for outgoing UDP sockets. This is not TLS fragmentation. Default preserves provider or core settings. Fragmented packets may be dropped by the network.';

  @override
  String get coreSettingsNat => 'UDP / NAT';

  @override
  String get coreSettingsNatInactive =>
      'Available when the VPN inbound is enabled.';

  @override
  String get coreSettingsMapping => 'UDP mapping';

  @override
  String get coreSettingsMappingHelp =>
      'Controls whether a UDP mapping is shared across destinations or separated by destination address and port. Default leaves the choice to the core. More restrictive modes may affect calls and games.';

  @override
  String get coreSettingsFiltering => 'UDP filtering';

  @override
  String get coreSettingsFilteringHelp =>
      'Controls which remote endpoints may send packets through an existing UDP mapping: any, a contacted address, or a contacted address and port. This does not replace routing or leak protection.';

  @override
  String get coreSettingsNatMax => 'Maximum UDP sessions';

  @override
  String get coreSettingsNatMaxHelp =>
      '0 selects the core\'s automatic limit. A higher limit can use more memory; a low limit can interrupt busy UDP traffic. Leave Auto unless there is a specific reason to change it.';

  @override
  String get coreSettingsUdpTimeout => 'UDP idle timeout, s';

  @override
  String get coreSettingsUdpTimeoutHelp =>
      'Removes idle UDP sessions after this period. 0 uses the core default. A short timeout can interrupt calls or games between packets.';

  @override
  String get coreSettingsAdvanced => 'Advanced';

  @override
  String get coreSettingsTlsTimeout => 'TLS handshake timeout, s';

  @override
  String get coreSettingsTlsTimeoutHelp =>
      'Time allowed for a TLS handshake on supported TCP proxies. Does not change certificate checks or QUIC handshakes. 0 preserves provider or core settings.';

  @override
  String get coreSettingsMux => 'Multiplexing';

  @override
  String get coreSettingsMuxHelp =>
      'Settings apply to one server in the current subscription. Auto preserves an explicit sing-box multiplex setting; otherwise it stays off. Auto does not detect server support. Xray Mux and XHTTP xmux are separate mechanisms. Group members keep their provider settings.';

  @override
  String get coreSettingsMuxServer => 'Server';

  @override
  String get coreSettingsMuxNoServer =>
      'No eligible individual servers in the active subscription';

  @override
  String get coreSettingsMuxMode => 'Mode';

  @override
  String get coreSettingsMuxInheritedOn => 'On · set by subscription';

  @override
  String get coreSettingsMuxInheritedOff => 'Off · set by subscription';

  @override
  String get coreSettingsMuxNotSet => 'Off · not configured';

  @override
  String get coreSettingsMuxOverrideTitle => 'Override server settings?';

  @override
  String get coreSettingsMuxOverrideBody =>
      'The server must support sing-box multiplexing. An incompatible protocol or padding setting can prevent connections. This local override replaces the subscription\'s multiplex settings for this server only. Auto restores the original settings.';

  @override
  String get coreSettingsMuxProtocol => 'Multiplex protocol';

  @override
  String get coreSettingsMuxStreams => 'Streams per connection';

  @override
  String get coreSettingsMuxStreamsHelp =>
      'Maximum streams per connection before opening another. Uses max_streams, without the conflicting max_connections and min_streams settings. A higher value is not necessarily faster.';

  @override
  String get coreSettingsMuxPaddingHelp =>
      'Adds padding to multiplexed traffic. Requires compatible server support; it is not a general-purpose bypass option.';

  @override
  String get coreSettingsInputRange =>
      'Enter an integer within the displayed range.';

  @override
  String get coreSettingsSameNetwork =>
      'Choose different preferred and fallback networks, or Auto.';

  @override
  String get subscriptionErrorHwid =>
      'Could not obtain a valid HWID. A custom ID must contain 10 to 64 Latin letters, digits, = or - characters.';

  @override
  String get subscriptionErrorHwidRequired =>
      'The provider rejected the request because of HWID. Check that HWID sending is allowed for this subscription. If it is already enabled, contact the provider.';

  @override
  String get subscriptionErrorDeviceLimitReached =>
      'The device limit for this subscription has been reached. Remove an old device in the provider\'s account or bot, or contact the provider.';

  @override
  String get sendHwidToProvidersTitle => 'Send HWID to providers';

  @override
  String get sendHwidToProvidersDescription =>
      'When enabled, send device ID, model and OS version when fetching all subscriptions. When disabled, individual subscription permissions still apply.';

  @override
  String get hwidDefaultEnabledNoticeTitle => 'HWID sending';

  @override
  String get hwidDefaultEnabledNoticeMessage =>
      'HWID sending is enabled by default. Many providers require a device ID to issue and run subscriptions.\n\nYou can disable it anytime: Settings -> General.';

  @override
  String get hwidDefaultEnabledNoticeAction => 'Got it';

  @override
  String get autoCheckServersTitle => 'Automatically check all servers';

  @override
  String get autoCheckServersDescription =>
      'Check the full list on connect, network change, and proxy selection. The selected server is checked even when this is off.';

  @override
  String get autoCheckDisabledNoticeTitle => 'Automatic server check';

  @override
  String get autoCheckDisabledNoticeMessage =>
      'Automatic full-list checks are off. The selected server is checked after connecting or changing networks. Choosing an automatic group checks its members once; global automatic checks remain off. \'Fastest\' checks missing or stale latency results across the full list before choosing the lowest-latency server. Use the lightning bolt to check the list manually.';

  @override
  String get autoCheckDisabledNoticeAction => 'Got it';

  @override
  String proxiesProgressWorking(int working, int total) {
    return 'Working $working / $total';
  }

  @override
  String proxiesProgressTested(int tested, int total) {
    return 'Tested $tested / $total';
  }

  @override
  String proxiesProgressSkipped(int count) {
    return 'Excluded: $count';
  }

  @override
  String get proxiesProgressSkippedExplanation =>
      'These servers are not in the current core\'s probe queue. They are not counted as failed checks. Unsupported or invalid configurations can be excluded; see the startup logs for available details.';

  @override
  String get proxiesCheckPaused => 'Check paused';

  @override
  String proxiesTotal(int total) {
    return 'Total $total';
  }

  @override
  String get profiles => 'Profiles';

  @override
  String get close => 'Close';

  @override
  String get homeTab => 'Home';

  @override
  String get proxiesTab => 'Proxies';

  @override
  String get proxiesTitle => 'Proxies';

  @override
  String get proxySwitching => 'Switching';

  @override
  String get proxySelectionUnconfirmed => 'Not confirmed';

  @override
  String get proxyUnavailable => 'Unavailable';

  @override
  String get proxyLatencyNoResult => 'No result';

  @override
  String get proxyLatencyNoResultDescription =>
      'No latency test result is available for this server yet.';

  @override
  String get proxySelectorTitle => 'Selector';

  @override
  String get proxyLowestName => 'Lowest';

  @override
  String get proxyAutomaticSelectionLabel => 'Automatic selection';

  @override
  String get proxyChainLabel => 'Chain';

  @override
  String get proxyChainAddTitle => 'Add proxy chain';

  @override
  String get proxyChainAddTile => 'Add proxy chain';

  @override
  String get proxyChainChangeFirstHop => 'Change first proxy';

  @override
  String get proxyChainRenameAction => 'Rename';

  @override
  String get proxyChainRenameTitle => 'Rename proxy chain';

  @override
  String get proxyChainRemoveAction => 'Remove proxy chain';

  @override
  String get proxyChainNameLabel => 'Name';

  @override
  String get proxyChainFirstHopLabel => 'First proxy';

  @override
  String get proxyChainExitLabel => 'Exit proxy';

  @override
  String get proxyChainExitSourceLabel => 'Exit subscription';

  @override
  String get proxyChainRouteHint =>
      'Your connection goes through the first proxy, then through the exit. Sites see the exit proxy’s IP address.';

  @override
  String get proxyChainCheckHint =>
      'Tap the latency or ‘No result’ to check a server in the active subscription.';

  @override
  String get proxyChainSavedLatencyHint =>
      'Exit servers from other subscriptions show their last saved result. Open that subscription to test them again.';

  @override
  String get proxyChainNothingFound => 'Nothing found';

  @override
  String get proxyChainNoAvailableTargets => 'No available exit proxies';

  @override
  String get proxyChainSaveAction => 'Save';

  @override
  String get hideProxyChainsTitle => 'Hide proxy chains';

  @override
  String get hideProxyChainsDescription =>
      'Hide chains and the add button from the Proxies list.';

  @override
  String get shareProxyTitle => 'Share';

  @override
  String get proxyActionsTitle => 'Server actions';

  @override
  String get shareGroupActiveServer => 'Sharing the active server';

  @override
  String get proxyPin => 'Pin server';

  @override
  String get proxyUnpin => 'Unpin server';

  @override
  String get proxyPinned => 'Pinned server';

  @override
  String get proxyPinFailed =>
      'Could not save the pin. The server may have changed.';

  @override
  String get proxyGroupOpenMembers => 'Show servers';

  @override
  String get shareProxyLinkLabel => 'Share link';

  @override
  String get shareSingboxOutboundLabel => 'sing-box outbound';

  @override
  String copiedToClipboard(String label) {
    return '$label copied';
  }

  @override
  String get unavailableForThisType => 'Unavailable for this type';

  @override
  String get sort => 'Sort';

  @override
  String get sortByDefault => 'Source order';

  @override
  String get sortByLatency => 'By latency';

  @override
  String get sortByWorking => 'Working only';

  @override
  String get proxyHideUnavailable => 'Hide unavailable';

  @override
  String get proxyListApply => 'Done';

  @override
  String get sortByName => 'By name';

  @override
  String get sortByCountry => 'By country';

  @override
  String get settingsTitle => 'Settings';

  @override
  String get generalSectionTitle => 'General';

  @override
  String get inboundTitle => 'Inbound';

  @override
  String get dnsTitle => 'DNS';

  @override
  String get whitelistTitle => 'Whitelist';

  @override
  String get whitelistSubtitle => 'Reserved routing tools';

  @override
  String get experimentalTitle => 'Experimental';

  @override
  String get securityTitle => 'Security';

  @override
  String get securitySubtitle => 'TLS certificates and connection verification';

  @override
  String get securityTlsSectionTitle => 'TLS certificates';

  @override
  String get securityUntrustedProxyCertificatesTitle =>
      'Allow untrusted proxy certificates';

  @override
  String get securityUntrustedProxyCertificatesSubtitle =>
      'Connect to proxy servers with self-signed, expired, or otherwise untrusted certificates. This weakens protection against connection interception.';

  @override
  String get securityUntrustedSubscriptionCertificatesTitle =>
      'Allow untrusted subscription certificates';

  @override
  String get securityUntrustedSubscriptionCertificatesSubtitle =>
      'Update HTTPS subscriptions even when the website certificate cannot be verified. The subscription URL and content may be intercepted or replaced.';

  @override
  String get securityConfirmProxyTitle => 'Allow untrusted proxy certificates?';

  @override
  String get securityConfirmProxyMessage =>
      'Certificate verification will be disabled for every TLS proxy connection. Enable this only for configurations you trust.';

  @override
  String get securityConfirmSubscriptionTitle =>
      'Allow untrusted subscription certificates?';

  @override
  String get securityConfirmSubscriptionMessage =>
      'Certificate verification will be disabled while updating HTTPS subscriptions. The subscription URL and content may be intercepted or replaced.';

  @override
  String get securityAllowAction => 'Allow';

  @override
  String get experimentalSubtitle =>
      'Multipath, Fast Open, and connection switching behavior';

  @override
  String get logsTitle => 'Logs';

  @override
  String get logsSubtitle => 'Generated sing-box config and app events';

  @override
  String get urlTestTitle => 'Server checks';

  @override
  String get urlTestNotReadyMessage =>
      'The connection is still getting ready. Try checking again in a few seconds.';

  @override
  String get urlTestSubtitle => 'Latency checks and automatic server selection';

  @override
  String get vpnInTitle => 'VPN In';

  @override
  String get proxyInTitle => 'Proxy In';

  @override
  String get dnsDirectTitle => 'DNS for direct traffic';

  @override
  String get dnsProxyTitle => 'DNS for proxied traffic';

  @override
  String get aboutSectionTitle => 'About';

  @override
  String get aboutSectionSubtitle =>
      'Version, contributors, help, and diagnostics.';

  @override
  String get aboutHeroSubtitle => 'VPN client';

  @override
  String get aboutContributorsTitle => 'Contributors';

  @override
  String get aboutContactLabel => 'Message the developers';

  @override
  String get aboutCoreSourceLabel => 'core source code';

  @override
  String get aboutDocumentationTitle => 'Help';

  @override
  String get aboutDocumentationSubtitle =>
      'Setup, features, and troubleshooting.';

  @override
  String get documentationPageTitle => 'Help';

  @override
  String documentationReleaseTitle(String version) {
    return 'What changed in $version';
  }

  @override
  String documentationUpdatedInVersion(String version) {
    return 'Updated in $version';
  }

  @override
  String documentationWifiSinceVersion(String version) {
    return 'Wi-Fi exceptions since $version';
  }

  @override
  String get documentationGroupConnection => 'Connection and maintenance';

  @override
  String get documentationGroupDocuments => 'Documents';

  @override
  String get documentationImportTitle => 'Import a profile';

  @override
  String get documentationImportSummary =>
      'Links, QR codes, files, and provider credentials';

  @override
  String get documentationFlowInput => 'Link or file';

  @override
  String get documentationFlowProfile => 'Profile';

  @override
  String get documentationFlowProxies => 'Servers in Proxies';

  @override
  String get documentationImportLinkTitle => 'Link or QR code';

  @override
  String get documentationImportLinkBody =>
      'Copy the link and choose Clipboard. If the code is on another screen, choose Scan QR. Use Manual to check or edit the link before importing.';

  @override
  String get documentationImportFileTitle => 'Configuration or profile export';

  @override
  String get documentationImportFileBody =>
      'Use Manual for a list of keys or Xray / sing-box configuration text. If you have a configuration or an exported Etonify profile in a file, choose From file. After importing, open Proxies and select a server or group.';

  @override
  String get documentationImportAuthTitle =>
      'When a provider asks for User-Agent or HWID';

  @override
  String get documentationImportAuthBody =>
      'Open Manual and expand the User-Agent settings. Enable the options listed in your provider’s instructions and enter any value they supplied.';

  @override
  String get documentationXrayTitle => 'Xray server groups';

  @override
  String get documentationXraySummary =>
      'Open the servers in a profile and pick one manually';

  @override
  String get documentationXrayGroupsTitle => 'Show the servers in a group';

  @override
  String get documentationXrayGroupsBody =>
      'A balancer picks a server using the subscription’s rules. Its profile appears as one row. To see the individual servers, open the subscription settings and enable Show servers inside groups. Automatic selection still works while the server list is hidden.';

  @override
  String get documentationXrayFallbackTitle =>
      'If a profile has incompatible rules';

  @override
  String get documentationXrayFallbackBody =>
      'If the client offers a list of servers, choose one manually. The connection will use Etonify’s routing rules for that server.';

  @override
  String get documentationTrafficRulesTitle => 'Traffic rules';

  @override
  String get documentationTrafficRulesSummary =>
      'Send an address directly, through VPN, or block it';

  @override
  String get documentationTrafficRulesEditTitle => 'Set a route for an address';

  @override
  String get documentationTrafficRulesEditBody =>
      'Open Routing → Traffic rules → Custom rules. Choose an exact domain, a domain including its subdomains, or an IP address or subnet. Pick an action and save the list. If rules overlap, move the one you want first higher in the list.';

  @override
  String get documentationTrafficRulesCheckTitle => 'See which rule will match';

  @override
  String get documentationTrafficRulesCheckBody =>
      'Select Check route and enter the address. If you get a different result than expected, check which rule matched and where it appears in the list.';

  @override
  String get documentationRuleFilesTitle => 'Geodata and ad blocking';

  @override
  String get documentationRuleFilesSummary =>
      'Update routing sets and the domain filter';

  @override
  String get documentationRuleFilesUpdateTitle => 'Update all geodata';

  @override
  String get documentationRuleFilesBody =>
      'In Geodata files, choose Check version to compare the installed set with the latest RunetFreedom release. Update all files also updates the direct services, AI services, and social media sets.';

  @override
  String get documentationAdBlockTitle => 'Enable the ad filter';

  @override
  String get documentationAdBlockBody =>
      'Open Routing → Ad blocking, download the filter, and enable it. The filter blocks listed domains. Ads served from the same domain as the content may still appear.';

  @override
  String get documentationNetworkSummary =>
      'Use separate Wi-Fi and mobile data servers on Android';

  @override
  String get documentationNetworkPickTitle =>
      'Choose a server for each network';

  @override
  String get documentationNetworkPickBody =>
      'In Settings, open Servers by network, turn on switching, and assign a server for Wi-Fi and mobile data. Turn on Remember manual selection to save manual changes for the current network type.';

  @override
  String get documentationNetworkWifiTitle =>
      'When Wi-Fi has no internet access';

  @override
  String get documentationNetworkWifiBody =>
      'Wi-Fi exceptions let the VPN use mobile data when car Wi-Fi or a hotspot has no internet access. Switching requires an available mobile connection.';

  @override
  String get documentationChecksTitle => 'Check a connection';

  @override
  String get documentationChecksSummary =>
      'What the latency test measures and what to collect for diagnostics';

  @override
  String get documentationChecksResultTitle =>
      'The server is connected, but a site does not open';

  @override
  String get documentationChecksResultBody =>
      'Tap the latency on the home screen to check the active server again. The test contacts one test address. Try the affected site on another server and use Check route in Settings if needed.';

  @override
  String get documentationDiagnosticsTitle =>
      'What to include in a support request';

  @override
  String get documentationDiagnosticsBody =>
      'Open About → Resources & diagnostics and export logs after the issue. The file includes client version, device details, and network type. Review it before sharing and describe what happened.';

  @override
  String get documentationDnsTitle => 'DNS and split tunneling';

  @override
  String get documentationDnsSummary =>
      'Which apps use the VPN and when FakeIP is available';

  @override
  String get documentationRoutingTitle => 'Choose which apps use the tunnel';

  @override
  String get documentationRoutingBody =>
      'In Split tunneling, Through VPN puts only the selected apps in the tunnel. Outside VPN lets the selected apps connect directly. Traffic rules apply inside the tunnel.';

  @override
  String get documentationFakeIpTitle => 'When to turn off FakeIP';

  @override
  String get documentationFakeIpBody =>
      'FakeIP gives an app a temporary IP address so the VPN can match its connection to the domain. It is available in VPN TUN mode with split tunneling off. If an app stops working after enabling it, turn off FakeIP in DNS and try again.';

  @override
  String get documentationBackupTitle => 'Backups and updates';

  @override
  String get documentationBackupSummary =>
      'What exports contain and where to check the client version';

  @override
  String get documentationBackupCopyTitle => 'Save your profiles';

  @override
  String get documentationBackupBody =>
      'Export settings to save client preferences. Export profiles separately to transfer servers. A profile file contains VPN keys. Use a password if you plan to store it in the cloud or send it to someone.';

  @override
  String get documentationUpdatesTitle => 'Where to check for client updates';

  @override
  String get documentationUpdatesBody =>
      'Open About → Updates to compare your installed version with the one available in your selected channel.';

  @override
  String get telegramChannelLabel => 'Telegram channel';

  @override
  String get legalTermsTitle => 'Terms of Use';

  @override
  String get legalPrivacyTitle => 'Privacy Policy';

  @override
  String get legalTermsSummary =>
      'Rules for responsible use and project disclaimers.';

  @override
  String get legalPrivacySummary =>
      'What Etonify stores locally and what it does not collect.';

  @override
  String get legalGateTitle => 'Disclaimer';

  @override
  String get legalGateBody =>
      'Etonify does not provide VPN servers. You add your own profiles and are responsible for their use and the security of your access keys.\n\nThe app is provided as is. Third-party servers and networks may be unavailable. Follow applicable laws and the rules of the services you use.\n\nProfiles, settings, and logs are stored on your device. Third-party services may see your IP address when the app sends network requests.';

  @override
  String get legalAcceptAction => 'Accept';

  @override
  String get legalAcceptHint =>
      'By selecting Accept, you agree to the Terms of Use and acknowledge that you have read the Privacy Policy.';

  @override
  String get legalImportBlockedMessage =>
      'Accept Terms and Privacy Policy before importing subscriptions.';

  @override
  String get legalTermsBody =>
      '# Etonify Terms of Use\n\n## What the app does\n\nEtonify is an Android VPN client. **It does not sell or provide VPN servers:** users add subscriptions, profiles, and servers from third-party providers.\n\n## User responsibility\n\nUse Etonify according to applicable law and service rules. Do not use it for attacks, fraud, malware, harassment, or other illegal activity.\n\n- You are responsible for added profiles and access keys.\n- Third-party providers determine their own service terms.\n- MeowTeam does not control subscription content or third-party server traffic.\n\n## Operation and updates\n\nEtonify is provided **as is**. We improve reliability and security, but cannot guarantee every server, route, DNS resolver, carrier, or modified Android firmware. Updates are installed only after user action and Android system confirmation.\n\n## Feedback\n\nQuestions, bug reports, and feature requests can be sent directly to the developers: **https://t.me/etonify?direct**.\n\nBy continuing, you confirm that you have read these terms and accept responsibility for using the app.';

  @override
  String get legalPrivacyBody =>
      '# Etonify Privacy Policy\n\n## Summary\n\nEtonify has **no advertising, analytics SDKs, or hidden tracking**. MeowTeam does not sell user data or automatically receive your VPN keys.\n\n## Data stored on the device\n\nSubscriptions, profiles, selected servers, settings, diagnostic logs, and downloaded rule files are stored locally. Backups and exports may contain access keys, so keep them private.\n\n## Network requests\n\n- Subscription imports and refreshes contact the address supplied by the user. That server can see normal request information, including the IP address.\n- Client and routing-rule update checks contact GitHub and the sources named in the interface.\n- A speed test runs only when you start it. It exchanges test data with Apple’s measurement servers through the selected proxy. Results are saved on this device and can be cleared in the speed test screen.\n- HWID is sent to a subscription service only for profiles where the user enables it.\n\n## Android permissions\n\n- **VPN service** creates the system VPN tunnel.\n- **QUERY_ALL_PACKAGES** is used only to display installed apps for split tunneling. The app list is not sent to MeowTeam.\n- **Camera** is used only to scan QR codes.\n- **Notifications** display VPN service state.\n- **APK installation** is used only for user-approved updates. Android shows a separate system confirmation.\n\n## Logs and messages\n\nLogs stay on your device. Starting with version 0.4.1, Android log exports include the export time, app and core versions, device manufacturer and model, Android version, architecture, network type, and VPN status. The file may include crash or out-of-memory reports and technical details from the log. Etonify saves the file on request. A recipient gets it only if you choose to share it. Review the file before sending it. Information voluntarily sent through Telegram is handled under Telegram\'s rules.\n\nPrivacy questions can be sent directly to the developers: **https://t.me/etonify?direct**.';

  @override
  String get coreVersionLabel => 'Core version';

  @override
  String get debugMenuTitle => 'Debug';

  @override
  String get debugMenuSubtitle =>
      'Hidden area for debugging and service actions.';

  @override
  String get debugNetworkHeartbeatTitle => 'Network heartbeat';

  @override
  String debugNetworkHeartbeatSubtitle(int seconds) {
    return 'Re-asserts the default network if Android misses callbacks. Current interval: ${seconds}s. Applies on next VPN start.';
  }

  @override
  String get debugWakeLockTitle => 'Partial wake lock';

  @override
  String get debugWakeLockSubtitle =>
      'Keeps CPU awake while VPN runs. Off by default because it can heat the phone on aggressive firmware.';

  @override
  String get debugRecordSnapshot => 'Record performance snapshot';

  @override
  String get debugSnapshotDone => 'Performance snapshot added to logs';

  @override
  String get debugRuntimeMeasurementTitle => 'Background runtime measurement';

  @override
  String get debugRuntimeMeasurementSubtitle =>
      'Measures CPU, memory, core tasks, connections and routed traffic every 5 seconds. It runs only while started and never changes VPN routing.';

  @override
  String debugRuntimeMeasurementDuration(String duration) {
    return 'Duration: $duration';
  }

  @override
  String debugRuntimeMeasurementProgress(String elapsed, String duration) {
    return 'Running: $elapsed of $duration';
  }

  @override
  String get debugRuntimeMeasurementStart => 'Start measurement';

  @override
  String get debugRuntimeMeasurementStop => 'Stop measurement';

  @override
  String get debugRuntimeMeasurementSave => 'Save report';

  @override
  String get debugRuntimeMeasurementIdle => 'Ready to measure';

  @override
  String get debugRuntimeMeasurementCompleted => 'Measurement completed';

  @override
  String get debugRuntimeMeasurementStopped => 'Measurement stopped';

  @override
  String get debugRuntimeMeasurementCollecting => 'Collecting data…';

  @override
  String get debugRuntimeMeasurementHealthy =>
      'No abnormal resource growth was detected.';

  @override
  String get debugRuntimeMeasurementHighCpu =>
      'High CPU with low routed traffic. This suggests background native/core work rather than normal transfer load.';

  @override
  String get debugRuntimeMeasurementGoroutineGrowth =>
      'Core task count increased during the measurement.';

  @override
  String get debugRuntimeMeasurementMemoryGrowth =>
      'Process memory grew noticeably during the measurement.';

  @override
  String get debugRuntimeMeasurementConnectionChurn =>
      'Many core connections were present while traffic was low.';

  @override
  String get debugRuntimeMeasurementUnavailable =>
      'Not enough data for an assessment yet.';

  @override
  String get debugRuntimeMeasurementSaved =>
      'Measurement report is ready to save';

  @override
  String get teamDeveloperDdosxdRole =>
      'Core, networking, and custom protocols';

  @override
  String get teamDeveloperYamixdevRole => 'Etonify client and releases';

  @override
  String get teamDeveloperVerificationInfo => 'Etonify contributor.';

  @override
  String get languageSettingTitle => 'Language';

  @override
  String get themeSettingTitle => 'Theme';

  @override
  String get accentColorTitle => 'Accent color';

  @override
  String get appearanceTitle => 'Appearance';

  @override
  String get languageSystem => 'System';

  @override
  String get languageEnglish => 'English';

  @override
  String get languageRussian => 'Russian';

  @override
  String get themeSystem => 'System';

  @override
  String get themeLight => 'Light';

  @override
  String get themeDark => 'Dark';

  @override
  String get themeAmoled => 'AMOLED';

  @override
  String get diagnosticsTitle => 'Resources & diagnostics';

  @override
  String get diagnosticsSubtitle => 'Memory, core status, and diagnostics.';

  @override
  String get aboutResourcesTitle => 'Resources';

  @override
  String get aboutResourcesSubtitle =>
      'On-demand Android and core snapshot. CPU is measured over one second.';

  @override
  String get aboutResourcesPssTitle => 'Process memory';

  @override
  String get aboutResourcesPssSubtitle =>
      'PSS is the primary memory estimate including a share of common pages. RSS counts every resident page, Private Dirty covers modified pages owned only by this process, and Swap PSS is its proportional swap share. Do not add these values together.';

  @override
  String get aboutResourcePss => 'Total PSS';

  @override
  String get aboutResourceRss => 'Total RSS';

  @override
  String get aboutResourceSwapPss => 'Swap PSS';

  @override
  String get aboutResourcePrivateDirty => 'Private Dirty';

  @override
  String get aboutResourceNativePss => 'Native PSS';

  @override
  String get aboutResourceDalvikPss => 'Android VM PSS';

  @override
  String get aboutResourceOtherPss => 'Other PSS';

  @override
  String get aboutResourceGraphicsPss => 'Graphics PSS';

  @override
  String get aboutResourceCodePss => 'Code PSS';

  @override
  String get aboutResourceStackPss => 'Stack PSS';

  @override
  String get aboutResourcesRuntimeTitle => 'Client and core';

  @override
  String get aboutResourceNativeHeap => 'Native heap';

  @override
  String get aboutResourceJavaHeap => 'Java heap';

  @override
  String get aboutResourceCoreMemory => 'Process RSS reported by core';

  @override
  String get aboutResourceFlutterImageCache => 'Flutter image cache';

  @override
  String get aboutResourceCoreGoroutines => 'Core goroutines';

  @override
  String get aboutResourceCoreConnections => 'Core connections (in / out)';

  @override
  String get aboutResourcesSystemTitle => 'System';

  @override
  String get aboutResourceProcessCpu => 'Process CPU, all cores';

  @override
  String get aboutResourceSystemMemory => 'Free system RAM';

  @override
  String get aboutResourceBatteryTemp => 'Battery temperature';

  @override
  String get updatesTitle => 'Updates';

  @override
  String get updatesSubtitle => 'Check for a new version and install it.';

  @override
  String get updatesChecking => 'Checking for updates…';

  @override
  String get updatesCheckAction => 'Check now';

  @override
  String get updatesChannelMenuAction => 'Update channel';

  @override
  String get updatesChannelTitle => 'Update channel';

  @override
  String get updatesChannelStable => 'Stable';

  @override
  String get updatesChannelStableSubtitle =>
      'Stable releases for everyday use.';

  @override
  String get updatesChannelBeta => 'Beta';

  @override
  String get updatesChannelBetaSubtitle =>
      'Test alpha, beta, and RC builds published as GitHub prereleases.';

  @override
  String get updatesChannelBetaWarning =>
      'Test builds may contain bugs. You can return to Stable when a stable build becomes newer than the installed build.';

  @override
  String get updatesPrereleaseVersionTooltip => 'Test build';

  @override
  String get updatesRetryAction => 'Retry';

  @override
  String get updatesUnsupportedAndroidTitle => 'Update not supported';

  @override
  String updatesUnsupportedAndroidSubtitle(String version, int minSdk) {
    return 'Version $version requires Android SDK $minSdk or newer. This device can keep using the latest compatible release.';
  }

  @override
  String get updatesDownloadAction => 'Download update';

  @override
  String get updatesLaterAction => 'Later';

  @override
  String get updatesUniversalApk => 'Universal';

  @override
  String get updatesPackageArm64 => 'ARMv8 (64-bit)';

  @override
  String get updatesPackageArm32 => 'ARMv7 (32-bit)';

  @override
  String get updatesPackageAndroid => 'For Android';

  @override
  String get updatesPackageHelp => 'About this package';

  @override
  String get updatesPackageArm64Help =>
      'For devices with a 64-bit ARM processor.';

  @override
  String get updatesPackageArm32Help =>
      'For devices with a 32-bit ARM processor.';

  @override
  String get updatesPackageX64Help =>
      'For devices and emulators that use 64-bit x86.';

  @override
  String get updatesPackageUniversalHelp =>
      'Includes several architectures, so it works on more devices. The file is usually larger.';

  @override
  String get updatesPackageAndroidHelp =>
      'Android checks whether this package can be installed on your device.';

  @override
  String get updatesEtonifyTitle => 'Etonify update';

  @override
  String get updatesCancelDownload => 'Cancel download';

  @override
  String get updatesCancellingDownload => 'Cancelling download…';

  @override
  String get updatesInstallAction => 'Install update';

  @override
  String get updatesUpdateNow => 'Update now';

  @override
  String get updatesDownloadWarning =>
      'Keep Etonify open until the download finishes.';

  @override
  String get updatesOpeningInstaller => 'Opening the system installer…';

  @override
  String get updatesInstallPermissionHint =>
      'Allow installs from Etonify, then tap “Install update” again.';

  @override
  String get updatesInstallPermissionTitle => 'Permission required';

  @override
  String get updatesInstallPermissionMessage =>
      'Allow Etonify to install apps in Android settings, then return here.';

  @override
  String get updatesInstallPermissionOpen => 'Open settings';

  @override
  String get updatesInstallPermissionGranted =>
      'APK install permission is enabled.';

  @override
  String get updatesInstallModeTitle => 'Update installation';

  @override
  String get updatesInstallModeAsk => 'Ask every time';

  @override
  String get updatesInstallModeAskSubtitle =>
      'Choose whether to open the installer after downloading.';

  @override
  String get updatesInstallModeManual => 'Manual';

  @override
  String get updatesInstallModeManualSubtitle =>
      'Download first and install later.';

  @override
  String get updatesInstallModeAuto => 'Automatic';

  @override
  String get updatesInstallModeAutoSubtitle =>
      'Open the Android installer after downloading.';

  @override
  String get updatesInstallMethodTitle =>
      'How should this update be installed?';

  @override
  String get updatesInstallMethodManualTitle => 'Download only';

  @override
  String get updatesInstallMethodManualSubtitle =>
      'Install the update later from this screen.';

  @override
  String get updatesInstallMethodAutoTitle => 'Download and install';

  @override
  String get updatesInstallMethodAutoSubtitle =>
      'Opens the Android installer when the download finishes.';

  @override
  String get updatesInstallMethodRemember => 'Remember this choice';

  @override
  String get updatesApkVerificationTitle => 'APK check';

  @override
  String get updatesApkVerificationVerified => 'SHA-256 matches';

  @override
  String get updatesApkVerificationUnavailable =>
      'SHA-256 is not provided by this release';

  @override
  String get updatesApkVerificationFailed => 'SHA-256 does not match';

  @override
  String get updatesDownloadedFileMissing =>
      'The update file is missing. Download the APK again.';

  @override
  String get updatesDeleteCachedApkAction => 'Delete installer APK';

  @override
  String get updatesDeleteCachedApkTitle => 'Delete installer APK?';

  @override
  String updatesDeleteCachedApkMessage(Object version) {
    return 'This will delete the downloaded $version update APK and old temporary Etonify APK files from the app cache.';
  }

  @override
  String updatesDeleteCachedApkDone(int count) {
    return 'Update cache cleaned. Files deleted: $count.';
  }

  @override
  String get updatesUpToDateTitle => 'Etonify is up to date';

  @override
  String updatesUpToDateSubtitle(String version) {
    return 'Installed version: $version';
  }

  @override
  String get updatesCurrentVersionNewerTitle => 'Installed version is newer';

  @override
  String updatesCurrentVersionNewerSubtitle(
    String currentVersion,
    String channelVersion,
  ) {
    return 'Installed: $currentVersion. Selected channel: $channelVersion. No update is required.';
  }

  @override
  String get updatesNoChannelReleaseTitle => 'No releases in this channel yet';

  @override
  String get updatesNoBetaReleaseSubtitle =>
      'No Etonify prerelease has been published on GitHub yet.';

  @override
  String get updatesNoStableReleaseSubtitle =>
      'No stable Etonify release has been published on GitHub yet.';

  @override
  String get updatesAvailableTitle => 'Update available';

  @override
  String get updatesAvailableSnack => 'Client update available';

  @override
  String updatesAvailableSnackVersion(Object version) {
    return 'Client update $version is available';
  }

  @override
  String get updatesOpenAction => 'Open';

  @override
  String get updatesDownloadingTitle => 'Downloading update';

  @override
  String get updatesStageWaitingForNetwork => 'Waiting for network…';

  @override
  String get updatesStageCleaning => 'Removing old files…';

  @override
  String get updatesStageVerifying => 'Verifying APK and signature…';

  @override
  String get updatesDownloadedTitle => 'Update downloaded';

  @override
  String get updatesDownloadedSubtitle =>
      'Confirm the update in the Android installer.';

  @override
  String get updatesErrorTitle => 'Could not check updates';

  @override
  String get updatesErrorSubtitle =>
      'If GitHub is blocked on this network, Etonify will try again tomorrow.';

  @override
  String get updatesCurrentVersion => 'Current version';

  @override
  String get updatesLatestVersion => 'Latest version';

  @override
  String get updatesAsset => 'Update package';

  @override
  String updatesLastChecked(String time) {
    return 'Last checked: $time';
  }

  @override
  String get updatesReleaseNotesTitle => 'What\'s new';

  @override
  String get changelogCheckUpdates => 'Check for updates';

  @override
  String get changelogOpenUpdates => 'Open updates';

  @override
  String get updatesNoReleaseNotes => 'This release does not include notes.';

  @override
  String updatesProgressBytes(String downloaded, String total) {
    return '$downloaded / $total';
  }

  @override
  String updatesProgressSpeedEta(String speed, String eta) {
    return '$speed/s · $eta left';
  }

  @override
  String updatesEtaSeconds(int seconds) {
    return '${seconds}s';
  }

  @override
  String updatesEtaMinutes(int minutes, int seconds) {
    return '${minutes}m ${seconds}s';
  }

  @override
  String get updatesUnknownSize => 'Unknown size';

  @override
  String get appVersionLabel => 'App version';

  @override
  String get currentProfileLabel => 'Current profile';

  @override
  String get selectedProxyLabel => 'Selected proxy';

  @override
  String get onboardingStatusLabel => 'Intro';

  @override
  String get onboardingSeen => 'Completed';

  @override
  String get showOnboardingAgain => 'Show intro again';

  @override
  String get settingsFootnote =>
      'These settings are local to this device and are stored in Hive.';

  @override
  String get connected => 'Connected';

  @override
  String get tapToConnect => 'Tap to Connect';

  @override
  String get resolvingIp => 'Resolving IP…';

  @override
  String get millisecondsUnit => ' ms';

  @override
  String get refreshLatency => 'Refresh latency';

  @override
  String get checkingLatency => 'Checking latency';

  @override
  String get checkingLatencyShort => 'Checking…';

  @override
  String get openTrafficDashboard => 'Open traffic dashboard';

  @override
  String get refreshActiveSubscription => 'Refresh current subscription';

  @override
  String get refreshActiveSubscriptionUnavailable =>
      'Manual imports cannot be refreshed';

  @override
  String activeSubscriptionRefreshComplete(String name) {
    return '$name updated';
  }

  @override
  String get trafficDashboardTitle => 'Traffic dashboard';

  @override
  String get serverNetworkTitle => 'Server and network';

  @override
  String get serverNetworkExitIp => 'VPN exit IP';

  @override
  String get serverNetworkEndpoint => 'Server address';

  @override
  String get serverNetworkPort => 'Port';

  @override
  String get serverNetworkProtocol => 'Protocol';

  @override
  String get serverNetworkTransport => 'Transport';

  @override
  String get serverNetworkSecurity => 'Security';

  @override
  String get serverNetworkOrganization => 'ISP / network organization';

  @override
  String get serverNetworkCountry => 'IP location';

  @override
  String get serverNetworkCity => 'City';

  @override
  String get serverNetworkTimezone => 'Time zone';

  @override
  String get serverNetworkPrefix => 'Network prefix';

  @override
  String get serverNetworkRefresh => 'Refresh network information';

  @override
  String get serverNetworkError =>
      'Network details are unavailable. The VPN connection is not affected.';

  @override
  String get serverNetworkSource =>
      'IP data: ip.guide. The exit IP is sent to this service when you open these details. Location is approximate.';

  @override
  String get serverNetworkPending => 'Waiting for a confirmed VPN exit IP';

  @override
  String get trafficDashboardSubtitle =>
      'Live speed, session totals, and connection info';

  @override
  String get trafficDashboardDownload => 'Download';

  @override
  String get trafficDashboardUpload => 'Upload';

  @override
  String get trafficDashboardSessionTraffic => 'Session traffic';

  @override
  String get trafficDashboardConnectedFor => 'Connected for';

  @override
  String get trafficDashboardGraphTitle => 'Network speed';

  @override
  String trafficDashboardGraphMax(String speed) {
    return 'Peak $speed';
  }

  @override
  String get trafficDashboardNoSamples => 'Waiting for traffic data';

  @override
  String get trafficDashboardConnectionState => 'Connection';

  @override
  String get trafficDashboardCurrentProfile => 'Profile';

  @override
  String get trafficDashboardActiveProxy => 'Proxy';

  @override
  String get trafficDashboardServerIp => 'Server IP';

  @override
  String get trafficDashboardPublicIp => 'External IP';

  @override
  String get trafficDashboardPublicIpHint =>
      'Public address of your current connection';

  @override
  String get trafficDashboardPublicIpRefresh => 'Refresh external IP';

  @override
  String get trafficDashboardPublicIpError =>
      'Could not refresh your IP. Try again.';

  @override
  String get trafficDashboardPublicIpCooldown =>
      'Refresh available every 4 seconds';

  @override
  String get trafficDashboardDownloadTotal => 'Downloaded';

  @override
  String get trafficDashboardUploadTotal => 'Uploaded';

  @override
  String get trafficDashboardStateConnected => 'Connected';

  @override
  String get trafficDashboardStateConnecting => 'Connecting';

  @override
  String get trafficDashboardStateDisconnected => 'Disconnected';

  @override
  String trafficDashboardUptimeHours(int hours, int minutes) {
    return '$hours h $minutes min';
  }

  @override
  String trafficDashboardUptimeMinutes(int minutes, int seconds) {
    return '$minutes min $seconds s';
  }

  @override
  String trafficDashboardUptimeSeconds(int seconds) {
    return '$seconds s';
  }

  @override
  String get notAvailableShort => 'N/A';

  @override
  String daysLeft(int days) {
    return '$days days left';
  }

  @override
  String get daysLeftUnlimited => '∞ days left';

  @override
  String get unlimitedTraffic => 'Unlimited';

  @override
  String get unlimitedSymbol => '∞';

  @override
  String get welcomeGreeting => 'Hi';

  @override
  String get welcomeTitlePrefix => 'Welcome to';

  @override
  String get welcomeSubtitle => 'Fast Android VPN client';

  @override
  String get welcomeTapHint => 'tap anywhere to continue';

  @override
  String get hapticTitle => 'Vibration';

  @override
  String get hapticSubtitle => 'Light vibration for important actions';

  @override
  String get statusNotificationTitle => 'Notification status';

  @override
  String get statusNotificationSubtitle =>
      'Shows the selected server, speed, and latency while VPN is active.';

  @override
  String get notificationSettingsTitle => 'VPN notification';

  @override
  String get notificationSettingsSubtitle =>
      'Server, traffic, latency, and refresh rate.';

  @override
  String get notificationTrafficDisplayTitle => 'What to show in notification';

  @override
  String get notificationTrafficDisplaySubtitle =>
      'Current speed, total transferred, or both.';

  @override
  String get notificationTrafficDisplaySpeed => 'Current speed';

  @override
  String get notificationTrafficDisplayTotal => 'Total transferred';

  @override
  String get notificationTrafficDisplayBoth => 'Speed and total';

  @override
  String get notificationTrafficTotalLabel => 'Total traffic';

  @override
  String get notificationTrafficRefreshTitle => 'Traffic refresh';

  @override
  String get notificationTrafficRefreshSubtitle =>
      'How often to update data in the notification.';

  @override
  String notificationTrafficRefreshSeconds(int seconds) {
    return '$seconds s';
  }

  @override
  String get notificationConnected => 'VPN connected';

  @override
  String get notificationPingChecking => '...';

  @override
  String get notificationPingUnavailable => 'Latency unavailable';

  @override
  String get notificationRefreshPingAction => 'Refresh latency';

  @override
  String get notificationStopAction => 'Stop';

  @override
  String get hideServerIpTitle => 'Hide server IP';

  @override
  String get hideServerIpSubtitle => 'Masks last two octets of the IP address';

  @override
  String get memoryLimitTitle => 'Soft core memory limit';

  @override
  String get memoryLimitEnabledSubtitle =>
      'Optional adaptive limit for memory managed by the Go part of sing-box. The value is applied immediately and does not limit the whole app.';

  @override
  String get memoryLimitDisabledSubtitle =>
      'Disabled. The Go part of sing-box manages memory without an Etonify budget and may retain more RAM. Takes effect after app restart.';

  @override
  String get memoryLimitDisableWarningTitle => 'Disable the soft core limit?';

  @override
  String get memoryLimitDisableWarningMessage =>
      'Without the soft limit, the Go part of sing-box may retain unused memory for longer. This does not change Flutter or Android memory limits and does not affect system process termination. The change takes effect after restarting Etonify.';

  @override
  String get memoryLimitDisableConfirm => 'Disable';

  @override
  String get enableInboundTitle => 'Enabled';

  @override
  String get vpnInDescription =>
      'VPN TUN is the Android system VPN path for phone traffic. Apps see an Android VPN, while routing decides what goes through proxy or direct.';

  @override
  String get vpnInboundEnabledSubtitle =>
      'Creates a VPN TUN inbound and routes traffic through it';

  @override
  String get inboundNoneEnabled =>
      'Enable VPN TUN or Proxy In before starting.';

  @override
  String get mtuTitle => 'MTU';

  @override
  String get mtuSubtitle => 'TUN interface packet size';

  @override
  String get mtuInputRange => 'Enter a value from 1280 to 9000.';

  @override
  String get mtuInvalidValue => 'Use a value from 1280 to 9000.';

  @override
  String get strictRouteTitle => 'Prevent VPN bypass';

  @override
  String get strictRouteSubtitle =>
      'Forces traffic through VPN and reduces the chance of traffic escaping the tunnel';

  @override
  String get tunImplementationTitle => 'TUN network stack';

  @override
  String get tunImplementationSubtitle =>
      'Controls how the client handles TCP and UDP traffic inside the VPN';

  @override
  String get tunImplementationNative => 'sing-tun (recommended)';

  @override
  String get tunImplementationNativeSubtitle =>
      'Built-in network stack for VPN traffic.';

  @override
  String get tunImplementationSystem => 'System (Android)';

  @override
  String get tunImplementationSystemSubtitle =>
      'Uses the Android system network stack for TCP and UDP. Compatibility depends on the device and its firmware.';

  @override
  String get vpnEnableIpv6Title => 'IPv6 support';

  @override
  String get vpnEnableIpv6Subtitle =>
      'Route IPv6 through TUN. Disable if your provider or proxy does not support IPv6.';

  @override
  String get proxyInDescription =>
      'Proxy In / mixed is a local HTTP/SOCKS entry for apps or other devices that you configure manually. It is not the Android system VPN.';

  @override
  String get proxyInboundEnabledSubtitle =>
      'Starts a local mixed inbound for apps and devices';

  @override
  String get allowLanConnectionsTitle => 'Allow LAN connections';

  @override
  String get allowLanConnectionsSubtitle =>
      'If enabled, listen on 0.0.0.0, otherwise on 127.0.0.1';

  @override
  String get portTitle => 'Port';

  @override
  String get proxyPortSubtitle => 'Local mixed inbound port';

  @override
  String get connectionModeTitle => 'Connection mode';

  @override
  String get connectionModeSubtitle =>
      'VPN covers the whole phone. Local proxy is used only by apps and devices configured with its address manually.';

  @override
  String get connectionModeVpn => 'VPN';

  @override
  String get connectionModeVpnSubtitle =>
      'System Android VPN for all phone traffic';

  @override
  String get connectionModeProxy => 'Proxy';

  @override
  String get connectionModeProxySubtitle =>
      'Local HTTP/SOCKS without a system VPN';

  @override
  String connectionModeActiveStatus(String mode) {
    return 'Active: $mode';
  }

  @override
  String get connectionModeVpnStatusName => 'VPN TUN';

  @override
  String get connectionModeProxyStatusName => 'Proxy';

  @override
  String get advancedTunTitle => 'Advanced TUN settings';

  @override
  String get advancedTunSubtitle =>
      'MTU, strict routing, and network stack implementation';

  @override
  String get localProxyTitle => 'Local proxy';

  @override
  String get localProxySubtitle =>
      'Additional HTTP/SOCKS endpoint for manually configured apps';

  @override
  String get localProxySettingsSubtitle =>
      'Address, port, and access credentials';

  @override
  String get lanProxySecurityTitle => 'Access protected';

  @override
  String get lanProxySecuritySubtitle =>
      'LAN devices must provide the username and password. Authentication prevents unauthorized use but does not encrypt the local network by itself.';

  @override
  String get proxyUsernameTitle => 'Username';

  @override
  String get proxyUsernameSubtitle =>
      '1–64 characters, without spaces or a colon';

  @override
  String get proxyPasswordTitle => 'Password';

  @override
  String get regenerateProxyPasswordTitle => 'Change password';

  @override
  String get copyProxyCredentialsTitle => 'Copy connection details';

  @override
  String get proxyCredentialsCopied => 'Proxy connection details copied';

  @override
  String get proxyEndpointTitle => 'Address';

  @override
  String get proxyLanAddressHint => 'Phone IP';

  @override
  String get dnsUsePresetTitle => 'Use preset';

  @override
  String get dnsResolverTitle => 'Resolver';

  @override
  String get dnsResolverHelpTooltip => 'What is this DNS server for?';

  @override
  String get dnsDirectResolverHelp =>
      'Looks up IP addresses for sites that connect directly. By default, these DNS queries also go directly.';

  @override
  String get dnsProxyResolverHelp =>
      'Looks up IP addresses for sites that use the proxy. The queries go through your selected proxy.';

  @override
  String get dnsDirectPresetSubtitle => 'Default: Yandex DNS';

  @override
  String get dnsYandexPreset => 'Yandex DNS';

  @override
  String get dnsYandexDohPreset => 'Yandex DoH';

  @override
  String get dnsDirectResolverSubtitle =>
      'DNS for direct requests without proxy';

  @override
  String get dnsProxyPresetSubtitle =>
      'Recommended: https://dns.cloudflare.com/dns-query';

  @override
  String get dnsProxyResolverSubtitle => 'DNS for requests through proxy';

  @override
  String get dnsResolverTypeTitle => 'Resolver type';

  @override
  String get dnsPresetDevice => 'Device network';

  @override
  String get dnsPresetCustom => 'Custom';

  @override
  String get dnsPresetDeviceSubtitle =>
      'Use DNS from the current Android network.';

  @override
  String get dnsPresetCustomSubtitle =>
      'Enter an IP/host (UDP by default) or use udp://, tcp://, tls://, or https://.';

  @override
  String get dnsPresetUdpSubtitle => 'Plain UDP DNS. Fast, but not encrypted.';

  @override
  String get dnsPresetTcpSubtitle =>
      'Plain TCP DNS. More stable on some networks, but not encrypted.';

  @override
  String get dnsPresetTlsSubtitle => 'DNS over TLS. Encrypted DNS on port 853.';

  @override
  String get dnsPresetHttpsSubtitle =>
      'DNS over HTTPS. Encrypted DNS over HTTPS, often best through proxy.';

  @override
  String get dnsProtectionTitle => 'Protection';

  @override
  String get dnsSecureOnlyTitle => 'Use only encrypted DNS';

  @override
  String get dnsSecureOnlySubtitle =>
      'Use DoH or DoT for traffic. Plain resolvers are replaced with encrypted presets. System DNS may still resolve server addresses.';

  @override
  String get dnsDirectThroughProxyTitle =>
      'Send direct DNS queries through the proxy';

  @override
  String get dnsDirectThroughProxySubtitle =>
      'With a proxy selected, queries to the configured direct DNS server go through it. Websites still connect directly.';

  @override
  String get dnsSharedProxyPreset => 'Same as proxy DNS';

  @override
  String get dnsSharedProxyDescription =>
      'Direct sites use the same DNS server as proxy traffic. The sites themselves still connect directly.';

  @override
  String get dnsSystemProxyUnavailable =>
      'System DNS cannot be sent through a proxy. Choose another resolver to enable this option.';

  @override
  String get urlTestUrlTitle => 'Test URL';

  @override
  String get urlTestUrlSubtitle =>
      'If the subscription already defines a value, that value is used';

  @override
  String get urlTestIntervalTitle => 'Interval, sec.';

  @override
  String get urlTestIntervalCompactTitle => 'Check interval';

  @override
  String get urlTestIntervalSubtitle =>
      'How often proxies are checked for automatic selection';

  @override
  String get urlTestTimeoutTitle => 'Timeout, sec.';

  @override
  String get urlTestTimeoutCompactTitle => 'Test timeout';

  @override
  String get urlTestTimeoutSubtitle =>
      'How long to wait for one proxy test before failing it';

  @override
  String get urlTestConcurrencyTitle => 'Test concurrency';

  @override
  String get urlTestConcurrencySubtitle =>
      'How many proxies URLTest checks at the same time';

  @override
  String get urlTestSingleRetestTitle => 'Quick retry delay, sec.';

  @override
  String get urlTestSingleRetestCompactTitle => 'Quick retry';

  @override
  String get urlTestSingleRetestSubtitle =>
      'How long to wait before one quick recheck after a proxy fails';

  @override
  String get locationLookupTitle => 'Locations';

  @override
  String get locationLookupSubtitle =>
      'IP and country through the proxies themselves';

  @override
  String get locationLookupLimitTitle => 'Check best proxies';

  @override
  String get locationLookupLimitSubtitle =>
      'After URLTest, the app resolves external IP and country for this many fastest outbounds';

  @override
  String get locationLookupTimeoutTitle => 'Request timeout';

  @override
  String get locationLookupTimeoutSubtitle =>
      'How long to wait for external IP and country for one server';

  @override
  String get locationLookupConcurrencyTitle => 'Parallel requests';

  @override
  String get locationLookupConcurrencySubtitle =>
      'How many location requests may run at the same time';

  @override
  String settingsSecondsShort(int seconds) {
    return '${seconds}s';
  }

  @override
  String get serverRequestTitle => 'Server request';

  @override
  String get sendHwidTitle => 'Send HWID';

  @override
  String get sendHwidSubtitle => 'Required by some Happ subscriptions';

  @override
  String get sendHwidGlobalEnabledSubtitle =>
      'HWID is sent because the global provider permission is enabled. Disabling it here does not override the global setting.';

  @override
  String get useCustomHwidTitle => 'Set a custom HWID';

  @override
  String get useCustomHwidSubtitle => 'Use it instead of this device\'s HWID';

  @override
  String get customUserAgentTitle => 'Custom User-Agent';

  @override
  String get customUserAgentSubtitle =>
      'Overrides the default Etonify user agent for this subscription';

  @override
  String get customHwidTitle => 'Custom HWID';

  @override
  String get customHwidSubtitle => 'Leave empty to use the device HWID';

  @override
  String get customRequestHeadersTitle => 'Custom headers';

  @override
  String get customRequestHeadersSubtitle =>
      'One header per line in Header: value format';

  @override
  String get hwidTitle => 'HWID';

  @override
  String get hwidSubtitle =>
      'Your device identifier used by some subscription providers';

  @override
  String get hwidValueTitle => 'Your HWID';

  @override
  String get coreStartFailedTitle => 'Failed to start core';

  @override
  String coreStartFailedMessage(String message) {
    return 'sing-box failed to start.\n\n$message';
  }

  @override
  String get vpnStopFailed =>
      'VPN did not stop completely. Open logs and try again.';

  @override
  String get clearLogsTitle => 'Clear app log';

  @override
  String get logsFilterTitle => 'Filter';

  @override
  String get logsFilterAll => 'All';

  @override
  String get singBoxLogLevelTitle => 'sing-box log level';

  @override
  String get logLevelTrace => 'Trace';

  @override
  String get logLevelDebug => 'Debug';

  @override
  String get logLevelInfo => 'Info';

  @override
  String get logLevelWarning => 'Warning';

  @override
  String get logLevelError => 'Error';

  @override
  String get noLogsTitle => 'No logs yet';

  @override
  String get logsNoMatches => 'No entries at this level';

  @override
  String get logsExportTitle => 'Export logs';

  @override
  String get logsExportPrivacyTitle => 'Privacy policy updated';

  @override
  String get logsExportDescription =>
      'Diagnostic exports include Etonify and core versions, your device model, Android version, network type and VPN status. Etonify saves the report on request. Sending it is up to you.';

  @override
  String get logsExportPrivacyDecline => 'Not now';

  @override
  String get logsExportPrivacyAccept => 'Agree and export';

  @override
  String get logsExportSaved => 'Log file saved';

  @override
  String get logsExportFailed => 'Could not save logs';

  @override
  String get continueLabel => 'Get started';

  @override
  String get subscriptionsTab => 'Subscriptions';

  @override
  String get subscriptionsTitle => 'Subscriptions';

  @override
  String get settingsProfilesChecksTitle => 'Subscriptions and checks';

  @override
  String get settingsProfilesChecksSubtitle =>
      'Server checks · HWID · profile options';

  @override
  String get addSubscription => 'Add subscription';

  @override
  String get addSubscriptionQuickTitle => 'Add profile';

  @override
  String get addSubscriptionQuickSubtitle =>
      'Choose how to import a subscription.';

  @override
  String get addSubscriptionFromClipboard => 'Clipboard';

  @override
  String get addSubscriptionManual => 'Manual';

  @override
  String get addSubscriptionReadingClipboard => 'Reading clipboard…';

  @override
  String get addSubscriptionReadingFile => 'Reading file…';

  @override
  String get addSubscriptionImporting => 'Importing subscription…';

  @override
  String get addSubscriptionSaving => 'Saving profile…';

  @override
  String get addSubscriptionDone => 'Subscription added';

  @override
  String get clipboardEmpty => 'Clipboard is empty';

  @override
  String get scanQrCode => 'Scan QR';

  @override
  String get showQrCode => 'Show QR';

  @override
  String get subscriptionQrTitle => 'Subscription QR';

  @override
  String get subscriptionQrHint =>
      'Scan this code on another device to import the subscription.';

  @override
  String get subscriptionQrUnsupported =>
      'This subscription cannot be shared as QR yet.';

  @override
  String get invalidQrSubscription =>
      'The QR code does not contain a supported subscription link.';

  @override
  String get subscriptionUrl => 'Subscription URL';

  @override
  String get editSubscriptionUrlAction => 'Edit URL';

  @override
  String get saveAction => 'Save';

  @override
  String get subscriptionUrlEditHint =>
      'A profile can update from one URL. If an old import glued several links together, keep the required line and add the other sources as separate profiles. Refresh the subscription after saving.';

  @override
  String get subscriptionUrlSingleSourceRequired =>
      'Keep one URL. Add the other sources as separate profiles.';

  @override
  String get subscriptionUrlOrContent => 'Link or configuration';

  @override
  String get subscriptionUrlOrContentHint =>
      'For example, https://…, vless://…, or JSON';

  @override
  String get importFromFile => 'From file';

  @override
  String get invalidSubscriptionFile => 'Failed to read the subscription file';

  @override
  String get backupUseSettingsImport =>
      'This is an Etonify backup. Import it from Settings → Import.';

  @override
  String get subscriptionName => 'Name (optional)';

  @override
  String get add => 'Add';

  @override
  String get cancel => 'Cancel';

  @override
  String get delete => 'Delete';

  @override
  String get refresh => 'Refresh';

  @override
  String get reparseProxies => 'Reparse proxies';

  @override
  String get subscriptionLocalImportBadge => 'Local import';

  @override
  String get refreshAll => 'Refresh all';

  @override
  String get refreshSubscriptions => 'Refresh subscriptions';

  @override
  String get subscriptionSortTitle => 'Sort subscriptions';

  @override
  String get subscriptionSortManual => 'Current order';

  @override
  String get subscriptionSortByName => 'By name';

  @override
  String get subscriptionSortByUpdated => 'By last update';

  @override
  String get subscriptionSortByServers => 'By proxy count';

  @override
  String get subscriptionActionsTitle => 'Subscription actions';

  @override
  String get subscriptionCopyUrl => 'URL to clipboard';

  @override
  String get subscriptionShowUrlQr => 'Show URL QR code';

  @override
  String get subscriptionUrlCopied => 'Subscription URL copied';

  @override
  String get subscriptionImportHelpAction => 'Help';

  @override
  String subscriptionsRefreshAllComplete(int updated, int failed) {
    return 'Updated $updated subscriptions, $failed failed';
  }

  @override
  String subscriptionsRefreshAllProgress(int completed, int total) {
    return 'Updating $completed of $total';
  }

  @override
  String get deleteSubscription => 'Delete subscription?';

  @override
  String get deleteSubscriptionConfirm =>
      'This will remove all proxies from this subscription.';

  @override
  String get subscriptionDetailsTitle => 'Subscription';

  @override
  String get subscriptionMovedTitle => 'Subscription moved';

  @override
  String get ignoreAction => 'Ignore';

  @override
  String get updateUrlAction => 'Update URL';

  @override
  String get autoUpdateTitle => 'Auto update';

  @override
  String get disableAutoUpdateTitle => 'Disable auto update';

  @override
  String get disabledLabel => 'Disabled';

  @override
  String refreshesEvery(String interval) {
    return 'Refreshes every: $interval';
  }

  @override
  String get usageTitle => 'Usage';

  @override
  String spentTraffic(String usage) {
    return 'Spent $usage';
  }

  @override
  String untilDate(String date) {
    return 'Until $date';
  }

  @override
  String get infoTitle => 'Information';

  @override
  String get supportUrlLabel => 'Support';

  @override
  String get websiteLabel => 'Website';

  @override
  String get newUrlTitle => 'NewURL';

  @override
  String get movedSubscriptionMessage =>
      'The server reported that this subscription moved to a new URL.';

  @override
  String get movedSubscriptionPrompt =>
      'The server reports a new subscription URL. Update it now or keep the current one?';

  @override
  String get noSubscriptions => 'No subscriptions yet';

  @override
  String get noProxies => 'No proxies';

  @override
  String get noSubscriptionsHint => 'Tap + to add a subscription URL';

  @override
  String outboundsCount(int count) {
    return '$count proxies';
  }

  @override
  String subscriptionServersCount(int count) {
    return '$count proxies';
  }

  @override
  String get subscriptionReparseRecommended => 'Reparse needed';

  @override
  String get subscriptionProxyTypeLabel => 'Proxies';

  @override
  String moreProxies(int count) {
    return '…$count more proxies';
  }

  @override
  String lastUpdatedDateTime(String date, String time) {
    return 'Updated $date at $time';
  }

  @override
  String trafficUsage(String used, String total) {
    return '$used / $total';
  }

  @override
  String get expired => 'Expired';

  @override
  String get loading => 'Loading…';

  @override
  String get error => 'Error';

  @override
  String get invalidUrl => 'Please enter a valid URL';

  @override
  String get fetchFailed => 'Failed to fetch subscription';

  @override
  String get subscriptionSavedWithFetchWarning =>
      'The subscription was saved, but the server did not respond. You can change HWID or headers and refresh it later.';

  @override
  String subscriptionSavedWithFetchWarningReason(String reason) {
    return 'The subscription was saved without servers. Reason: $reason Fix the link, HWID, or headers, then refresh it.';
  }

  @override
  String get subscriptionErrorInvalidUrl =>
      'The subscription link is invalid. Copy it again and make sure it starts with http:// or https://.';

  @override
  String get subscriptionErrorHttpsRequired =>
      'Use an HTTPS address to load this subscription. Plain HTTP is allowed only for local loopback addresses.';

  @override
  String get subscriptionErrorUnsafeRedirect =>
      'The subscription server tried to redirect from HTTPS to insecure HTTP. Etonify blocked the redirect.';

  @override
  String get subscriptionErrorRedirect =>
      'The subscription link redirects incorrectly or too many times. Ask the provider for a direct link.';

  @override
  String get subscriptionErrorHttp400 =>
      'The server rejected the request (HTTP 400). Check the link and its parameters.';

  @override
  String get subscriptionErrorHttp401 =>
      'Authorization failed (HTTP 401). The token, login, or HWID may be invalid.';

  @override
  String get subscriptionErrorHttp402 =>
      'Payment is required (HTTP 402). Renew the subscription or contact the provider.';

  @override
  String get subscriptionErrorHttp403 =>
      'Access is denied (HTTP 403). The subscription may be expired, blocked, or require the correct HWID.';

  @override
  String get subscriptionErrorHttp404 =>
      'Subscription not found (HTTP 404). The link may have been removed or copied incorrectly.';

  @override
  String get subscriptionErrorHttp408 =>
      'The subscription server timed out (HTTP 408). Try again later.';

  @override
  String get subscriptionErrorHttp410 =>
      'The subscription has expired or was removed (HTTP 410). Request a new link from the provider.';

  @override
  String get subscriptionErrorHttp429 =>
      'Too many requests (HTTP 429). Wait a little before trying again.';

  @override
  String get subscriptionErrorHttp500 =>
      'The subscription server has an internal error (HTTP 500). This is a provider-side problem.';

  @override
  String get subscriptionErrorHttp502 =>
      'The subscription gateway is unavailable (HTTP 502). The provider cannot reach its upstream server right now.';

  @override
  String get subscriptionErrorHttp503 =>
      'The subscription service is temporarily unavailable (HTTP 503), possibly due to maintenance.';

  @override
  String get subscriptionErrorHttp504 =>
      'The provider\'s upstream server did not respond in time (HTTP 504). Try again later.';

  @override
  String subscriptionErrorHttpStatus(int status) {
    return 'The subscription server returned HTTP $status. Check the provider status or ask for a new link.';
  }

  @override
  String get subscriptionErrorDns =>
      'The subscription host could not be found. Check the domain, DNS, and internet connection.';

  @override
  String get subscriptionErrorConnection =>
      'Could not connect to the subscription server. Check your internet connection or try again later.';

  @override
  String get subscriptionErrorTls =>
      'A secure connection to the subscription server failed. Its TLS certificate may be invalid or expired.';

  @override
  String get subscriptionErrorEmptyResponse =>
      'The subscription server returned an empty response. The link may be expired or the provider may be having problems.';

  @override
  String get subscriptionErrorHtmlResponse =>
      'The server returned a web page instead of a subscription. The link may open a login or error page.';

  @override
  String get subscriptionErrorResponseTooLarge =>
      'The subscription response is too large and was blocked to protect the app.';

  @override
  String get subscriptionErrorNoUsableProxies =>
      'No supported proxy servers were found in the subscription. It may be empty, expired, or use an unsupported format.';

  @override
  String get wireGuardUnsupportedMessage =>
      'Starting with version 0.3.1, Etonify does not support WireGuard because of protocol stability issues. Use a server with another protocol.';

  @override
  String get wireGuardServersSkippedMessage =>
      'WireGuard servers were skipped. Starting with version 0.3.1, Etonify does not support WireGuard because of protocol stability issues.';

  @override
  String get subscriptionErrorInvalidContent =>
      'The server response is not a valid subscription. Check that the link points directly to a subscription file.';

  @override
  String get subscriptionErrorHappInvalid =>
      'The Happ link could not be decrypted or contains an invalid subscription URL. Copy a fresh link and try again.';

  @override
  String get subscriptionErrorUnknown =>
      'The subscription could not be processed. Check the link and open Diagnostics for the technical reason.';

  @override
  String get sourceLabel => 'Source';

  @override
  String importedFromFileLabel(String name) {
    return 'Imported from file: $name';
  }

  @override
  String get deepLinkImportTitle => 'Import subscription';

  @override
  String get deepLinkImportMessage =>
      'Do you really want to import this subscription?';

  @override
  String get deepLinkImportNameLabel => 'Name';

  @override
  String get deepLinkImportAction => 'Import';

  @override
  String get deepLinkImportSourceLabel => 'Source link';

  @override
  String get deepLinkImportResolvedUrlLabel => 'Resolved subscription URL';

  @override
  String get deepLinkImportHappBadge => 'Happ subscription';

  @override
  String get deepLinkImportHappNotice =>
      'Some Happ subscriptions require an HWID. Etonify sends it only after you confirm.';

  @override
  String get deepLinkImportHappSendHwidAction => 'Send HWID and import';

  @override
  String get deepLinkImportHappWithoutHwidAction => 'Import without HWID';

  @override
  String get deepLinkImportHappCancelAction => 'Do not import';

  @override
  String get deepLinkImportUserAgentLabel => 'User-Agent';

  @override
  String get deepLinkImportHwidLabel => 'HWID';

  @override
  String get deepLinkImportHwidValue => 'Will be sent only after confirmation';

  @override
  String deepLinkImportSuccess(String name) {
    return 'Subscription \"$name\" imported';
  }

  @override
  String deepLinkImportAlreadyExists(String name) {
    return 'Subscription \"$name\" is already added';
  }

  @override
  String get happCryptoLinkImportedLabel => 'Imported from a Happ link';

  @override
  String get happCryptoLinkTitle => 'Happ link';

  @override
  String get happCryptUnsupportedTitle => 'Happ crypt5';

  @override
  String get happCryptUnsupportedMessage =>
      'This Happ link is not supported yet.';

  @override
  String get happImportTitle => 'Happ subscription';

  @override
  String get happImportMessage =>
      'This Happ subscription may require an HWID. Send it now or try importing without it.';

  @override
  String get subscriptionOperationSlowWarning =>
      'The subscription server is taking longer than usual. Check the link or network if this keeps happening.';

  @override
  String get subscriptionOperationTimeout =>
      'The subscription server did not respond in time. Check the link or network and try again.';

  @override
  String get continueAction => 'Continue';

  @override
  String get routingTitle => 'Routing';

  @override
  String get routingSubtitle => 'Traffic routing rules';

  @override
  String get bypassLocalNetworkTitle => 'Bypass local network';

  @override
  String get bypassLocalNetworkSubtitle =>
      'Route private and LAN addresses directly';

  @override
  String get russiaRoutesTitle => 'Smart routing';

  @override
  String get russiaRoutesRunetFreedomBadge => 'runetfreedom';

  @override
  String get russiaRoutesDomainListBadge => 'domain-list-community';

  @override
  String get russiaRoutesSubtitle =>
      'Russian services go direct while blocked resources stay on VPN.';

  @override
  String get russiaRoutesInstallAction => 'Download rules';

  @override
  String get russiaRoutesReinstallAction => 'Update';

  @override
  String get russiaRoutesUpdateAction => 'Check now';

  @override
  String russiaRoutesUpdateAvailable(String version) {
    return 'A new rules version is available: $version';
  }

  @override
  String get russiaRoutesLatest => 'The latest rules version is installed.';

  @override
  String get russiaRoutesEnableTitle => 'Enable smart routing';

  @override
  String get russiaRoutesEnabledSubtitle =>
      'Apply the prepared rules to the VPN connection.';

  @override
  String get russiaRoutesMissingSubtitle =>
      'The bundled database works offline and is connected when enabled.';

  @override
  String get russiaRoutesPreparingStatus => 'Updating rules...';

  @override
  String get russiaRoutesPreparingHint =>
      'The installed rules are available while the update runs.';

  @override
  String get russiaRoutesStageChecking => 'Checking rule version…';

  @override
  String get russiaRoutesStageDownloading => 'Downloading rule archive…';

  @override
  String get russiaRoutesStageVerifying => 'Verifying archive integrity…';

  @override
  String get russiaRoutesStageExtracting => 'Extracting SRS files…';

  @override
  String get russiaRoutesStageCategories => 'Updating service lists…';

  @override
  String get russiaRoutesStageCompiling => 'Compiling local rules…';

  @override
  String get russiaRoutesStageActivating => 'Applying rules…';

  @override
  String get russiaRoutesStageComplete => 'Rules updated';

  @override
  String russiaRoutesDownloadProgress(String completed, String total) {
    return 'Downloaded $completed of $total.';
  }

  @override
  String russiaRoutesItemsProgress(int completed, int total) {
    return 'Processed lists: $completed of $total.';
  }

  @override
  String russiaRoutesItemsProcessed(int completed) {
    return 'Checked categories: $completed.';
  }

  @override
  String get russiaRoutesMissingStatus => 'Rules are not installed yet';

  @override
  String get russiaRoutesMissingHint =>
      'The bundled database is connected first, then a fresh version is checked and downloaded in the background.';

  @override
  String get russiaRoutesReadyHint =>
      'Rules are stored locally. New versions are checked on startup, at most once a day.';

  @override
  String russiaRoutesReadyStatus(String versionTag) {
    return 'Ready · $versionTag';
  }

  @override
  String get russiaRoutesLiveSource => 'runetfreedom';

  @override
  String get russiaRoutesBundledSource => 'bundled database';

  @override
  String russiaRoutesSourceMeta(
    String source,
    String verifiedAt,
    int fileCount,
  ) {
    return 'Source: $source · $verifiedAt · files: $fileCount';
  }

  @override
  String russiaRoutesMeta(
    String installedAt,
    String domainListUpdatedAt,
    int categoryCount,
    int domainCount,
  ) {
    return 'runetfreedom: $installedAt · domain-list-community: $domainListUpdatedAt · categories: $categoryCount · domains: $domainCount';
  }

  @override
  String get adBlockTitle => 'Ad blocking';

  @override
  String get adBlockSubtitle =>
      'The client downloads a local rule-set itself and wires it into routing.';

  @override
  String get adBlockDownloadAction => 'Download';

  @override
  String get adBlockDownloadAndEnableAction => 'Download and enable';

  @override
  String get adBlockUpdateAction => 'Update';

  @override
  String get adBlockEnableTitle => 'Enable local blocking';

  @override
  String get adBlockEnabledSubtitle =>
      'Use the downloaded local rule-set for DNS and route reject.';

  @override
  String get adBlockMissingSubtitle =>
      'Download the filter package first in order to use it.';

  @override
  String get adBlockDownloadingStatus =>
      'Downloading and building the local filter...';

  @override
  String get adBlockDeletingStatus => 'Deleting the filter…';

  @override
  String get adBlockStageConnecting => 'Connecting to AdGuard…';

  @override
  String get adBlockStageDownloading => 'Downloading the filter list…';

  @override
  String get adBlockStageCompiling => 'Building the local rule set…';

  @override
  String get adBlockStageActivating => 'Replacing the rule set safely…';

  @override
  String get adBlockStageComplete => 'Filter updated';

  @override
  String get adBlockPreparingHint => 'Preparing the download…';

  @override
  String adBlockDownloadedProgress(String completed) {
    return 'Downloaded $completed';
  }

  @override
  String adBlockDownloadProgress(String completed, String total) {
    return '$completed of $total';
  }

  @override
  String adBlockDownloadProgressEta(
    String completed,
    String total,
    int seconds,
  ) {
    return '$completed of $total · about ${seconds}s left';
  }

  @override
  String get adBlockMissingStatus => 'Filter is not downloaded yet';

  @override
  String get adBlockMissingHint =>
      'Download the AdGuard filter to enable blocking. The filter will be stored on this device.';

  @override
  String adBlockReadyStatus(int blockedCount) {
    return 'Filter is ready, domains: $blockedCount';
  }

  @override
  String adBlockMeta(String updatedAt, int allowedCount) {
    return 'Updated: $updatedAt · exceptions: $allowedCount';
  }

  @override
  String get splitRoutingTitle => 'Split routing';

  @override
  String get splitRoutingSubtitle =>
      'Choose which apps use the VPN and which connect directly.';

  @override
  String get splitRoutingUnavailableTitle => 'Temporarily unavailable';

  @override
  String get splitRoutingUnavailableMessage =>
      'Split tunneling does not work correctly right now. We are working on a fix. Follow updates.';

  @override
  String get splitRoutingTunOnly =>
      'Available only in VPN mode. Local proxy mode cannot manage apps.';

  @override
  String get splitRoutingModeTitle => 'Mode';

  @override
  String get splitRoutingModeDisabled => 'Off';

  @override
  String get splitRoutingModeDisabledSubtitle => 'Split routing is not used';

  @override
  String get splitRoutingModeProxySelected => 'Through VPN';

  @override
  String get splitRoutingModeProxySelectedSubtitle =>
      'Only selected apps use the VPN';

  @override
  String get splitRoutingModeBypassSelected => 'Outside VPN';

  @override
  String get splitRoutingModeBypassSelectedSubtitle =>
      'Selected apps connect directly';

  @override
  String get splitRoutingLockdownWarning =>
      'Android Always-on VPN with \'Block connections without VPN\' can block network access for apps selected outside the VPN.';

  @override
  String get splitRoutingAppsTitle => 'Applications';

  @override
  String get splitRoutingAppVisibilityNotice =>
      'Android gives Etonify the installed-app list only for selection. The list stays on this device.';

  @override
  String get splitRoutingPackagesTitle => 'Package names';

  @override
  String get splitRoutingPackagesHint => 'com.termux\norg.mozilla.firefox';

  @override
  String get splitRoutingPackagesHelper =>
      'Package name, for example org.telegram.messenger';

  @override
  String get splitRoutingPickAppsAction => 'Choose apps';

  @override
  String get splitRoutingPickAppsTitle => 'Choose apps';

  @override
  String get splitRoutingSearchHint => 'Search by app or package name';

  @override
  String get splitRoutingAndroidOnly =>
      'App picker is available on Android only';

  @override
  String get splitRoutingLoadAppsFailed => 'Failed to load installed apps';

  @override
  String splitRoutingSelectedCount(int count) {
    return '$count selected';
  }

  @override
  String get splitRoutingNoAppsTitle => 'No apps selected yet';

  @override
  String get splitRoutingNoAppsSubtitle => 'Choose apps for this mode';

  @override
  String get splitRoutingManualEditorTitle => 'Manual package list';

  @override
  String get splitRoutingManualEditorSubtitle => 'Enter package names manually';

  @override
  String refreshIntervalDaysShort(int count) {
    return '$count d';
  }

  @override
  String refreshIntervalHoursShort(int count) {
    return '$count h';
  }

  @override
  String refreshIntervalMinutesShort(int count) {
    return '$count min';
  }

  @override
  String get happCrypt5Supported => 'Available';

  @override
  String get happCrypt5Unsupported => 'Unavailable';

  @override
  String get happCrypt5Checking => 'Checking Happ crypt5...';

  @override
  String get happCrypt5SupportedDescription =>
      'This build can open Happ crypt5 links.';

  @override
  String get happCrypt5UnsupportedDescription =>
      'This build has no Happ crypt5 files. Regular subscriptions still work.';

  @override
  String get subscriptionLikelyRequiresHwidTitle => 'HWID may be required';

  @override
  String get subscriptionLikelyRequiresHwidWarning =>
      'This subscription probably requires HWID. The server returned only one outbound with app/HWID in its name. Open the subscription settings and enable HWID sending.';

  @override
  String get subscriptionLikelyRequiresHwidMessage =>
      'The server returned only one outbound, and its name looks like a placeholder related to app or HWID.\n\nThis usually means the subscription expects the device HWID in the request.\n\nEnable HWID sending now and update the subscription again?';

  @override
  String get subscriptionLikelyRequiresHwidAction => 'Enable HWID';

  @override
  String get subscriptionHwidEnabledAndUpdated =>
      'HWID sending enabled. The subscription was updated.';

  @override
  String get noValidOutboundsTitle => 'No working nodes';

  @override
  String get noValidOutboundsWarning =>
      'There are no working outbounds left in this subscription. They were filtered out during validation. Check the subscription or update it.';

  @override
  String get noValidOutboundsMessage =>
      'This subscription does not have any working outbounds left.\n\nAll nodes were filtered out during validation before startup, so the client will not try to launch sing-box with an empty proxy set.\n\nCheck the subscription, refresh it, or import a valid one.';

  @override
  String get noValidOutboundsAfterDropInvalidWarning =>
      'There are no working outbounds left in the selected subscription after invalid nodes were dropped. Check the subscription, something looks wrong with it.';

  @override
  String get noValidOutboundsAfterDropInvalidMessage =>
      'All remaining nodes in the selected subscription were dropped as invalid during startup.\n\nThe client stopped before handing a broken config to sing-box.\n\nCheck the subscription content and update or replace it.';

  @override
  String get experimentalTcpFastOpenTitle => 'TCP Fast Open';

  @override
  String get experimentalTcpFastOpenSubtitle =>
      'May reduce TCP handshake time, but support depends on the network and server.';

  @override
  String get experimentalTcpMultiPathTitle => 'TCP Multipath';

  @override
  String get experimentalTcpMultiPathSubtitle =>
      'Tries multiple network paths. Can help handoff, but may heat the phone or behave unstably.';

  @override
  String get experimentalInterruptConnectionsTitle =>
      'Interrupt active connections on node change';

  @override
  String get experimentalInterruptConnectionsSubtitle =>
      'Applies proxy changes faster, but old app connections can be dropped.';

  @override
  String get experimentalUrlTestStrictToleranceTitle =>
      'URLTest 1 ms tolerance';

  @override
  String get experimentalUrlTestStrictToleranceSubtitle =>
      'Selects the lowest-latency proxy more strictly, but may switch servers more often.';

  @override
  String get experimentalFakeIpTitle => 'Rewrite DNS answers (FakeIP)';

  @override
  String get experimentalFakeIpSubtitle =>
      'Returns temporary IP addresses so the VPN can route connections by domain. Some apps may be incompatible.';

  @override
  String get experimentalFakeIpUnavailableSubtitle =>
      'Available only with VPN TUN and split routing turned off.';

  @override
  String get tlsFragmentationTitle => 'TLS fragmentation';

  @override
  String get tlsFragmentationSubtitle =>
      'Fragments TLS handshakes for proxy outbounds. It can help with DPI, but may slow connection setup.';

  @override
  String get tlsFragmentationModeDisabled => 'Disabled';

  @override
  String get tlsFragmentationModeDisabledSubtitle =>
      'Does not change server TLS settings.';

  @override
  String get tlsFragmentationModeRecord => 'TLS record fragment';

  @override
  String get tlsFragmentationModeRecordSubtitle =>
      'Softer mode. Try this first.';

  @override
  String get tlsFragmentationModeFragment => 'TLS fragment';

  @override
  String get tlsFragmentationModeFragmentSubtitle =>
      'More aggressive mode with a 300 ms fallback delay.';

  @override
  String get blockLeaksTitle => 'Block STUN';

  @override
  String get blockLeaksSubtitle =>
      'Blocks detected UDP STUN traffic routed through Etonify. This may affect calls and other apps that use WebRTC.';

  @override
  String get addSubscriptionCaption => 'Add a subscription from a link or file';

  @override
  String get pasteSubscriptionLink => 'Paste subscription link';

  @override
  String get orManually => 'Or manually';

  @override
  String get pasteAction => 'Paste';

  @override
  String get cancelAction => 'Cancel';

  @override
  String get settingsMenuImport => 'Import';

  @override
  String get settingsMenuExport => 'Export';

  @override
  String get settingsResetAction => 'Reset settings';

  @override
  String get settingsResetTitle => 'Reset settings?';

  @override
  String get settingsResetMessage =>
      'All client settings will return to their defaults. Subscriptions and the selected server will be kept.';

  @override
  String get settingsResetSuccess => 'Settings reset to defaults';

  @override
  String get backupExportSettings => 'Export settings';

  @override
  String get backupExportProfileEncrypted =>
      'Export subscriptions with password';

  @override
  String get backupExportProfilePlain =>
      'Export subscriptions without encryption';

  @override
  String get backupPlainWarningTitle => 'The file will contain VPN keys';

  @override
  String get backupPlainWarningMessage =>
      'Plain export is readable by anyone who gets the file. Use encrypted export unless you fully trust the storage and transfer path.';

  @override
  String get backupPlainImportTitle => 'Plain profile file';

  @override
  String get backupPlainImportMessage =>
      'This file contains subscriptions and VPN keys without encryption. Import it only if you trust the source.';

  @override
  String get backupPasswordCreateTitle => 'Create export password';

  @override
  String get backupPasswordEnterTitle => 'Enter profile password';

  @override
  String get backupPasswordHint => 'Password';

  @override
  String get backupSaved => 'Backup file saved';

  @override
  String get backupImported => 'Import completed';

  @override
  String get backupUnsupportedVersion =>
      'This backup format is not supported by this client version.';

  @override
  String get backupNewerVersionTitle => 'Backup from a newer client';

  @override
  String backupNewerVersionMessage(String version) {
    return 'This file was created by Etonify $version. Some settings may not apply correctly. Continue?';
  }

  @override
  String get splitRoutingEmptyWhitelist =>
      'Choose at least one app or disable split tunneling before starting VPN.';

  @override
  String get splitRoutingUnknownAppLabel => 'App not found';

  @override
  String get splitRoutingLoadingAppLabel => 'Looking up app…';

  @override
  String get connectionStagePreparing => 'Preparing VPN';

  @override
  String get connectionStageConfiguring => 'Building config';

  @override
  String get connectionStageStarting => 'Starting core';

  @override
  String get connectionStageStopping => 'Stopping VPN';

  @override
  String get connectionStageRecovering => 'Recovering';

  @override
  String get connectionStageSelectingProxy => 'Selecting server';

  @override
  String get vpnStartTimedOut =>
      'VPN did not start within 15 seconds. Startup was stopped.';

  @override
  String get vpnStartFailed => 'Failed to start VPN.';

  @override
  String get trafficRulesTitle => 'Traffic rules';

  @override
  String get trafficRuleOverridesTitle => 'Custom rules';

  @override
  String get trafficRuleEnabled => 'Rule enabled';

  @override
  String get trafficRuleBlock => 'Block';

  @override
  String get trafficRuleDeleted => 'Rule deleted';

  @override
  String get trafficRuleUndo => 'Undo';

  @override
  String get trafficRuleOverridesHint =>
      'Rules are checked from top to bottom before the preset. Drag to change the order.';

  @override
  String get trafficRuleViaVpn => 'Via VPN';

  @override
  String get trafficRuleDirect => 'Direct';

  @override
  String get trafficRuleExactDomain => 'Exact domain';

  @override
  String get trafficRuleDomainSuffix => 'Domain and subdomains';

  @override
  String get trafficRuleIpCidr => 'IP address or CIDR';

  @override
  String get trafficRuleInvalid => 'Check the address format.';

  @override
  String get trafficRuleDuplicate => 'A rule for this address already exists.';

  @override
  String get trafficRuleEdit => 'Edit rule';

  @override
  String get trafficRuleMatchType => 'Match type';

  @override
  String get trafficRuleRoute => 'Route';

  @override
  String get trafficRouteInvalidTarget => 'Enter a domain or IP address.';

  @override
  String get trafficRoutePreviewFailed => 'Could not check the route.';

  @override
  String get trafficRoutePreviewTitle => 'Check route';

  @override
  String get trafficRoutePreviewHint =>
      'Preview based on your settings. Enter a domain or IP address.';

  @override
  String get trafficRouteTarget => 'Domain or IP address';

  @override
  String get trafficRouteBlocked => 'Blocked';

  @override
  String get trafficRouteUndetermined => 'More connection details needed';

  @override
  String get trafficRouteDefault => 'Default rule';

  @override
  String get trafficRuleBundleCurated => 'Direct service list';

  @override
  String get trafficRuleBundleAi => 'AI services';

  @override
  String get trafficRuleBundleSocial => 'Social networks';

  @override
  String get trafficRuleDataReady => 'Ready';

  @override
  String get trafficRuleDataUnavailable => 'Unavailable';

  @override
  String get trafficRuleDataSavedCopy => 'Update failed. Using the saved copy.';

  @override
  String trafficRuleDataUpdateBundle(String bundle) {
    return 'Update $bundle';
  }

  @override
  String get trafficRouteLocalDns => 'System DNS';

  @override
  String get trafficRulesSettingsTitle => 'Traffic rules';

  @override
  String get trafficRulesSettingsSubtitle =>
      'Choose one verified rule for domains and IP routes.';

  @override
  String get trafficRulesCurrentLabel => 'Active rule';

  @override
  String get trafficRulesNone => 'Not selected';

  @override
  String get trafficRulesUsePresetTitle => 'Use traffic rules';

  @override
  String get trafficRulesUsePresetSubtitle =>
      'Choose a ready-made preset for domain and IP routing.';

  @override
  String get trafficRulesUsePresetAction => 'Use preset';

  @override
  String get trafficRulesDisablePreset => 'Disable preset';

  @override
  String get trafficRulesQuickSelection => 'Quick selection';

  @override
  String get trafficRulesDeveloperSection => 'Developer rules';

  @override
  String get trafficRulesDeveloperSubtitle =>
      'Verified presets with a detailed breakdown.';

  @override
  String get trafficRulesVerified => 'Verified';

  @override
  String get trafficRulesVerifiedInfo =>
      'Verified by MeowTeam. Created by the official developer.';

  @override
  String get trafficRulesOnlyOne =>
      'Only one traffic rule can be active at a time to avoid conflicts.';

  @override
  String get trafficRulesAvailableOffline =>
      'After preparation, the rule works without an internet connection.';

  @override
  String get trafficRulesDataReady => 'Rule data is ready';

  @override
  String get trafficRulesDataMissing => 'Rule data has not been prepared yet';

  @override
  String get trafficRulesUpdateData => 'Update rule data';

  @override
  String get trafficRulesDeleteData => 'Delete rule data';

  @override
  String get trafficRulesRussianTitle => '.RU without VPN';

  @override
  String get trafficRulesRussianSubtitle =>
      'Russian services and local addresses bypass the VPN.';

  @override
  String get trafficRulesRussianSummary =>
      'Russian services bypass VPN; other traffic uses VPN.';

  @override
  String get trafficRulesAiTitle => 'AI services through VPN';

  @override
  String get trafficRulesAiSubtitle =>
      'Popular AI services are routed through the VPN; everything else is direct.';

  @override
  String get trafficRulesAiSummary =>
      'AI services use VPN; other traffic is direct.';

  @override
  String get trafficRulesSocialTitle => 'Social networks through VPN';

  @override
  String get trafficRulesSocialSubtitle =>
      'Popular social networks and messengers are routed through the VPN; everything else is direct.';

  @override
  String get trafficRulesSocialSummary =>
      'Social networks and messengers use VPN; other traffic is direct.';

  @override
  String get trafficRulesDetails => 'Rule details';

  @override
  String get trafficRulesDescription => 'Description';

  @override
  String get trafficRulesAuthor => 'Author';

  @override
  String get trafficRulesRoutingDomains => 'Domain routing';

  @override
  String get trafficRulesSettings => 'Settings';

  @override
  String get trafficRulesDefaultRoute => 'Everything else';

  @override
  String get trafficRulesDirect => 'Direct';

  @override
  String get trafficRulesVpn => 'Through VPN';

  @override
  String get trafficRulesIncludes => 'Includes';

  @override
  String get trafficRulesLocalNetwork => 'Local network always stays direct';

  @override
  String get trafficRulesChoose => 'Choose rule';

  @override
  String get trafficRulesChosen => 'Selected';

  @override
  String get trafficRulesDisabled => 'Disabled';

  @override
  String get trafficRulesPreparing => 'Preparing rule data…';

  @override
  String get trafficRulesApplying => 'Applying rule…';

  @override
  String get logsJumpToLatest => 'Jump to latest entries';

  @override
  String proxyOpenGroup(String name) {
    return 'Open group: $name';
  }

  @override
  String get proxyGroupNoAvailableServersMessage =>
      'No servers in this group are available. Try another group or check again.';

  @override
  String get trafficRulesPrepareFailed =>
      'Could not prepare rule data. Check your connection and try again.';

  @override
  String get remoteDownloadConnectTimeout =>
      'Could not connect to the server within 5 seconds. Check your connection or active VPN and try again.';

  @override
  String get remoteDownloadResponseTimeout =>
      'The server did not start responding within 5 seconds. Check your connection or active VPN and try again.';

  @override
  String get remoteDownloadRetryWithoutVpn => 'Trying without VPN';

  @override
  String get remoteDownloadRetryWithoutVpnHint =>
      'The VPN route did not respond. Retrying over Wi-Fi or mobile data.';

  @override
  String get remoteDownloadIdleTimeout =>
      'The download stopped because the server sent no data for 7 seconds. Try again.';

  @override
  String get routingRuleFilesTitle => 'Rule files';

  @override
  String get routingRuleFilesSettingsTitle => 'Rule files';

  @override
  String routingRuleFilesSettingsReady(int count) {
    return '$count files ready';
  }

  @override
  String get routingRuleFilesSettingsPreparing =>
      'Bundled files are prepared when you open this screen';

  @override
  String get routingRuleFilesReadyTitle => 'Rule files are ready';

  @override
  String get routingRuleFilesReadySubtitle =>
      'SRS files are stored on this device and work offline.';

  @override
  String get routingRuleFilesPreparingTitle => 'Preparing bundled files';

  @override
  String get routingRuleFilesPreparingSubtitle =>
      'Preparing local SRS files for traffic rules.';

  @override
  String get routingRuleFilesSourceTitle => 'Source';

  @override
  String get routingRuleFilesVersionTitle => 'Installed RunetFreedom release';

  @override
  String get routingRuleFilesLatestVersionTitle =>
      'Latest RunetFreedom release';

  @override
  String get routingRuleFilesCheckAction => 'Check RunetFreedom release';

  @override
  String get routingRuleFilesPartialUpdate =>
      'Some rule sets could not update. Saved files are still available.';

  @override
  String routingRuleFilesBundleCount(int installed, int total) {
    return '$installed of $total rule sets installed';
  }

  @override
  String get routingRuleFilesMissingBundlesHint =>
      'Updating downloads the missing rule sets.';

  @override
  String get routingRuleFilesCountTitle => 'Files';

  @override
  String get routingRuleFilesTotalSizeTitle => 'Total size';

  @override
  String get routingRuleFilesScopeTitle => 'Russia is the current priority';

  @override
  String get routingRuleFilesScopeSubtitle =>
      'The current set focuses on Russian networks and services. More regions will be added in future updates.';

  @override
  String get routingRuleFilesOpenSourceFailed =>
      'Unable to open the source page. Try again.';

  @override
  String routingRuleFilesSourceMeta(String source, String version, int count) {
    return 'Source: $source · version: $version · files: $count';
  }

  @override
  String get routingRuleFilesUpdateAction => 'Update all files';

  @override
  String get routingRuleFilesUpdatingAction => 'Updating files…';

  @override
  String routingRuleFilesEta(String duration) {
    return 'About $duration remaining';
  }

  @override
  String routingRuleFilesSecondsShort(int seconds) {
    return '${seconds}s';
  }

  @override
  String routingRuleFilesMinutesShort(int minutes) {
    return '${minutes}m';
  }

  @override
  String get routingRuleFilesListTitle => 'Rule files';

  @override
  String get routingRuleFilesEmptyTitle => 'Files are not ready yet';

  @override
  String get routingRuleFilesEmptySubtitle =>
      'Open this screen again or tap Update files.';

  @override
  String trafficRulesRuleCount(int count) {
    return '$count categories';
  }

  @override
  String get coreIntegrationTitle => 'Core and configuration';

  @override
  String get coreIntegrationSubtitle =>
      'Shows the actual bundled core and last applied configuration state, not just the switches displayed by the app.';

  @override
  String get coreApiLabel => 'Core API';

  @override
  String get coreCompatibilityLabel => 'Compatibility';

  @override
  String get coreCompatible => 'Compatible';

  @override
  String get coreIncompatible => 'Incompatible';

  @override
  String get coreConfigStateLabel => 'Configuration state';

  @override
  String get coreConfigApplied => 'Applied';

  @override
  String get coreConfigValidated => 'Validated';

  @override
  String get coreConfigFailed => 'Failed';

  @override
  String get coreConfigSuperseded => 'Superseded';

  @override
  String get coreConfigNotApplied => 'Not applied yet';

  @override
  String get coreConfigPending => 'Applying…';

  @override
  String get coreRuntimeStateLabel => 'VPN state';

  @override
  String get coreRuntimeRunning => 'Running';

  @override
  String get coreRuntimeStopped => 'Stopped';

  @override
  String get coreRuntimeGenerationLabel => 'Runtime generation';

  @override
  String get coreConfigSchemaLabel => 'Configuration schema';

  @override
  String get coreLastChangeLabel => 'Last applied';

  @override
  String get splitRoutingApply => 'Apply';

  @override
  String get splitRoutingEnabled => 'Application routing';

  @override
  String get splitRoutingSystemApps => 'System apps';

  @override
  String get splitRoutingOnlySelected => 'Selected only';

  @override
  String get splitRoutingResetTitle => 'Application routing was reset';

  @override
  String get splitRoutingResetFailed =>
      'Could not complete the reset. Auto-connect remains paused. Try pressing Connect again.';

  @override
  String get splitRoutingResetMessage =>
      'The interface was redesigned. Previous selections were cleared and split routing was disabled. Select apps separately for each mode. VPN was stopped to avoid changing application routes without your confirmation.';

  @override
  String get splitRoutingResetPageMessage =>
      'The interface was redesigned and previous selections were reset once. Configure each mode separately. Your new selections will be retained.';

  @override
  String get splitRoutingConfigure => 'Set up';

  @override
  String get splitRoutingLater => 'Later';

  @override
  String get splitRoutingRulesHint =>
      'Apps entering the VPN still follow traffic rules. Direct rules can bypass the selected proxy.';

  @override
  String get splitRoutingLimit => 'Select up to 128 apps per mode.';

  @override
  String get splitRoutingUnsavedTitle => 'Unsaved changes';

  @override
  String get splitRoutingUnsavedMessage =>
      'Apply your changes or discard them before leaving.';

  @override
  String get splitRoutingDiscard => 'Discard';

  @override
  String get splitRoutingApplyFailed =>
      'Could not apply or save settings. Check your connection and try again.';

  @override
  String get routingBlockLeaksCompact => 'Block STUN';

  @override
  String get routingBlockLeaksSummary =>
      'Restricts STUN traffic routed through Etonify';

  @override
  String get routingBypassLocalSummary => 'Local addresses connect directly';

  @override
  String get routingAdBlockSummary => 'Local domain filter';

  @override
  String get batteryOptimizationTitle => 'Background activity';

  @override
  String get batteryOptimizationExempt =>
      'Unrestricted by battery optimization';

  @override
  String get batteryOptimizationRestricted =>
      'Restricted by battery optimization';

  @override
  String get batteryOptimizationUnavailable => 'Unavailable on this device';

  @override
  String get batteryOptimizationChecking => 'Checking system settings…';

  @override
  String get batteryOptimizationDescription =>
      'Allow background access if VPN stops when the screen is off. This may increase battery use; your device may have additional restrictions.';

  @override
  String get batteryOptimizationOpenFailed =>
      'Could not open battery settings. Open them from Android settings.';

  @override
  String get proxyExclusionsTitle => 'Server exclusions';

  @override
  String get proxyExclusionsApplyFailed =>
      'Could not apply exclusions. Settings were not saved.';

  @override
  String get proxyExclusionsHint =>
      'Excluded servers are omitted from the list, checks and auto selection. Your current connection is not interrupted.';

  @override
  String get proxyExclusionsSearch => 'Search servers';

  @override
  String get proxyExclusionsConditions => 'Exclusion conditions';

  @override
  String get proxyExclusionsAddCondition => 'Add condition';

  @override
  String get proxyExclusionsEditCondition => 'Edit condition';

  @override
  String get proxyExclusionsConditionHint =>
      'All selected fields must match. If you select several countries, any of them can match.';

  @override
  String get proxyExclusionsProtocol => 'Protocol';

  @override
  String get proxyExclusionsSecurity => 'Security';

  @override
  String get proxyExclusionsTransport => 'Transport';

  @override
  String get proxyExclusionsCountry => 'Countries';

  @override
  String get proxyExclusionsAny => 'Any';

  @override
  String get proxyExclusionsEmpty => 'No servers found';

  @override
  String get proxyExclusionsManual => 'Individual servers';

  @override
  String get trafficDashboardPublicIpCached => 'Last known IP · refresh failed';

  @override
  String get proxyExclusionsEnableCondition => 'Enable condition';

  @override
  String get proxyExclusionsDisableCondition => 'Disable condition';

  @override
  String get localListLabel => 'Local list';

  @override
  String get localListNameLabel => 'Name';

  @override
  String get localListNameRequired => 'Enter a list name';

  @override
  String get localListContentLabel => 'Proxy links or config (optional)';

  @override
  String get localListQuickAddLabel => 'Quick add';

  @override
  String get localListQuickAddDescription => 'Show in the Share menu';

  @override
  String get localListAddProxyLabel => 'Add to local list';

  @override
  String get localListAlreadyAdded => 'Already added';

  @override
  String get localListProxyAdded => 'Proxy added to list';

  @override
  String get localListAddProxyFailed => 'Could not add proxy to list';

  @override
  String get networkServersTitle => 'Servers by network';

  @override
  String get networkServersEnabled => 'Switch by network type';

  @override
  String get networkServersWifi => 'Wi-Fi';

  @override
  String get networkServersMobile => 'Mobile data';

  @override
  String get networkServersRemember => 'Remember manual selection';

  @override
  String get networkServersRememberDescription =>
      'Save manual selections separately for Wi-Fi and mobile data.';

  @override
  String get networkServersWifiExceptions => 'Wi-Fi exceptions';

  @override
  String get networkServersWifiExceptionsDescription =>
      'When mobile data is available, skip Wi-Fi marked as a car head unit and Wi-Fi without confirmed internet access.';

  @override
  String get networkServersKeepCurrent => 'Keep current server';

  @override
  String get networkServersUnavailable => 'Server unavailable';

  @override
  String get networkServersSettingsError =>
      'Could not save network server settings';

  @override
  String get localListPasteContentLabel => 'Proxy links or config';

  @override
  String get localListContentRequired => 'Enter proxy links or config';

  @override
  String get dnsQuickResolvers => 'Quick picks';

  @override
  String get dnsResolverInvalid =>
      'Enter a DNS address or a UDP, TCP, TLS or HTTPS endpoint.';

  @override
  String get dnsResolverEncryptedRequired =>
      'Enter a DoH (https://) or DoT (tls://) address.';

  @override
  String get routingRuleFilesLastFullCheck => 'Last complete update';

  @override
  String get routingRuleFilesPartialTitle =>
      'Some resources could not be updated';

  @override
  String get speedTestTitle => 'Speed test';

  @override
  String get speedTestViaVpn => 'Test through the active VPN';

  @override
  String get speedTestReady => 'Ready to test';

  @override
  String get speedTestPreparing => 'Connecting to test server';

  @override
  String get speedTestMeasuringLatency => 'Measuring latency';

  @override
  String get speedTestStart => 'Start test';

  @override
  String get speedTestStop => 'Stop test';

  @override
  String get speedTestAgain => 'Test again';

  @override
  String get speedTestPing => 'Latency';

  @override
  String get speedTestDownload => 'Download';

  @override
  String get speedTestUpload => 'Upload';

  @override
  String get speedTestMbps => 'Mbps';

  @override
  String get speedTestMs => 'ms';

  @override
  String get speedTestDataUse =>
      'Uses Apple’s test servers through the selected proxy and may use a lot of data.';

  @override
  String get speedTestConnectVpn => 'Connect the VPN to start a speed test.';

  @override
  String get speedTestFailed =>
      'The test did not complete. Check the VPN connection and try again.';

  @override
  String get speedTestInterrupted =>
      'Test interrupted. Start a new test to get a result.';

  @override
  String get speedTestHistory => 'Test history';

  @override
  String get speedTestClearHistory => 'Clear test history?';

  @override
  String get speedTestClearHistoryMessage =>
      'All speed test results stored on this device will be deleted.';

  @override
  String get speedTestClear => 'Clear history';

  @override
  String get speedTestHistoryError => 'Could not access speed test history.';

  @override
  String speedTestResponsiveness(int download, int upload) {
    return 'Under load: ↓ $download · ↑ $upload RPM';
  }
}
