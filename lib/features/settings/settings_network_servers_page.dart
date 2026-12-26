import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:meow_client/app/providers/vpn_runtime_state_provider.dart';
import 'package:meow_client/core/lowest_proxy_groups.dart';
import 'package:meow_client/core/outbound_location.dart';
import 'package:meow_client/core/proxy_group_country.dart';
import 'package:meow_client/core/proxy_selection_catalog.dart';
import 'package:meow_client/data/subscription/location_aliases.dart';
import 'package:meow_client/data/subscription/subscription_store.dart';
import 'package:meow_client/features/settings/settings_ui.dart';
import 'package:meow_client/l10n/generated/app_localizations.dart';
import 'package:meow_client/models/subscription.dart';
import 'package:meow_client/platform/network_server_settings.dart';
import 'package:meow_client/singbox/libbox_capabilities.dart';
import 'package:meow_client/singbox/singbox_config_builder.dart';
import 'package:meow_client/widgets/country_flag_badge.dart';
import 'package:meow_client/widgets/progressive_blur_scaffold.dart';

class SettingsNetworkServersPage extends ConsumerStatefulWidget {
  const SettingsNetworkServersPage({
    super.key,
    required this.loadProfile,
    this.capabilities = LibboxCapabilities.bundledLegacy,
  });

  final Future<Subscription?> Function() loadProfile;
  final LibboxCapabilities capabilities;

  @override
  ConsumerState<SettingsNetworkServersPage> createState() =>
      _SettingsNetworkServersPageState();
}

class _SettingsNetworkServersPageState
    extends ConsumerState<SettingsNetworkServersPage> {
  String _profileId = '';
  String _profileName = '';
  List<_NetworkServerChoice> _servers = const [];
  Map<String, _NetworkServerChoice> _serversByTag = const {};
  NetworkServerSettings? _settings;
  bool _busy = true;
  bool _reloadPending = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _reload() {
    if (_busy) {
      _reloadPending = true;
      return;
    }
    setState(() => _busy = true);
    _load();
  }

  void _finishOperation() {
    if (!mounted) return;
    if (_reloadPending) {
      _reloadPending = false;
      _load();
    } else {
      setState(() => _busy = false);
    }
  }

  Future<void> _load() async {
    try {
      final profile = await widget.loadProfile();
      final settings = await NetworkServerSettings.read(profile?.id ?? '');
      if (!mounted) return;
      final markAllServersRussia = profile?.markAllServersRussia ?? false;
      final visible = filterProxyDependencies([
        for (final node in profile?.outbounds ?? const <Outbound>[])
          if (!node.info.deleted &&
              SingboxConfigBuilder.isUsableOutbound(node, widget.capabilities))
            node,
      ], profile?.groups ?? const []);
      final servers = _choices(
        visible.outbounds,
        visible.groups,
        fastestName: AppLocalizations.of(context).proxyLowestName,
        markAllServersRussia: markAllServersRussia,
      );
      final aliases = proxySelectionAliases(profile?.groups ?? const []);
      final visibleByTag = {
        for (final server in servers)
          for (final member in server.members) member.tag: member,
        for (final server in servers) server.tag: server,
      };
      setState(() {
        _profileId = profile?.id ?? '';
        _profileName = profile?.name ?? '';
        _servers = servers;
        _serversByTag = {
          // Existing settings can still point at an individually selected
          // member of a group.
          for (final node in visible.outbounds)
            if ((settings.configured.containsValue(node.tag) ||
                    settings.remembered.containsValue(node.tag)) &&
                isConcreteSubscriptionServer(node) &&
                node.config['_excluded_by_user'] != true)
              node.tag: _NetworkServerChoice.forOutbound(
                node,
                markAllServersRussia,
              ),
          ...visibleByTag,
          for (final entry in aliases.entries)
            if (!visibleByTag.containsKey(entry.key))
              entry.key: ?visibleByTag[entry.value],
          if (servers.firstOrNull case final first?)
            for (final tag in reservedProxyTags.where(isSyntheticProxyTag))
              if (!visibleByTag.containsKey(tag)) tag: first,
        };
        _settings = settings;
      });
    } catch (_) {
      if (mounted) _showError();
    } finally {
      _finishOperation();
    }
  }

  void _showError() {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(AppLocalizations.of(context).networkServersSettingsError),
      ),
    );
  }

  Future<void> _update(Future<NetworkServerSettings?> Function() save) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final settings = await save();
      if (mounted && settings != null) setState(() => _settings = settings);
    } catch (_) {
      if (mounted) _showError();
    } finally {
      _finishOperation();
    }
  }

  String _networkName(AppLocalizations l10n, ServerNetwork network) =>
      switch (network) {
        ServerNetwork.wifi => l10n.networkServersWifi,
        ServerNetwork.mobile => l10n.networkServersMobile,
      };

  Future<void> _pick(ServerNetwork network) => _update(() async {
    final configured = _settings?.configured[network] ?? '';
    final result = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (context) => _NetworkServerPicker(
          title: _networkName(AppLocalizations.of(context), network),
          servers: _servers,
          selected: _serversByTag[configured]?.tag ?? configured,
        ),
      ),
    );
    if (!mounted || result == null) return null;
    return NetworkServerSettings.setConfigured(
      _profileId,
      network,
      result.isEmpty ? null : result,
    );
  });

  @override
  Widget build(BuildContext context) {
    ref.listen(vpnRuntimeStateProvider, (previous, next) {
      if (next.networkUsable == true &&
          (previous?.networkUsable != true ||
              previous?.networkGeneration != next.networkGeneration)) {
        _reload();
      }
    });
    final l10n = AppLocalizations.of(context);
    final settings = _settings;
    return ProgressiveBlurScaffold(
      appBar: AppBar(title: Text(l10n.networkServersTitle)),
      body: Theme(
        data: settingsTileTheme(context),
        child: ListView(
          padding: EdgeInsets.fromLTRB(
            16,
            progressiveHeaderTopPadding(context, 12),
            16,
            appBottomSafePadding(context, 24),
          ),
          children: [
            if (settings == null)
              if (_busy)
                const Center(child: CircularProgressIndicator())
              else
                OutlinedButton(
                  onPressed: _reload,
                  child: Text(l10n.updatesRetryAction),
                )
            else
              SettingsTileGroup(
                children: [
                  SwitchListTile(
                    title: Text(l10n.networkServersEnabled),
                    value: settings.enabled,
                    onChanged: _busy
                        ? null
                        : (value) => _update(
                            () => NetworkServerSettings.setEnabled(
                              _profileId,
                              value,
                            ),
                          ),
                  ),
                  SwitchListTile(
                    title: Text(l10n.networkServersRemember),
                    subtitle: Text(l10n.networkServersRememberDescription),
                    value: settings.remember,
                    onChanged: _busy || !settings.enabled
                        ? null
                        : (value) => _update(
                            () => NetworkServerSettings.setRemember(
                              _profileId,
                              value,
                            ),
                          ),
                  ),
                  SwitchListTile(
                    title: Text(l10n.networkServersWifiExceptions),
                    subtitle: Text(
                      l10n.networkServersWifiExceptionsDescription,
                    ),
                    value: settings.wifiExceptionsEnabled,
                    onChanged: _busy || !settings.enabled
                        ? null
                        : (value) => _update(
                            () =>
                                NetworkServerSettings.setWifiExceptionsEnabled(
                                  _profileId,
                                  value,
                                ),
                          ),
                  ),
                  if (_profileId.isEmpty)
                    ListTile(title: Text(l10n.noSubscriptions))
                  else
                    for (final network in ServerNetwork.values)
                      _networkTile(context, settings, network),
                ],
              ),
            if (_profileName.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: Text(
                  _profileName,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _networkTile(
    BuildContext context,
    NetworkServerSettings settings,
    ServerNetwork network,
  ) {
    final l10n = AppLocalizations.of(context);
    final configured = settings.configured[network];
    final remembered = settings.remember ? settings.remembered[network] : null;
    final server = _serversByTag[remembered] ?? _serversByTag[configured];
    return ListTile(
      key: ValueKey('network-servers-${network.name}'),
      leading: Icon(
        network == ServerNetwork.wifi
            ? Icons.wifi_rounded
            : Icons.signal_cellular_alt_rounded,
      ),
      title: Text(_networkName(l10n, network)),
      subtitle: Row(
        children: [
          if (server != null && server.country.isNotEmpty) ...[
            CountryFlagBadge(countryCode: server.country, size: 24),
            const SizedBox(width: 4),
          ],
          Flexible(
            child: Text(
              server?.name ??
                  (configured == null
                      ? l10n.networkServersKeepCurrent
                      : l10n.networkServersUnavailable),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
      trailing: const Icon(Icons.chevron_right_rounded),
      onTap: _busy ? null : () => _pick(network),
    );
  }
}

class _NetworkServerChoice {
  _NetworkServerChoice({
    required this.tag,
    required this.name,
    required this.type,
    required this.country,
    this.address = '',
    this.ping,
    this.members = const [],
  });

  factory _NetworkServerChoice.forOutbound(
    Outbound node,
    bool markAllServersRussia,
  ) {
    final country = outboundDisplayCountryCode(
      node,
      markAllServersRussia: markAllServersRussia,
    );
    return _NetworkServerChoice(
      tag: node.tag,
      name: node.name,
      type: node.type,
      country: country.isEmpty
          ? SubscriptionStore.inferCountryCodeFromName(node.name) ?? ''
          : country,
      address: SingboxConfigBuilder.outboundServerAddress(node.config),
      ping: node.info.latestPing,
    );
  }

  final String tag;
  final String name;
  final String type;
  final String country;
  final String address;
  final int? ping;
  final List<_NetworkServerChoice> members;
  late final String searchText = '$name $type $address $country'.toLowerCase();

  String detail(AppLocalizations l10n, {required bool showAddress}) {
    if (members.isEmpty) {
      final protocol = ping == null || ping! <= 0
          ? type.toUpperCase()
          : '${type.toUpperCase()} · ≈ $ping ms';
      return showAddress && address.isNotEmpty
          ? '$protocol · $address'
          : protocol;
    }
    final mode = type == 'selector'
        ? l10n.subscriptionGroupSelector
        : l10n.subscriptionGroupAutomatic;
    return '$mode · ${l10n.outboundsCount(members.length)}';
  }
}

List<_NetworkServerChoice> _choices(
  List<Outbound> outbounds,
  List<SubscriptionGroup> groups, {
  required String fastestName,
  required bool markAllServersRussia,
}) {
  final excluded = {
    for (final node in outbounds)
      if (node.config['_excluded_by_user'] == true) node.tag,
  };
  final concrete = concreteSubscriptionServerTags(outbounds, groups);
  final catalog = ProxySelectionCatalog(outbounds, groups);
  final selectable = <String, _NetworkServerChoice>{
    for (final node in outbounds)
      if (concrete.contains(node.tag) &&
          !excluded.contains(node.tag) &&
          catalog.manualSelectionTags.contains(node.tag))
        node.tag: _NetworkServerChoice.forOutbound(node, markAllServersRussia),
  };
  final countries = buildProxyGroupCountryCatalog(outbounds, groups);
  final choices = <String, _NetworkServerChoice>{};
  final groupedTags = <String>{};
  for (final group in catalog.groups) {
    final members = [
      for (final tag in group.outboundTags.toSet()) ?selectable[tag],
    ];
    if (members.isEmpty) continue;
    groupedTags.addAll(members.map((member) => member.tag));
    groupedTags.addAll(group.fallbackOutboundTags);
    final country = countries[group.tag] ?? '';
    choices[group.tag] = _NetworkServerChoice(
      tag: group.tag,
      name: group.name,
      type: group.type,
      country: markAllServersRussia ? 'RU' : country,
      members: members,
    );
  }
  for (final node in catalog.standaloneOutbounds) {
    if (groupedTags.contains(node.tag)) continue;
    if (selectable[node.tag] case final server?) {
      choices[node.tag] = server;
    }
  }
  return [
    for (final tag in catalog.candidateTags) ?choices[tag],
    if (catalog.supportsFastest && choices.length > 1)
      _NetworkServerChoice(
        tag: lowestProxyTag,
        name: fastestName,
        type: 'urltest',
        country: '',
      ),
  ];
}

class _NetworkServerPicker extends StatefulWidget {
  const _NetworkServerPicker({
    required this.title,
    required this.servers,
    required this.selected,
  });

  final String title;
  final List<_NetworkServerChoice> servers;
  final String selected;

  @override
  State<_NetworkServerPicker> createState() => _NetworkServerPickerState();
}

typedef _NetworkServerRadioValue = ({String tag, String? groupTag});

class _NetworkServerPickerState extends State<_NetworkServerPicker> {
  final _search = TextEditingController();
  late final _expandedGroups = <String>{
    if (!widget.servers.any((server) => server.tag == widget.selected))
      ?widget.servers
          .where(
            (server) =>
                server.members.any((member) => member.tag == widget.selected),
          )
          .firstOrNull
          ?.tag,
  };
  final _searchExpansion = <String, bool>{};
  String _query = '';

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _filter(String value) {
    final query = value.trim().toLowerCase();
    setState(() {
      if (query != _query) _searchExpansion.clear();
      _query = query;
    });
  }

  void _toggleGroup(String tag, bool expanded) {
    setState(() {
      if (_query.isNotEmpty) {
        _searchExpansion[tag] = !expanded;
      } else if (expanded) {
        _expandedGroups.remove(tag);
      } else {
        _expandedGroups.add(tag);
      }
    });
  }

  Iterable<
    ({
      _NetworkServerChoice server,
      _NetworkServerRadioValue value,
      bool expanded,
    })
  >
  _visibleRows() sync* {
    final searching = _query.isNotEmpty;
    final country = kLocationAliases[_query];
    bool matches(_NetworkServerChoice server) =>
        server.searchText.contains(_query) || server.country == country;

    for (final server in widget.servers) {
      final matchesServer = !searching || matches(server);
      final matchingMembers = searching
          ? server.members.where(matches).toList()
          : const <_NetworkServerChoice>[];
      if (!matchesServer && matchingMembers.isEmpty) continue;

      final expanded =
          _searchExpansion[server.tag] ??
          (_expandedGroups.contains(server.tag) || matchingMembers.isNotEmpty);
      yield (
        server: server,
        value: (tag: server.tag, groupTag: null),
        expanded: expanded,
      );
      if (!expanded) continue;
      for (final member in matchesServer ? server.members : matchingMembers) {
        yield (
          server: member,
          value: (tag: member.tag, groupTag: server.tag),
          expanded: false,
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final materialL10n = MaterialLocalizations.of(context);
    final navigator = Navigator.of(context);
    final rows = _visibleRows().toList();
    const keepCurrent = (tag: '', groupTag: null);
    // A server can be a member of several groups. Only one visible copy
    // participates in RadioGroup as the selected row.
    final selected = widget.selected.isEmpty
        ? keepCurrent
        : rows
              .where((row) => row.value.tag == widget.selected)
              .firstOrNull
              ?.value;
    return ProgressiveBlurScaffold(
      appBar: AppBar(title: Text(widget.title)),
      body: Column(
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(
              16,
              progressiveHeaderTopPadding(context, 12),
              16,
              8,
            ),
            child: TextField(
              controller: _search,
              onChanged: _filter,
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                hintText: l10n.subscriptionSearchServers,
                prefixIcon: const Icon(Icons.search_rounded),
                suffixIcon: _search.text.isEmpty
                    ? null
                    : IconButton(
                        tooltip: l10n.subscriptionClearSearch,
                        onPressed: () {
                          _search.clear();
                          _filter('');
                        },
                        icon: const Icon(Icons.close_rounded),
                      ),
              ),
            ),
          ),
          Expanded(
            child: Material(
              type: MaterialType.transparency,
              child: RadioGroup<_NetworkServerRadioValue>(
                groupValue: selected,
                onChanged: (value) {
                  if (value != null) navigator.pop(value.tag);
                },
                child: ListView.builder(
                  padding: EdgeInsets.fromLTRB(
                    16,
                    0,
                    16,
                    appBottomSafePadding(context, 16),
                  ),
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  itemCount: rows.isEmpty ? 2 : rows.length + 1,
                  itemBuilder: (context, index) {
                    if (index == 0) {
                      return ListTile(
                        dense: true,
                        selected: selected == keepCurrent,
                        leading: const Radio<_NetworkServerRadioValue>(
                          value: keepCurrent,
                        ),
                        title: Text(l10n.networkServersKeepCurrent),
                        onTap: () => navigator.pop(''),
                      );
                    }
                    if (rows.isEmpty) {
                      return ListTile(
                        title: Text(l10n.subscriptionNoServersFound),
                      );
                    }
                    final (:server, :value, :expanded) = rows[index - 1];
                    final isMember = value.groupTag != null;
                    final radio = Radio<_NetworkServerRadioValue>(value: value);
                    return ListTile(
                      key: ValueKey(value),
                      dense: true,
                      selected: value == selected,
                      contentPadding: isMember
                          ? const EdgeInsetsDirectional.only(start: 36, end: 16)
                          : null,
                      leading: CountryFlagBadge(
                        countryCode: server.country,
                        size: 36,
                      ),
                      title: Text(
                        server.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(
                        server.detail(l10n, showAddress: isMember),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      trailing: server.members.isEmpty
                          ? radio
                          : Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Semantics(
                                  expanded: expanded,
                                  child: IconButton(
                                    key: ValueKey(
                                      'network-server-members-${server.tag}',
                                    ),
                                    tooltip: expanded
                                        ? materialL10n.expandedIconTapHint
                                        : l10n.proxyOpenGroup(server.name),
                                    onPressed: () =>
                                        _toggleGroup(server.tag, expanded),
                                    icon: Icon(
                                      expanded
                                          ? Icons.expand_less
                                          : Icons.expand_more,
                                    ),
                                  ),
                                ),
                                radio,
                              ],
                            ),
                      onTap: () => navigator.pop(server.tag),
                    );
                  },
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
