import 'dart:collection';

import 'package:flutter_test/flutter_test.dart';
import 'package:meow_client/models/subscription.dart';
import 'package:meow_client/models/proxy_outbound_lookup.dart';
import 'package:meow_client/models/subscription_ping_snapshot.dart';

class _Config extends MapView<String, dynamic> {
  _Config(super.map);
  int reads = 0;
  @override
  dynamic operator [](Object? key) {
    if (key == '_group_only') reads++;
    return super[key];
  }
}

void main() {
  test('a ping reuses the visible/tag ordinals but reads current row data', () {
    final visibleConfig = _Config({});
    final rows = [
      Outbound(tag: 'duplicate', name: 'first', config: visibleConfig),
      Outbound(
        tag: 'gone',
        name: 'gone',
        config: {},
        info: const OutboundInfo(deleted: true),
      ),
      Outbound(tag: 'duplicate', name: 'last', config: {'_group_only': true}),
    ];
    final source = Subscription(id: 's', name: 's', url: '', outbounds: rows);
    final old = ProxyOutboundLookup.forSubscription(source);
    final current = updateSubscriptionPingSnapshot(source, {
      'duplicate': 55,
    }, (_) => true)!;
    visibleConfig.reads = 0;
    final next = old.forSnapshot(current);
    expect(old['duplicate']!.info.latestPing, isNot(55));
    expect(next.keys, ['duplicate']);
    expect(next['duplicate'], same(current.outbounds.last));
    expect(next.visibleOutbounds.single, same(current.outbounds.first));
    expect(visibleConfig.reads, 0);
    final changed = current.copyWith(
      outbounds: [
        current.outbounds[1].copyWith(info: const OutboundInfo(deleted: false)),
        current.outbounds.first,
      ],
    );
    final rebuilt = next.forSnapshot(changed);
    expect(visibleConfig.reads, 1);
    expect(rebuilt.keys, ['gone', 'duplicate']);
    expect(rebuilt['duplicate']!.name, 'first');
    expect(rebuilt.visibleOutbounds.length, 2);
    expect(rebuilt.forSnapshot(null), isEmpty);
  });
}
