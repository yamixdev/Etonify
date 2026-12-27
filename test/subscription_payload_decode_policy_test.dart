import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:meow_client/data/subscription/subscription_payload_decode_policy.dart';

void main() {
  test('highly compressed payloads still move large JSON decoding off UI', () {
    final plain = utf8.encode(jsonEncode(List.filled(4000, 'same server')));
    final small = Uint8List.fromList(gzip.encode(plain));
    expect(small.length, lessThan(32 * 1024));
    // Include a large model with a small serialized size, and a large JSON
    // whose compressed length also falls below the old threshold.
    expect(shouldDecodeSubscriptionPayloadInBackground(small, 4000), isTrue);
    final largePlain = Uint8List.fromList(gzip.encode(List.filled(300000, 65)));
    expect(largePlain.length, lessThan(32 * 1024));
    expect(shouldDecodeSubscriptionPayloadInBackground(largePlain, 0), isTrue);
  });

  test('small current payloads remain on the fast path', () {
    final bytes = Uint8List.fromList(gzip.encode(utf8.encode('{}')));
    expect(shouldDecodeSubscriptionPayloadInBackground(bytes, 0), isFalse);
    expect(shouldDecodeSubscriptionPayloadInBackground('{}', 0), isFalse);
  });

  test('legacy encoded or malformed gzip safely takes the worker route', () {
    expect(
      shouldDecodeSubscriptionPayloadInBackground('gzip-base64-v1:invalid', 0),
      isTrue,
    );
    expect(
      shouldDecodeSubscriptionPayloadInBackground(Uint8List(3), 0),
      isTrue,
    );
  });
}
