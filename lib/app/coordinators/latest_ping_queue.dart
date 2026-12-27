// Latest URLTest measurements buffered for background persistence.
typedef PendingLatestPing = ({
  String profileId,
  Object profileToken,
  String tag,
  String outboundKey,
  int ping,
  int retries,
  Object version,
});

class LatestPingQueue {
  Map<(String, String), PendingLatestPing> _dirty = {};
  // Keep the latest version through both debounce and in-flight writes.
  // A finished newer write must not permit an older failure to retry.
  final Map<(String, String), Object> _versions = {};

  bool contains(String profileId, String tag) =>
      _dirty.containsKey((profileId, tag));

  void add({
    required String profileId,
    required Object profileToken,
    required String tag,
    required String outboundKey,
    required int ping,
  }) {
    final key = (profileId, tag);
    final version = Object();
    _versions[key] = version;
    _dirty[key] = (
      profileId: profileId,
      profileToken: profileToken,
      tag: tag,
      outboundKey: outboundKey,
      ping: ping,
      retries: 0,
      version: version,
    );
  }

  Map<String, List<PendingLatestPing>> drain(
    bool Function(String, Object) isCurrentProfile,
  ) {
    if (_dirty.isEmpty) return const {};
    final pending = _dirty;
    _dirty = {};
    final byProfile = <String, List<PendingLatestPing>>{};
    for (final entry in pending.values) {
      if (!isCurrentProfile(entry.profileId, entry.profileToken)) {
        _complete(entry);
        continue;
      }
      byProfile.putIfAbsent(entry.profileId, () => []).add(entry);
    }
    return byProfile;
  }

  void complete(List<PendingLatestPing> entries) {
    for (final entry in entries) {
      _complete(entry);
    }
  }

  void _complete(PendingLatestPing entry) {
    final key = (entry.profileId, entry.tag);
    if (identical(_versions[key], entry.version)) _versions.remove(key);
  }

  bool retry(List<PendingLatestPing> entries) {
    var shouldRetry = false;
    for (final entry in entries) {
      final key = (entry.profileId, entry.tag);
      if (!identical(_versions[key], entry.version)) continue;
      final retries = entry.retries + 1;
      _dirty[key] = (
        profileId: entry.profileId,
        profileToken: entry.profileToken,
        tag: entry.tag,
        outboundKey: entry.outboundKey,
        ping: entry.ping,
        retries: retries,
        version: entry.version,
      );
      shouldRetry = shouldRetry || retries <= 3;
    }
    return shouldRetry;
  }
}
