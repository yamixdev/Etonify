import 'dart:convert';

const xrayFragmentKey = 'xray_fragment';

const _invalidFragment = FormatException(
  'Xray finalmask is unsupported: invalid TCP fragment settings',
);

final _range = RegExp(r'^([0-9]+)(?:-([0-9]+))?$');
const _maxRange = 0x7fffffff;
const _maxDelay = 10000;

bool xrayUsesTcp(String network, {bool xhttp3 = false}) =>
    !xhttp3 &&
    const {
      'tcp',
      'raw',
      'grpc',
      'ws',
      'websocket',
      'http',
      'h2',
      'httpupgrade',
      'xhttp',
      'splithttp',
    }.contains(network);

Map<String, dynamic> parseXrayTcpMask(Object? value) {
  if (value is! List ||
      value.length != 1 ||
      value.single is! Map ||
      (value.single as Map)['type'] != 'fragment') {
    throw const FormatException('Xray finalmask is unsupported: TCP mask');
  }
  final settings = (value.single as Map)['settings'];
  if (settings is! Map ||
      settings.keys.any(
        (key) => !const {
          'packets',
          'length',
          'lengths',
          'delay',
          'delays',
          // Legacy Freedom field copied by some providers into finalmask.
          // Xray's finalmask reads delay/delays and ignores interval here.
          'interval',
          'maxSplit',
        }.contains(key),
      )) {
    throw _invalidFragment;
  }
  final packets = settings['packets'] ?? '';
  if (packets is! String) throw _invalidFragment;
  final tlsHello = packets.toLowerCase() == 'tlshello';
  final fragment = <String, dynamic>{
    if (tlsHello) 'tls_hello': true,
    if (!tlsHello && packets.isNotEmpty)
      'packet_range': _parseRange(packets, ordered: true, min: 1),
    'lengths': _parseSegments(settings['lengths'], settings['length']),
    if (settings['delays'] != null || settings['delay'] != null)
      'delays': _parseSegments(
        settings['delays'],
        settings['delay'],
        max: _maxDelay,
      ),
    if (settings['maxSplit'] != null)
      'max_split': _parseRange(settings['maxSplit']),
  };
  if (!isValidXrayFragment(fragment)) throw _invalidFragment;
  return fragment;
}

List<int> _parseRange(
  Object? value, {
  bool ordered = false,
  int min = 0,
  int max = _maxRange,
}) {
  // Xray's Int32Range treats an empty string as zero and sorts its bounds.
  // The packets field is parsed separately in Xray and keeps its order.
  final raw = value?.toString().trim() ?? '';
  final match = _range.firstMatch(raw.isEmpty ? '0' : raw);
  if (match == null) throw _invalidFragment;
  final left = int.tryParse(match[1]!);
  final right = int.tryParse(match[2] ?? match[1]!);
  if (left == null || right == null) throw _invalidFragment;
  if (ordered && right < left) throw _invalidFragment;
  final (start, end) = left <= right ? (left, right) : (right, left);
  if (start < min || end > max) {
    throw _invalidFragment;
  }
  return [start, end];
}

List<List<int>> _parseSegments(
  Object? list,
  Object? singular, {
  int max = _maxRange,
}) {
  if (list != null && list is! List) throw _invalidFragment;
  final values = list is List && list.isNotEmpty ? list : [singular];
  if (values.length > 64) throw _invalidFragment;
  return values.map((value) => _parseRange(value, max: max)).toList();
}

bool isValidXrayFragment(Object? value) {
  if (value is! Map ||
      value.keys.any(
        (key) => !const {
          'tls_hello',
          'packet_range',
          'lengths',
          'delays',
          'max_split',
        }.contains(key),
      )) {
    return false;
  }
  final tls = value['tls_hello'];
  if (tls != null && tls is! bool) return false;
  final packets = value['packet_range'];
  if (packets != null && (tls == true || !_validRange(packets, 1, _maxRange))) {
    return false;
  }
  final lengths = value['lengths'];
  if (lengths is! List ||
      lengths.isEmpty ||
      lengths.length > 64 ||
      !lengths.every((item) => _validRange(item, 0, _maxRange)) ||
      (lengths.last as List).first == 0) {
    return false;
  }
  final delays = value['delays'];
  if (delays != null &&
      (delays is! List ||
          delays.length > 64 ||
          !delays.every((item) => _validRange(item, 0, _maxDelay)))) {
    return false;
  }
  final maxSplit = value['max_split'];
  return maxSplit == null || _validRange(maxSplit, 0, _maxRange);
}

bool _validRange(Object? value, int min, int max) {
  if (value is! List || value.length != 2) return false;
  final start = value[0];
  final end = value[1];
  return start is int &&
      end is int &&
      start >= min &&
      end >= start &&
      end <= max;
}

Map<String, dynamic>? parseXrayLinkFragment(
  Map<String, String> query, {
  required String network,
}) {
  final rawMask = query['fm'] ?? query['finalmask'];
  final shorthand = query['fragment'];
  if (rawMask == null && shorthand == null) return null;
  final xhttp3 =
      const {'xhttp', 'splithttp'}.contains(network) &&
      query['security']?.toLowerCase() == 'tls' &&
      query['alpn']?.trim() == 'h3';
  if (!xrayUsesTcp(network, xhttp3: xhttp3)) throw _invalidFragment;
  if (rawMask != null) {
    final decoded = jsonDecode(rawMask);
    if (decoded is! Map<String, dynamic>) throw _invalidFragment;
    final mask = decoded.map(
      (key, value) => MapEntry(key.toLowerCase(), value),
    );
    final udp = mask['udp'];
    final quic = mask['quicparams'];
    if ((udp != null &&
            (udp is! List ||
                !udp.every(
                  (entry) => entry is Map && entry['type'] is String,
                ))) ||
        (quic != null && quic is! Map)) {
      throw _invalidFragment;
    }
    final tcp = mask['tcp'];
    if (tcp == null || (tcp is List && tcp.isEmpty)) return null;
    return parseXrayTcpMask(tcp);
  }
  final parts = shorthand!.split(',').map((part) => part.trim()).toList();
  if (parts.length < 2 || parts.length > 4) throw _invalidFragment;
  return parseXrayTcpMask([
    {
      'type': 'fragment',
      'settings': {
        'length': parts[0],
        if (parts[1].isNotEmpty) 'delay': parts[1],
        if (parts.length >= 3) 'packets': parts[2],
        if (parts.length == 4 && parts[3].isNotEmpty) 'maxSplit': parts[3],
      },
    },
  ]);
}

String? encodeXrayLinkFragment(Object? value) {
  if (!isValidXrayFragment(value)) return null;
  final options = value as Map;
  String range(Object? raw) {
    final pair = raw as List;
    return pair.first == pair.last
        ? '${pair.first}'
        : '${pair.first}-${pair.last}';
  }

  return jsonEncode({
    'tcp': [
      {
        'type': 'fragment',
        'settings': {
          if (options['tls_hello'] == true)
            'packets': 'tlshello'
          else if (options['packet_range'] != null)
            'packets': range(options['packet_range']),
          'lengths': (options['lengths'] as List).map(range).toList(),
          if (options['delays'] is List)
            'delays': (options['delays'] as List).map(range).toList(),
          if (options['max_split'] != null)
            'maxSplit': range(options['max_split']),
        },
      },
    ],
  });
}
