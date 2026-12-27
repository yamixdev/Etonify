import 'dart:collection';

import 'package:meow_client/models/subscription.dart';
import 'package:meow_client/models/subscription_ping_snapshot.dart';

/// Tag and visibility indices are structural; individual rows (including pings)
/// always come from the snapshot bound to this view.
class ProxyOutboundLookup extends UnmodifiableMapBase<String, Outbound> {
  ProxyOutboundLookup._(this._source, this._indices, this._visible);
  factory ProxyOutboundLookup.forSubscription(Subscription? source) {
    final indices = <String, int>{};
    final visible = <int>[];
    if (source != null) {
      final rows = source.outbounds;
      for (var i = 0; i < rows.length; i++) {
        final row = rows[i];
        if (row.info.deleted) continue;
        indices[row.tag] = i;
        if (row.config['_group_only'] != true) visible.add(i);
      }
    }
    return ProxyOutboundLookup._(source, indices, visible);
  }
  final Subscription? _source;
  final Map<String, int> _indices;
  final List<int> _visible;
  ProxyOutboundLookup forSnapshot(Subscription? next) {
    if (identical(next, _source)) return this;
    if (next != null &&
        (identical(next.outbounds, _source?.outbounds) ||
            subscriptionPingSnapshotsHaveSameStructure(_source, next))) {
      return ProxyOutboundLookup._(next, _indices, _visible);
    }
    return ProxyOutboundLookup.forSubscription(next);
  }

  Iterable<Outbound> get visibleOutbounds =>
      _visible.map((i) => _source!.outbounds[i]);
  @override
  Outbound? operator [](Object? key) {
    final i = _indices[key];
    return i == null ? null : _source!.outbounds[i];
  }

  @override
  Iterable<String> get keys => _indices.keys;
  @override
  int get length => _indices.length;
  @override
  bool containsKey(Object? key) => _indices.containsKey(key);
}
