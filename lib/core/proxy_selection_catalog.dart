import 'package:meow_client/core/lowest_proxy_groups.dart';
import 'package:meow_client/models/subscription.dart';
import 'package:meow_client/models/xray_provider_profile.dart';

/// The choices exposed to a user, as distinct from the concrete outbounds
/// needed by the core. Top-level choices retain provider auto policies; group
/// members are separate explicit manual choices available in the group panel.
class ProxySelectionCatalog {
  ProxySelectionCatalog(
    List<Outbound> outbounds,
    List<SubscriptionGroup> groups,
  ) {
    final liveTags = outbounds
        .where((outbound) => !outbound.info.deleted)
        .map((outbound) => outbound.tag)
        .toSet();
    final services = providerDirectOutbounds(groups);
    liveTags.addAll(services.keys);
    final liveGroups = groups
        .map(
          (group) => group.copyWith(
            outboundTags: group.outboundTags.where(liveTags.contains).toList(),
          ),
        )
        .where((group) => group.outboundTags.isNotEmpty)
        .toList(growable: false);
    final nativeOwned = <String>{};
    final explicitRoots = <String>[];
    for (final group in liveGroups) {
      final references = group.config['outbounds'];
      if (references is! List) continue;
      nativeOwned.addAll(references.whereType<String>());
      if (group.config['_provider_root'] == true) {
        explicitRoots.addAll(references.whereType<String>());
      }
    }
    this.groups = liveGroups
        .where(
          (group) =>
              group.config['_provider_root'] != true &&
              (explicitRoots.contains(group.tag) ||
                  (!nativeOwned.contains(group.tag) &&
                      group.config['_group_only'] != true)),
        )
        .toList(growable: false);
    // Even if a group loses its last usable primary, its fallback must not
    // silently become a standalone/root URLTest candidate.
    memberTags = groups
        .expand(
          (group) => [...group.outboundTags, ...group.fallbackOutboundTags],
        )
        .toSet();
    standaloneOutbounds = outbounds
        .where(
          (outbound) =>
              !outbound.info.deleted &&
              outbound.config['_group_only'] != true &&
              (!memberTags.contains(outbound.tag) ||
                  explicitRoots.contains(outbound.tag)),
        )
        .toList(growable: false);
    candidateTags = [
      ...this.groups.map((group) => group.tag),
      ...standaloneOutbounds.map((outbound) => outbound.tag),
    ];
    if (explicitRoots.isNotEmpty) {
      final ordered = [
        ...explicitRoots.where(candidateTags.contains).toSet(),
        ...candidateTags.where((tag) => !explicitRoots.contains(tag)),
      ];
      candidateTags
        ..clear()
        ..addAll(ordered);
    }
    final groupByTag = {for (final group in liveGroups) group.tag: group};
    final concreteTags = concreteSubscriptionServerTags(outbounds, liveGroups);
    // URLTest compares the selected leaves but dials through the winning
    // group, keeping the provider's routing, balancing and fallback rules.
    final unsafe = _unsafeAutomaticRoutes(groups, services);
    final roots = {
      for (final group in this.groups)
        if (group.outboundTags.any(concreteTags.contains)) group.tag,
      for (final node in standaloneOutbounds)
        if (concreteTags.contains(node.tag)) node.tag,
    };
    automaticCandidates = candidateTags
        .where((tag) => roots.contains(tag) && !unsafe.contains(tag))
        .toList(growable: false);
    final seen = <String>{};
    manualSelectionTags = candidateTags.toSet();
    void visit(String tag) {
      if (!seen.add(tag)) return;
      final group = groupByTag[tag];
      if (group == null) {
        if (concreteTags.contains(tag)) manualSelectionTags.add(tag);
        return;
      }
      manualSelectionTags.add(tag);
      final references = group.config['outbounds'];
      for (final child in <String>{
        ...group.outboundTags,
        if (references is List) ...references.whereType<String>(),
      }) {
        visit(child);
      }
    }

    for (final tag in candidateTags) {
      visit(tag);
    }
  }

  late final List<SubscriptionGroup> groups;
  late final Set<String> memberTags;
  late final List<Outbound> standaloneOutbounds;
  late final List<String> candidateTags;
  late final List<String> automaticCandidates;
  bool get supportsFastest => automaticCandidates.length > 1;
  late final Set<String> manualSelectionTags;

  String get defaultTag => candidateTags.firstOrNull ?? '';

  String resolveSelection(String preferredTag) {
    final normalized = normalizeProxySelectionTag(preferredTag);
    if (manualSelectionTags.contains(normalized)) return normalized;
    if (isLowestProxyTag(normalized)) {
      if (preferredTag.trim() != lowestProxyTag) return defaultTag;
      return supportsFastest
          ? lowestProxyTag
          : automaticCandidates.singleOrNull ?? defaultTag;
    }
    final alias = proxySelectionAliases(groups)[normalized];
    if (alias != null) return alias;
    // Old selections of hidden dependencies still resolve to their owner.
    for (final group in groups) {
      if (group.outboundTags.contains(normalized) ||
          group.fallbackOutboundTags.contains(normalized)) {
        return group.tag;
      }
    }
    return defaultTag;
  }
}

// A provider may attach the same service map to every group. Only exclude
// routes that can actually select DIRECT, including through nested groups.
// Xray's imported block targets are deliberately fail-closed.
Set<String> _unsafeAutomaticRoutes(
  List<SubscriptionGroup> groups,
  Map<String, Map<String, dynamic>> services,
) {
  final unsafe = {
    for (final service in services.entries)
      if (service.value['type'] != 'block') service.key,
    for (final group in groups)
      if (group.config[xrayProfileUnsupportedKey] != null) group.tag,
  };
  if (unsafe.isEmpty) return unsafe;
  final parents = <String, Set<String>>{};
  for (final group in groups) {
    final config = group.config;
    final targets = {
      ...group.outboundTags,
      ...group.fallbackOutboundTags,
      if (config['outbounds'] case final List<dynamic> refs)
        ...refs.whereType<String>(),
      if (config[xrayProfileDefaultKey] case final String tag) tag,
      if (config[xrayProfileRulesKey] case final List<dynamic> rules)
        for (final rule in rules.whereType<Map<dynamic, dynamic>>())
          if (rule['outbound'] case final String tag) tag,
    };
    for (final target in targets) {
      (parents[target] ??= {}).add(group.tag);
    }
  }
  final pending = unsafe.toList();
  while (pending.isNotEmpty) {
    for (final parent in parents[pending.removeLast()] ?? const <String>{}) {
      if (unsafe.add(parent)) pending.add(parent);
    }
  }
  return unsafe;
}

/// A manual member can belong to several groups. Only use an unambiguous
/// owner for a tile. An explicitly selected group always keeps its own name.
Map<String, String> proxyTileGroupLabels(Iterable<SubscriptionGroup> groups) {
  final names = <String, String>{};
  final owners = <String, String>{};
  final ambiguous = <String>{};
  for (final group in groups) {
    if (group.config['_provider_root'] == true ||
        group.config['_group_only'] == true) {
      continue;
    }
    final name = group.name.trim();
    if (name.isEmpty) continue;
    names[group.tag] = name;
    for (final tag in [...group.outboundTags, ...group.fallbackOutboundTags]) {
      if (owners.putIfAbsent(tag, () => group.tag) != group.tag) {
        ambiguous.add(tag);
      }
    }
  }
  return {
    for (final entry in owners.entries)
      if (!ambiguous.contains(entry.key)) entry.key: names[entry.value]!,
    ...names,
  };
}

/// A chain exit must be a concrete proxy whose outbound can take a detour.
List<({Outbound outbound, String name})> proxyChainExitChoices(
  Subscription subscription,
) {
  final concrete = {
    for (final outbound in subscription.outbounds)
      if (isConcreteSubscriptionServer(outbound) &&
          outbound.config['_group_only'] != true)
        outbound.tag: outbound,
  };
  final names = <String, String>{};
  if (!subscription.showGroupMembers) {
    final catalog = ProxySelectionCatalog(
      subscription.outbounds,
      subscription.groups,
    );
    for (final outbound in catalog.standaloneOutbounds) {
      names[outbound.tag] = outbound.name;
    }
    for (final group in catalog.groups) {
      final members = {
        ...group.outboundTags,
        ...group.fallbackOutboundTags,
      }.where(concrete.containsKey).take(2).toList();
      if (members.length == 1) {
        names.putIfAbsent(members.single, () => group.name);
      }
    }
  }
  return [
    for (final outbound in concrete.values)
      if (subscription.showGroupMembers || names.containsKey(outbound.tag))
        (
          outbound: outbound,
          name: (names[outbound.tag] ?? outbound.name).trim(),
        ),
  ];
}

/// Legacy provider-balancer tags resolve to their enclosing profile, unless
/// more than one profile claims the same tag.
Map<String, String> proxySelectionAliases(Iterable<SubscriptionGroup> groups) {
  final aliases = <String, String>{};
  final ambiguous = <String>{};
  for (final group in groups) {
    final tags = group.config[xrayProfileSelectionAliasesKey];
    if (tags is! List) continue;
    for (final tag in tags.whereType<String>()) {
      if (aliases.putIfAbsent(tag, () => group.tag) != group.tag) {
        ambiguous.add(tag);
      }
    }
  }
  aliases.removeWhere((tag, _) => ambiguous.contains(tag));
  return aliases;
}

SubscriptionGroup? providerProfileForSelection(
  Iterable<SubscriptionGroup> groups,
  String tag,
) {
  final profiles = groups.where(
    (group) => group.config[xrayProfileKey] == true,
  );
  final exact = profiles.where((group) => group.tag == tag).firstOrNull;
  if (exact != null) return exact;
  SubscriptionGroup? matchingProfile;
  for (final group in profiles) {
    final aliases = group.config[xrayProfileSelectionAliasesKey];
    if (aliases is! List || !aliases.contains(tag)) continue;
    if (matchingProfile != null && matchingProfile.tag != group.tag) {
      return null;
    }
    matchingProfile = group;
  }
  return matchingProfile;
}

/// Non-proxy dependencies of native selectors; never server-list candidates.
Map<String, Map<String, dynamic>> providerDirectOutbounds(
  Iterable<SubscriptionGroup> groups,
) {
  final result = <String, Map<String, dynamic>>{};
  for (final group in groups) {
    final direct = group.config['_direct_outbounds'];
    if (direct is! Map) continue;
    for (final entry in direct.entries) {
      if (entry.value is Map) {
        result[entry.key.toString()] = Map<String, dynamic>.from(
          entry.value as Map,
        );
      }
    }
  }
  return result;
}

/// Core group snapshots report an immediate child, which may itself be a group.
String? resolveRuntimeGroupLeaf(
  Map<String, SubscriptionGroup> groups,
  String rootTag,
  Map<String, String> selections,
) {
  final seen = <String>{};
  var tag = rootTag;
  while (seen.add(tag)) {
    final group = groups[tag];
    if (group == null) return tag == rootTag ? null : tag;
    final selected = selections[tag]?.trim();
    if (selected == null || selected.isEmpty) return null;
    final references = group.config['outbounds'];
    final profileRules = group.config[xrayProfileRulesKey];
    final profileBalancers = group.config[xrayProfileSelectionAliasesKey];
    final allowed = references is List ? references : group.outboundTags;
    if (!allowed.contains(selected) &&
        !group.fallbackOutboundTags.contains(selected) &&
        group.config[xrayProfileDefaultKey] != selected &&
        !(profileBalancers is List && profileBalancers.contains(selected)) &&
        !(profileRules is List &&
            profileRules.whereType<Map<String, dynamic>>().any(
              (rule) => rule['outbound'] == selected,
            ))) {
      return null;
    }
    tag = selected;
  }
  return null;
}

/// Remove broken dependency chains after import or runtime capability/deletion
/// filtering. Removing a node may invalidate its parent on the next pass.
({List<Outbound> outbounds, List<SubscriptionGroup> groups})
filterProxyDependencies(
  List<Outbound> outbounds,
  List<SubscriptionGroup> groups,
) {
  var nodes = outbounds.where((node) => !node.info.deleted).toList();
  var activeGroups = [...groups];
  var changed = true;
  while (changed) {
    final leaves = {
      for (final node in nodes) node.tag,
      ...providerDirectOutbounds(activeGroups).keys,
    };
    final available = {...leaves, ...activeGroups.map((group) => group.tag)};
    final nextNodes = nodes.where((node) {
      final detour = node.config['detour'];
      return detour is! String || available.contains(detour);
    }).toList();
    final nextGroups = <SubscriptionGroup>[];
    for (final group in activeGroups) {
      final members = group.outboundTags.where(leaves.contains).toList();
      if (members.isEmpty) continue;
      final config = Map<String, dynamic>.from(group.config);
      final refs = config['outbounds'];
      if (refs is List) {
        final children = refs
            .whereType<String>()
            .where(available.contains)
            .toList();
        if (children.isEmpty) continue;
        config['outbounds'] = children;
        if (!children.contains(config['default'])) config.remove('default');
      }
      nextGroups.add(group.copyWith(outboundTags: members, config: config));
    }
    changed =
        nextNodes.length != nodes.length ||
        nextGroups.length != activeGroups.length;
    nodes = nextNodes;
    activeGroups = nextGroups;
  }
  return (outbounds: nodes, groups: activeGroups);
}
