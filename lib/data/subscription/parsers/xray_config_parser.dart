import 'dart:io';
import 'package:meow_client/data/subscription/outbound_schema.dart';
import 'package:meow_client/data/subscription/parsers/cert_pin_utils.dart';
import 'package:meow_client/data/subscription/parsers/subscription_json.dart';
import 'package:meow_client/data/subscription/parsers/xray_finalmask.dart';
import 'package:meow_client/data/subscription/parsers/xray_xhttp.dart';
import 'package:meow_client/models/xray_provider_profile.dart';

/// Extracts outbounds from an Xray / V2Ray JSON configuration and
/// converts them to sing-box outbound format.
class XrayConfigParseResult {
  const XrayConfigParseResult({
    required this.outbounds,
    this.groups = const [],
    this.warnings = const [],
  });

  final List<Map<String, dynamic>> outbounds;
  final List<Map<String, dynamic>> groups;
  final List<String> warnings;
}

class XrayConfigParser {
  XrayConfigParser._();

  static final _safeOptionPattern = RegExp(r'^[a-z0-9_-]{1,32}$');

  /// Returns `true` if [content] looks like an Xray/V2Ray config.
  static bool canParse(String content) {
    final document = decodeSubscriptionJson(content);
    return document is List
        ? document.whereType<Map<String, dynamic>>().any(isConfigMap)
        : document is Map<String, dynamic> && isConfigMap(document);
  }

  /// Parses Xray JSON config and returns sing-box outbound maps.
  static List<Map<String, dynamic>> parse(String content) {
    return parseWithGroups(content).outbounds;
  }

  static XrayConfigParseResult parseWithGroups(String content) =>
      parseDocument(decodeSubscriptionJson(content));

  static XrayConfigParseResult parseDocument(
    Object? json, {
    int scopeIndex = 0,
  }) {
    final outbounds = <Map<String, dynamic>>[];
    final groups = <Map<String, dynamic>>[];
    final warnings = <String>[];
    if (json is Map<String, dynamic>) {
      _appendParsedConfig(
        normalizeDocument(json),
        outbounds,
        groups,
        warnings,
        sourceScope: _sourceScope(scopeIndex),
      );
    }

    if (json is List) {
      for (var i = 0; i < json.length; i++) {
        final entry = json[i];
        if (entry is! Map<String, dynamic> || !isConfigMap(entry)) continue;
        _appendParsedConfig(
          normalizeDocument(entry),
          outbounds,
          groups,
          warnings,
          sourceScope: _sourceScope(scopeIndex + i),
        );
      }
    }

    return XrayConfigParseResult(
      outbounds: outbounds,
      groups: groups,
      warnings: warnings,
    );
  }

  static const _skipProtocols = {'freedom', 'blackhole', 'dns', 'loopback'};

  // Xray registers both names for the same outbound config.
  static String _outboundProtocol(Map<String, dynamic> outbound) =>
      switch (_s(outbound['protocol']).toLowerCase()) {
        'direct' => 'freedom',
        'block' => 'blackhole',
        final protocol => protocol,
      };

  static bool isConfigMap(Map<String, dynamic> json) {
    final outbounds = _field(json, 'outbounds');
    return outbounds is List &&
        outbounds.whereType<Map<String, dynamic>>().any(
          (entry) => _field(entry, 'protocol') is String,
        );
  }

  static Object? _field(Map<String, dynamic> json, String key) {
    if (json.containsKey(key)) return json[key];
    for (final entry in json.entries) {
      if (entry.key.toLowerCase() == key) return entry.value;
    }
    return null;
  }

  static final _knownXrayKeys = {
    for (final key
        in '''
      remarks outbounds inbounds tag protocol settings streamSettings
      network method security sockopt dialerProxy proxySettings transportLayer
      happyEyeballs targetStrategy sendThrough sniffing
      address port id flow encryption packetEncoding vnext users servers
      password user level version auth obfs email seed udpIdleTimeout
      realitySettings tlsSettings rawSettings tcpSettings wsSettings grpcSettings
      httpSettings httpupgradeSettings xhttpSettings splithttpSettings
      kcpSettings hysteriaSettings headers host path serviceName header request
      response tls fingerprint serverName publicKey shortId spiderX mldsa65Verify
      allowInsecure alpn minVersion maxVersion verifyPeerCertByName
      pinnedPeerCertSha256 certificates curvePreferences echConfigList
      finalmask tcp udp quicParams congestion lengths delays length delay packets
      maxSplit udpHop interval ports bbrProfile packetSize
      routing rules balancers selector strategy fallbackTag inboundTag outboundTag
      balancerTag ruleTag domainStrategy domain domains ip sourcePort sourceIP
      observatory burstObservatory subjectSelector probeUrl probeInterval
      pingConfig destination sampling sampleCount costs expected baselines maxRTT
      tolerance match regexp value mux enabled concurrency xudpProxyUDP443
      noGRPCHeader noSSEHeader uplinkHTTPMethod extra mode downloadSettings h2Params
      type source
    '''
            .trim()
            .split(RegExp(r'\s+')))
      key.toLowerCase(): key,
  };

  static Map<String, dynamic> normalizeDocument(Map<String, dynamic> json) =>
      _normalizeJson(json) as Map<String, dynamic>;

  static Object? _normalizeJson(Object? value) {
    if (value is List) {
      List<dynamic>? result;
      for (var index = 0; index < value.length; index++) {
        final item = _normalizeJson(value[index]);
        if (identical(item, value[index])) continue;
        (result ??= List<dynamic>.of(value))[index] = item;
      }
      return result ?? value;
    }
    if (value is! Map<String, dynamic>) return value;
    Map<String, dynamic>? result;
    for (final entry in value.entries) {
      final key = _knownXrayKeys[entry.key.toLowerCase()] ?? entry.key;
      final item = const {'headers', 'hosts'}.contains(key)
          ? entry.value
          : _normalizeJson(entry.value);
      if (key == entry.key && identical(item, entry.value)) continue;
      final output = result ??= Map<String, dynamic>.of(value);
      if (key != entry.key) {
        output.remove(entry.key);
        if (value.containsKey(key)) continue;
      }
      output[key] = item;
    }
    return result ?? value;
  }

  static void _appendParsedConfig(
    Map<String, dynamic> json,
    List<Map<String, dynamic>> results,
    List<Map<String, dynamic>> groups,
    List<String> warnings, {
    required String sourceScope,
  }) {
    final outbounds = json['outbounds'];
    if (outbounds is! List) {
      return;
    }

    final remarks = _s(json['remarks']).trim();
    final proxyEntries = outbounds
        .where((entry) {
          if (entry is! Map<String, dynamic>) return false;
          final protocol = _outboundProtocol(entry);
          return protocol.isNotEmpty && !_skipProtocols.contains(protocol);
        })
        .toList(growable: false);
    final singleProxyDisplayName =
        proxyEntries.length == 1 && remarks.isNotEmpty ? remarks : null;

    final candidates = <(int, String, Map<String, dynamic>)>[];
    final tagCounts = <String, int>{};
    for (final entry in outbounds.whereType<Map<String, dynamic>>()) {
      final tag = _s(entry['tag']).trim();
      if (tag.isNotEmpty) {
        tagCounts.update(tag, (count) => count + 1, ifAbsent: () => 1);
      }
    }
    var proxyIndex = 0;
    for (final entry in outbounds) {
      if (entry is! Map) continue;
      final ob = Map<String, dynamic>.from(entry);

      final protocol = _outboundProtocol(ob);
      if (protocol.isEmpty || _skipProtocols.contains(protocol)) continue;

      final sourceTag = _sourceTag(ob, proxyIndex, sourceScope);
      proxyIndex++;
      try {
        final converted = _convert(ob);
        if (converted == null) {
          throw const FormatException(
            'Unsupported or incomplete Xray outbound',
          );
        }
        final detour = _detour(ob, converted);
        if (detour.isNotEmpty) converted['detour'] = detour;
        converted['_source_tag'] = sourceTag;
        converted['_source_scope'] = sourceScope;
        converted['_source_order'] = int.tryParse(sourceScope.substring(5));
        if (remarks.isNotEmpty) {
          converted['_source_profile_name'] = remarks;
        }
        if (singleProxyDisplayName != null) {
          converted['_name'] = singleProxyDisplayName;
        }
        candidates.add((proxyIndex, sourceTag, converted));
      } on FormatException catch (error) {
        warnings.add('Outbound $proxyIndex: ${error.message}');
      }
    }

    final checkDetour = _detourValidator(candidates, tagCounts);
    final convertedSourceTags = <String>[];
    for (final (index, tag, converted) in candidates) {
      final problem = checkDetour(converted);
      if (problem != null) {
        warnings.add('Outbound $index: $problem');
        continue;
      }
      convertedSourceTags.add(tag);
      results.add(converted);
    }

    _appendProviderProfile(
      json,
      groups,
      warnings,
      convertedSourceTags: convertedSourceTags,
      remarks: remarks,
      sourceScope: sourceScope,
    );
  }

  static String _detour(
    Map<String, dynamic> ob,
    Map<String, dynamic> converted,
  ) {
    final stream = _map(ob['streamSettings']);
    final socketOptions = _map(stream['sockopt']);
    final dialerTag = _detourTag(socketOptions['dialerProxy']);
    final rawLegacy = ob['proxySettings'];
    if (rawLegacy == null) return dialerTag;
    final legacy = _map(rawLegacy);
    final legacyTag = _detourTag(legacy['tag']);
    if (legacyTag.isEmpty) {
      throw const FormatException('Missing Xray proxySettings tag');
    }
    if (dialerTag.isNotEmpty && dialerTag != legacyTag) {
      throw const FormatException(
        'Conflicting Xray proxySettings and dialerProxy',
      );
    }
    if (legacy['transportLayer'] != true) {
      if (!const {'tcp', 'raw'}.contains(_network(stream)) ||
          converted['transport'] != null ||
          converted['type'] == 'hysteria2' ||
          dialerTag.isNotEmpty ||
          _s(stream['security']).toLowerCase() == 'reality') {
        throw const FormatException(
          'Legacy Xray proxySettings requires transportLayer for this transport or TLS mode',
        );
      }
      final tls = converted['tls'];
      // The old protocol-level detour wraps the upstream pipe with Go TLS.
      if (tls is Map<String, dynamic>) tls.remove('utls');
    }
    return legacyTag;
  }

  static String _detourTag(Object? value) {
    if (value == null || value == '') return '';
    if (value is! String || value.trim().isEmpty) {
      throw const FormatException('Invalid Xray proxy chain tag');
    }
    return value.trim();
  }

  static String? Function(Map<String, dynamic>) _detourValidator(
    List<(int, String, Map<String, dynamic>)> candidates,
    Map<String, int> tagCounts,
  ) {
    final tagged = {
      for (final (_, tag, config) in candidates)
        if (tagCounts[tag] == 1) tag: config,
    };
    final checked = <String, String?>{};
    return (config) {
      final visited = <String>{};
      var target = _s(config['detour']);
      String? problem;
      while (target.isNotEmpty) {
        if (checked.containsKey(target)) {
          problem = checked[target];
          break;
        }
        if (!visited.add(target)) {
          problem = 'Xray proxy chain contains a cycle';
          break;
        }
        final next = tagged[target];
        if (next == null) {
          problem = (tagCounts[target] ?? 0) > 1
              ? 'Xray proxy chain refers to a duplicate outbound tag'
              : 'Xray proxy chain refers to a missing or unsupported outbound';
          break;
        }
        target = _s(next['detour']);
      }
      for (final tag in visited) {
        checked[tag] = problem;
      }
      return problem;
    };
  }

  static void _appendProviderProfile(
    Map<String, dynamic> json,
    List<Map<String, dynamic>> groups,
    List<String> warnings, {
    required List<String> convertedSourceTags,
    required String? remarks,
    required String sourceScope,
  }) {
    if (convertedSourceTags.isEmpty) {
      return;
    }
    final routing = _map(json['routing']);
    final balancers = _list(json['balancers']).isNotEmpty
        ? _list(json['balancers'])
        : _list(routing['balancers']);
    final rules = _list(routing['rules']);
    if (balancers.isEmpty && rules.isEmpty && convertedSourceTags.length == 1) {
      return;
    }

    final ownOutbounds = _list(
      json['outbounds'],
    ).whereType<Map<String, dynamic>>();
    final serviceOutbounds = <String, Map<String, dynamic>>{};
    final directSourceTags = <String>{};
    for (final outbound in ownOutbounds) {
      final tag = _s(outbound['tag']);
      final protocol = _outboundProtocol(outbound);
      final settings = _map(outbound['settings']);
      if (tag.isEmpty || outbound['proxySettings'] != null) continue;
      if (protocol == 'freedom' && _isPlainFreedom(outbound)) {
        directSourceTags.add(tag);
        serviceOutbounds[tag] = {'type': 'block'};
      } else if (protocol == 'blackhole' &&
          const {'', 'none'}.contains(_s(_map(settings['response'])['type']))) {
        serviceOutbounds[tag] = {'type': 'block'};
      }
    }

    final declaredInbounds = _list(json['inbounds']);
    final knownInbounds = <String, String>{
      for (final inbound in declaredInbounds.whereType<Map<String, dynamic>>())
        if (_s(inbound['tag']).isNotEmpty)
          _s(inbound['tag']): _s(inbound['protocol']),
    };
    final loopbacks = <String, Map<String, dynamic>>{
      for (final outbound in ownOutbounds)
        if (_outboundProtocol(outbound) == 'loopback' &&
            _s(outbound['tag']).isNotEmpty)
          _s(outbound['tag']): _map(outbound['settings']),
    };
    // Xray loopback redispatches with a new inbound tag. A local forwarding
    // listener can declare that same tag without making it an app entry point.
    const loopbackScopes = {null, 'dokodemo-door', 'tunnel'};
    final virtualInbounds = {
      for (final settings in loopbacks.values)
        if (_s(settings['inboundTag']) case final tag when tag.isNotEmpty)
          if (loopbackScopes.contains(knownInbounds[tag])) tag,
    };
    final fallbackByBalancer = <String, String>{
      for (final raw in balancers)
        _s(_map(raw)['tag']): _s(_map(raw)['fallbackTag']),
    };
    final firstOutboundTag = _s(ownOutbounds.firstOrNull?['tag']);
    final defaultProxy = convertedSourceTags.contains(firstOutboundTag)
        ? firstOutboundTag
        : null;
    final resolvedLoopbacks = <String, (String, bool)?>{};
    (String, bool)? resolveLoopback(String tag) =>
        resolvedLoopbacks.putIfAbsent(tag, () {
          final visited = <String>{};
          var next = tag;
          while (visited.add(next)) {
            final settings = loopbacks[next]!;
            if (_map(settings['sniffing'])['enabled'] == true) return null;
            final target = _loopbackFallbackTarget(
              rules,
              directSourceTags,
              _s(settings['inboundTag']),
              virtualInbounds,
              defaultProxy,
            );
            if (target == null ||
                target.$2 ||
                !loopbacks.containsKey(target.$1)) {
              return target;
            }
            next = target.$1;
          }
          return null;
        });

    bool unsafeFallback(String balancerTag, (String, bool)? target) {
      final visited = {balancerTag};
      while (target != null && target.$2) {
        final next = target.$1;
        if (!visited.add(next) || !fallbackByBalancer.containsKey(next)) {
          return true;
        }
        final fallback = fallbackByBalancer[next]!;
        if (!loopbacks.containsKey(fallback)) return false;
        target = resolveLoopback(fallback);
      }
      return target == null || loopbacks.containsKey(target.$1);
    }

    final observation = _map(json['observatory']);
    final burst = _map(json['burstObservatory']);
    final pingConfig = _map(burst['pingConfig']);
    final burstDestination = _s(pingConfig['destination']);
    final burstInterval = _durationSeconds(pingConfig['interval']);
    final probeDestination = _s(
      observation['probeURL'] ?? observation['probeUrl'],
    );
    final probeInterval = _durationSeconds(observation['probeInterval']);
    final matchingBalancers = <String>{};
    final invalidBalancers = <String>{};
    final invalidLoopbackBalancers = <String>{};
    final sourceOrder = int.tryParse(sourceScope.substring(5));
    final unavailableTags = <String>{};

    for (final rawBalancer in balancers) {
      final balancer = _map(rawBalancer);
      if (balancer.isEmpty) {
        continue;
      }
      final sourceTag = _s(balancer['tag']);
      if (sourceTag.isEmpty || !matchingBalancers.add(sourceTag)) {
        unavailableTags.add(sourceTag);
        continue;
      }
      final selectors = _list(balancer['selector'])
          .map(_s)
          .where((selector) => selector.isNotEmpty)
          .toList(growable: false);
      final memberTags = convertedSourceTags
          .where(
            (tag) =>
                selectors.any((selector) => _tagMatchesSelector(tag, selector)),
          )
          .toList(growable: false);
      final declaredFallback = _s(balancer['fallbackTag']);
      final isLoopback = loopbacks.containsKey(declaredFallback);
      final loopbackTarget = isLoopback
          ? resolveLoopback(declaredFallback)
          : null;
      final invalidLoopback =
          isLoopback && unsafeFallback(sourceTag, loopbackTarget);
      final fallbackTag = loopbackTarget?.$1 ?? declaredFallback;
      if (memberTags.isEmpty && fallbackTag.isEmpty) {
        unavailableTags.add(sourceTag);
        continue;
      }
      final strategy = _map(balancer['strategy']);
      final rawStrategy = _s(strategy['type']).toLowerCase();
      final strategyType = rawStrategy.isEmpty ? 'random' : rawStrategy;
      // Xray decodes strategy settings only for leastLoad. The other three
      // strategies use an empty config, even if a provider sends extra fields.
      final settings = strategyType == 'leastload'
          ? _map(strategy['settings'])
          : const <String, dynamic>{};
      final normalizedSettings = _leastLoadOptions(settings);
      if (!const {
            'leastping',
            'leastload',
            'random',
            'roundrobin',
          }.contains(strategyType) ||
          normalizedSettings == null) {
        invalidBalancers.add(sourceTag);
      }
      if (invalidLoopback) invalidLoopbackBalancers.add(sourceTag);
      final useBurst =
          burst.isNotEmpty &&
          (strategyType == 'leastload' || observation.isEmpty);
      final observer = useBurst ? burst : observation;
      final subjects = _list(observer['subjectSelector']).whereType<String>();
      final observedMembers =
          subjects.isEmpty ||
              !const {'leastping', 'leastload'}.contains(strategyType)
          ? memberTags
          : memberTags
                .where(
                  (tag) => subjects.any((subject) => tag.startsWith(subject)),
                )
                .toList();
      final destination = useBurst ? burstDestination : probeDestination;
      final interval = useBurst
          ? pingConfig['interval']
          : observation['probeInterval'];
      final intervalSeconds = useBurst ? burstInterval : probeInterval;
      final probeUrl = Uri.tryParse(destination);
      if ((destination.isNotEmpty &&
              (probeUrl == null ||
                  !const {'http', 'https'}.contains(probeUrl.scheme) ||
                  probeUrl.host.isEmpty)) ||
          (interval != null && !_validGoDuration(interval)) ||
          (useBurst &&
              pingConfig['timeout'] != null &&
              !_validGoDuration(pingConfig['timeout']))) {
        invalidBalancers.add(sourceTag);
      }
      final rawName = _groupName(
        remarks: remarks,
        balancerTag: sourceTag,
        balancerCount: balancers.length,
      );
      final parsedName = _extractCountryFromName(rawName);
      groups.add({
        'tag': sourceTag,
        'name': parsedName.name,
        'type': strategyType,
        'source_scope': sourceScope,
        'config': {
          '_source_order': sourceOrder,
          '_group_only': true,
          xrayProfileBalancerKey: true,
          if (observedMembers.isEmpty && memberTags.isNotEmpty)
            xrayProfileFallbackOnlyKey: true,
          if (invalidLoopback || invalidBalancers.contains(sourceTag))
            xrayProfileUnsupportedKey: invalidLoopback
                ? 'unsupported Xray loopback fallback'
                : 'unsupported balancer strategy options',
          if (!invalidLoopback && loopbackTarget?.$2 == true)
            xrayProfileFallbackBalancerKey: true,
          xrayProfileBalancerOptionsKey: {
            ...?normalizedSettings,
            if (useBurst)
              if (pingConfig['sampling'] case final int sampling
                  when sampling >= 1 && sampling <= 64)
                'sampling': sampling,
            if (!useBurst &&
                strategyType == 'leastload' &&
                observation.isNotEmpty)
              'sampling': 1,
            if (useBurst && _validGoDuration(pingConfig['timeout']))
              'timeout': pingConfig['timeout'],
            if (_validGoDuration(interval)) 'interval': interval,
          },
        },
        if (parsedName.countryCode != null) 'country': parsedName.countryCode,
        'outbounds': observedMembers.isEmpty ? memberTags : observedMembers,
        // Keep the exact fallback reference separate: it is not a selector
        // prefix and must not compete with ordinary URLTest members.
        if (!invalidLoopback && fallbackTag.isNotEmpty)
          'fallback_tag': fallbackTag,
        if (destination.isNotEmpty) 'url': destination,
        ...intervalSeconds == null
            ? const <String, dynamic>{}
            : {'interval': intervalSeconds},
      });
    }
    final parsedRules = <Map<String, dynamic>>[];
    // Provider freedom rules cannot opt applications out of the active VPN.
    final providerRules = rules
        .map(_map)
        .where((rule) => !directSourceTags.contains(_s(rule['outboundTag'])))
        .toList(growable: false);
    final appInbounds = knownInbounds.entries
        .where(
          (inbound) =>
              const {'socks', 'http', 'mixed', 'tun'}.contains(inbound.value),
        )
        .map((inbound) => inbound.key)
        .toSet();
    String? unsupported;
    try {
      // Outbound-only subscriptions can refer to standard inbounds that the
      // consuming client creates. Infer only those conventional tags.
      if (declaredInbounds.isEmpty) {
        const implicitAppTags = {
          'socks',
          'http',
          'mixed',
          'tun',
          'socks-in',
          'http-in',
          'mixed-in',
          'tun-in',
        };
        appInbounds.addAll(
          providerRules
              .expand((rule) => _ruleStrings(rule['inboundTag']))
              .where(
                (tag) =>
                    implicitAppTags.contains(tag) &&
                    !virtualInbounds.contains(tag),
              ),
        );
      }
      final appRules = <Map<String, dynamic>>[];
      for (final rule in providerRules) {
        final inbounds = _ruleStrings(rule['inboundTag']);
        if (inbounds.isNotEmpty) {
          if (inbounds.every(virtualInbounds.contains)) continue;
          if (appInbounds.isEmpty ||
              !inbounds.every(
                (tag) =>
                    knownInbounds.containsKey(tag) ||
                    appInbounds.contains(tag) ||
                    virtualInbounds.contains(tag),
              )) {
            throw const FormatException('unsupported inbound routing scope');
          }
          if (!inbounds.any(appInbounds.contains)) continue;
          if (!appInbounds.every(inbounds.contains)) {
            throw const FormatException(
              'unsupported mixed inbound routing scope',
            );
          }
        }
        _normalizeScopedRule(rule);
        appRules.add(rule);
        if (_isUnconditionalRule(rule)) break;
      }
      for (final rule in _effectiveProviderRules(appRules, defaultProxy)) {
        var outboundTag = _s(rule['outboundTag']);
        var balancerTag = _s(rule['balancerTag']);
        if (outboundTag.isEmpty && balancerTag.isEmpty) {
          throw const FormatException('missing routing target');
        }
        if (loopbacks.containsKey(outboundTag)) {
          final target = resolveLoopback(outboundTag);
          if (target == null) {
            throw const FormatException('unsupported Xray loopback route');
          }
          outboundTag = target.$2 ? '' : target.$1;
          balancerTag = target.$2 ? target.$1 : '';
        }
        if (outboundTag.isEmpty) {
          if (invalidLoopbackBalancers.contains(balancerTag)) {
            throw const FormatException('unsupported Xray loopback fallback');
          }
          if (invalidBalancers.contains(balancerTag)) {
            throw const FormatException(
              'unsupported balancer strategy options',
            );
          }
        }
        // The matching Xray site list is not bundled. The optional ad rule
        // can be skipped without changing which proxy or network is used.
        if (serviceOutbounds.containsKey(outboundTag)) {
          final domainKey = rule['domains'] != null ? 'domains' : 'domain';
          final domains = _ruleStrings(rule[domainKey]);
          const adLists = {'geosite:category-ads-all', 'geosite:category-ads'};
          final missing = domains.where(adLists.contains).toSet();
          if (missing.isNotEmpty) {
            warnings.add(
              'Xray profile "$remarks": skipped ${missing.join(', ')} ad filter; site data unavailable',
            );
            final supported = domains
                .where((domain) => !missing.contains(domain))
                .toList();
            if (supported.isEmpty) continue;
            rule[domainKey] = supported;
          }
        }
        final condition = _providerRuleConditions(rule);
        if (rule['ip'] != null &&
            !const {
              '',
              'asis',
            }.contains(_s(routing['domainStrategy']).toLowerCase())) {
          throw const FormatException('unsupported domain resolution strategy');
        }
        parsedRules.add({
          ...condition,
          'outbound': outboundTag.isNotEmpty ? outboundTag : balancerTag,
          if (outboundTag.isEmpty) '_balancer': true,
          if (outboundTag.isEmpty && unavailableTags.contains(balancerTag))
            '_unavailable': true,
        });
        if (condition.isEmpty) break;
      }
    } on FormatException catch (error) {
      unsupported = error.message;
      warnings.add('Xray profile "$remarks": ${error.message}');
    }

    final first = ownOutbounds.firstOrNull;
    final defaultSourceTag = first == null
        ? ''
        : _sourceTag(Map<String, dynamic>.from(first), 0, sourceScope);
    final profileName = _extractCountryFromName(
      remarks?.trim().isNotEmpty == true ? remarks! : 'Xray profile',
    );
    var profileSourceTag = '_etonify-xray-profile';
    final occupied = {
      ...convertedSourceTags,
      ...matchingBalancers,
      ...serviceOutbounds.keys,
    };
    while (occupied.contains(profileSourceTag)) {
      profileSourceTag += '-';
    }
    groups.add({
      'tag': profileSourceTag,
      'name': profileName.name,
      'type': xrayProfileType,
      'source_scope': sourceScope,
      if (profileName.countryCode != null) 'country': profileName.countryCode,
      'outbounds': convertedSourceTags,
      'config': {
        '_source_order': sourceOrder,
        xrayProfileKey: true,
        xrayProfileDefaultKey: defaultSourceTag,
        xrayProfileRulesKey: parsedRules,
        xrayProfileUnsupportedKey: ?unsupported,
        if (serviceOutbounds.isNotEmpty) '_direct_outbounds': serviceOutbounds,
      },
    });
  }

  // Address selection changes how freedom dials, not where the rule routes.
  // Keep redirects, chained dialers, masks and custom policies out of this
  // classification. Etonify owns direct routing and blocks direct fallbacks.
  static bool _isPlainFreedom(Map<String, dynamic> outbound) {
    if (_s(outbound['sendThrough']).isNotEmpty) return false;
    final settings = outbound['settings'] ?? const <String, dynamic>{};
    final stream = outbound['streamSettings'] ?? const <String, dynamic>{};
    if (settings is! Map<String, dynamic> || stream is! Map<String, dynamic>) {
      return false;
    }
    if (stream.keys.any((key) => key != 'sockopt')) return false;
    final socket = stream['sockopt'] ?? const <String, dynamic>{};
    if (socket is! Map<String, dynamic>) return false;
    return settings.entries.every(
          (entry) =>
              (entry.key == 'domainStrategy' ||
                  entry.key == 'targetStrategy') &&
              _isAddressStrategy(entry.value),
        ) &&
        socket.entries.every(
          (entry) => switch (entry.key) {
            'domainStrategy' => _isAddressStrategy(entry.value),
            'happyEyeballs' => entry.value is Map<String, dynamic>,
            'dialerProxy' => entry.value == '',
            _ => false,
          },
        );
  }

  static bool _isAddressStrategy(Object? strategy) =>
      strategy is String &&
      const {
        '',
        'asis',
        'useip',
        'useipv4',
        'useipv6',
        'useipv4v6',
        'useipv6v4',
        'forceip',
        'forceipv4',
        'forceipv6',
        'forceipv4v6',
        'forceipv6v4',
      }.contains(strategy.toLowerCase());

  static (String, bool)? _loopbackFallbackTarget(
    List<dynamic> rules,
    Set<String> directSourceTags,
    String inbound,
    Set<String> virtualInbounds,
    String? defaultOutbound,
  ) {
    if (!virtualInbounds.contains(inbound)) return null;
    try {
      for (final raw in rules) {
        final rule = _map(raw);
        final scopes = _ruleStrings(rule['inboundTag']);
        if (scopes.isNotEmpty && !scopes.contains(inbound)) continue;
        // Global plain freedom rules belong to the app routing policy, just
        // as on the first pass. An explicit loopback reserve stays blocked.
        _normalizeScopedRule(rule);
        if (scopes.isEmpty &&
            directSourceTags.contains(_s(rule['outboundTag'])) &&
            !_isUnconditionalRule(rule)) {
          continue;
        }
        // A conditional decision cannot be flattened into a single fallback.
        if (_providerRuleConditions(rule).isNotEmpty) return null;
        final outbound = _s(rule['outboundTag']);
        final balancer = _s(rule['balancerTag']);
        if (outbound.isNotEmpty) return (outbound, false);
        if (balancer.isNotEmpty) return (balancer, true);
        return null;
      }
    } on FormatException {
      return null;
    }
    // When no route matches, Xray dispatches through the first outbound.
    return defaultOutbound == null ? null : (defaultOutbound, false);
  }

  // The caller has already checked the inbound. Xray accepts the whole
  // uint16 range, including zero, as an unrestricted port matcher.
  static void _normalizeScopedRule(Map<String, dynamic> rule) {
    rule.remove('inboundTag');
    for (final key in ['port', 'sourcePort']) {
      if (rule[key] == '0-65535') rule.remove(key);
    }
  }

  static Set<String> _ruleNetworks(Map<String, dynamic> rule) {
    final values = _ruleStrings(
      rule['network'],
    ).map((value) => value.toLowerCase()).toSet();
    if (!values.every(const {'tcp', 'udp'}.contains)) {
      throw const FormatException('unsupported routing network');
    }
    return values.isEmpty ? const {'tcp', 'udp'} : values;
  }

  static bool _networkOnly(Map<String, dynamic> rule) => rule.entries.every(
    (e) =>
        e.value == null ||
        const {
          'type',
          'ruleTag',
          'outboundTag',
          'balancerTag',
          'network',
        }.contains(e.key),
  );

  static bool _isUnconditionalRule(Map<String, dynamic> rule) =>
      _networkOnly(rule) && _ruleNetworks(rule).length == 2;

  static Iterable<Map<String, dynamic>> _effectiveProviderRules(
    List<Map<String, dynamic>> rules,
    String? defaultOutbound,
  ) {
    // Xray uses the first matching rule, or its first outbound. Walk back
    // from that default. A condition is immaterial only if every possible
    // miss reaches exactly the same target on each affected network.
    final next = <String, (String, bool)?>{
      for (final network in ['tcp', 'udp'])
        network: defaultOutbound == null ? null : (defaultOutbound, false),
    };
    final effective = <Map<String, dynamic>>[];
    for (final rule in rules.reversed) {
      final outbound = _s(rule['outboundTag']);
      final target = outbound.isNotEmpty
          ? (outbound, false)
          : (_s(rule['balancerTag']), true);
      final networks = _ruleNetworks(rule);
      final networkOnly = _networkOnly(rule);
      if (!networkOnly &&
          networks.every((network) => next[network] == target)) {
        continue;
      }
      for (final network in networks) {
        if (networkOnly || next[network] != target) {
          next[network] = networkOnly ? target : null;
        }
      }
      effective.add(rule);
    }
    return effective.reversed;
  }

  static Map<String, dynamic> _providerRuleConditions(
    Map<String, dynamic> rule,
  ) {
    const supported = {
      'type',
      'ruleTag',
      'outboundTag',
      'balancerTag',
      'network',
      'domain',
      'domains',
      'ip',
      'sourceIP',
      'source',
      'port',
      'sourcePort',
      'protocol',
      'inboundTag',
    };
    if (rule.entries.any(
      (entry) => !supported.contains(entry.key) && entry.value != null,
    )) {
      throw const FormatException('unsupported routing condition');
    }
    final match = <String, dynamic>{};
    final networks = _ruleNetworks(rule);
    if (networks.length == 1) match['network'] = networks.toList();
    final protocol = _ruleStrings(rule['protocol']);
    if (protocol.isNotEmpty) {
      if (!protocol.every(
        const {'http', 'tls', 'quic', 'bittorrent', 'dns'}.contains,
      )) {
        throw const FormatException('unsupported routed application protocol');
      }
      match['protocol'] = protocol;
    }
    for (final (source, name) in [
      ('port', 'port'),
      ('sourcePort', 'source_port'),
    ]) {
      if (rule[source] == null) continue;
      final values = _ruleStrings(rule[source]);
      final singles = <int>[];
      final ranges = <String>[];
      for (final value in values) {
        final ends = value.split('-').map(int.tryParse).toList();
        if (ends.length > 2 ||
            ends.any((port) => port == null || port < 1 || port > 65535) ||
            ends.first! > ends.last!) {
          throw const FormatException('unsupported routing port');
        }
        if (ends.length == 1) {
          singles.add(ends.single!);
        } else {
          ranges.add('${ends.first}:${ends.last}');
        }
      }
      if (singles.isNotEmpty && ranges.isNotEmpty) {
        ranges.addAll(singles.map((port) => '$port:$port'));
        singles.clear();
      }
      if (singles.isNotEmpty) match[name] = singles;
      if (ranges.isNotEmpty) match['${name}_range'] = ranges;
    }
    final domainMatch = <String, List<String>>{};
    for (final value in _ruleStrings(rule['domains'] ?? rule['domain'])) {
      final colon = value.indexOf(':');
      final family = colon < 0 ? '' : value.substring(0, colon);
      var pattern = colon < 0 ? value : value.substring(colon + 1);
      final key = switch (family) {
        '' || 'plain' || 'keyword' => 'domain_keyword',
        'full' => 'domain',
        'domain' => 'domain_suffix',
        'regexp' || 'dotless' => 'domain_regex',
        _ => throw const FormatException('unsupported domain route data'),
      };
      if (family == 'dotless') {
        if (pattern.contains('.')) {
          throw const FormatException('invalid dotless routing domain');
        }
        pattern = pattern.isEmpty ? r'^[^.]*$' : '^[^.]*$pattern[^.]*\$';
      } else if (pattern.isEmpty) {
        throw const FormatException('empty routing domain');
      }
      domainMatch
          .putIfAbsent(key, () => [])
          .add(key == 'domain_regex' ? pattern : pattern.toLowerCase());
    }
    for (final (source, target) in [
      (rule['ip'], 'ip_cidr'),
      (rule['sourceIP'] ?? rule['source'], 'source_ip_cidr'),
    ]) {
      final values = _ruleStrings(source);
      if (values.isEmpty) continue;
      match[target] = [for (final value in values) _normalizeRuleCidr(value)];
    }
    // A sing-box rule ORs domain and IP fields. Xray requires both families to
    // match when they are present on the same rule.
    if (domainMatch.isNotEmpty && match.containsKey('ip_cidr')) {
      return {
        'type': 'logical',
        'mode': 'and',
        'rules': [domainMatch, match],
      };
    }
    return {...match, ...domainMatch};
  }

  static List<String> _ruleStrings(Object? value) {
    final values = switch (value) {
      null => const <String>[],
      String text => text.split(','),
      int number => [number.toString()],
      List<dynamic> entries => entries,
      _ => throw const FormatException('invalid routing condition'),
    };
    if (values.any((value) => value is! String || value.trim().isEmpty)) {
      throw const FormatException('invalid routing condition value');
    }
    return values.cast<String>().map((value) => value.trim()).toList();
  }

  static String _normalizeRuleCidr(String value) {
    final parts = value.split('/');
    final address = InternetAddress.tryParse(parts.first);
    final bits = address?.type == InternetAddressType.IPv4 ? 32 : 128;
    final prefix = parts.length == 1 ? bits : int.tryParse(parts.last);
    if (address == null ||
        parts.length > 2 ||
        prefix == null ||
        prefix < 0 ||
        prefix > bits) {
      throw const FormatException('unsupported IP route data');
    }
    return '${address.address}/$prefix';
  }

  static Map<String, dynamic>? _leastLoadOptions(
    Map<String, dynamic> settings,
  ) {
    final expected = settings['expected'];
    final maxRtt = settings['maxRTT'];
    final tolerance = settings['tolerance'];
    final baselines = settings['baselines'];
    final rawCosts = settings['costs'];
    final rttSeconds = _goDurationSeconds(maxRtt);
    if ((expected != null && (expected is! int || expected > 0x7fffffff)) ||
        (maxRtt != null && rttSeconds == null) ||
        (tolerance != null && tolerance is! num) ||
        (rawCosts != null && rawCosts is! List<dynamic>)) {
      return null;
    }
    final costs = <Map<String, dynamic>>[];
    for (final rawCost in _list(rawCosts)) {
      final cost = _map(rawCost);
      final match = cost['match'];
      final regexp = cost['regexp'];
      final value = cost['value'];
      if (match is! String ||
          (regexp != null && regexp is! bool) ||
          (value != null &&
              (value is! num ||
                  !value.isFinite ||
                  value.abs() > 3.4028234663852886e38))) {
        return null;
      }
      // An empty match never selects a weight in Xray.
      if (match.isEmpty) continue;
      costs.add({
        'match': match,
        'regexp': regexp ?? false,
        'value': value ?? 0,
      });
    }
    final positiveBaselines = <String>[];
    if (baselines != null) {
      if (baselines is! List<dynamic>) return null;
      var last = 0.0;
      for (final value in baselines) {
        final current = _goDurationSeconds(value);
        if (current == null) return null;
        // Xray skips nonpositive baselines. Lower later values cannot select
        // any candidates beyond those already covered by an earlier baseline.
        if (current <= last) continue;
        positiveBaselines.add(value as String);
        last = current;
      }
    }
    return {
      if (expected is int) 'expected': expected.clamp(0, 0x7fffffff),
      if (maxRtt is String) 'max_rtt': rttSeconds! < 0 ? '0s' : maxRtt,
      if (tolerance is num) 'tolerance': tolerance.clamp(0.0, 1.0),
      if (baselines != null) 'baselines': positiveBaselines,
      if (costs.isNotEmpty) 'costs': costs,
    };
  }

  static final _goDurationSegment = RegExp(
    r'(\d+(?:\.\d*)?|\.\d+)(ns|us|µs|μs|ms|s|m|h)',
  );

  static bool _validGoDuration(Object? value) =>
      (_goDurationSeconds(value) ?? -1) >= 0;

  static double? _goDurationSeconds(Object? value) {
    if (value is! String || value.isEmpty) return null;
    final negative = value.startsWith('-');
    final duration = negative || value.startsWith('+')
        ? value.substring(1)
        : value;
    if (duration == '0') return 0;
    if (duration.isEmpty) return null;
    var position = 0;
    var seconds = 0.0;
    for (final segment in _goDurationSegment.allMatches(duration)) {
      if (segment.start != position) return null;
      position = segment.end;
      const units = {
        'ns': 1e-9,
        'us': 1e-6,
        'µs': 1e-6,
        'μs': 1e-6,
        'ms': 1e-3,
        's': 1.0,
        'm': 60.0,
        'h': 3600.0,
      };
      seconds += double.parse(segment[1]!) * units[segment[2]]!;
    }
    return position == duration.length && seconds < 9223372036.854776
        ? (negative ? -seconds : seconds)
        : null;
  }

  static String _sourceScope(int index) => 'xray-$index';

  static String _sourceTag(
    Map<String, dynamic> outbound,
    int proxyIndex,
    String sourceScope,
  ) {
    final sourceTag = _s(outbound['tag']).trim();
    if (sourceTag.isNotEmpty) {
      return sourceTag;
    }
    return '$sourceScope-outbound-$proxyIndex';
  }

  static String _groupName({
    required String? remarks,
    required String balancerTag,
    required int balancerCount,
  }) {
    final normalizedRemarks = remarks?.trim() ?? '';
    if (normalizedRemarks.isNotEmpty && balancerCount == 1) {
      return normalizedRemarks;
    }
    if (normalizedRemarks.isNotEmpty && balancerTag.isNotEmpty) {
      return '$normalizedRemarks · $balancerTag';
    }
    return balancerTag.isNotEmpty ? balancerTag : 'Auto group';
  }

  static ({String name, String? countryCode}) _extractCountryFromName(
    String rawName,
  ) {
    final trimmed = rawName.trim();
    if (trimmed.isEmpty) {
      return (name: trimmed, countryCode: null);
    }
    final match = RegExp(
      r'([\u{1F1E6}-\u{1F1FF}]{2})',
      unicode: true,
    ).firstMatch(trimmed);
    if (match == null) {
      return (name: trimmed, countryCode: null);
    }
    final flag = match.group(1)!;
    final remainder =
        '${trimmed.substring(0, match.start)} '
                '${trimmed.substring(match.end)}'
            .trim()
            .replaceAll(RegExp(r'\s{2,}'), ' ');
    return (
      name: remainder.isNotEmpty ? remainder : trimmed,
      countryCode: _countryCodeFromFlag(flag),
    );
  }

  static String? _countryCodeFromFlag(String flag) {
    final runes = flag.runes.toList(growable: false);
    if (runes.length != 2) {
      return null;
    }
    final first = runes[0] - 0x1F1E6;
    final second = runes[1] - 0x1F1E6;
    if (first < 0 || first > 25 || second < 0 || second > 25) {
      return null;
    }
    return String.fromCharCodes([65 + first, 65 + second]);
  }

  static bool _tagMatchesSelector(String tag, String selector) {
    if (tag == selector) {
      return true;
    }
    return tag.startsWith(selector);
  }

  static int? _durationSeconds(dynamic value) {
    return _goDurationSeconds(value)?.ceil();
  }

  // ─────────────────── Converter ───────────────────

  static Map<String, dynamic>? _convert(Map<String, dynamic> ob) {
    final protocol = _s(ob['protocol']).toLowerCase();
    final tag = _s(ob['tag']);
    final settings = _map(ob['settings']);
    final stream = _map(ob['streamSettings']);
    final network = _network(stream);
    final security = _s(stream['security']).toLowerCase();
    if (security != '' &&
        security != 'none' &&
        security != 'tls' &&
        security != 'reality') {
      throw FormatException(
        'Unsupported Xray security: ${_safeOption(security)}',
      );
    }
    if (security == 'reality' &&
        !const {'tcp', 'raw', 'xhttp', 'splithttp', 'grpc'}.contains(network)) {
      throw FormatException(
        'Unsupported Xray REALITY transport: ${_safeOption(network)}',
      );
    }
    if (protocol != 'vmess' &&
        protocol != 'vless' &&
        protocol != 'trojan' &&
        !(protocol == 'hysteria' && network == 'hysteria') &&
        network != 'tcp' &&
        network != 'raw') {
      throw FormatException(
        'Unsupported Xray transport: ${_safeOption(network)}',
      );
    }
    Map<String, dynamic>? obfs;
    String? bbrProfile;
    Map<String, dynamic>? fragment;
    final alpn = _stringList(_map(stream['tlsSettings'])['alpn']);
    final xhttp3 =
        const {'xhttp', 'splithttp'}.contains(network) &&
        security == 'tls' &&
        alpn.length == 1 &&
        alpn.single == 'h3';
    final tcpCarrier = xrayUsesTcp(network, xhttp3: xhttp3);
    for (final entry in stream.entries) {
      if (entry.key.toLowerCase() != 'finalmask' || entry.value == null) {
        continue;
      }
      final mask = entry.value;
      if (mask is! Map) {
        throw const FormatException('Xray finalmask is unsupported');
      }
      for (final option in mask.entries) {
        final key = option.key.toString().toLowerCase();
        if (key == 'udp' && !_isEmptyMaskList(option.value)) {
          final udp = option.value;
          if (tcpCarrier &&
              udp is List &&
              udp.every((entry) => entry is Map && entry['type'] is String)) {
            continue;
          }
          if (protocol == 'hysteria' && network == 'hysteria' && obfs == null) {
            obfs = _hysteriaSalamanderMask(option.value);
            if (obfs != null) continue;
          }
          throw const FormatException(
            'Xray finalmask is unsupported: UDP mask',
          );
        }
        if (key == 'quicparams' && option.value != null) {
          if (tcpCarrier && option.value is Map) continue;
          if (protocol == 'hysteria' &&
              network == 'hysteria' &&
              bbrProfile == null) {
            bbrProfile = _hysteriaBbrProfile(option.value);
            if (bbrProfile != null) continue;
          }
          throw const FormatException(
            'Xray finalmask is unsupported: QUIC parameters',
          );
        }
        if (key == 'tcp' && !_isEmptyMaskList(option.value)) {
          if (!tcpCarrier ||
              !const {'vless', 'vmess', 'trojan'}.contains(protocol) ||
              fragment != null) {
            throw const FormatException(
              'Xray finalmask is unsupported: TCP mask for this outbound',
            );
          }
          fragment = parseXrayTcpMask(option.value);
        }
      }
    }
    if ((protocol == 'shadowsocks' || protocol == 'socks') &&
        security != '' &&
        security != 'none') {
      throw const FormatException(
        'Xray stream security is unsupported for this protocol',
      );
    }

    final converted = switch (protocol) {
      'vmess' => _convertVmess(tag, settings, stream),
      'vless' => _convertVless(tag, settings, stream),
      'trojan' => _convertTrojan(tag, settings, stream),
      'hysteria' => _convertHysteria(
        tag,
        settings,
        stream,
        obfs: obfs,
        bbrProfile: bbrProfile,
      ),
      'shadowsocks' => _convertShadowsocks(tag, settings, stream),
      'socks' => _convertSocks(tag, settings, stream),
      'http' => _convertHttp(tag, settings, stream),
      _ => null,
    };
    if (converted != null && fragment != null) {
      converted[xrayFragmentKey] = fragment;
    }
    return converted;
  }

  static String? _hysteriaBbrProfile(Object? value) {
    final quic = _map(value);
    if (_s(quic['congestion']).toLowerCase() != 'bbr' ||
        (quic['debug'] != null && quic['debug'] != false) ||
        quic.keys.any(
          (key) => !const {'congestion', 'bbrProfile', 'debug'}.contains(key),
        )) {
      return null;
    }
    final profile = quic['bbrProfile'] ?? 'standard';
    return const {'standard', 'conservative', 'aggressive'}.contains(profile)
        ? profile as String
        : null;
  }

  static Map<String, dynamic>? _hysteriaSalamanderMask(Object? value) {
    if (value is! List || value.length != 1) return null;
    final mask = _map(value.single);
    final settings = _map(mask['settings']);
    final password = settings['password'];
    // A packet-sized Salamander mask changes the wire format.
    if (mask['type'] != 'salamander' ||
        password is! String ||
        password.trim().isEmpty ||
        settings.keys.any((key) => key != 'password')) {
      return null;
    }
    return {'type': 'salamander', 'password': password};
  }

  // ━━━━━━━━━━━━━━━━━━ VMess ━━━━━━━━━━━━━━━━━━

  static Map<String, dynamic>? _convertVmess(
    String tag,
    Map<String, dynamic> settings,
    Map<String, dynamic> stream,
  ) {
    final vnext = _list(settings['vnext']);
    if (vnext.isEmpty) return null;
    final node = _map(vnext.first);
    final users = _list(node['users']);
    if (users.isEmpty) return null;
    final user = _map(users.first);

    final r = <String, dynamic>{
      'type': 'vmess',
      'tag': '',
      'server': _s(node['address']),
      'server_port': _i(node['port']),
      'uuid': _s(user['id']),
      'security': _s(user['security'], 'auto'),
      'alter_id': _i(user['alterId']),
    };

    _addTls(r, stream);
    _addTransport(r, stream);

    r['_name'] = tag.isNotEmpty ? tag : '${r['server']}:${r['server_port']}';
    return r;
  }

  // ━━━━━━━━━━━━━━━━━━ VLESS ━━━━━━━━━━━━━━━━━━

  static Map<String, dynamic>? _convertVless(
    String tag,
    Map<String, dynamic> settings,
    Map<String, dynamic> stream,
  ) {
    // Current Xray uses flat address/port/id settings. Keep the legacy
    // vnext/users representation without mixing fields from both formats.
    final Map<String, dynamic> node;
    final Map<String, dynamic> user;
    if (settings.containsKey('address')) {
      node = settings;
      user = settings;
    } else {
      final vnext = _list(settings['vnext']);
      if (vnext.isEmpty) return null;
      node = _map(vnext.first);
      final users = _list(node['users']);
      if (users.isEmpty) return null;
      user = _map(users.first);
    }

    final r = <String, dynamic>{
      'type': 'vless',
      'tag': '',
      'server': _s(node['address']),
      'server_port': _i(node['port']),
      'uuid': _s(user['id']),
    };

    final flow = ParsedOutboundSchema.normalizeXrayVlessFlow(_s(user['flow']));
    if (flow.isNotEmpty) r['flow'] = flow;
    final encryption = _s(user['encryption']);
    if (encryption.isNotEmpty) r['encryption'] = encryption;

    _addTls(r, stream);
    _addTransport(r, stream);

    r['_name'] = tag.isNotEmpty ? tag : '${r['server']}:${r['server_port']}';
    return r;
  }

  // ━━━━━━━━━━━━━━━━━━ Trojan ━━━━━━━━━━━━━━━━━━

  static Map<String, dynamic>? _convertTrojan(
    String tag,
    Map<String, dynamic> settings,
    Map<String, dynamic> stream,
  ) {
    final servers = _list(settings['servers']);
    if (servers.isEmpty) return null;
    final node = _map(servers.first);

    final r = <String, dynamic>{
      'type': 'trojan',
      'tag': '',
      'server': _s(node['address']),
      'server_port': _i(node['port']),
      'password': _s(node['password']),
    };

    _addTls(r, stream);
    _addTransport(r, stream);

    r['_name'] = tag.isNotEmpty ? tag : '${r['server']}:${r['server_port']}';
    return r;
  }

  // ━━━━━━━━━━━━━━━━━━ Shadowsocks ━━━━━━━━━━━━━━━━━━

  static Map<String, dynamic>? _convertShadowsocks(
    String tag,
    Map<String, dynamic> settings,
    Map<String, dynamic> stream,
  ) {
    final servers = _list(settings['servers']);
    if (servers.isEmpty) return null;
    final node = _map(servers.first);

    final r = <String, dynamic>{
      'type': 'shadowsocks',
      'tag': '',
      'server': _s(node['address']),
      'server_port': _i(node['port']),
      'method': _s(node['method']),
      'password': _s(node['password']),
    };

    r['_name'] = tag.isNotEmpty ? tag : '${r['server']}:${r['server_port']}';
    return r;
  }

  // ━━━━━━━━━━━━━━━━━━ SOCKS ━━━━━━━━━━━━━━━━━━

  static Map<String, dynamic>? _convertSocks(
    String tag,
    Map<String, dynamic> settings,
    Map<String, dynamic> stream,
  ) {
    final servers = _list(settings['servers']);
    if (servers.isEmpty) return null;
    final node = _map(servers.first);
    final users = _list(node['users']);
    final user = users.isNotEmpty ? _map(users.first) : <String, dynamic>{};

    final r = <String, dynamic>{
      'type': 'socks',
      'tag': '',
      'server': _s(node['address']),
      'server_port': _i(node['port']),
    };

    final username = _s(user['user']);
    final password = _s(user['pass']);
    if (username.isNotEmpty) r['username'] = username;
    if (password.isNotEmpty) r['password'] = password;

    r['_name'] = tag.isNotEmpty ? tag : '${r['server']}:${r['server_port']}';
    return r;
  }

  // ━━━━━━━━━━━━━━━━━━ HTTP ━━━━━━━━━━━━━━━━━━

  static Map<String, dynamic>? _convertHttp(
    String tag,
    Map<String, dynamic> settings,
    Map<String, dynamic> stream,
  ) {
    final servers = _list(settings['servers']);
    if (servers.isEmpty) return null;
    final node = _map(servers.first);
    final users = _list(node['users']);
    final user = users.isNotEmpty ? _map(users.first) : <String, dynamic>{};

    final r = <String, dynamic>{
      'type': 'http',
      'tag': '',
      'server': _s(node['address']),
      'server_port': _i(node['port']),
    };

    final username = _s(user['user']);
    final password = _s(user['pass']);
    if (username.isNotEmpty) r['username'] = username;
    if (password.isNotEmpty) r['password'] = password;

    _addTls(r, stream);

    r['_name'] = tag.isNotEmpty ? tag : '${r['server']}:${r['server_port']}';
    return r;
  }

  // ━━━━━━━━━━━━━━━━━━ Hysteria2 ━━━━━━━━━━━━━━━━━━

  static Map<String, dynamic>? _convertHysteria(
    String tag,
    Map<String, dynamic> settings,
    Map<String, dynamic> stream, {
    Map<String, dynamic>? obfs,
    String? bbrProfile,
  }) {
    final hysteria = _map(stream['hysteriaSettings']);
    final version = _i(settings['version'], _i(hysteria['version'], 2));
    if (version != 2) {
      return null;
    }

    final tls = _buildTls(stream) ?? <String, dynamic>{'enabled': true};

    final r = <String, dynamic>{
      'type': 'hysteria2',
      'tag': '',
      'server': _s(settings['address']),
      'server_port': _i(settings['port']),
      'tls': tls,
      'obfs': ?obfs,
      'bbr_profile': ?bbrProfile,
    };

    final password = _s(hysteria['auth'], _s(settings['auth']));
    if (password.isNotEmpty) {
      r['password'] = password;
    }

    r['_name'] = tag.isNotEmpty ? tag : '${r['server']}:${r['server_port']}';
    return r;
  }

  // ━━━━━━━━━━━━━━━━━━ TLS ━━━━━━━━━━━━━━━━━━

  static void _addTls(Map<String, dynamic> r, Map<String, dynamic> stream) {
    final tls = _buildTls(stream);
    if (tls == null) return;
    r['tls'] = tls;
  }

  static Map<String, dynamic>? _buildTls(Map<String, dynamic> stream) {
    final security = _s(stream['security']).toLowerCase();
    if (security != 'tls' && security != 'reality') return null;

    final tls = <String, dynamic>{'enabled': true};

    if (security == 'reality') {
      final rs = _map(stream['realitySettings']);
      final sni = _s(rs['serverName']);
      if (sni.isNotEmpty) tls['server_name'] = sni;
      if (_s(rs['mldsa65Verify']).isNotEmpty) {
        throw const FormatException(
          'Xray REALITY mldsa65Verify is unsupported',
        );
      }
      final fp = _s(rs['fingerprint']).toLowerCase();
      tls['utls'] = {
        'enabled': true,
        'fingerprint': fp.isEmpty ? 'chrome' : fp,
      };
      final reality = <String, dynamic>{'enabled': true};
      final password = _s(rs['password']);
      final pbk = password.isNotEmpty ? password : _s(rs['publicKey']);
      if (pbk.isNotEmpty) reality['public_key'] = pbk;
      final sid = _s(rs['shortId']);
      if (sid.isNotEmpty) reality['short_id'] = sid;
      final spiderX = _s(rs['spiderX']);
      if (spiderX.isNotEmpty) reality['spider_x'] = spiderX;
      tls['reality'] = reality;
    } else {
      final ts = _map(stream['tlsSettings']);
      if (_s(ts['verifyPeerCertByName']).isNotEmpty ||
          ts['disableSystemRoot'] == true ||
          _list(ts['certificates']).isNotEmpty ||
          _s(ts['echConfigList']).isNotEmpty) {
        throw const FormatException(
          'Unsupported Xray TLS certificate policy or ECH',
        );
      }
      final sni = _s(ts['serverName']);
      if (sni.isNotEmpty) tls['server_name'] = sni;
      final allowInsecure = ts['allowInsecure'] ?? ts['allow_insecure'];
      if (allowInsecure == true ||
          allowInsecure == 'true' ||
          allowInsecure == 1 ||
          allowInsecure == '1') {
        tls['insecure'] = true;
      }
      final alpn = ts['alpn'];
      if (alpn is String || alpn is List) tls['alpn'] = _stringList(alpn);
      for (final (key, target) in const [
        ('minVersion', 'min_version'),
        ('maxVersion', 'max_version'),
      ]) {
        final version = _s(ts[key]);
        if (version.isNotEmpty) tls[target] = version;
      }
      final fp = _s(ts['fingerprint']).toLowerCase();
      final raw = const {'tcp', 'raw'}.contains(_network(stream));
      if ((fp.isNotEmpty || raw) && fp != 'unsafe' && fp != 'hellogolang') {
        tls['utls'] = {
          'enabled': true,
          'fingerprint': fp.isEmpty ? 'chrome' : fp,
        };
      }
      final rawPins =
          ts['pinnedPeerCertSha256'] ??
          ts['pinnedPeerCertificateSha256'] ??
          ts['pinSHA256'] ??
          ts['certificate_sha256'];
      final pins = normalizeCertPins(rawPins);
      if (pins.isNotEmpty) {
        tls['certificate_sha256'] = pins;
      }
    }

    return tls;
  }

  // ━━━━━━━━━━━━━━━━━━ Transport ━━━━━━━━━━━━━━━━━━

  static String _network(Map<String, dynamic> stream) =>
      _s(stream['method'] ?? stream['network'], 'tcp').toLowerCase();

  static String _safeOption(String value) =>
      _safeOptionPattern.hasMatch(value) ? value : '(invalid value)';

  static void _addTransport(
    Map<String, dynamic> r,
    Map<String, dynamic> stream,
  ) {
    final network = _network(stream);

    switch (network) {
      case 'ws':
      case 'websocket':
        final ws = _map(stream['wsSettings']);
        final t = <String, dynamic>{'type': 'ws'};
        final path = _s(ws['path']);
        if (path.isNotEmpty) t['path'] = path;
        final headers = ws['headers'];
        final requestHeaders = _map(headers);
        final host = _s(ws['host']);
        if (host.isNotEmpty) {
          requestHeaders.removeWhere((key, _) => key.toLowerCase() == 'host');
          requestHeaders['Host'] = host;
        }
        if (requestHeaders.isNotEmpty) t['headers'] = requestHeaders;
        r['transport'] = t;

      case 'grpc':
        final gs = _map(stream['grpcSettings']);
        final t = <String, dynamic>{'type': 'grpc'};
        final sn = _s(
          gs['serviceName'] ?? gs['service_name'] ?? gs['service-name'],
        );
        if (sn.isNotEmpty) t['service_name'] = sn;
        r['transport'] = t;

      case 'h2':
      case 'http':
        final hs = _map(stream['httpSettings']);
        final t = <String, dynamic>{'type': 'http'};
        final host = hs['host'];
        if (host is List) t['host'] = host.map((e) => e.toString()).toList();
        final path = _s(hs['path']);
        if (path.isNotEmpty) t['path'] = path;
        r['transport'] = t;

      case 'httpupgrade':
        final hu = _map(stream['httpupgradeSettings']);
        final t = <String, dynamic>{'type': 'httpupgrade'};
        final host = _s(hu['host']);
        if (host.isNotEmpty) t['host'] = host;
        final path = _s(hu['path']);
        if (path.isNotEmpty) t['path'] = path;
        final headers = _map(hu['headers']);
        if (headers.isNotEmpty) t['headers'] = headers;
        r['transport'] = t;

      case 'splithttp':
      case 'xhttp':
        r['transport'] = parseXrayXhttpTransport(
          _map(stream['xhttpSettings'] ?? stream['splithttpSettings']),
        );

      case 'kcp':
      case 'mkcp':
        final ks = _map(stream['kcpSettings']);
        final t = <String, dynamic>{'type': 'mkcp'};
        final seed = _s(ks['seed']);
        if (seed.isNotEmpty) t['seed'] = seed;
        final header = _map(ks['header']);
        final ht = _s(header['type']);
        if (ht.isNotEmpty && ht != 'none') t['header_type'] = ht;
        r['transport'] = t;

      case 'quic':
        r['transport'] = <String, dynamic>{'type': 'quic'};

      case 'tcp':
      case 'raw':
        final tcp = _map(stream['rawSettings'] ?? stream['tcpSettings']);
        final header = _map(tcp['header']);
        final headerType = _s(header['type']);
        if (headerType.isEmpty || headerType == 'none') break;
        if (headerType != 'http') {
          throw FormatException(
            'Unsupported Xray RAW header: ${_safeOption(headerType)}',
          );
        }

        final t = <String, dynamic>{'type': 'http', 'raw_tcp': true};
        final request = _map(header['request']);
        final version = _s(request['version']);
        if (version.isNotEmpty && version != '1.1') {
          throw const FormatException('Xray RAW HTTP only supports HTTP/1.1');
        }
        final method = _s(request['method']);
        if (method.isNotEmpty) t['method'] = method;
        final paths = _stringList(request['path']);
        if (paths.isNotEmpty) t['path'] = paths.first;

        final headers = <String, dynamic>{};
        final requestHeaders = _map(request['headers']);
        if (requestHeaders.isEmpty) {
          t['host'] = const ['www.baidu.com', 'www.bing.com'];
          headers['Connection'] = const ['keep-alive'];
        }
        for (final entry in requestHeaders.entries) {
          final values = _stringList(entry.value);
          if (values.isEmpty) continue;
          if (entry.key.toLowerCase() == 'host') {
            t['host'] = values;
          } else {
            headers[entry.key] = values;
          }
        }
        if (headers.isNotEmpty) t['headers'] = headers;
        r['transport'] = t;
      default:
        throw FormatException(
          'Unsupported Xray transport: ${_safeOption(network)}',
        );
    }
  }

  // ━━━━━━━━━━━━━━━━━━ Utility ━━━━━━━━━━━━━━━━━━

  static String _s(dynamic v, [String fallback = '']) {
    if (v == null) return fallback;
    return v.toString();
  }

  static List<String> _stringList(dynamic value) => switch (value) {
    String text => text.split(','),
    List<dynamic> items => items.whereType<String>().toList(growable: false),
    _ => const [],
  };

  static bool _isEmptyMaskList(Object? value) =>
      value == null || (value is List && value.isEmpty);

  static int _i(dynamic v, [int fallback = 0]) {
    if (v is int) return v;
    if (v is double) return v.toInt();
    if (v is String) return int.tryParse(v) ?? fallback;
    return fallback;
  }

  static Map<String, dynamic> _map(dynamic v) {
    if (v is Map<dynamic, dynamic>) return Map<String, dynamic>.from(v);
    return {};
  }

  static List<dynamic> _list(dynamic v) {
    if (v is List<dynamic>) return v;
    return [];
  }
}
