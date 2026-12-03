import 'dart:convert';

final _jsonStringOrComment = RegExp(
  r'"(?:\\[\s\S]|[^"\\])*"|//[^\r\n]*|#[^\r\n]*|/\*[\s\S]*?\*/',
);
final _outboundsKey = RegExp(r'"outbounds"\s*:', caseSensitive: false);

/// Keep the strict JSON fast path. Human-edited Xray configs also allow
/// comments, so retry those documents without comments outside strings.
Object? decodeSubscriptionJson(String source) {
  final text = source.trim();
  final isJson = text.startsWith('{') || text.startsWith('[');
  if (isJson) {
    try {
      return jsonDecode(text);
    } on FormatException {
      // Try the same comment styles as Xray's local configuration reader.
    }
  } else if (!text.startsWith('//') &&
      !text.startsWith('/*') &&
      !text.startsWith('#')) {
    return null;
  }
  if (!_outboundsKey.hasMatch(text)) return null;

  final withoutComments = text.replaceAllMapped(
    _jsonStringOrComment,
    (match) => match[0]!.startsWith('"') ? match[0]! : ' ',
  );
  try {
    return jsonDecode(withoutComments);
  } on FormatException {
    return null;
  }
}
