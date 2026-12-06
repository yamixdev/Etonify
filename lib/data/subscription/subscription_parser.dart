import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'package:meow_client/core/base64.dart';
import 'package:meow_client/data/subscription/outbound_schema.dart';
import 'package:meow_client/data/subscription/outbound_support.dart';
import 'package:meow_client/data/subscription/parsers/clash_parser.dart';
import 'package:meow_client/data/subscription/parsers/link_parser.dart';
import 'package:meow_client/data/subscription/parsers/singbox_config_parser.dart';
import 'package:meow_client/data/subscription/parsers/html_subscription_parser.dart';
import 'package:meow_client/data/subscription/parsers/sip008_parser.dart';
import 'package:meow_client/data/subscription/parsers/subscription_json.dart';
import 'package:meow_client/data/subscription/parsers/wireguard_config_parser.dart';
import 'package:meow_client/data/subscription/parsers/xray_config_parser.dart';

/// The format that was detected during parsing.
enum SubscriptionFormat {
  singboxConfig,
  xrayConfig,
  sip008,
  clashYaml,
  base64Links,
  rawLinks,
  wireguardConfig,
  htmlPage,
  unknown,
}

/// Result of parsing subscription content.
class ParseResult {
  const ParseResult({
    required this.format,
    required this.outbounds,
    this.groups = const [],
    this.bodyMeta = const {},
    this.unsupportedWireGuardCount = 0,
    this.warnings = const [],
  });

  final SubscriptionFormat format;

  /// List of sing-box outbound JSON maps.
  /// Each map may contain a `_name` key with the display name.
  final List<Map<String, dynamic>> outbounds;

  /// Proxy groups extracted from container formats such as Xray balancers.
  final List<ParsedOutboundGroup> groups;

  /// Metadata extracted from subscription body comment lines
  /// (e.g. `#profile-title`, `#subscription-userinfo`, etc.)
  final Map<String, String> bodyMeta;

  /// WireGuard entries detected and intentionally excluded from the result.
  final int unsupportedWireGuardCount;
  final List<String> warnings;

  bool get hasUnsupportedWireGuard => unsupportedWireGuardCount > 0;

  Map<String, dynamic> toMap() => {
    'format': format.name,
    'outbounds': outbounds,
    if (groups.isNotEmpty) 'groups': groups.map((g) => g.toMap()).toList(),
    'bodyMeta': bodyMeta,
    if (warnings.isNotEmpty) 'warnings': warnings,
    if (unsupportedWireGuardCount > 0)
      'unsupportedWireGuardCount': unsupportedWireGuardCount,
  };

  factory ParseResult.fromMap(Map<String, dynamic> map) {
    final formatName = map['format']?.toString() ?? '';
    return ParseResult(
      format: SubscriptionFormat.values.firstWhere(
        (value) => value.name == formatName,
        orElse: () => SubscriptionFormat.unknown,
      ),
      outbounds: (map['outbounds'] as List<dynamic>? ?? const [])
          .map(
            (entry) =>
                Map<String, dynamic>.from(entry as Map<dynamic, dynamic>),
          )
          .toList(growable: false),
      groups: (map['groups'] as List<dynamic>? ?? const [])
          .map(
            (entry) => ParsedOutboundGroup.fromMap(
              Map<String, dynamic>.from(entry as Map<dynamic, dynamic>),
            ),
          )
          .where((group) => group.sourceOutboundTags.isNotEmpty)
          .toList(growable: false),
      bodyMeta: (map['bodyMeta'] as Map? ?? const <String, dynamic>{}).map(
        (key, value) => MapEntry(key.toString(), value.toString()),
      ),
      unsupportedWireGuardCount:
          (map['unsupportedWireGuardCount'] as num?)?.toInt() ?? 0,
      warnings:
          (map['warnings'] as List?)?.whereType<String>().toList() ?? const [],
    );
  }
}

class ParsedOutboundGroup {
  const ParsedOutboundGroup({
    required this.sourceTag,
    required this.name,
    required this.sourceOutboundTags,
    this.sourceFallbackTag,
    this.type = 'urltest',
    this.sourceScope = '',
    this.countryCode,
    this.url,
    this.method,
    this.intervalSeconds,
    this.timeoutSeconds,
    this.concurrency,
    this.unavailableCheckIntervalSeconds,
    this.config = const {},
  });

  final String sourceTag;
  final String name;
  final String type;
  final String sourceScope;
  final String? countryCode;
  final List<String> sourceOutboundTags;
  final String? sourceFallbackTag;
  final String? url;
  final String? method;
  final int? intervalSeconds;
  final int? timeoutSeconds;
  final int? concurrency;
  final int? unavailableCheckIntervalSeconds;
  final Map<String, dynamic> config;

  Map<String, dynamic> toMap() => {
    'tag': sourceTag,
    'name': name,
    'type': type,
    if (sourceScope.isNotEmpty) 'source_scope': sourceScope,
    if (countryCode != null) 'country': countryCode,
    'outbounds': sourceOutboundTags,
    if (sourceFallbackTag != null) 'fallback_tag': sourceFallbackTag,
    if (url != null) 'url': url,
    if (method != null) 'method': method,
    if (intervalSeconds != null) 'interval': intervalSeconds,
    if (timeoutSeconds != null) 'timeout': timeoutSeconds,
    if (concurrency != null) 'concurrency': concurrency,
    if (unavailableCheckIntervalSeconds != null)
      'unavailable_check_interval': unavailableCheckIntervalSeconds,
    if (config.isNotEmpty) 'config': config,
  };

  factory ParsedOutboundGroup.fromMap(Map<String, dynamic> map) {
    return ParsedOutboundGroup(
      sourceTag: map['tag']?.toString() ?? '',
      name: map['name']?.toString() ?? '',
      type: map['type']?.toString() ?? 'urltest',
      sourceScope:
          map['source_scope']?.toString() ??
          map['_source_scope']?.toString() ??
          '',
      countryCode:
          map['country']?.toString() ?? map['country_code']?.toString(),
      sourceOutboundTags: (map['outbounds'] as List? ?? const [])
          .map((entry) => entry.toString().trim())
          .where((entry) => entry.isNotEmpty)
          .toList(growable: false),
      sourceFallbackTag: map['fallback_tag']?.toString().trim(),
      url: map['url']?.toString(),
      method: map['method']?.toString(),
      intervalSeconds: (map['interval'] as num?)?.toInt(),
      timeoutSeconds: (map['timeout'] as num?)?.toInt(),
      concurrency: (map['concurrency'] as num?)?.toInt(),
      unavailableCheckIntervalSeconds:
          (map['unavailable_check_interval'] as num?)?.toInt(),
      config: map['config'] is Map
          ? Map<String, dynamic>.from(map['config'] as Map)
          : const {},
    );
  }
}

/// Detects the format of subscription content and parses it into
/// a list of sing-box outbound configurations.
class SubscriptionParser {
  static final _xrayCompatibilityLink = RegExp(
    r'(?:vless|trojan)://[^\s#]*[?&](?:(?:fm|finalmask|fragment)=|type=(?:xhttp|splithttp)(?:[&#]|\s|$))',
    caseSensitive: false,
  );
  static final _xrayJsonMigrationPattern = RegExp(
    r'"finalmask"\s*:|"protocol"\s*:\s*"loopback"',
    caseSensitive: false,
  );

  static bool couldContainXrayCompatibilityChanges(String raw) {
    final trimmed = raw.trim();
    final content = _looksLikeJson(trimmed) || trimmed.contains('://')
        ? trimmed
        : _tryBase64Decode(trimmed) ?? trimmed;
    return _looksLikeJson(content)
        ? _xrayJsonMigrationPattern.hasMatch(content)
        : _xrayCompatibilityLink.hasMatch(content);
  }

  SubscriptionParser._();

  static final RegExp _base64WhitespacePattern = RegExp(r'\s');
  static final RegExp _base64AlphabetPattern = RegExp(r'^[A-Za-z0-9+/=_-]+$');
  static final RegExp _proxyChainSeparatorPattern = RegExp(r'\s+->\s+');
  static const List<String> _proxyLinkSchemes = <String>[
    'vless://',
    'vmess://',
    'trojan://',
    'ss://',
    'ssr://',
    'socks://',
    'socks4://',
    'socks4a://',
    'socks5://',
    'socks5h://',
    'naive+https://',
    'naive+quic://',
    'http://',
    'https://',
    'hysteria2://',
    'hy2://',
    'hysteria://',
    'hy://',
    'tuic://',
    'anytls://',
  ];
  static final RegExp _proxyLinkSchemePattern = RegExp(
    _proxyLinkSchemes.map(RegExp.escape).join('|'),
    caseSensitive: false,
  );

  static Future<ParseResult> parseInBackground(String content) =>
      compute(parse, content);

  /// Parses [content] by trying all known formats in priority order.
  ///
  /// Dispatches JSON entries individually, then tries Clash, WireGuard and
  /// share links. Base64 subscriptions can contain either JSON or links.
  static ParseResult parse(String content) {
    content = content.trim();
    if (content.isEmpty) {
      return const ParseResult(
        format: SubscriptionFormat.unknown,
        outbounds: [],
      );
    }

    // HTML dashboards can contain thousands of links. Parse them once here,
    // before the generic raw-link scanners, instead of first probing the
    // document and then repeating the same work.
    if (HtmlSubscriptionParser.looksLikeHtml(content)) {
      final htmlResult = HtmlSubscriptionParser.parse(content);
      if (htmlResult.outbounds.isNotEmpty) {
        return _buildResult(
          format: SubscriptionFormat.htmlPage,
          parsedOutbounds: htmlResult.outbounds,
          bodyMeta: htmlResult.bodyMeta,
        );
      }
      return const ParseResult(
        format: SubscriptionFormat.unknown,
        outbounds: [],
      );
    }

    // ── 1. Try JSON-based formats ──
    final jsonResult = _parseJson(content);
    if (jsonResult != null) return jsonResult;

    // ── 2. Clash YAML ──
    if (ClashParser.canParse(content)) {
      return _buildResult(
        format: SubscriptionFormat.clashYaml,
        parsedOutbounds: ClashParser.parse(content),
      );
    }

    // ── 3. WireGuard config ──
    if (WireGuardConfigParser.canParse(content)) {
      return _buildResult(
        format: SubscriptionFormat.wireguardConfig,
        parsedOutbounds: WireGuardConfigParser.parse(content),
      );
    }

    // ── 4. Try base64 decode → then parse links ──
    final decoded = _tryBase64Decode(content);
    if (decoded != null) {
      final decodedJson = _parseJson(
        decoded,
        linksFormat: SubscriptionFormat.base64Links,
      );
      if (decodedJson != null) return decodedJson;
      final bodyMeta = _extractBodyMeta(decoded);
      final warnings = <String>{};
      final links = _parseLinks(decoded, onXhttpError: warnings.add);
      if (links.isNotEmpty || warnings.isNotEmpty) {
        return _buildResult(
          format: SubscriptionFormat.base64Links,
          parsedOutbounds: links,
          bodyMeta: bodyMeta,
          warnings: warnings.toList(growable: false),
        );
      }
    }

    // ── 5. Raw links (one per line) ──
    final bodyMeta = _extractBodyMeta(content);
    final warnings = <String>{};
    final links = _parseLinks(content, onXhttpError: warnings.add);
    if (links.isNotEmpty || warnings.isNotEmpty) {
      return _buildResult(
        format: SubscriptionFormat.rawLinks,
        parsedOutbounds: links,
        bodyMeta: bodyMeta,
        warnings: warnings.toList(growable: false),
      );
    }

    return const ParseResult(format: SubscriptionFormat.unknown, outbounds: []);
  }

  /// Performs only a cheap document-shape check and never extracts links.
  static bool looksLikeHtml(String content) =>
      HtmlSubscriptionParser.looksLikeHtml(content);

  /// Returns `true` if [content] is an HTML document containing extractable
  /// proxy configurations or links.
  static bool canParseHtml(String content) =>
      HtmlSubscriptionParser.canParse(content);

  // ─────────────────── helpers ───────────────────

  static ParseResult _buildResult({
    required SubscriptionFormat format,
    required List<Map<String, dynamic>> parsedOutbounds,
    List<ParsedOutboundGroup> groups = const [],
    Map<String, String> bodyMeta = const {},
    List<String> warnings = const [],
  }) {
    var unsupportedWireGuardCount = 0;
    final normalized = <Map<String, dynamic>>[];
    for (final outbound in parsedOutbounds) {
      if (isWireGuardOutboundConfig(outbound)) unsupportedWireGuardCount++;
      if (!isSupportedOutboundConfig(outbound)) continue;
      final config = ParsedOutboundSchema.sanitize(
        _normalizeOutbound(outbound),
      );
      if (config != null) normalized.add(config);
    }
    return ParseResult(
      format: format,
      outbounds: normalized,
      groups: groups,
      bodyMeta: bodyMeta,
      unsupportedWireGuardCount: unsupportedWireGuardCount,
      warnings: warnings,
    );
  }

  static bool _looksLikeJson(String s) {
    return s.startsWith('{') || s.startsWith('[');
  }

  /// Unwraps native JSON subscription documents without altering saved content.
  static String? jsonDocumentText(String content) {
    final trimmed = content.trim();
    if (_looksLikeJson(trimmed)) return trimmed;
    final decoded = _tryBase64Decode(trimmed);
    return decoded != null && _looksLikeJson(decoded) ? decoded : null;
  }

  static Object? jsonDocumentValue(String content) =>
      decodeSubscriptionJson(content) ??
      decodeSubscriptionJson(_tryBase64Decode(content.trim()) ?? '');

  static ParseResult? _parseJson(
    String content, {
    SubscriptionFormat linksFormat = SubscriptionFormat.rawLinks,
  }) {
    final document = decodeSubscriptionJson(content);
    if (document is! Map<String, dynamic> && document is! List) return null;

    final entries = document is List ? document : [document];
    final outbounds = <Map<String, dynamic>>[];
    final groups = <ParsedOutboundGroup>[];
    final warnings = <String>[];
    final bodyMeta = <String, String>{};
    var format = SubscriptionFormat.unknown;
    var singboxOrderOffset = 0;
    for (var i = 0; i < entries.length; i++) {
      final entry = entries[i];
      if (entry is String && entry.contains('://')) {
        final links = _parseLinks(
          entry,
          scopePrefix: 'json-$i-',
          onXhttpError: (message) {
            if (!warnings.contains(message)) warnings.add(message);
          },
        );
        if (links.isNotEmpty) {
          if (format == SubscriptionFormat.unknown) format = linksFormat;
          outbounds.addAll(links);
          bodyMeta.addAll(_extractBodyMeta(entry));
        }
      } else if (entry is Map<String, dynamic>) {
        final isSingbox = SingboxConfigParser.isConfigMap(entry);
        final isXray = XrayConfigParser.isConfigMap(entry);
        if (isSingbox) {
          final parsed = SingboxConfigParser.parseDocument(
            entry,
            scopeIndex: i,
            orderOffset: singboxOrderOffset,
          );
          singboxOrderOffset += (entry['outbounds'] as List).length;
          outbounds.addAll(parsed.outbounds);
          groups.addAll(parsed.groups.map(ParsedOutboundGroup.fromMap));
          if (format != SubscriptionFormat.xrayConfig) {
            format = SubscriptionFormat.singboxConfig;
          }
        }
        if (isXray) {
          final parsed = XrayConfigParser.parseDocument(entry, scopeIndex: i);
          outbounds.addAll(parsed.outbounds);
          groups.addAll(parsed.groups.map(ParsedOutboundGroup.fromMap));
          warnings.addAll(parsed.warnings);
          format = SubscriptionFormat.xrayConfig;
        }
        if (!isSingbox && !isXray && Sip008Parser.isConfigMap(entry)) {
          outbounds.addAll(Sip008Parser.parseDocument(entry));
          if (format == SubscriptionFormat.unknown || format == linksFormat) {
            format = SubscriptionFormat.sip008;
          }
        }
      }
    }
    if (format == SubscriptionFormat.unknown) return null;
    return _buildResult(
      format: format,
      parsedOutbounds: outbounds,
      groups: groups,
      bodyMeta: bodyMeta,
      warnings: warnings,
    );
  }

  /// Tries to base64-decode the entire content.
  /// Returns the decoded string or null if it fails or produces garbage.
  static String? _tryBase64Decode(String input) {
    if (input.contains('://')) return null;
    // Remove whitespace (base64 can be multi-line)
    final clean = input.replaceAll(_base64WhitespacePattern, '');

    // Quick heuristic: valid base64 chars only
    if (!_base64AlphabetPattern.hasMatch(clean)) return null;

    try {
      final bytes = base64Decode(toStandardBase64(clean));
      final decoded = utf8.decode(bytes, allowMalformed: true).trim();

      // Sanity check: decoded should contain at least one known proxy scheme
      // or comment lines
      if (_looksLikeJson(decoded) ||
          _containsProxyScheme(decoded) ||
          decoded.contains('#profile-') ||
          ((decoded.startsWith('//') ||
                  decoded.startsWith('/*') ||
                  decoded.startsWith('#')) &&
              decoded.contains('{'))) {
        return decoded;
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  static bool _containsProxyScheme(String s) {
    return s.contains('://') && _proxyLinkSchemePattern.hasMatch(s);
  }

  /// Parses each line as a proxy link, skipping comment lines and blanks.
  static List<Map<String, dynamic>> _parseLinks(
    String content, {
    String scopePrefix = '',
    required void Function(String) onXhttpError,
  }) {
    final results = <Map<String, dynamic>>[];
    var proxyChainIndex = 0;
    for (final line in content.split('\n')) {
      final trimmed = line.trim();
      if (trimmed.isEmpty) continue;
      if (trimmed.startsWith('#') || trimmed.startsWith('//')) continue;

      final chainParts = _splitProxyChainLinks(trimmed);
      if (chainParts.length > 1) {
        final chainOutbounds = _parseProxyChainLinks(
          chainParts,
          '${scopePrefix}proxy-chain-${proxyChainIndex++}',
        );
        if (chainOutbounds != null) {
          results.addAll(chainOutbounds);
          continue;
        }
      }

      for (final candidate in _splitConcatenatedLinks(trimmed)) {
        final parsed = LinkParser.tryParse(
          candidate,
          onXhttpError: onXhttpError,
        );
        if (parsed != null) {
          results.add(parsed);
        }
      }
    }
    return results;
  }

  static List<String> _splitProxyChainLinks(String line) {
    if (!line.contains('->')) {
      return <String>[line];
    }
    return line
        .split(_proxyChainSeparatorPattern)
        .map((part) => part.trim())
        .where((part) => part.isNotEmpty)
        .toList(growable: false);
  }

  static List<Map<String, dynamic>>? _parseProxyChainLinks(
    List<String> parts,
    String sourceScope,
  ) {
    final parsed = <Map<String, dynamic>>[];
    final names = <String>[];
    for (var i = 0; i < parts.length; i++) {
      final outbound = LinkParser.tryParse(parts[i]);
      if (outbound == null) {
        return null;
      }
      final sourceTag = 'hop-$i';
      final name = outbound['_name']?.toString().trim() ?? '';
      if (name.isNotEmpty) {
        names.add(name);
      }
      outbound['_source_scope'] = sourceScope;
      outbound['_source_tag'] = sourceTag;
      if (i > 0) {
        outbound['_detour_source_tag'] = 'hop-${i - 1}';
      }
      if (i < parts.length - 1) {
        outbound['_group_only'] = true;
      } else if (names.length > 1) {
        outbound['_name'] = names.join(' -> ');
      }
      parsed.add(outbound);
    }
    return parsed;
  }

  static Map<String, dynamic> _normalizeOutbound(
    Map<String, dynamic> outbound,
  ) {
    final normalized = Map<String, dynamic>.from(outbound);
    final transport = normalized['transport'];
    if (transport is Map) {
      final transportMap = Map<String, dynamic>.from(transport);
      normalized['transport'] = transportMap;
      final transportType = transportMap['type']
          ?.toString()
          .trim()
          .toLowerCase();
      if (transportType == 'grpc') {
        final tls = normalized['tls'];
        if (tls is Map) {
          final tlsMap = Map<String, dynamic>.from(tls);
          tlsMap['alpn'] = const ['h2'];
          normalized['tls'] = tlsMap;
        }
      }

      final headers = transportMap['headers'];
      if (headers is Map) {
        final sanitizedHeaders = _sanitizeHeaders(headers);
        if (sanitizedHeaders.isEmpty) {
          transportMap.remove('headers');
        } else {
          transportMap['headers'] = sanitizedHeaders;
        }
      }
    }

    if (normalized['type'] == 'hysteria2') {
      final tls = normalized['tls'];
      if (tls is Map) {
        final tlsMap = Map<String, dynamic>.from(tls);
        tlsMap.remove('utls');
        normalized['tls'] = tlsMap;
      }
    }
    return normalized;
  }

  static Map<String, dynamic> _sanitizeHeaders(Map<dynamic, dynamic> headers) {
    final sanitized = <String, dynamic>{};

    for (final entry in headers.entries) {
      final key = entry.key.toString();
      final value = entry.value;

      if (value is String) {
        final trimmed = value.trim();
        if (trimmed.isNotEmpty) {
          sanitized[key] = trimmed;
        }
        continue;
      }

      if (value is List) {
        final items = value
            .map((item) => item.toString().trim())
            .where((item) => item.isNotEmpty)
            .toList(growable: false);
        if (items.isNotEmpty) {
          sanitized[key] = items;
        }
        continue;
      }

      if (value != null) {
        sanitized[key] = value;
      }
    }

    return sanitized;
  }

  static List<String> _splitConcatenatedLinks(String line) {
    final matches = _proxyLinkSchemePattern.allMatches(line).iterator;
    if (!matches.moveNext()) {
      return [line];
    }
    final firstStart = matches.current.start;
    final parts = <String>[];
    var start = firstStart;
    while (matches.moveNext()) {
      final nextStart = matches.current.start;
      // An unescaped URI can be the value of a transport option.
      if (line.codeUnitAt(nextStart - 1) == 0x3d) continue;
      final part = line.substring(start, nextStart).trim();
      if (part.isNotEmpty) {
        parts.add(part);
      }
      start = nextStart;
    }
    if (parts.isEmpty) return [line];
    final lastPart = line.substring(start).trim();
    if (lastPart.isNotEmpty) {
      parts.add(lastPart);
    }
    return parts;
  }

  /// Extracts metadata from comment lines in the subscription body.
  /// Lines like `#profile-title: My VPN` or `#subscription-userinfo: ...`
  static Map<String, String> _extractBodyMeta(String content) {
    final meta = <String, String>{};
    for (final line in content.split('\n')) {
      final trimmed = line.trim();
      if (!trimmed.startsWith('#')) continue;

      // Format: #key: value  or  #key value
      final withoutHash = trimmed.substring(1).trim();
      final colonIdx = withoutHash.indexOf(':');
      if (colonIdx > 0) {
        final key = withoutHash.substring(0, colonIdx).trim().toLowerCase();
        final value = withoutHash.substring(colonIdx + 1).trim();
        if (_knownMetaKeys.contains(key)) {
          meta[key] = value;
        }
      } else {
        // Try space separator: #key value
        final spaceIdx = withoutHash.indexOf(' ');
        if (spaceIdx > 0) {
          final key = withoutHash.substring(0, spaceIdx).trim().toLowerCase();
          final value = withoutHash.substring(spaceIdx + 1).trim();
          if (_knownMetaKeys.contains(key)) {
            meta[key] = value;
          }
        }
      }
    }
    return meta;
  }

  static const _knownMetaKeys = {
    'profile-title',
    'profile-update-interval',
    'subscription-userinfo',
    'support-url',
    'profile-web-page-url',
    'new-url',
    'per-app-proxy-mode',
    'per-app-proxy-list',
  };
}
