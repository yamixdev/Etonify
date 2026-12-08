import 'package:meow_client/models/subscription.dart';
import 'package:meow_client/models/xray_provider_profile.dart';

String outboundProtocolLabel(Outbound outbound) => [
  outbound.type.toUpperCase(),
  ...[
    _securityLabel(outbound.config),
    _transportLabel(outbound.config),
  ].whereType<String>(),
].join(' · ');

String unselectedGroupProtocolLabel(
  String groupTag,
  Map<String, SubscriptionGroup> groupsByTag,
  Map<String, Outbound> outboundsByTag,
) {
  final protocols = configuredGroupProtocols(
    groupTag,
    groupsByTag,
    outboundsByTag,
  );
  return protocols.isEmpty ? 'URLTest · auto' : 'URLTest · $protocols';
}

String configuredGroupProtocols(
  String groupTag,
  Map<String, SubscriptionGroup> groupsByTag,
  Map<String, Outbound> outboundsByTag,
) {
  final pending = [groupTag];
  final seen = <String>{};
  final labels = <String>{};
  while (pending.isNotEmpty) {
    final tag = pending.removeLast();
    if (!seen.add(tag)) continue;
    final group = groupsByTag[tag];
    final outbound = outboundsByTag[tag];
    final type = outbound?.type;
    if (group != null ||
        type == 'selector' ||
        type == 'urltest' ||
        type == xrayProfileType ||
        type == xrayProfileBalancerType) {
      final config = group?.config ?? outbound!.config;
      final members = config['outbounds'];
      final profileAliases = config[xrayProfileSelectionAliasesKey];
      final profileRules = config[xrayProfileRulesKey];
      final children = <String>[
        ...?group?.outboundTags,
        if (members is List) ...members.whereType<String>(),
        ...?group?.fallbackOutboundTags,
        if (config[xrayProfileDefaultKey] case final String target) target,
        if (profileAliases is List) ...profileAliases.whereType<String>(),
        if (profileRules is List)
          for (final rule in profileRules.whereType<Map<String, dynamic>>())
            if (rule['outbound'] case final String target) target,
      ];
      pending.addAll(children.reversed);
      continue;
    }
    if (outbound != null && isConcreteSubscriptionServer(outbound)) {
      labels.add(outboundProtocolLabel(outbound));
    }
  }
  return labels.join(' / ');
}

String? _securityLabel(Map<String, dynamic> config) {
  final tls = config['tls'];
  if (tls is Map) {
    final reality = tls['reality'];
    if (reality is Map && reality['enabled'] == true) {
      return 'REALITY';
    }
    if (tls['enabled'] == true) {
      return 'TLS';
    }
  }

  final security = config['security'];
  if (security is! String) return null;
  final label = security.trim().toUpperCase();
  return label.isEmpty || label == 'NONE' ? null : label;
}

String? _transportLabel(Map<String, dynamic> config) {
  final transport = config['transport'];
  if (transport is! Map) return null;
  final type = transport['type'];
  if (type is! String) return null;
  final label = type.trim().toUpperCase();
  return label.isEmpty ? null : label;
}
