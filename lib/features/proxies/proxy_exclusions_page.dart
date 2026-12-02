import 'package:material_ui/material_ui.dart';
import 'package:meow_client/core/outbound_location.dart';
import 'package:meow_client/features/subscriptions/subscription_server_catalog.dart';
import 'package:meow_client/l10n/generated/app_localizations.dart';
import 'package:meow_client/models/proxy_exclusion_rules.dart';
import 'package:meow_client/models/subscription.dart';
import 'package:meow_client/widgets/country_flag_badge.dart';

/// Edits a local draft only. The caller owns persistence and runtime policy.
class ProxyExclusionsPage extends StatefulWidget {
  const ProxyExclusionsPage({
    super.key,
    required this.subscription,
    required this.rules,
  });
  final Subscription subscription;
  final ProxyExclusionRules rules;
  @override
  State<ProxyExclusionsPage> createState() => _ProxyExclusionsPageState();
}

class _ProxyExclusionsPageState extends State<ProxyExclusionsPage> {
  late final List<Outbound> _servers;
  late final List<Outbound> _rows;
  late final Map<String, List<Outbound>> _membersByRow;
  late final Set<String> _tags;
  late final Set<String> _serverIds;
  late final Map<String, String> _identityByTag;
  late final List<ProxyExclusionCondition> _conditions;
  late final Map<String, String> _searchTextByTag;
  late Map<String, ({int selected, bool matchesCondition})> _rowStates;
  late int _excludedCount;
  String _query = '';
  final _search = TextEditingController();

  @override
  void initState() {
    super.initState();
    _servers = ProxyExclusionRules.concreteServers(widget.subscription);
    if (widget.subscription.showGroupMembers) {
      _rows = _servers;
      _membersByRow = {
        for (final node in _servers) node.tag: [node],
      };
    } else {
      final catalog = SubscriptionServerCatalog(widget.subscription);
      final byTag = {for (final node in _servers) node.tag: node};
      _membersByRow = {
        for (final node in catalog.roots)
          node.tag: [
            for (final tag in catalog.memberServerTags(
              node.tag,
              includeFallbacks: true,
            ))
              ?byTag[tag],
          ],
      };
      _rows = catalog.roots
          .where((node) => _membersByRow[node.tag]!.isNotEmpty)
          .toList(growable: false);
    }
    final rules = widget.rules.bindLegacyTags(widget.subscription);
    _tags = {...rules.excludedTags};
    _serverIds = {...rules.excludedServerIds};
    _identityByTag = ProxyExclusionRules.manualServerIdsFor(
      widget.subscription,
    );
    _conditions = [...widget.rules.conditions];
    _searchTextByTag = {
      for (final node in _rows)
        node.tag: '${node.name} ${node.tag} ${node.type} ${_country(node)}'
            .toLowerCase(),
    };
    _updateRowStates();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  String _country(Outbound node) => outboundDisplayCountryCode(
    node,
    markAllServersRussia: widget.subscription.markAllServersRussia,
  );

  void _editRules(VoidCallback edit) {
    setState(() {
      edit();
      _updateRowStates();
    });
  }

  void _updateRowStates() {
    final conditionMatches = {
      if (_conditions.any((condition) => condition.enabled))
        for (final node in _servers)
          if (_conditions.any(
            (condition) => condition.matches(node, countryCode: _country(node)),
          ))
            node.tag,
    };
    final states = <String, ({int selected, bool matchesCondition})>{};
    var excluded = 0;
    for (final row in _rows) {
      final members = _membersByRow[row.tag]!;
      var selected = 0;
      var excludedMembers = 0;
      var matchesCondition = false;
      for (final member in members) {
        final manual = _serverIds.contains(_identityByTag[member.tag]);
        final conditional = conditionMatches.contains(member.tag);
        if (manual) selected++;
        if (manual || conditional) excludedMembers++;
        matchesCondition |= conditional;
      }
      if (excludedMembers == members.length) excluded++;
      states[row.tag] = (
        selected: selected,
        matchesCondition: matchesCondition,
      );
    }
    _rowStates = states;
    _excludedCount = excluded;
  }

  String _summary(ProxyExclusionCondition condition) => [
    condition.protocol?.toUpperCase(),
    condition.security?.toUpperCase(),
    condition.transport?.toUpperCase(),
    if (condition.countries.isNotEmpty) condition.countries.join(', '),
  ].whereType<String>().join(' + ');

  Future<void> _editCondition([int? index]) async {
    final l = AppLocalizations.of(context);
    final initial = index == null ? null : _conditions[index];
    var protocol = initial?.protocol;
    var security = initial?.security;
    var transport = initial?.transport;
    final selectedCountries = {...?initial?.countries};
    List<String> options(Iterable<String> values, String? selected) =>
        ({...values, ?selected}.toList()..sort());
    final protocols = options(
      _servers.map(ProxyExclusionCondition.protocolOf),
      protocol,
    );
    final securities = options(
      _servers.map(ProxyExclusionCondition.securityOf),
      security,
    );
    final transports = options(
      _servers.map(ProxyExclusionCondition.transportOf),
      transport,
    );
    final countries = {
      ..._servers.map(_country).where((value) => value.isNotEmpty),
      ...selectedCountries,
    }.toList()..sort();
    final result = await showDialog<ProxyExclusionCondition>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) {
          Widget field(
            String label,
            List<String> values,
            String? value,
            ValueChanged<String?> change,
          ) => Padding(
            padding: const EdgeInsets.only(top: 12),
            child: DropdownButtonFormField<String>(
              initialValue: value ?? '',
              decoration: InputDecoration(labelText: label),
              isExpanded: true,
              items: [
                DropdownMenuItem(value: '', child: Text(l.proxyExclusionsAny)),
                for (final option in values)
                  DropdownMenuItem(
                    value: option,
                    child: Text(option.toUpperCase()),
                  ),
              ],
              onChanged: (value) =>
                  update(() => change(value == '' ? null : value)),
            ),
          );
          final condition = ProxyExclusionCondition(
            enabled: initial?.enabled ?? true,
            protocol: protocol,
            security: security,
            transport: transport,
            countries: selectedCountries,
          );
          return AlertDialog(
            title: Text(
              index == null
                  ? l.proxyExclusionsAddCondition
                  : l.proxyExclusionsEditCondition,
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(l.proxyExclusionsConditionHint),
                  field(
                    l.proxyExclusionsProtocol,
                    protocols,
                    protocol,
                    (v) => protocol = v,
                  ),
                  field(
                    l.proxyExclusionsSecurity,
                    securities,
                    security,
                    (v) => security = v,
                  ),
                  field(
                    l.proxyExclusionsTransport,
                    transports,
                    transport,
                    (v) => transport = v,
                  ),
                  const SizedBox(height: 16),
                  Text(
                    l.proxyExclusionsCountry,
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      FilterChip(
                        label: Text(l.proxyExclusionsAny),
                        selected: selectedCountries.isEmpty,
                        onSelected: (_) => update(selectedCountries.clear),
                      ),
                      for (final code in countries)
                        FilterChip(
                          avatar: CountryFlagBadge(countryCode: code, size: 22),
                          label: Text(code),
                          selected: selectedCountries.contains(code),
                          onSelected: (selected) => update(() {
                            if (selected) {
                              selectedCountries.add(code);
                            } else {
                              selectedCountries.remove(code);
                            }
                          }),
                        ),
                    ],
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text(l.cancel),
              ),
              FilledButton(
                onPressed: condition.isEmpty
                    ? null
                    : () => Navigator.pop(context, condition),
                child: Text(index == null ? l.add : l.saveAction),
              ),
            ],
          );
        },
      ),
    );
    if (result == null || !mounted) return;
    _editRules(() {
      if (index == null) {
        _conditions.add(result);
      } else {
        _conditions[index] = result;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final visible = _rows
        .where((node) => _searchTextByTag[node.tag]!.contains(_query))
        .toList(growable: false);
    return Scaffold(
      appBar: AppBar(
        title: Text(l.proxyExclusionsTitle),
        actions: [
          IconButton(
            tooltip: l.coreSettingsReset,
            icon: const Icon(Icons.restart_alt),
            onPressed: () => _editRules(() {
              _tags.clear();
              _serverIds.clear();
              _conditions.clear();
            }),
          ),
        ],
      ),
      body: SafeArea(
        child: CustomScrollView(
          slivers: [
            SliverPadding(
              padding: const EdgeInsets.all(16),
              sliver: SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(l.proxyExclusionsHint),
                    const SizedBox(height: 16),
                    Text(
                      l.proxyExclusionsConditions,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    for (final (index, condition) in _conditions.indexed)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(
                          _summary(condition),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        onTap: () => _editCondition(index),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Tooltip(
                              message: condition.enabled
                                  ? l.proxyExclusionsDisableCondition
                                  : l.proxyExclusionsEnableCondition,
                              child: Switch(
                                value: condition.enabled,
                                onChanged: (enabled) => _editRules(() {
                                  _conditions[index] = condition.withEnabled(
                                    enabled,
                                  );
                                }),
                              ),
                            ),
                            IconButton(
                              tooltip: l.proxyExclusionsEditCondition,
                              icon: const Icon(Icons.edit_outlined),
                              onPressed: () => _editCondition(index),
                            ),
                            IconButton(
                              tooltip: l.delete,
                              icon: const Icon(Icons.close),
                              onPressed: () =>
                                  _editRules(() => _conditions.removeAt(index)),
                            ),
                          ],
                        ),
                      ),
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: TextButton.icon(
                        onPressed: _servers.isEmpty
                            ? null
                            : () => _editCondition(),
                        icon: const Icon(Icons.add),
                        label: Text(l.proxyExclusionsAddCondition),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      l.proxyExclusionsManual,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _search,
                      decoration: InputDecoration(
                        labelText: l.proxyExclusionsSearch,
                        prefixIcon: const Icon(Icons.search),
                      ),
                      onChanged: (value) =>
                          setState(() => _query = value.trim().toLowerCase()),
                    ),
                    const SizedBox(height: 8),
                    Semantics(
                      liveRegion: true,
                      child: Text(
                        '$_excludedCount / ${_rows.length}',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (visible.isEmpty)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(l.proxyExclusionsEmpty),
                ),
              ),
            SliverList.builder(
              itemCount: visible.length,
              itemBuilder: (context, index) {
                final node = visible[index];
                final members = _membersByRow[node.tag]!;
                final rowState = _rowStates[node.tag]!;
                final selectedCount = rowState.selected;
                final group = SubscriptionServerCatalog.isGroup(node);
                return CheckboxListTile(
                  key: ValueKey('proxy-exclusion-${node.tag}'),
                  secondary: CountryFlagBadge(
                    countryCode: _country(node),
                    size: 34,
                  ),
                  title: Text(node.name),
                  subtitle: group && !rowState.matchesCondition
                      ? null
                      : Text(
                          [
                            if (!group) node.type.toUpperCase(),
                            _country(node),
                            if (rowState.matchesCondition)
                              l.proxyExclusionsConditions,
                          ].where((s) => s.isNotEmpty).join(' · '),
                        ),
                  tristate: group,
                  value: selectedCount == 0
                      ? false
                      : selectedCount == members.length
                      ? true
                      : null,
                  onChanged: (_) => _editRules(() {
                    for (final member in members) {
                      final identity = _identityByTag[member.tag];
                      if (identity == null) continue;
                      if (selectedCount < members.length) {
                        _tags.add(member.tag);
                        _serverIds.add(identity);
                      } else {
                        _tags.remove(member.tag);
                        _serverIds.remove(identity);
                      }
                    }
                  }),
                );
              },
            ),
            const SliverToBoxAdapter(child: SizedBox(height: 16)),
          ],
        ),
      ),
      bottomNavigationBar: SafeArea(
        minimum: const EdgeInsets.all(16),
        child: FilledButton(
          key: const Key('proxy-exclusions-apply'),
          onPressed: () => Navigator.pop(
            context,
            ProxyExclusionRules(
              excludedTags: _tags,
              excludedServerIds: _serverIds,
              legacyTagsBound: true,
              conditions: _conditions,
            ),
          ),
          child: Text(l.proxyListApply),
        ),
      ),
    );
  }
}
