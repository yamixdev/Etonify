import 'dart:convert';

/// Extracts outbounds from a sing-box JSON configuration.
///
/// If the subscription server returns a full sing-box config, this parser
/// extracts proxies and preserves selector/URLTest relationships separately.
class SingboxConfigParser {
  SingboxConfigParser._();

  static const _metaTypes = {'direct', 'block', 'dns', 'selector', 'urltest'};

  /// Returns `true` if [content] looks like a sing-box configuration.
  static bool canParse(String content) {
    try {
      final json = jsonDecode(content);
      if (json is Map) {
        return isConfigMap(Map<String, dynamic>.from(json));
      }
      if (json is List) {
        return json.any((entry) {
          if (entry is! Map) return false;
          return isConfigMap(Map<String, dynamic>.from(entry));
        });
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  /// Parses sing-box JSON config and returns proxy outbound maps.
  /// Each returned map has `_name` set from the outbound `tag`.
  /// Invalid outbounds (missing required fields) are skipped.
  static List<Map<String, dynamic>> parse(String content) {
    return parseWithGroups(content).outbounds;
  }

  static ({
    List<Map<String, dynamic>> outbounds,
    List<Map<String, dynamic>> groups,
  })
  parseWithGroups(String content) => parseDocument(jsonDecode(content));

  static ({
    List<Map<String, dynamic>> outbounds,
    List<Map<String, dynamic>> groups,
  })
  parseDocument(Object? json, {int scopeIndex = 0, int orderOffset = 0}) {
    final results = <Map<String, dynamic>>[];
    final groups = <Map<String, dynamic>>[];

    if (json is Map<String, dynamic>) {
      _appendParsedConfig(
        json,
        results,
        groups,
        scopeIndex,
        orderOffset: orderOffset,
      );
    } else if (json is List) {
      var offset = orderOffset;
      for (var i = 0; i < json.length; i++) {
        final entry = json[i];
        if (entry is! Map<String, dynamic> || !isConfigMap(entry)) continue;
        _appendParsedConfig(
          entry,
          results,
          groups,
          scopeIndex + i,
          orderOffset: offset,
        );
        if (entry['outbounds'] is List) {
          offset += (entry['outbounds'] as List).length;
        }
      }
    }

    return (outbounds: results, groups: groups);
  }

  static bool isConfigMap(Map<String, dynamic> json) {
    final outbounds = json['outbounds'];
    return outbounds is List &&
        outbounds.whereType<Map<String, dynamic>>().any(
          (entry) => entry['type'] is String && entry['protocol'] is! String,
        );
  }

  static void _appendParsedConfig(
    Map<String, dynamic> json,
    List<Map<String, dynamic>> results,
    List<Map<String, dynamic>> groups,
    int scopeIndex, {
    int orderOffset = 0,
  }) {
    final outbounds = json['outbounds'];
    if (outbounds is! List) {
      return;
    }

    final scope = 'singbox-$scopeIndex';
    final detourTags = outbounds
        .whereType<Map<dynamic, dynamic>>()
        .map((entry) => entry['detour'])
        .whereType<String>()
        .toSet();
    final directOutbounds = <String, Map<String, dynamic>>{
      for (final entry in outbounds.whereType<Map<dynamic, dynamic>>())
        if (entry['type'] == 'direct' && entry['tag'] is String)
          entry['tag'] as String: Map<String, dynamic>.from(entry),
    };
    final rootTag = json['route'] is Map
        ? (json['route'] as Map)['final']
        : null;
    for (var i = 0; i < outbounds.length; i++) {
      final entry = outbounds[i];
      if (entry is! Map<String, dynamic> ||
          entry['type'] is! String ||
          entry['protocol'] is String) {
        continue;
      }
      final ob = Map<String, dynamic>.from(entry);

      final type = ob['type'] as String;
      final tag = ob['tag']?.toString() ?? '';
      if (type == 'selector' || type == 'urltest') {
        final references = ob['outbounds'];
        if (tag.isEmpty || references is! List) continue;
        final children = references.whereType<String>().toList();
        if (children.isEmpty) continue;
        final options = <String, dynamic>{
          'type': type,
          '_source_order': orderOffset + i,
          if (detourTags.contains(tag)) '_group_only': true,
          if (directOutbounds.isNotEmpty) '_direct_outbounds': directOutbounds,
          if (type == 'selector' && tag == rootTag) '_provider_root': true,
          for (final key
              in type == 'selector'
                  ? ['default', 'interrupt_exist_connections']
                  : [
                      'url',
                      'interval',
                      'tolerance',
                      'idle_timeout',
                      'interrupt_exist_connections',
                    ])
            if (ob.containsKey(key)) key: ob[key],
        };
        groups.add({
          'tag': tag,
          'name': tag,
          'type': type,
          'source_scope': scope,
          'outbounds': children,
          'config': options,
        });
        continue;
      }
      if (_metaTypes.contains(type)) continue;
      if (type.isEmpty) continue;
      _normalizePort(ob);
      if (!_validate(ob, type)) continue;

      ob['_name'] = tag.isNotEmpty ? tag : '$type-${results.length}';
      ob['_source_tag'] = tag;
      ob['_source_scope'] = scope;
      ob['_source_order'] = orderOffset + i;
      if (detourTags.contains(tag)) ob['_group_only'] = true;
      results.add(ob);
    }
  }

  /// Validates that an outbound has the minimum required fields for its type.
  static bool _validate(Map<String, dynamic> ob, String type) {
    switch (type) {
      case 'vless':
        return _hasString(ob, 'server') &&
            _hasPort(ob) &&
            _hasString(ob, 'uuid');
      case 'vmess':
        return _hasString(ob, 'server') &&
            _hasPort(ob) &&
            _hasString(ob, 'uuid');
      case 'trojan':
        return _hasString(ob, 'server') &&
            _hasPort(ob) &&
            _hasString(ob, 'password');
      case 'shadowsocks':
        return _hasString(ob, 'server') &&
            _hasPort(ob) &&
            _hasString(ob, 'method') &&
            _hasString(ob, 'password');
      case 'shadowsocksr':
        return _hasString(ob, 'server') &&
            _hasPort(ob) &&
            _hasString(ob, 'method') &&
            _hasString(ob, 'password');
      case 'hysteria2':
        return _hasString(ob, 'server') && _hasPort(ob);
      case 'hysteria':
        return _hasString(ob, 'server') && _hasPort(ob);
      case 'tuic':
        return _hasString(ob, 'server') &&
            _hasPort(ob) &&
            _hasString(ob, 'uuid');
      case 'wireguard':
        return _hasString(ob, 'private_key');
      case 'anytls':
        return _hasString(ob, 'server') &&
            _hasPort(ob) &&
            _hasString(ob, 'password');
      case 'naive':
        return _hasString(ob, 'server') && _hasPort(ob);
      case 'socks':
      case 'http':
        return _hasString(ob, 'server') && _hasPort(ob);
      default:
        // Unknown types pass through — be lenient
        return true;
    }
  }

  static bool _hasString(Map<String, dynamic> ob, String key) {
    final v = ob[key];
    return v is String && v.isNotEmpty;
  }

  static void _normalizePort(Map<String, dynamic> ob) {
    final v = ob['server_port'];
    if (v is int) return;
    if (v is String) {
      final parsed = int.tryParse(v.trim());
      if (parsed != null && parsed > 0 && parsed <= 65535) {
        ob['server_port'] = parsed;
      }
    }
  }

  static bool _hasPort(Map<String, dynamic> ob) {
    final v = ob['server_port'];
    return v is int && v > 0 && v <= 65535;
  }
}
