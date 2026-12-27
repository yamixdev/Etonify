// Opt-in CPU benchmark for synthetic catalogs; not an Android frame-time test.
// flutter test --no-pub benchmark/subscription_catalog_latency_test.dart --reporter expanded
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meow_client/app/app_background_tasks.dart';
import 'package:meow_client/app/providers/subscription_catalog_provider.dart';
import 'package:meow_client/data/subscription/subscription_store.dart';
import 'package:meow_client/models/proxy_exclusion_rules.dart';
import 'package:meow_client/models/subscription.dart';
import 'package:meow_client/models/subscription_ping_snapshot.dart';

void main() {
  test('catalog latency batch timings', () {
    for (final n in [300, 3000, 10000]) {
      final rows = List.generate(
        n,
        (i) => Outbound(
          tag: 'p$i',
          name: 'Proxy $i',
          config: {
            'type': 'vless',
            'server': 'proxy$i.example',
            'server_port': 443,
            'uuid': '00000000-0000-0000-0000-000000000001',
            'tls': {'enabled': true, 'server_name': 'remote.example'},
          },
        ),
      );
      final sub = Subscription(
        id: 's',
        name: 's',
        url: 'https://example.com',
        outbounds: rows,
        groups: [
          SubscriptionGroup(
            tag: 'g',
            name: 'g',
            outboundTags: rows.map((r) => r.tag).toList(),
          ),
        ],
      );
      final keys = {
        for (final row in rows)
          row.tag: SubscriptionStore.outboundIdentityKey(row.config),
      };
      final rules = ProxyExclusionRules(
        excludedTags: [for (var i = 0; i < n; i += 5) 'p$i'],
      );
      final container = ProviderContainer();
      final notifier = container.read(subscriptionCatalogProvider.notifier);
      notifier.replace(
        subscriptions: [sub],
        activeProfileId: 's',
        selectedProxyTag: 'g',
      );
      final sparse = <int>[], dense = <int>[], projection = <int>[];
      final reusedProjection = <int>[],
          freshTags = <int>[],
          cachedTags = <int>[];
      var previous = sub;
      final initialProjection = rules.prepare(sub);
      var eligible = initialProjection.eligibleSubscription;
      var runtime = initialProjection.runtimeSubscription;
      final catalog = ProxyServerCatalogCache();
      catalog.tagsFor(sub);
      for (var i = 0; i < 31; i++) {
        final pings = {for (final r in rows) r.tag: i + 1};
        var sw = Stopwatch()..start();
        notifier.updateLatestPings('s', pings, expectedOutboundKeys: keys);
        sw.stop();
        if (i > 5) dense.add(sw.elapsedMicroseconds);
        sw = Stopwatch()..start();
        notifier.updateLatestPings('s', {
          'p1': i + 101,
        }, expectedOutboundKeys: keys);
        sw.stop();
        if (i > 5) sparse.add(sw.elapsedMicroseconds);
        sw = Stopwatch()..start();
        final projected = rules.prepare(
          container.read(subscriptionCatalogProvider).activeSubscription!,
        );
        sw.stop();
        if (i > 5) projection.add(sw.elapsedMicroseconds);
        final current = container
            .read(subscriptionCatalogProvider)
            .activeSubscription!;
        sw = Stopwatch()..start();
        eligible = refreshSubscriptionProjectionPings(
          eligible,
          previous,
          current,
        );
        runtime = refreshSubscriptionProjectionPings(
          runtime,
          previous,
          current,
        );
        sw.stop();
        if (i > 5) reusedProjection.add(sw.elapsedMicroseconds);
        sw = Stopwatch()..start();
        final fresh = current.concreteServerTags;
        sw.stop();
        if (i > 5) freshTags.add(sw.elapsedMicroseconds);
        sw = Stopwatch()..start();
        final cached = catalog.tagsFor(current);
        sw.stop();
        if (i > 5) cachedTags.add(sw.elapsedMicroseconds);
        expect(cached.length, fresh.length);
        expect(eligible.outbounds[1].info.latestPing, i + 101);
        expect(runtime.outbounds[1].info.latestPing, i + 101);
        previous = current;
        expect(
          projected.eligibleSubscription.outbounds[1].info.latestPing,
          i + 101,
        );
      }
      String stats(List<int> x) {
        x.sort();
        return 'p50=${x[x.length ~/ 2]}us p95=${x[(x.length * .95).floor()]}us';
      }

      debugPrint(
        'n=$n full ${stats(dense)} sparse ${stats(sparse)} prepare ${stats(projection)} reuse ${stats(reusedProjection)} concrete ${stats(freshTags)} cached ${stats(cachedTags)}',
      );
      container.dispose();
    }
  });
}
