import 'package:meow_client/core/lowest_proxy_groups.dart';
import 'package:meow_client/data/subscription/outbound_support.dart';

const subscriptionServerCountPolicyVersion = 1;

/// Whether an outbound represents a real, supported server rather than a
/// navigation group, synthetic choice or core-only dependency.
bool isConcreteSubscriptionServer(Outbound outbound) {
  final type = outboundTypeOf(outbound.config);
  return outbound.tag.trim().isNotEmpty &&
      !outbound.info.deleted &&
      !isSyntheticProxyTag(outbound.tag) &&
      outbound.config['_synthetic'] != true &&
      !(outbound.config['_group_only'] == true &&
          outbound.config['detour'] is String &&
          (outbound.config['detour'] as String).trim().isNotEmpty) &&
      isSupportedOutboundConfig(outbound.config) &&
      !const {
        '',
        'unknown',
        'selector',
        'urltest',
        'direct',
        'block',
        'dns',
      }.contains(type);
}

/// Unique server leaves reachable through explicit group membership. Detour
/// dependencies keep a server usable but are not themselves server choices.
/// The walk and dependency pruning are bounded even for cyclic provider groups.
Set<String> concreteSubscriptionServerTags(
  Iterable<Outbound> outbounds, [
  Iterable<SubscriptionGroup> groups = const [],
]) {
  final nodes = <String, Outbound>{
    for (final node in outbounds)
      if (!node.info.deleted && isSupportedOutboundConfig(node.config))
        node.tag: node,
  };
  final children = <String, Set<String>>{};
  final primaryChildren = <String, Set<String>>{};
  final fallbackTags = <String>{};
  for (final node in nodes.values) {
    final type = outboundTypeOf(node.config);
    if (type != 'selector' && type != 'urltest') continue;
    final references = node.config['outbounds'];
    children[node.tag] = {
      if (references is List) ...references.whereType<String>(),
    };
    primaryChildren[node.tag] = children[node.tag]!;
  }
  for (final group in groups) {
    fallbackTags.addAll(group.fallbackOutboundTags);
    nodes.putIfAbsent(
      group.tag,
      () => Outbound(
        tag: group.tag,
        name: group.name,
        config: {
          ...group.config,
          'type': group.type == 'selector' ? 'selector' : 'urltest',
        },
      ),
    );
    final references = group.config['outbounds'];
    children.putIfAbsent(group.tag, () => {}).addAll({
      ...group.outboundTags,
      if (references is List) ...references.whereType<String>(),
    });
    primaryChildren[group.tag] = {
      ...group.outboundTags,
      if (references is List) ...references.whereType<String>(),
    };
    final direct = group.config['_direct_outbounds'];
    if (direct is Map) {
      for (final entry in direct.entries) {
        if (entry.value is! Map) continue;
        final config = Map<String, dynamic>.from(entry.value as Map);
        if (!isSupportedOutboundConfig(config)) continue;
        final tag = entry.key.toString();
        nodes.putIfAbsent(
          tag,
          () => Outbound(tag: tag, name: tag, config: config),
        );
      }
    }
  }
  // Removing one unavailable detour may invalidate another dependent server.
  var changed = true;
  while (changed) {
    final unavailable = <String>{};
    for (final node in nodes.values) {
      final detour = node.config['detour'];
      if ((detour is String && !nodes.containsKey(detour)) ||
          (children.containsKey(node.tag) &&
              !primaryChildren[node.tag]!.any(nodes.containsKey))) {
        unavailable.add(node.tag);
      }
    }
    changed = unavailable.isNotEmpty;
    for (final tag in unavailable) {
      nodes.remove(tag);
    }
  }
  final ownedTags = children.values.expand((tags) => tags).toSet();
  final pending = <String>[
    for (final node in nodes.values)
      if (node.config['_group_only'] != true &&
          !fallbackTags.contains(node.tag) &&
          (!ownedTags.contains(node.tag) || children.containsKey(node.tag)) &&
          !isSyntheticProxyTag(node.tag) &&
          node.config['_synthetic'] != true)
        node.tag,
  ];
  final seen = <String>{};
  final servers = <String>{};
  while (pending.isNotEmpty) {
    final tag = pending.removeLast();
    if (!seen.add(tag)) continue;
    final node = nodes[tag];
    if (node == null) continue;
    if (children.containsKey(tag)) {
      pending.addAll(children[tag]!);
    } else if (isConcreteSubscriptionServer(node)) {
      servers.add(tag);
    }
  }
  return Set.unmodifiable(servers);
}

/// Parsed subscription header info (subscription-userinfo, profile-title, etc.)
class SubscriptionInfo {
  const SubscriptionInfo({
    this.title,
    this.upload,
    this.download,
    this.total,
    this.expire,
    this.happCryptoLink,
    this.supportUrl,
    this.webPageUrl,
    this.newUrl,
    this.ignoreSubscriptionMoved = false,
    this.updateIntervalHours,
    this.perAppProxyMode,
    this.perAppProxyList,
    this.customUserAgent,
    this.customRequestHeader,
    this.requireHwid = false,
    this.customHwid,
  });

  final String? title;
  final int? upload; // bytes
  final int? download; // bytes
  final int? total; // bytes
  final int? expire; // unix timestamp seconds
  final String? happCryptoLink;
  final String? supportUrl;
  final String? webPageUrl;
  final String? newUrl;
  final bool ignoreSubscriptionMoved;
  final int? updateIntervalHours;
  final String? perAppProxyMode; // off / on / bypass
  final List<String>? perAppProxyList; // package IDs
  final String? customUserAgent;
  final String? customRequestHeader; // raw Header: value lines
  final bool requireHwid;
  final String? customHwid;

  int get consumed => (upload ?? 0) + (download ?? 0);

  double get ratio {
    if (total == null || total! <= 0) return 0;
    return (consumed / total!).clamp(0.0, 1.0);
  }

  int? get remainingDays {
    if (expire == null || expire! <= 0) return null;
    final expireDate = DateTime.fromMillisecondsSinceEpoch(expire! * 1000);
    final now = DateTime.now();
    final diff = expireDate.difference(now).inDays;
    return diff < 0 ? 0 : diff;
  }

  Map<String, dynamic> toMap() => {
    if (title != null) 'title': title,
    if (upload != null) 'upload': upload,
    if (download != null) 'download': download,
    if (total != null) 'total': total,
    if (expire != null) 'expire': expire,
    if (happCryptoLink != null) 'happ_crypto_link': happCryptoLink,
    if (supportUrl != null) 'support_url': supportUrl,
    if (webPageUrl != null) 'web_page_url': webPageUrl,
    if (newUrl != null) 'new_url': newUrl,
    if (ignoreSubscriptionMoved) 'ignore_subscription_moved': true,
    if (updateIntervalHours != null)
      'update_interval_hours': updateIntervalHours,
    if (perAppProxyMode != null) 'per_app_proxy_mode': perAppProxyMode,
    if (perAppProxyList != null) 'per_app_proxy_list': perAppProxyList,
    if (customUserAgent != null) 'custom_user_agent': customUserAgent,
    if (customRequestHeader != null)
      'custom_request_header': customRequestHeader,
    if (requireHwid) 'require_hwid': true,
    if (customHwid != null) 'custom_hwid': customHwid,
  };

  factory SubscriptionInfo.fromMap(Map<String, dynamic> map) {
    return SubscriptionInfo(
      title: map['title'] as String?,
      upload: map['upload'] as int?,
      download: map['download'] as int?,
      total: map['total'] as int?,
      expire: map['expire'] as int?,
      happCryptoLink: map['happ_crypto_link'] as String?,
      supportUrl: map['support_url'] as String?,
      webPageUrl: map['web_page_url'] as String?,
      newUrl: map['new_url'] as String?,
      ignoreSubscriptionMoved: map['ignore_subscription_moved'] == true,
      updateIntervalHours: map['update_interval_hours'] as int?,
      perAppProxyMode: map['per_app_proxy_mode'] as String?,
      perAppProxyList: (map['per_app_proxy_list'] as List?)
          ?.map((e) => e.toString())
          .toList(),
      customUserAgent: map['custom_user_agent'] as String?,
      customRequestHeader: map['custom_request_header'] as String?,
      requireHwid: map['require_hwid'] == true,
      customHwid: map['custom_hwid'] as String?,
    );
  }

  SubscriptionInfo copyWith({
    String? title,
    int? upload,
    int? download,
    int? total,
    int? expire,
    String? happCryptoLink,
    String? supportUrl,
    String? webPageUrl,
    String? newUrl,
    bool? ignoreSubscriptionMoved,
    int? updateIntervalHours,
    String? perAppProxyMode,
    List<String>? perAppProxyList,
    String? customUserAgent,
    String? customRequestHeader,
    bool? requireHwid,
    String? customHwid,
  }) {
    return SubscriptionInfo(
      title: title ?? this.title,
      upload: upload ?? this.upload,
      download: download ?? this.download,
      total: total ?? this.total,
      expire: expire ?? this.expire,
      happCryptoLink: happCryptoLink ?? this.happCryptoLink,
      supportUrl: supportUrl ?? this.supportUrl,
      webPageUrl: webPageUrl ?? this.webPageUrl,
      newUrl: newUrl ?? this.newUrl,
      ignoreSubscriptionMoved:
          ignoreSubscriptionMoved ?? this.ignoreSubscriptionMoved,
      updateIntervalHours: updateIntervalHours ?? this.updateIntervalHours,
      perAppProxyMode: perAppProxyMode ?? this.perAppProxyMode,
      perAppProxyList: perAppProxyList ?? this.perAppProxyList,
      customUserAgent: customUserAgent ?? this.customUserAgent,
      customRequestHeader: customRequestHeader ?? this.customRequestHeader,
      requireHwid: requireHwid ?? this.requireHwid,
      customHwid: customHwid ?? this.customHwid,
    );
  }
}

/// Info about a single outbound's test results
class OutboundInfo {
  const OutboundInfo({
    this.checked = false,
    this.deleted = false,
    this.externalIp,
    this.country,
    this.exitCountry,
    this.latestPing,
  });

  final bool checked;
  final bool deleted;
  final String? externalIp;

  /// Country encoded by the subscription/name and used for server grouping.
  final String? country;

  /// Country observed through the proxy exit IP. It must not replace [country].
  final String? exitCountry;
  final int? latestPing; // ms, null = not tested

  Map<String, dynamic> toMap() => {
    'checked': checked,
    if (deleted) 'deleted': true,
    if (externalIp != null) 'external_ip': externalIp,
    if (country != null) 'country': country,
    if (exitCountry != null) 'exit_country': exitCountry,
    if (latestPing != null) 'latest_ping': latestPing,
  };

  factory OutboundInfo.fromMap(Map<String, dynamic> map) {
    return OutboundInfo(
      checked: map['checked'] == true,
      deleted: map['deleted'] == true,
      externalIp: map['external_ip'] as String?,
      country: map['country'] as String?,
      exitCountry: map['exit_country'] as String?,
      latestPing: (map['latest_ping'] as num?)?.toInt(),
    );
  }

  OutboundInfo copyWith({
    bool? checked,
    bool? deleted,
    String? externalIp,
    String? country,
    String? exitCountry,
    int? latestPing,
  }) {
    return OutboundInfo(
      checked: checked ?? this.checked,
      deleted: deleted ?? this.deleted,
      externalIp: externalIp ?? this.externalIp,
      country: country ?? this.country,
      exitCountry: exitCountry ?? this.exitCountry,
      latestPing: latestPing ?? this.latestPing,
    );
  }
}

/// A single parsed outbound (stored as sing-box outbound JSON)
class Outbound {
  const Outbound({
    required this.tag,
    required this.name,
    required this.config,
    this.info = const OutboundInfo(),
  });

  final String tag;
  final String name;
  final Map<String, dynamic> config; // raw sing-box outbound JSON
  final OutboundInfo info;

  /// The protocol type extracted from config (vmess, vless, trojan, etc.)
  String get type => (config['type'] as String?) ?? 'unknown';

  /// Server address from config.
  ///
  /// WireGuard is an endpoint in the current sing-box schema, so its remote
  /// address lives in the first peer instead of the top-level `server` field.
  String get server {
    final direct = (config['server'] as String?)?.trim() ?? '';
    if (direct.isNotEmpty) {
      return direct;
    }
    return _wireGuardEndpointPeer?['address']?.toString().trim() ?? '';
  }

  /// Server port from config, including WireGuard endpoint peers.
  int get port {
    final direct = _endpointPort(config['server_port']);
    if (direct > 0) {
      return direct;
    }
    return _endpointPort(_wireGuardEndpointPeer?['port']);
  }

  Map<dynamic, dynamic>? get _wireGuardEndpointPeer {
    if (type.trim().toLowerCase() != 'wireguard') {
      return null;
    }
    final peers = config['peers'];
    if (peers is! List<dynamic>) {
      return null;
    }
    for (final peer in peers) {
      if (peer is! Map<dynamic, dynamic>) {
        continue;
      }
      final address = peer['address']?.toString().trim() ?? '';
      if (address.isNotEmpty) {
        return peer;
      }
    }
    return null;
  }

  static int _endpointPort(dynamic value) {
    if (value is int) {
      return value;
    }
    if (value is num) {
      return value.toInt();
    }
    return int.tryParse(value?.toString() ?? '') ?? 0;
  }

  Map<String, dynamic> toMap() => {
    'tag': tag,
    'name': name,
    'config': config,
    'info': info.toMap(),
  };

  factory Outbound.fromMap(Map<String, dynamic> map) {
    return Outbound(
      tag: map['tag'] as String? ?? '',
      name: map['name'] as String? ?? '',
      config: Map<String, dynamic>.from(map['config'] as Map? ?? {}),
      info: map['info'] is Map
          ? OutboundInfo.fromMap(Map<String, dynamic>.from(map['info'] as Map))
          : const OutboundInfo(),
    );
  }

  Outbound copyWith({
    String? tag,
    String? name,
    Map<String, dynamic>? config,
    OutboundInfo? info,
  }) {
    return Outbound(
      tag: tag ?? this.tag,
      name: name ?? this.name,
      config: config ?? this.config,
      info: info ?? this.info,
    );
  }
}

/// URL test configuration — from subscription or user settings
class UrlTestConfig {
  const UrlTestConfig({
    this.url,
    this.method,
    this.intervalSeconds,
    this.timeoutSeconds,
    this.concurrency,
    this.unavailableCheckIntervalSeconds,
  });

  final String? url; // null = use app default
  final String? method; // null = sing-box default
  final int? intervalSeconds; // null = use app default
  final int? timeoutSeconds; // null = use app default
  final int? concurrency; // null = use app default
  final int? unavailableCheckIntervalSeconds; // null = use app default

  Map<String, dynamic> toMap() => {
    if (url != null) 'url': url,
    if (method != null) 'method': method,
    if (intervalSeconds != null) 'interval': intervalSeconds,
    if (timeoutSeconds != null) 'timeout': timeoutSeconds,
    if (concurrency != null) 'concurrency': concurrency,
    if (unavailableCheckIntervalSeconds != null)
      'unavailable_check_interval': unavailableCheckIntervalSeconds,
  };

  factory UrlTestConfig.fromMap(Map<String, dynamic> map) {
    int? intValue(String key) => (map[key] as num?)?.toInt();
    return UrlTestConfig(
      url: map['url'] as String?,
      method: map['method'] as String?,
      intervalSeconds: intValue('interval'),
      timeoutSeconds: intValue('timeout'),
      concurrency: intValue('concurrency'),
      unavailableCheckIntervalSeconds: intValue('unavailable_check_interval'),
    );
  }
}

/// A UI/runtime proxy group backed by a sing-box urltest outbound.
class SubscriptionGroup {
  const SubscriptionGroup({
    required this.tag,
    required this.name,
    required this.outboundTags,
    this.fallbackOutboundTags = const [],
    this.type = 'urltest',
    this.country,
    this.urlTestConfig = const UrlTestConfig(),
    this.config = const {},
  });

  final String tag;
  final String name;
  final String type;
  final String? country;
  final List<String> outboundTags;

  /// Resolved provider fallback references, not ordinary URLTest candidates.
  /// Preserved for ownership/visibility; sing-box URLTest has no fallback field.
  final List<String> fallbackOutboundTags;
  final UrlTestConfig urlTestConfig;

  /// Original supported group options and presentation order. Runtime members
  /// stay resolved to leaves; this preserves the provider's nested hierarchy.
  final Map<String, dynamic> config;

  Map<String, dynamic> toMap() => {
    'tag': tag,
    'name': name,
    'type': type,
    if (country != null) 'country': country,
    'outbounds': outboundTags,
    if (fallbackOutboundTags.isNotEmpty)
      'fallback_outbounds': fallbackOutboundTags,
    'urltest_config': urlTestConfig.toMap(),
    if (config.isNotEmpty) 'config': config,
  };

  factory SubscriptionGroup.fromMap(Map<String, dynamic> map) {
    return SubscriptionGroup(
      tag: map['tag'] as String? ?? '',
      name: map['name'] as String? ?? '',
      type: map['type'] as String? ?? 'urltest',
      country: map['country']?.toString(),
      outboundTags: (map['outbounds'] as List? ?? const [])
          .map((entry) => entry.toString())
          .where((entry) => entry.trim().isNotEmpty)
          .toList(growable: false),
      fallbackOutboundTags: (map['fallback_outbounds'] as List? ?? const [])
          .map((entry) => entry.toString().trim())
          .where((entry) => entry.isNotEmpty)
          .toList(growable: false),
      urlTestConfig: map['urltest_config'] is Map
          ? UrlTestConfig.fromMap(
              Map<String, dynamic>.from(map['urltest_config'] as Map),
            )
          : const UrlTestConfig(),
      config: map['config'] is Map
          ? Map<String, dynamic>.from(map['config'] as Map)
          : const {},
    );
  }

  SubscriptionGroup copyWith({
    String? tag,
    String? name,
    String? type,
    String? country,
    List<String>? outboundTags,
    List<String>? fallbackOutboundTags,
    UrlTestConfig? urlTestConfig,
    Map<String, dynamic>? config,
  }) {
    return SubscriptionGroup(
      tag: tag ?? this.tag,
      name: name ?? this.name,
      type: type ?? this.type,
      country: country ?? this.country,
      outboundTags: outboundTags ?? this.outboundTags,
      fallbackOutboundTags: fallbackOutboundTags ?? this.fallbackOutboundTags,
      urlTestConfig: urlTestConfig ?? this.urlTestConfig,
      config: config ?? this.config,
    );
  }
}

String proxyChainTargetRef(String subscriptionId, String outboundTag) =>
    '$subscriptionId\n$outboundTag';

/// A user-defined outbound clone that dials through another outbound first.
class SubscriptionProxyChain {
  const SubscriptionProxyChain({
    required this.tag,
    required this.name,
    required this.targetTag,
    required this.detourTag,
    this.targetSubscriptionId = '',
    this.targetName = '',
    this.targetCountry = '',
    this.targetConfig = const {},
  });

  final String tag;
  final String name;
  final String targetTag;
  final String detourTag;
  final String targetSubscriptionId;
  final String targetName;
  final String targetCountry;
  final Map<String, dynamic> targetConfig;

  String targetSourceId(String ownerId) {
    final sourceId = targetSubscriptionId.trim();
    return sourceId.isEmpty ? ownerId : sourceId;
  }

  Map<String, dynamic> toMap() => {
    'tag': tag,
    'name': name,
    'target_tag': targetTag,
    'detour_tag': detourTag,
    if (targetSubscriptionId.isNotEmpty)
      'target_subscription_id': targetSubscriptionId,
    if (targetName.isNotEmpty) 'target_name': targetName,
    if (targetCountry.isNotEmpty) 'target_country': targetCountry,
    if (targetConfig.isNotEmpty) 'target_config': targetConfig,
  };

  factory SubscriptionProxyChain.fromMap(Map<String, dynamic> map) {
    return SubscriptionProxyChain(
      tag: map['tag'] as String? ?? '',
      name: map['name'] as String? ?? '',
      targetTag: map['target_tag'] as String? ?? '',
      detourTag: map['detour_tag'] as String? ?? '',
      targetSubscriptionId: map['target_subscription_id'] as String? ?? '',
      targetName: map['target_name'] as String? ?? '',
      targetCountry: map['target_country'] as String? ?? '',
      targetConfig: Map<String, dynamic>.from(
        map['target_config'] as Map? ?? {},
      ),
    );
  }

  SubscriptionProxyChain copyWith({
    String? tag,
    String? name,
    String? targetTag,
    String? detourTag,
    String? targetSubscriptionId,
    String? targetName,
    String? targetCountry,
    Map<String, dynamic>? targetConfig,
  }) {
    return SubscriptionProxyChain(
      tag: tag ?? this.tag,
      name: name ?? this.name,
      targetTag: targetTag ?? this.targetTag,
      detourTag: detourTag ?? this.detourTag,
      targetSubscriptionId: targetSubscriptionId ?? this.targetSubscriptionId,
      targetName: targetName ?? this.targetName,
      targetCountry: targetCountry ?? this.targetCountry,
      targetConfig: targetConfig ?? this.targetConfig,
    );
  }
}

/// Full subscription model
class SubscriptionSource {
  const SubscriptionSource({
    required this.id,
    required this.snapshot,
    this.enabled = true,
    this.lastAttempt = 0,
    this.lastError,
  });

  final String id;
  final Subscription snapshot;
  final bool enabled;
  final int lastAttempt;
  final String? lastError;
  String get name => snapshot.name;
  String get url => snapshot.url;
  bool get canRefresh => enabled && snapshot.hasRemoteUrl;
  int get lastUpdated => snapshot.lastUpdated;

  SubscriptionSource copyWith({
    Subscription? snapshot,
    bool? enabled,
    int? lastAttempt,
    String? lastError,
    bool clearError = false,
  }) => SubscriptionSource(
    id: id,
    snapshot: snapshot ?? this.snapshot,
    enabled: enabled ?? this.enabled,
    lastAttempt: lastAttempt ?? this.lastAttempt,
    lastError: clearError ? null : lastError ?? this.lastError,
  );

  Map<String, dynamic> toMetadataMap() => {
    'id': id,
    'enabled': enabled,
    'last_attempt': lastAttempt,
    if (lastError != null) 'last_error': lastError,
    'snapshot': snapshot.copyWith(sources: const []).toMetadataMap(),
  };

  factory SubscriptionSource.fromMetadataMap(Map<String, dynamic> map) =>
      SubscriptionSource(
        id: map['id'] as String,
        enabled: map['enabled'] != false,
        lastAttempt: map['last_attempt'] as int? ?? 0,
        lastError: map['last_error'] as String?,
        snapshot: Subscription.fromMetadataMap({
          ...Map<String, dynamic>.from(map['snapshot'] as Map),
          'sources': null,
        }),
      );
}

class Subscription {
  const Subscription({
    required this.id,
    required this.name,
    required this.url,
    this.selectedProxyTag = '',
    this.sortOrder,
    this.lastUpdated = 0,
    this.disableAutoUpdate = false,
    this.isLocalList = false,
    this.quickAdd = false,
    this.showGroupMembers = false,
    this.providerProfileParserVersion = 0,
    this.markAllServersRussia = false,
    this.autoRefreshMinutes = 360,
    this.autoRefreshOverridden = false,
    this.cachedVisibleProxyCount = -1,
    this.hasRawPayload = false,
    this.payloadRevision = '',
    this.payloadGeneration = '',
    this.rawContent = '',
    this.outbounds = const [],
    this.groups = const [],
    this.proxyChains = const [],
    this.proxyPins = const {},
    this.urlTestConfig = const UrlTestConfig(),
    this.info,
    this.sources = const [],
  });

  final String id;
  final String name;
  final String url;
  final String selectedProxyTag;
  final int? sortOrder;
  final int lastUpdated; // ms since epoch
  final bool disableAutoUpdate;
  final bool isLocalList;
  final bool quickAdd;
  final bool showGroupMembers;
  final int providerProfileParserVersion;
  final bool markAllServersRussia;
  final int autoRefreshMinutes; // 0 = disabled
  /// A user-selected interval takes precedence over provider response headers.
  final bool autoRefreshOverridden;
  final int cachedVisibleProxyCount; // -1 = summary not cached yet
  final bool hasRawPayload;
  final String payloadRevision;
  final String payloadGeneration;
  final String rawContent; // raw response body
  final List<Outbound> outbounds;
  final List<SubscriptionGroup> groups;
  final List<SubscriptionProxyChain> proxyChains;
  final Map<String, String> proxyPins;
  final UrlTestConfig urlTestConfig;
  final SubscriptionInfo? info;
  final List<SubscriptionSource> sources;

  /// Local import URLs describe the origin (e.g. a filename), not a provider.
  bool get hasRemoteUrl {
    final uri = Uri.tryParse(url.trim());
    return uri != null &&
        uri.host.isNotEmpty &&
        (uri.scheme == 'https' || uri.scheme == 'http');
  }

  bool get hasRefreshableSources =>
      !isLocalList &&
      (sources.isEmpty
          ? hasRemoteUrl
          : sources.any((source) => source.canRefresh));

  List<SubscriptionSource> get effectiveSources => sources.isNotEmpty
      ? sources
      : [
          SubscriptionSource(
            id: 'primary',
            snapshot: copyWith(sources: const []),
          ),
        ];

  Set<String> get concreteServerTags =>
      concreteSubscriptionServerTags(outbounds, groups);

  int get concreteServerCount => concreteServerTags.length;

  Set<String> proxyChainTargetTagsFor(String sourceId) => {
    for (final chain in proxyChains)
      if (chain.targetSourceId(id) == sourceId) chain.targetTag.trim(),
  };

  int? nextAutoRefreshAtMillis() {
    if (isLocalList || disableAutoUpdate || autoRefreshMinutes <= 0) {
      return null;
    }
    int? next;
    for (final source in effectiveSources) {
      final due = sourceAutoRefreshAtMillis(source);
      if (due != null && (next == null || due < next)) next = due;
    }
    return next;
  }

  int? sourceAutoRefreshAtMillis(SubscriptionSource source) {
    if (!source.canRefresh) return null;
    final interval = Duration(minutes: autoRefreshMinutes);
    final due = source.lastUpdated + interval.inMilliseconds;
    final retry =
        source.lastAttempt + const Duration(minutes: 15).inMilliseconds;
    return source.lastError != null && retry > due ? retry : due;
  }

  bool get needsRefresh =>
      (nextAutoRefreshAtMillis() ?? double.infinity) <=
      DateTime.now().millisecondsSinceEpoch;

  Map<String, dynamic> toMetadataMap() {
    final payloadLoaded =
        rawContent.isNotEmpty || outbounds.isNotEmpty || groups.isNotEmpty;
    final visibleProxyCount = payloadLoaded
        ? concreteServerCount
        : cachedVisibleProxyCount;
    final rawPayloadAvailable = hasRawPayload || rawContent.trim().length > 16;
    return {
      'id': id,
      'name': name,
      'url': url,
      if (selectedProxyTag.isNotEmpty) 'selected_proxy_tag': selectedProxyTag,
      if (sortOrder != null) 'sort_order': sortOrder,
      'last_updated': lastUpdated,
      'disable_auto_update': disableAutoUpdate,
      if (isLocalList) 'is_local_list': true,
      if (isLocalList && quickAdd) 'quick_add': true,
      if (showGroupMembers) 'show_group_members': true,
      if (providerProfileParserVersion > 0) ...{
        'provider_profiles_migrated': true,
        'provider_profile_parser_version': providerProfileParserVersion,
      },
      if (markAllServersRussia) 'mark_all_servers_russia': true,
      'auto_refresh_minutes': autoRefreshMinutes,
      if (autoRefreshOverridden) 'auto_refresh_overridden': true,
      if (visibleProxyCount >= 0) 'visible_proxy_count': visibleProxyCount,
      if (visibleProxyCount >= 0)
        'visible_proxy_count_policy': subscriptionServerCountPolicyVersion,
      if (rawPayloadAvailable) 'has_raw_payload': true,
      if (payloadRevision.isNotEmpty) 'payload_revision': payloadRevision,
      if (proxyChains.isNotEmpty)
        'proxy_chains': proxyChains.map((chain) => chain.toMap()).toList(),
      if (proxyPins.isNotEmpty) 'proxy_pins': proxyPins,
      'urltest_config': urlTestConfig.toMap(),
      if (info != null) 'info': info!.toMap(),
      if (sources.isNotEmpty)
        'sources': sources.map((s) => s.toMetadataMap()).toList(),
    };
  }

  Map<String, dynamic> toPayloadMap() => {
    'raw_content': rawContent,
    'outbounds': outbounds.map((o) => o.toMap()).toList(),
    if (groups.isNotEmpty) 'groups': groups.map((g) => g.toMap()).toList(),
    if (sources.isNotEmpty)
      'source_payloads': {
        for (final source in sources) source.id: source.snapshot.toPayloadMap(),
      },
  };

  Map<String, dynamic> toMap() => {...toMetadataMap(), ...toPayloadMap()};

  /// Combines current metadata with content from the same payload revision.
  Subscription withHydratedPayload(Subscription payload) {
    final sourcePayloads = {
      for (final source in payload.sources) source.id: source.snapshot,
    };
    return copyWith(
      rawContent: payload.rawContent,
      outbounds: payload.outbounds,
      groups: payload.groups,
      sources: [
        for (final source in sources)
          if (sourcePayloads[source.id] case final hydrated?)
            source.copyWith(
              snapshot: source.snapshot.copyWith(
                rawContent: hydrated.rawContent,
                outbounds: hydrated.outbounds,
                groups: hydrated.groups,
              ),
            )
          else
            source,
      ],
    );
  }

  /// Returns the hydrated runtime representation without retaining the raw
  /// subscription response in the Dart heap.
  ///
  /// Parsed outbounds and groups remain available for config generation while
  /// the encrypted payload in Hive stays the source of truth for reparsing and
  /// export.
  Subscription withoutRawContentForRuntime() {
    if (rawContent.isEmpty && sources.isEmpty) {
      return this;
    }
    return copyWith(
      rawContent: '',
      hasRawPayload: hasRawPayload || rawContent.trim().length > 16,
      sources: sources
          .map(
            (s) => s.copyWith(
              snapshot: s.snapshot.copyWith(
                rawContent: '',
                outbounds: const [],
                groups: const [],
                sources: const [],
              ),
            ),
          )
          .toList(growable: false),
    );
  }

  factory Subscription.fromMetadataMap(Map<String, dynamic> map) {
    return Subscription(
      id: map['id'] as String? ?? '',
      name: map['name'] as String? ?? 'Unnamed',
      url: map['url'] as String? ?? '',
      selectedProxyTag: map['selected_proxy_tag'] as String? ?? '',
      sortOrder: map['sort_order'] as int?,
      lastUpdated: map['last_updated'] as int? ?? 0,
      disableAutoUpdate: map['disable_auto_update'] == true,
      isLocalList: map['is_local_list'] == true,
      quickAdd: map['is_local_list'] == true && map['quick_add'] == true,
      showGroupMembers: map['show_group_members'] == true,
      providerProfileParserVersion:
          (map['provider_profile_parser_version'] as int?) ??
          (map['provider_profiles_migrated'] == true ? 1 : 0),
      markAllServersRussia: map['mark_all_servers_russia'] == true,
      autoRefreshMinutes: map['auto_refresh_minutes'] as int? ?? 360,
      autoRefreshOverridden: map['auto_refresh_overridden'] == true,
      cachedVisibleProxyCount:
          map['visible_proxy_count_policy'] ==
              subscriptionServerCountPolicyVersion
          ? map['visible_proxy_count'] as int? ?? -1
          : -1,
      hasRawPayload: map['has_raw_payload'] == true,
      payloadRevision: map['payload_revision'] as String? ?? '',
      payloadGeneration: map['payload_generation'] as String? ?? '',
      proxyPins: switch (map['proxy_pins']) {
        final Map<Object?, Object?> pins => {
          for (final entry in pins.entries)
            if (entry.key is String && entry.value is String)
              entry.key as String: entry.value as String,
        },
        _ => const {},
      },
      proxyChains:
          (map['proxy_chains'] as List?)
              ?.map(
                (entry) => SubscriptionProxyChain.fromMap(
                  Map<String, dynamic>.from(entry as Map),
                ),
              )
              .where(
                (chain) =>
                    chain.tag.trim().isNotEmpty &&
                    chain.targetTag.trim().isNotEmpty &&
                    chain.detourTag.trim().isNotEmpty,
              )
              .toList(growable: false) ??
          const [],
      urlTestConfig: map['urltest_config'] is Map
          ? UrlTestConfig.fromMap(
              Map<String, dynamic>.from(map['urltest_config'] as Map),
            )
          : const UrlTestConfig(),
      info: map['info'] is Map
          ? SubscriptionInfo.fromMap(
              Map<String, dynamic>.from(map['info'] as Map),
            )
          : null,
      sources:
          (map['sources'] as List?)
              ?.map(
                (s) => SubscriptionSource.fromMetadataMap(
                  Map<String, dynamic>.from(s as Map),
                ),
              )
              .toList(growable: false) ??
          const [],
    );
  }

  factory Subscription.fromMap(Map<String, dynamic> map) {
    final metadata = Subscription.fromMetadataMap(map);
    return metadata.copyWith(
      sources: metadata.sources
          .map((s) {
            final payloads = map['source_payloads'] as Map?;
            final payload = payloads?[s.id] as Map?;
            return payload == null
                ? s
                : s.copyWith(
                    snapshot: Subscription.fromMap({
                      ...s.snapshot.toMetadataMap(),
                      ...Map<String, dynamic>.from(payload),
                      'sources': null,
                    }),
                  );
          })
          .toList(growable: false),
      rawContent: map['raw_content'] as String? ?? '',
      outbounds:
          (map['outbounds'] as List?)
              ?.map(
                (e) => Outbound.fromMap(Map<String, dynamic>.from(e as Map)),
              )
              .toList() ??
          [],
      groups:
          (map['groups'] as List?)
              ?.map(
                (e) => SubscriptionGroup.fromMap(
                  Map<String, dynamic>.from(e as Map),
                ),
              )
              .where((group) => group.tag.isNotEmpty)
              .toList() ??
          [],
    );
  }

  Subscription copyWith({
    String? id,
    String? name,
    String? url,
    String? selectedProxyTag,
    int? sortOrder,
    int? lastUpdated,
    bool? disableAutoUpdate,
    bool? isLocalList,
    bool? quickAdd,
    bool? showGroupMembers,
    int? providerProfileParserVersion,
    bool? markAllServersRussia,
    int? autoRefreshMinutes,
    bool? autoRefreshOverridden,
    int? cachedVisibleProxyCount,
    bool? hasRawPayload,
    String? payloadRevision,
    String? payloadGeneration,
    String? rawContent,
    List<Outbound>? outbounds,
    List<SubscriptionGroup>? groups,
    List<SubscriptionProxyChain>? proxyChains,
    Map<String, String>? proxyPins,
    UrlTestConfig? urlTestConfig,
    SubscriptionInfo? info,
    bool clearInfo = false,
    List<SubscriptionSource>? sources,
  }) {
    return Subscription(
      id: id ?? this.id,
      name: name ?? this.name,
      url: url ?? this.url,
      selectedProxyTag: selectedProxyTag ?? this.selectedProxyTag,
      sortOrder: sortOrder ?? this.sortOrder,
      lastUpdated: lastUpdated ?? this.lastUpdated,
      disableAutoUpdate: disableAutoUpdate ?? this.disableAutoUpdate,
      isLocalList: isLocalList ?? this.isLocalList,
      quickAdd: quickAdd ?? this.quickAdd,
      showGroupMembers: showGroupMembers ?? this.showGroupMembers,
      providerProfileParserVersion:
          providerProfileParserVersion ?? this.providerProfileParserVersion,
      markAllServersRussia: markAllServersRussia ?? this.markAllServersRussia,
      autoRefreshMinutes: autoRefreshMinutes ?? this.autoRefreshMinutes,
      autoRefreshOverridden:
          autoRefreshOverridden ?? this.autoRefreshOverridden,
      cachedVisibleProxyCount:
          cachedVisibleProxyCount ?? this.cachedVisibleProxyCount,
      hasRawPayload: hasRawPayload ?? this.hasRawPayload,
      payloadRevision: payloadRevision ?? this.payloadRevision,
      payloadGeneration: payloadGeneration ?? this.payloadGeneration,
      rawContent: rawContent ?? this.rawContent,
      outbounds: outbounds ?? this.outbounds,
      groups: groups ?? this.groups,
      proxyChains: proxyChains ?? this.proxyChains,
      proxyPins: proxyPins ?? this.proxyPins,
      urlTestConfig: urlTestConfig ?? this.urlTestConfig,
      info: clearInfo ? null : info ?? this.info,
      sources: sources ?? this.sources,
    );
  }

  @override
  String toString() =>
      'Subscription($name, ${outbounds.length} outbounds, updated: $lastUpdated)';
}
