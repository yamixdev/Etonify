import 'dart:convert';

import 'package:meow_client/data/subscription/import_key_normalizer.dart';

class XrayXhttpImportException extends FormatException {
  const XrayXhttpImportException(super.message);
}

Map<String, dynamic> parseXrayXhttpTransport(Map<String, dynamic> settings) {
  final rawExtra = settings['extra'];
  dynamic effective = rawExtra ?? settings;
  if (effective is String) {
    try {
      effective = jsonDecode(effective);
    } on FormatException {
      throw const XrayXhttpImportException('Invalid Xray XHTTP extra');
    }
  }
  if (effective is! Map) {
    throw const XrayXhttpImportException('Invalid Xray XHTTP extra');
  }
  final transport = <String, dynamic>{'type': 'xhttp'};
  for (final key in const ['host', 'path', 'mode']) {
    final value = settings[key]?.toString().trim() ?? '';
    if (value.isNotEmpty) transport[key] = value;
  }
  transport.putIfAbsent('mode', () => 'auto');
  if (!const {
    'auto',
    'packet-up',
    'stream-up',
    'stream-one',
  }.contains(transport['mode'])) {
    throw const XrayXhttpImportException('Unsupported Xray XHTTP mode');
  }
  final headers = effective['headers'];
  if (headers is Map &&
      headers.keys.any((key) => key.toString().toLowerCase() == 'host')) {
    throw const XrayXhttpImportException(
      'Xray XHTTP requires host outside headers',
    );
  }

  for (final entry in effective.entries) {
    final key = normalizeImportedKey(entry.key.toString());
    final item = entry.value;
    if (key == 'download_settings' && item != null) {
      throw const XrayXhttpImportException(
        'Xray XHTTP downloadSettings is unsupported',
      );
    }
    if (key == 'h2_params' && item != null) {
      throw const XrayXhttpImportException(
        'Xray XHTTP h2Params is unsupported',
      );
    }
    if (const {
      'type',
      'host',
      'path',
      'mode',
      'extra',
      'download_settings',
    }.contains(key)) {
      continue;
    }
    transport[key] = key == 'xmux' && item is Map
        ? {
            for (final xmuxEntry in item.entries)
              normalizeImportedKey(xmuxEntry.key.toString()): xmuxEntry.value,
          }
        : item;
  }
  return transport;
}
