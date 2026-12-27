import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meow_client/app/app_background_tasks.dart';
import 'package:meow_client/app/providers/subscription_catalog_provider.dart';
import 'package:meow_client/data/subscription/subscription_store.dart';
import 'package:meow_client/models/proxy_exclusion_rules.dart';
import 'package:meow_client/models/subscription.dart';
import 'package:meow_client/models/subscription_ping_snapshot.dart';

Outbound node(String tag, String server) => Outbound(
  tag: tag,
  name: server,
  config: {'type': 'vless', 'server': server, 'server_port': 443},
);

void main() {
  test(
    'both projections match full recompute with duplicate and embedded rows',
    () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final notifier = container.read(subscriptionCatalogProvider.notifier);
      final a = node('duplicate', 'one.example');
      final b = node('duplicate', 'two.example');
      final c = node('other', 'three.example');
      final embedded = node('embedded', 'four.example');
      final old = Subscription(
        id: 's',
        name: 's',
        url: 'https://example.com',
        payloadGeneration: 'old',
        outbounds: [a, b, c],
        groups: [
          SubscriptionGroup(
            tag: 'g',
            name: 'g',
            outboundTags: ['duplicate', 'other', 'embedded'],
            config: {
              '_direct_outbounds': {'embedded': embedded.config},
              'outbounds': ['duplicate', 'other', 'embedded'],
            },
          ),
        ],
      );
      notifier.replace(
        subscriptions: [old],
        activeProfileId: 's',
        selectedProxyTag: 'g',
      );
      final rules = ProxyExclusionRules(
        excludedTags: ['duplicate', 'embedded'],
      );
      final projections = rules.prepare(old);
      expect(projections.eligibleSubscription.outbounds.last.tag, 'embedded');
      for (final (row, ping) in [(a, 90), (b, 80), (c, 10)]) {
        notifier.updateLatestPings(
          's',
          {row.tag: ping},
          expectedOutboundKeys: {
            row.tag: SubscriptionStore.outboundIdentityKey(row.config),
          },
        );
      }
      final current = container
          .read(subscriptionCatalogProvider)
          .activeSubscription!;
      final fresh = rules.prepare(current);
      final eligible = refreshSubscriptionProjectionPings(
        projections.eligibleSubscription,
        old,
        current,
      );
      final runtime = refreshSubscriptionProjectionPings(
        projections.runtimeSubscription,
        old,
        current,
      );
      expect(eligible.toMap(), fresh.eligibleSubscription.toMap());
      expect(runtime.toMap(), fresh.runtimeSubscription.toMap());
      expect(eligible.groups, same(projections.eligibleSubscription.groups));
      expect(runtime.groups, same(projections.runtimeSubscription.groups));
      expect(
        eligible.outbounds.last,
        same(projections.eligibleSubscription.outbounds.last),
      );
      expect(eligible.outbounds.take(3).map((row) => row.info.latestPing), [
        90,
        80,
        10,
      ]);
      final replaced = current.copyWith(payloadGeneration: 'new');
      expect(
        subscriptionPingSnapshotsHaveSameStructure(current, replaced),
        isFalse,
      );
      expect(
        () => refreshSubscriptionProjectionPings(eligible, current, replaced),
        throwsArgumentError,
      );
    },
  );
  test('concrete catalog reuses tags only through ping-only snapshots', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final notifier = container.read(subscriptionCatalogProvider.notifier);
    final a = node('a', 'one.example');
    final old = Subscription(id: 's', name: 's', url: '', outbounds: [a]);
    notifier.replace(
      subscriptions: [old],
      activeProfileId: 's',
      selectedProxyTag: 'a',
    );
    final cache = ProxyServerCatalogCache();
    final tags = cache.tagsFor(old);
    expect(tags, {'a'});
    notifier.updateLatestPings(
      's',
      {'a': 20},
      expectedOutboundKeys: {
        'a': SubscriptionStore.outboundIdentityKey(a.config),
      },
    );
    final current = container
        .read(subscriptionCatalogProvider)
        .activeSubscription!;
    expect(cache.tagsFor(current), same(tags));
    final changed = current.copyWith(outbounds: [node('b', 'two.example')]);
    expect(cache.tagsFor(changed), {'b'});
  });

  test(
    'endpoint validation checks the current config even in a ping lineage',
    () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final notifier = container.read(subscriptionCatalogProvider.notifier);
      final a = node('a', 'one.example');
      final old = Subscription(id: 's', name: 's', url: '', outbounds: [a]);
      notifier.replace(
        subscriptions: [old],
        activeProfileId: 's',
        selectedProxyTag: 'a',
      );
      final key = SubscriptionStore.outboundIdentityKey(a.config);
      notifier.updateLatestPings(
        's',
        {'a': 20},
        expectedOutboundKeys: {'a': key},
      );
      final before = container.read(subscriptionCatalogProvider);
      a.config['server'] = 'edited.example';
      notifier.updateLatestPings(
        's',
        {'a': 40},
        expectedOutboundKeys: {'a': key},
      );
      expect(container.read(subscriptionCatalogProvider), same(before));
    },
  );
  test(
    'ping snapshots retain structure, projection groups and current info',
    () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final notifier = container.read(subscriptionCatalogProvider.notifier);
      final a = node('a', 'one.example');
      final b = node('b', 'two.example');
      final old = Subscription(
        id: 'profile',
        name: 'profile',
        url: 'https://example.com',
        outbounds: [a, b],
        groups: [
          SubscriptionGroup(tag: 'g', name: 'g', outboundTags: ['a', 'b']),
        ],
      );
      notifier.replace(
        subscriptions: [old],
        activeProfileId: old.id,
        selectedProxyTag: 'b',
      );
      final rules = ProxyExclusionRules(excludedTags: ['a']);
      final projection = rules.prepare(old);
      notifier.updateLatestPings(
        old.id,
        {'b': 25},
        expectedOutboundKeys: {
          'b': SubscriptionStore.outboundIdentityKey(b.config),
        },
      );
      final next = container
          .read(subscriptionCatalogProvider)
          .activeSubscription!;
      expect(subscriptionPingSnapshotsHaveSameStructure(old, next), isTrue);
      final refreshed = refreshSubscriptionProjectionPings(
        projection.eligibleSubscription,
        old,
        next,
      );
      expect(refreshed.groups, same(projection.eligibleSubscription.groups));
      expect(
        refreshed.outbounds[0],
        same(projection.eligibleSubscription.outbounds[0]),
      );
      expect(refreshed.outbounds[1].info.latestPing, 25);
      expect(
        refreshed.toMap(),
        rules.prepare(next).eligibleSubscription.toMap(),
      );
      expect(container.read(subscriptionCatalogProvider).selectedProxyTag, 'b');
      final replacement = next.copyWith(outbounds: [b, a]);
      expect(
        subscriptionPingSnapshotsHaveSameStructure(next, replacement),
        isFalse,
      );
      notifier.replaceSubscriptions([replacement]);
      notifier.updateLatestPings(
        old.id,
        {'b': 10},
        expectedOutboundKeys: {
          'b': SubscriptionStore.outboundIdentityKey(b.config),
        },
      );
      final latest = container
          .read(subscriptionCatalogProvider)
          .activeSubscription!;
      expect(subscriptionPingSnapshotsHaveSameStructure(next, latest), isFalse);
      expect(latest.outbounds.first.info.latestPing, 10);
    },
  );

  test(
    'duplicate tags only match exact endpoint, even across ping snapshots',
    () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final notifier = container.read(subscriptionCatalogProvider.notifier);
      final a = node('tag', 'one.example');
      final b = node('tag', 'two.example');
      final old = Subscription(
        id: 'profile',
        name: 'profile',
        url: '',
        outbounds: [a, b],
      );
      notifier.replace(
        subscriptions: [old],
        activeProfileId: old.id,
        selectedProxyTag: 'tag',
      );
      notifier.updateLatestPings(
        old.id,
        {'tag': 80},
        expectedOutboundKeys: {
          'tag': SubscriptionStore.outboundIdentityKey(a.config),
        },
      );
      notifier.updateLatestPings(
        old.id,
        {'tag': 40},
        expectedOutboundKeys: {
          'tag': SubscriptionStore.outboundIdentityKey(b.config),
        },
      );
      final latest = container
          .read(subscriptionCatalogProvider)
          .activeSubscription!;
      expect(latest.outbounds.map((n) => n.info.latestPing), [80, 40]);
      expect(subscriptionPingSnapshotsHaveSameStructure(old, latest), isTrue);
      final replacement = latest.copyWith(
        outbounds: [node('tag', 'new.example'), b],
      );
      notifier.replaceSubscriptions([replacement]);
      final before = container.read(subscriptionCatalogProvider);
      notifier.updateLatestPings(
        old.id,
        {'tag': 20},
        expectedOutboundKeys: {
          'tag': SubscriptionStore.outboundIdentityKey(a.config),
        },
      );
      expect(container.read(subscriptionCatalogProvider), same(before));
    },
  );
}
