/// Bound synchronous JSON decoding by estimated decompressed bytes and model
/// count as well as storage bytes. The local encoder writes a single gzip
/// member; its footer gives ISIZE without decoding or copying the payload.
bool shouldDecodeSubscriptionPayloadInBackground(
  Object? raw,
  int visibleProxyCount,
) {
  if (visibleProxyCount >= 256) return true;
  if (raw is List<int>) {
    if (raw.length >= 32 * 1024 || raw.length < 18) return true;
    if (raw[0] != 0x1f || raw[1] != 0x8b || raw[2] != 8) return true;
    final end = raw.length;
    final inflatedBytes =
        raw[end - 4] |
        (raw[end - 3] << 8) |
        (raw[end - 2] << 16) |
        (raw[end - 1] << 24);
    return inflatedBytes >= 128 * 1024;
  }
  if (raw is String) {
    return raw.startsWith('gzip-base64-v1:') || raw.length >= 32 * 1024;
  }
  return false;
}
