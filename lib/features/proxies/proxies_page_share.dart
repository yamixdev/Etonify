part of 'proxies_page.dart';

/// Builds sharing data only when a user opens the sheet, not for every row.
Future<void> showProxyShareSheet(
  BuildContext context, {
  required AppProxySummary proxy,
  required Outbound? outbound,
  Map<String, dynamic>? singboxConfig,
  String? sourceProfileId,
  ValueChanged<String>? onLocalListChanged,
  bool pinned = false,
  Future<bool> Function()? onTogglePin,
  VoidCallback? onOpenMembers,
  bool profileActionsOnly = false,
}) async {
  final openMembers = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: false,
    backgroundColor: Colors.transparent,
    builder: (_) => _ProxyShareSheet(
      proxy: proxy,
      outbound: outbound,
      singboxConfig: singboxConfig,
      sourceProfileId: sourceProfileId,
      onLocalListChanged: onLocalListChanged,
      pinned: pinned,
      onTogglePin: onTogglePin,
      canOpenMembers: onOpenMembers != null,
      profileActionsOnly: profileActionsOnly,
    ),
  );
  if (openMembers == true && context.mounted) onOpenMembers?.call();
}

String _prettyJson(Map<String, dynamic> value) {
  return const JsonEncoder.withIndent('  ').convert(value);
}

Map<String, dynamic> _singboxOutboundJson(Outbound outbound) {
  final config = Map<String, dynamic>.from(outbound.config);
  config.removeWhere((key, _) => key.startsWith('_'));
  config['tag'] = outbound.name.isNotEmpty ? outbound.name : outbound.tag;
  return config;
}

String? _outboundShareLink(Outbound outbound) {
  final config = outbound.config;
  // A protocol URI cannot represent the dependent chain. Offer complete JSON
  // instead of silently changing the route when the recipient imports it.
  if (config['detour'] is String) return null;
  final transport = config['transport'];
  if (transport is Map && _isRawTcpHttp(transport)) {
    final method = _stringValue(transport['method']);
    final headers = transport['headers'];
    if (method.isNotEmpty && method != 'GET') return null;
    if (headers is Map && headers.keys.any((key) => !_isHostHeader(key))) {
      return null;
    }
    final host = _rawTcpHttpHost(transport);
    final hosts = host is List ? host : [host];
    if (hosts.any((value) => _stringValue(value).contains(','))) return null;
  }
  final type = (config['type'] as String? ?? '').toLowerCase();
  if (config.containsKey(xrayFragmentKey) &&
      (!const {'vless', 'trojan'}.contains(type) ||
          !isValidXrayFragment(config[xrayFragmentKey]))) {
    return null;
  }
  return switch (type) {
    'vless' => _vlessShareLink(outbound),
    'vmess' => _vmessShareLink(outbound),
    'trojan' => _trojanShareLink(outbound),
    'shadowsocks' => _shadowsocksShareLink(outbound),
    'shadowsocksr' => _shadowsocksrShareLink(outbound),
    'socks' => _socksShareLink(outbound),
    'http' => _httpShareLink(outbound),
    'hysteria2' => _hysteria2ShareLink(outbound),
    'hysteria' => _hysteriaShareLink(outbound),
    'tuic' => _tuicShareLink(outbound),
    'anytls' => _anytlsShareLink(outbound),
    'naive' => _naiveShareLink(outbound),
    _ => null,
  };
}

String? _vlessShareLink(Outbound outbound) {
  final c = outbound.config;
  final uuid = _stringValue(c['uuid']);
  final server = _stringValue(c['server']);
  final port = _intValue(c['server_port']);
  if (uuid.isEmpty || server.isEmpty || port == null) return null;
  final query = <String, String>{};
  _putQuery(query, 'encryption', _stringValue(c['encryption']));
  _putQuery(query, 'flow', _stringValue(c['flow']));
  _putQuery(query, 'packetEncoding', _stringValue(c['packet_encoding']));
  _appendTlsQuery(
    query,
    c['tls'],
    includeAlpn:
        _isRawTcpHttp(c['transport']) || c.containsKey(xrayFragmentKey),
  );
  _appendTransportQuery(query, c['transport']);
  _putQuery(query, 'fm', encodeXrayLinkFragment(c[xrayFragmentKey]) ?? '');
  return _uriWithQuery(
    scheme: 'vless',
    userInfo: uuid,
    server: server,
    port: port,
    query: query,
    name: outbound.name,
  );
}

String? _trojanShareLink(Outbound outbound) {
  final c = outbound.config;
  final password = _stringValue(c['password']);
  final server = _stringValue(c['server']);
  final port = _intValue(c['server_port']);
  if (password.isEmpty || server.isEmpty || port == null) return null;
  final query = <String, String>{};
  final rawTcpHttp = _isRawTcpHttp(c['transport']);
  _appendTlsQuery(
    query,
    c['tls'],
    defaultSecurity: rawTcpHttp ? 'none' : 'tls',
    includeAlpn: rawTcpHttp || c.containsKey(xrayFragmentKey),
  );
  _appendTransportQuery(query, c['transport']);
  _putQuery(query, 'fm', encodeXrayLinkFragment(c[xrayFragmentKey]) ?? '');
  return _uriWithQuery(
    scheme: 'trojan',
    userInfo: password,
    server: server,
    port: port,
    query: query,
    name: outbound.name,
  );
}

String? _shadowsocksShareLink(Outbound outbound) {
  final c = outbound.config;
  final method = _stringValue(c['method']);
  final password = _stringValue(c['password']);
  final server = _stringValue(c['server']);
  final port = _intValue(c['server_port']);
  if (method.isEmpty || password.isEmpty || server.isEmpty || port == null) {
    return null;
  }
  final userInfo = base64Url
      .encode(utf8.encode('$method:$password'))
      .replaceAll('=', '');
  return _uriWithQuery(
    scheme: 'ss',
    userInfo: userInfo,
    server: server,
    port: port,
    query: const {},
    name: outbound.name,
  );
}

String? _vmessShareLink(Outbound outbound) {
  final c = outbound.config;
  final uuid = _stringValue(c['uuid']);
  final server = _stringValue(c['server']);
  final port = _intValue(c['server_port']);
  if (uuid.isEmpty || server.isEmpty || port == null) return null;
  final tls = c['tls'] is Map
      ? Map<String, dynamic>.from(c['tls'] as Map)
      : null;
  final transport = c['transport'] is Map
      ? Map<String, dynamic>.from(c['transport'] as Map)
      : null;
  final rawTcpHttp = _isRawTcpHttp(transport);
  final payload = <String, dynamic>{
    'v': '2',
    'ps': outbound.name,
    'add': server,
    'port': '$port',
    'id': uuid,
    'aid': '${_intValue(c['alter_id']) ?? 0}',
    'scy': _stringValue(c['security'], fallback: 'auto'),
    'net': rawTcpHttp
        ? 'tcp'
        : _stringValue(transport?['type'], fallback: 'tcp'),
    'type': rawTcpHttp
        ? 'http'
        : _stringValue(
            transport?['headers'] is Map
                ? (transport!['headers'] as Map)['type']
                : null,
            fallback: 'none',
          ),
    'host': _transportHost(transport),
    'path': _stringValue(transport?['path']),
    'tls': tls?['enabled'] == true ? 'tls' : '',
    'sni': _stringValue(tls?['server_name']),
    if (rawTcpHttp && tls?['alpn'] is List)
      'alpn': (tls!['alpn'] as List).join(','),
    'fp': _stringValue(
      tls?['utls'] is Map ? (tls!['utls'] as Map)['fingerprint'] : null,
    ),
  };
  final encoded = base64Url
      .encode(utf8.encode(jsonEncode(payload)))
      .replaceAll('=', '');
  return 'vmess://$encoded';
}

String? _shadowsocksrShareLink(Outbound outbound) {
  final c = outbound.config;
  final server = _stringValue(c['server']);
  final port = _intValue(c['server_port']);
  final protocol = _stringValue(c['protocol'], fallback: 'origin');
  final method = _stringValue(c['method']);
  final obfs = _stringValue(c['obfs'], fallback: 'plain');
  final password = _stringValue(c['password']);
  if (server.isEmpty || port == null || method.isEmpty || password.isEmpty) {
    return null;
  }
  final query = <String, String>{};
  _putQuery(query, 'obfsparam', _base64UrlNoPad(_stringValue(c['obfs_param'])));
  _putQuery(
    query,
    'protoparam',
    _base64UrlNoPad(_stringValue(c['protocol_param'])),
  );
  _putQuery(query, 'remarks', _base64UrlNoPad(outbound.name));
  final main =
      '$server:$port:$protocol:$method:$obfs:${_base64UrlNoPad(password)}/?'
      '${query.entries.map((e) => '${e.key}=${e.value}').join('&')}';
  return 'ssr://${_base64UrlNoPad(main)}';
}

String? _socksShareLink(Outbound outbound) {
  final c = outbound.config;
  final server = _stringValue(c['server']);
  final port = _intValue(c['server_port']);
  if (server.isEmpty || port == null) return null;
  final version = _stringValue(c['version'], fallback: '5');
  final scheme = version == '4' ? 'socks4' : 'socks5';
  return _uriWithQuery(
    scheme: scheme,
    userInfo: _credentialsUserInfo(c),
    server: server,
    port: port,
    query: const {},
    name: outbound.name,
  );
}

String? _httpShareLink(Outbound outbound) {
  final c = outbound.config;
  final server = _stringValue(c['server']);
  final port = _intValue(c['server_port']);
  if (server.isEmpty || port == null) return null;
  final tls = c['tls'] is Map
      ? Map<String, dynamic>.from(c['tls'] as Map)
      : null;
  return _uriWithQuery(
    scheme: tls?['enabled'] == true ? 'https' : 'http',
    userInfo: _credentialsUserInfo(c),
    server: server,
    port: port,
    query: const {},
    name: outbound.name,
  );
}

String? _naiveShareLink(Outbound outbound) {
  final c = outbound.config;
  final server = _stringValue(c['server']);
  final port = _intValue(c['server_port']);
  if (server.isEmpty || port == null) return null;
  final query = <String, String>{};
  final tls = c['tls'] is Map
      ? Map<String, dynamic>.from(c['tls'] as Map)
      : null;
  _putQuery(query, 'sni', _stringValue(tls?['server_name']));
  _putQuery(
    query,
    'quic_congestion_control',
    _stringValue(c['quic_congestion_control']),
  );
  final extraHeaders = _encodedHeaders(c['extra_headers']);
  _putQuery(query, 'extra-headers', extraHeaders);
  return _naiveUriWithQuery(
    scheme: c['quic'] == true ? 'naive+quic' : 'naive+https',
    userInfo: _credentialsUserInfo(c),
    server: server,
    port: port,
    query: query,
    name: outbound.name,
  );
}

String? _hysteria2ShareLink(Outbound outbound) {
  final c = outbound.config;
  final server = _stringValue(c['server']);
  final port = _intValue(c['server_port']);
  if (server.isEmpty || port == null) return null;
  final query = <String, String>{};
  _appendHyTlsQuery(query, c['tls']);
  final obfs = c['obfs'] is Map
      ? Map<String, dynamic>.from(c['obfs'] as Map)
      : null;
  _putQuery(query, 'obfs', _stringValue(obfs?['type']));
  _putQuery(query, 'obfs-password', _stringValue(obfs?['password']));
  return _uriWithQuery(
    scheme: 'hysteria2',
    userInfo: _stringValue(c['password']),
    server: server,
    port: port,
    query: query,
    name: outbound.name,
  );
}

String? _hysteriaShareLink(Outbound outbound) {
  final c = outbound.config;
  final server = _stringValue(c['server']);
  final port = _intValue(c['server_port']);
  if (server.isEmpty || port == null) return null;
  final query = <String, String>{};
  _putQuery(query, 'auth', _stringValue(c['auth_string']));
  _putQuery(query, 'upmbps', _stringValue(c['up_mbps']));
  _putQuery(query, 'downmbps', _stringValue(c['down_mbps']));
  _putQuery(query, 'obfsParam', _stringValue(c['obfs']));
  _appendHyTlsQuery(query, c['tls']);
  return _uriWithQuery(
    scheme: 'hysteria',
    userInfo: '',
    server: server,
    port: port,
    query: query,
    name: outbound.name,
  );
}

String? _tuicShareLink(Outbound outbound) {
  final c = outbound.config;
  final uuid = _stringValue(c['uuid']);
  final server = _stringValue(c['server']);
  final port = _intValue(c['server_port']);
  if (uuid.isEmpty || server.isEmpty || port == null) return null;
  final password = _stringValue(c['password']);
  final query = <String, String>{};
  _putQuery(query, 'congestion_control', _stringValue(c['congestion_control']));
  _putQuery(query, 'udp_relay_mode', _stringValue(c['udp_relay_mode']));
  _appendHyTlsQuery(query, c['tls'], insecureKey: 'allow_insecure');
  return _uriWithQuery(
    scheme: 'tuic',
    userInfo: password.isEmpty ? uuid : '$uuid:$password',
    server: server,
    port: port,
    query: query,
    name: outbound.name,
  );
}

String? _anytlsShareLink(Outbound outbound) {
  final c = outbound.config;
  final password = _stringValue(c['password']);
  final server = _stringValue(c['server']);
  final port = _intValue(c['server_port']);
  if (password.isEmpty || server.isEmpty || port == null) return null;
  final query = <String, String>{};
  _appendHyTlsQuery(query, c['tls']);
  return _uriWithQuery(
    scheme: 'anytls',
    userInfo: password,
    server: server,
    port: port,
    query: query,
    name: outbound.name,
  );
}

String _credentialsUserInfo(Map<String, dynamic> config) {
  final username = _stringValue(config['username']);
  final password = _stringValue(config['password']);
  if (username.isEmpty) return '';
  if (password.isEmpty) return username;
  return '$username:$password';
}

String _encodedHeaders(Object? rawHeaders) {
  if (rawHeaders is! Map) return '';
  final lines = <String>[];
  for (final entry in rawHeaders.entries) {
    final key = entry.key.toString().trim();
    final value = entry.value?.toString().trim() ?? '';
    if (key.isNotEmpty && value.isNotEmpty) {
      lines.add('$key: $value');
    }
  }
  return lines.join('\r\n');
}

void _appendTlsQuery(
  Map<String, String> query,
  Object? rawTls, {
  String defaultSecurity = '',
  bool includeAlpn = false,
}) {
  if (rawTls is! Map || rawTls['enabled'] != true) {
    if (defaultSecurity.isNotEmpty) {
      _putQuery(query, 'security', defaultSecurity);
    }
    return;
  }
  final tls = Map<String, dynamic>.from(rawTls);
  final reality = tls['reality'] is Map
      ? Map<String, dynamic>.from(tls['reality'] as Map)
      : null;
  _putQuery(query, 'security', reality?['enabled'] == true ? 'reality' : 'tls');
  _putQuery(query, 'sni', _stringValue(tls['server_name']));
  if (includeAlpn && reality?['enabled'] != true && tls['alpn'] is List) {
    _putQuery(query, 'alpn', (tls['alpn'] as List).join(','));
  }
  _putQuery(
    query,
    'fp',
    _stringValue(
      tls['utls'] is Map ? (tls['utls'] as Map)['fingerprint'] : null,
    ),
  );
  if (reality?['enabled'] == true) {
    _putQuery(query, 'pbk', _stringValue(reality?['public_key']));
    _putQuery(query, 'sid', _stringValue(reality?['short_id']));
    _putQuery(query, 'spx', _stringValue(reality?['spider_x']));
  }
}

void _appendHyTlsQuery(
  Map<String, String> query,
  Object? rawTls, {
  String insecureKey = 'insecure',
}) {
  if (rawTls is! Map) return;
  final tls = Map<String, dynamic>.from(rawTls);
  _putQuery(query, 'sni', _stringValue(tls['server_name']));
  if (tls['insecure'] == true) {
    _putQuery(query, insecureKey, '1');
  }
  final reality = tls['reality'];
  final isReality = reality is Map && reality['enabled'] == true;
  if (!isReality && tls['alpn'] is List) {
    _putQuery(query, 'alpn', (tls['alpn'] as List).join(','));
  }
  _putQuery(
    query,
    'fp',
    _stringValue(
      tls['utls'] is Map ? (tls['utls'] as Map)['fingerprint'] : null,
    ),
  );
}

void _appendTransportQuery(Map<String, String> query, Object? rawTransport) {
  if (rawTransport is! Map) return;
  final transport = Map<String, dynamic>.from(rawTransport);
  if (_isRawTcpHttp(transport)) {
    query['type'] = 'tcp';
    query['headerType'] = 'http';
  } else {
    _putQuery(query, 'type', _stringValue(transport['type']));
  }
  _putQuery(query, 'path', _stringValue(transport['path']));
  _putQuery(query, 'host', _transportHost(transport));
  _putQuery(query, 'mode', _stringValue(transport['mode']));
  _putQuery(query, 'serviceName', _stringValue(transport['service_name']));
  if (transport['extra'] != null) {
    _putQuery(query, 'extra', jsonEncode(transport['extra']));
  }
}

String _transportHost(Map<String, dynamic>? transport) {
  if (transport == null) return '';
  if (_isRawTcpHttp(transport)) {
    final host = _rawTcpHttpHost(transport);
    return host is List ? host.map(_stringValue).join(',') : _stringValue(host);
  }
  final headers = transport['headers'];
  if (headers is Map) {
    return _stringValue(headers['Host'] ?? headers['host']);
  }
  return _stringValue(transport['host']);
}

bool _isRawTcpHttp(Object? transport) =>
    transport is Map &&
    transport['type'] == 'http' &&
    transport['raw_tcp'] == true;

bool _isHostHeader(Object? name) =>
    name is String && name.toLowerCase() == 'host';

Object? _rawTcpHttpHost(Map<dynamic, dynamic> transport) {
  final headers = transport['headers'];
  if (headers is Map) {
    for (final entry in headers.entries) {
      if (_isHostHeader(entry.key)) return entry.value;
    }
  }
  return transport['host'];
}

String _uriWithQuery({
  required String scheme,
  required String userInfo,
  required String server,
  required int port,
  required Map<String, String> query,
  required String name,
}) {
  final encodedQuery = query.entries
      .map(
        (entry) =>
            '${Uri.encodeQueryComponent(entry.key)}=${Uri.encodeQueryComponent(entry.value)}',
      )
      .join('&');
  final fragment = name.trim().isEmpty ? '' : '#${Uri.encodeComponent(name)}';
  final encodedUserInfo = _encodeUserInfo(userInfo);
  final auth = encodedUserInfo.isEmpty
      ? '$server:$port'
      : '$encodedUserInfo@$server:$port';
  return '$scheme://$auth${encodedQuery.isEmpty ? '' : '?$encodedQuery'}$fragment';
}

String _naiveUriWithQuery({
  required String scheme,
  required String userInfo,
  required String server,
  required int port,
  required Map<String, String> query,
  required String name,
}) {
  final encodedQuery = query.entries
      .map(
        (entry) =>
            '${Uri.encodeQueryComponent(entry.key)}=${Uri.encodeQueryComponent(entry.value)}',
      )
      .join('&');
  final fragment = name.trim().isEmpty ? '' : '#${Uri.encodeComponent(name)}';
  final encodedUserInfo = _encodeUserInfo(userInfo);
  final authority = port == 443 ? server : '$server:$port';
  final auth = encodedUserInfo.isEmpty
      ? authority
      : '$encodedUserInfo@$authority';
  return '$scheme://$auth${encodedQuery.isEmpty ? '' : '?$encodedQuery'}$fragment';
}

String _encodeUserInfo(String userInfo) {
  if (userInfo.isEmpty) return '';
  final separator = userInfo.indexOf(':');
  if (separator < 0) {
    return Uri.encodeComponent(userInfo);
  }
  return '${Uri.encodeComponent(userInfo.substring(0, separator))}:'
      '${Uri.encodeComponent(userInfo.substring(separator + 1))}';
}

void _putQuery(Map<String, String> query, String key, String value) {
  if (value.trim().isNotEmpty) {
    query[key] = value.trim();
  }
}

String _base64UrlNoPad(String value) {
  if (value.isEmpty) return '';
  return base64Url.encode(utf8.encode(value)).replaceAll('=', '');
}

String _stringValue(Object? value, {String fallback = ''}) {
  final text = value?.toString().trim() ?? '';
  return text.isEmpty ? fallback : text;
}

int? _intValue(Object? value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  return int.tryParse(value?.toString() ?? '');
}

class _ProxyShareSheet extends StatefulWidget {
  const _ProxyShareSheet({
    required this.proxy,
    required this.outbound,
    this.singboxConfig,
    this.sourceProfileId,
    this.onLocalListChanged,
    this.pinned = false,
    this.onTogglePin,
    this.canOpenMembers = false,
    this.profileActionsOnly = false,
  });

  final AppProxySummary proxy;
  final Outbound? outbound;
  final Map<String, dynamic>? singboxConfig;
  final String? sourceProfileId;
  final ValueChanged<String>? onLocalListChanged;
  final bool pinned;
  final Future<bool> Function()? onTogglePin;
  final bool canOpenMembers;
  final bool profileActionsOnly;

  @override
  State<_ProxyShareSheet> createState() => _ProxyShareSheetState();
}

class _ProxyShareSheetState extends State<_ProxyShareSheet> {
  late final Future<List<Subscription>>? _localLists =
      !widget.profileActionsOnly &&
          widget.outbound != null &&
          isConcreteSubscriptionServer(widget.outbound!)
      ? SubscriptionStore.getQuickAddLocalLists()
      : null;
  late final String? _shareLink = widget.outbound == null
      ? null
      : _outboundShareLink(widget.outbound!);
  late final Map<String, dynamic>? _config =
      widget.singboxConfig ??
      (widget.outbound == null ? null : _singboxOutboundJson(widget.outbound!));
  bool _adding = false;

  Future<void> _addToLocalList(String? id) async {
    final outbound = widget.outbound;
    if (id == null || outbound == null || _adding) return;
    setState(() => _adding = true);
    final onChanged = widget.onLocalListChanged;
    LocalListAddResult result;
    try {
      result = await SubscriptionStore.addProxyToLocalList(
        id,
        outbound,
        sourceProfileId: widget.sourceProfileId,
      );
    } catch (error) {
      AppLogStore.warning(
        'subscription',
        'Local list write failed: ${error.runtimeType}',
      );
      result = LocalListAddResult.unavailable;
    }
    if (result == LocalListAddResult.added) onChanged?.call(id);
    if (!mounted) return;
    setState(() => _adding = false);
    if (ModalRoute.of(context)?.isCurrent != true) return;
    final l10n = AppLocalizations.of(context);
    AppNotice.show(
      context,
      switch (result) {
        LocalListAddResult.added => l10n.localListProxyAdded,
        LocalListAddResult.alreadyAdded => l10n.localListAlreadyAdded,
        LocalListAddResult.unavailable => l10n.localListAddProxyFailed,
      },
      tone: switch (result) {
        LocalListAddResult.added => AppNoticeTone.success,
        LocalListAddResult.alreadyAdded => AppNoticeTone.warning,
        LocalListAddResult.unavailable => AppNoticeTone.error,
      },
    );
    if (result == LocalListAddResult.added) Navigator.of(context).pop();
  }

  Future<void> _togglePin() async {
    final toggle = widget.onTogglePin;
    if (toggle == null || _adding) return;
    setState(() => _adding = true);
    final applied = await toggle();
    if (!mounted) return;
    if (applied && ModalRoute.of(context)?.isCurrent == true) {
      Navigator.of(context).pop();
      return;
    }
    setState(() => _adding = false);
  }

  Future<void> _copy(
    BuildContext context, {
    required String value,
    required String label,
  }) async {
    if (_adding) return;
    final navigator = Navigator.of(context);
    await Clipboard.setData(ClipboardData(text: value));
    if (!context.mounted || ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    final message = _copiedText(context, label);
    AppNotice.show(context, message, tone: AppNoticeTone.success);
    navigator.pop();
  }

  String _copiedText(BuildContext context, String label) {
    return AppLocalizations.of(context).copiedToClipboard(label);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final bottomInset = appSystemNavigationBarInset(context);
    final shareLink = _shareLink;
    final l10n = AppLocalizations.of(context);
    final config = _config;
    final firstOutbound = (config?['outbounds'] as List?)?.firstOrNull;
    final configLabel =
        firstOutbound is Map && firstOutbound.containsKey('protocol')
        ? 'Xray JSON'
        : l10n.shareSingboxOutboundLabel;
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: switch ((
        config != null,
        widget.onTogglePin != null,
        widget.canOpenMembers,
      )) {
        (false, true, true) => .46,
        (false, _, _) => .38,
        (true, true, true) => .58,
        (true, false, false) => .46,
        _ => .52,
      },
      minChildSize: .22,
      maxChildSize: .74,
      builder: (context, scrollController) {
        return ClipRRect(
          borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
          child: ColoredBox(
            color: theme.scaffoldBackgroundColor,
            child: SafeArea(
              top: false,
              child: SingleChildScrollView(
                controller: scrollController,
                padding: EdgeInsets.fromLTRB(16, 10, 16, bottomInset + 18),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Center(
                      child: Container(
                        width: 38,
                        height: 4,
                        decoration: BoxDecoration(
                          color: theme.colorScheme.onSurfaceVariant.withValues(
                            alpha: .34,
                          ),
                          borderRadius: BorderRadius.circular(999),
                        ),
                      ),
                    ),
                    const SizedBox(height: 18),
                    Text(
                      config == null
                          ? l10n.proxyActionsTitle
                          : l10n.shareProxyTitle,
                      style: theme.textTheme.titleLarge,
                    ),
                    const SizedBox(height: 8),
                    _ProxyShareSummary(proxy: widget.proxy),
                    const SizedBox(height: 12),
                    if (config != null &&
                        widget.proxy.isGroup &&
                        !widget.profileActionsOnly) ...[
                      Text(
                        l10n.shareGroupActiveServer,
                        style: theme.textTheme.labelLarge,
                      ),
                      const SizedBox(height: 8),
                    ],
                    if (config != null)
                      Material(
                        color: theme.colorScheme.surfaceContainerLow,
                        borderRadius: BorderRadius.circular(18),
                        clipBehavior: Clip.antiAlias,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            _ProxyShareActionTile(
                              label: l10n.shareProxyLinkLabel,
                              icon: FluentIcons.clipboard_link_24_regular,
                              enabled: shareLink != null,
                              onTap: shareLink == null
                                  ? null
                                  : () => _copy(
                                      context,
                                      value: shareLink,
                                      label: l10n.shareProxyLinkLabel,
                                    ),
                            ),
                            Divider(
                              height: 1,
                              indent: 56,
                              color: theme.colorScheme.outlineVariant
                                  .withValues(alpha: .28),
                            ),
                            _ProxyShareActionTile(
                              label: configLabel,
                              icon: FluentIcons.clipboard_code_24_regular,
                              onTap: () => _copy(
                                context,
                                value: _prettyJson(config),
                                label: configLabel,
                              ),
                            ),
                          ],
                        ),
                      ),
                    if (widget.onTogglePin != null || widget.canOpenMembers)
                      Padding(
                        padding: EdgeInsets.only(top: config == null ? 0 : 12),
                        child: Material(
                          color: theme.colorScheme.surfaceContainerLow,
                          borderRadius: BorderRadius.circular(18),
                          clipBehavior: Clip.antiAlias,
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (widget.onTogglePin != null)
                                ListTile(
                                  leading: Icon(
                                    widget.pinned
                                        ? Icons.push_pin_rounded
                                        : Icons.push_pin_outlined,
                                  ),
                                  title: Text(
                                    widget.pinned
                                        ? l10n.proxyUnpin
                                        : l10n.proxyPin,
                                  ),
                                  onTap: _adding ? null : _togglePin,
                                ),
                              if (widget.canOpenMembers) ...[
                                if (widget.onTogglePin != null)
                                  const Divider(height: 1, indent: 56),
                                ListTile(
                                  leading: const Icon(Icons.list_rounded),
                                  title: Text(l10n.proxyGroupOpenMembers),
                                  onTap: _adding
                                      ? null
                                      : () => Navigator.of(context).pop(true),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    if (_localLists case final localLists?)
                      FutureBuilder<List<Subscription>>(
                        future: localLists,
                        builder: (context, snapshot) {
                          final lists = snapshot.data;
                          if (lists == null || lists.isEmpty) {
                            return const SizedBox.shrink();
                          }
                          return Padding(
                            padding: const EdgeInsets.only(top: 12),
                            child: Material(
                              color: theme.colorScheme.surfaceContainerLow,
                              borderRadius: BorderRadius.circular(18),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 16,
                                ),
                                child: DropdownButtonHideUnderline(
                                  child: DropdownButton<String>(
                                    isExpanded: true,
                                    itemHeight: null,
                                    hint: Text(l10n.localListAddProxyLabel),
                                    disabledHint: Text(
                                      l10n.localListAddProxyLabel,
                                    ),
                                    items: [
                                      for (final list in lists)
                                        DropdownMenuItem(
                                          value: list.id,
                                          child: Padding(
                                            padding: const EdgeInsets.symmetric(
                                              vertical: 12,
                                            ),
                                            child: Text(list.name),
                                          ),
                                        ),
                                    ],
                                    onChanged: _adding ? null : _addToLocalList,
                                  ),
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _ProxyShareSummary extends StatelessWidget {
  const _ProxyShareSummary({required this.proxy});

  final AppProxySummary proxy;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    final subtitle = proxy.isGroup
        ? _groupMemberProtocols(proxy)
        : _localizedProxySubtitle(l10n, proxy);
    final latencyText = proxy.latencyChecking
        ? '... ms'
        : proxy.latencyUnavailable
        ? '—'
        : proxy.latency == null
        ? '—'
        : '${proxy.latency} ms';

    return Material(
      color: Colors.transparent,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
        child: Row(
          children: [
            CountryFlagBadge(countryCode: proxy.countryCode, size: 40),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _localizedProxyTitle(l10n, proxy),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  if (subtitle.isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Text(
                      subtitle,
                      maxLines: proxy.isGroup ? 2 : 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 12),
            Text(
              latencyText,
              style: theme.textTheme.labelLarge?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ProxyShareActionTile extends StatelessWidget {
  const _ProxyShareActionTile({
    required this.label,
    required this.icon,
    required this.onTap,
    this.enabled = true,
  });

  final String label;
  final IconData icon;
  final VoidCallback? onTap;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListTile(
      enabled: enabled,
      onTap: enabled ? onTap : null,
      leading: Icon(icon),
      title: Text(label),
      subtitle: enabled
          ? null
          : Text(AppLocalizations.of(context).unavailableForThisType),
      trailing: const Icon(FluentIcons.copy_24_regular),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      textColor: theme.colorScheme.onSurface,
      iconColor: theme.colorScheme.onSurfaceVariant,
    );
  }
}
