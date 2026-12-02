import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:meow_client/app/subscription_runtime_controller.dart';
import 'package:meow_client/core/lowest_proxy_groups.dart';
import 'package:meow_client/models/proxy_exclusion_rules.dart';
import 'package:meow_client/models/subscription.dart';

void main() {
  testWidgets('subscription apply stops foreground retries while hidden', (
    tester,
  ) async {
    final wait = SubscriptionApplyWait();
    addTearDown(wait.dispose);
    var checks = 0;
    var blocked = true;
    final pending = wait.wait(
      isBlocked: () {
        checks++;
        return blocked;
      },
      activeOperation: () => null,
    );
    expect(checks, 1);
    wait.setForeground(false);
    await tester.pump(const Duration(minutes: 5));
    expect(checks, 1);

    blocked = false;
    wait.setForeground(true);
    await tester.pump();
    expect(await pending, isTrue);
    expect(checks, 2);
  });

  testWidgets('an operation finishing in background waits for resume', (
    tester,
  ) async {
    final wait = SubscriptionApplyWait();
    final download = Completer<void>();
    var finished = false;
    final pending = wait
        .wait(
          isBlocked: () => false,
          activeOperation: () => download.isCompleted ? null : download.future,
        )
        .then((ready) {
          finished = true;
          return ready;
        });
    wait.setForeground(false);
    download.complete();
    await tester.pump(const Duration(minutes: 5));
    expect(finished, isFalse);
    wait.dispose();
    await tester.pump();
    expect(await pending, isFalse);
  });

  test(
    'a three-hour interval is due at the exact deadline and after resume',
    () {
      final updated = DateTime.utc(2026, 12, 1, 21, 22);
      final profile = _subscription(
        id: 'due',
        autoRefreshMinutes: 180,
        lastUpdated: updated.millisecondsSinceEpoch,
      );
      var now = updated.add(const Duration(hours: 2, minutes: 59));
      final runtime = SubscriptionRuntimeController(now: () => now);
      expect(
        runtime.nextAutoRefreshDelay([profile]),
        const Duration(minutes: 1),
      );
      expect(runtime.dueAutoRefreshSubscriptions([profile]), isEmpty);
      now = updated.add(const Duration(hours: 3));
      expect(runtime.dueAutoRefreshSubscriptions([profile]), [profile]);
      now = updated.add(const Duration(hours: 17, minutes: 42));
      expect(runtime.dueAutoRefreshSubscriptions([profile]), [profile]);
    },
  );

  test(
    'multisource scheduling ignores obsolete profile-level failure backoff',
    () {
      final now = DateTime.now();
      final stamp = now.millisecondsSinceEpoch;
      final controller = SubscriptionRuntimeController(now: () => now);
      controller.restoreAutoRefreshBackoff({'combined': stamp + 3600000});
      final profile = _subscription(id: 'combined', autoRefreshMinutes: 1)
          .copyWith(
            sources: [
              SubscriptionSource(
                id: 'failed',
                snapshot: _subscription(id: 'failed', lastUpdated: 0),
                lastAttempt: stamp,
                lastError: 'timeout',
              ),
              SubscriptionSource(
                id: 'due',
                snapshot: _subscription(id: 'due', lastUpdated: 0),
              ),
            ],
          );
      expect(controller.dueAutoRefreshSubscriptions([profile]), [profile]);
      expect(
        controller.nextAutoRefreshDelay([profile]),
        const Duration(seconds: 30),
      );
    },
  );
  test('group labels do not invalidate the running configuration', () {
    final controller = SubscriptionRuntimeController();
    const group = SubscriptionGroup(
      tag: 'auto',
      name: 'Before refresh',
      country: 'NL',
      outboundTags: ['vless-1'],
    );
    final before = _subscription(id: 'sub-1').copyWith(groups: [group]);
    final renamed = before.copyWith(
      groups: [group.copyWith(name: 'New label')],
    );
    expect(
      controller.subscriptionRuntimeFingerprint(renamed),
      controller.subscriptionRuntimeFingerprint(before),
    );
    for (final changed in [
      group.copyWith(country: 'DE'),
      group.copyWith(outboundTags: ['vless-2']),
      group.copyWith(type: 'selector'),
    ]) {
      expect(
        controller.subscriptionRuntimeFingerprint(
          before.copyWith(groups: [changed]),
        ),
        isNot(controller.subscriptionRuntimeFingerprint(before)),
      );
    }
  });

  test('proxy chain route changes invalidate the running configuration', () {
    final controller = SubscriptionRuntimeController();
    const chain = SubscriptionProxyChain(
      tag: 'chain',
      name: 'Chain',
      targetTag: 'vless-1',
      detourTag: 'vless-2',
    );
    final before = _subscription(id: 'sub-1').copyWith(proxyChains: [chain]);
    final changed = before.copyWith(
      proxyChains: [chain.copyWith(detourTag: 'vless-3')],
    );
    expect(
      controller.subscriptionRuntimeFingerprint(changed),
      isNot(controller.subscriptionRuntimeFingerprint(before)),
    );
    expect(
      controller.subscriptionRuntimeFingerprint(
        before.copyWith(proxyChains: [chain.copyWith(name: 'Renamed')]),
      ),
      controller.subscriptionRuntimeFingerprint(before),
    );
  });

  test(
    'resolveMetadata chooses requested active subscription and preferred tag',
    () {
      final controller = SubscriptionRuntimeController();
      final resolved = controller.resolveMetadata(
        metadataSubscriptions: [
          _subscription(id: 'sub-1', selectedProxyTag: 'vless-1'),
          _subscription(id: 'sub-2', selectedProxyTag: 'vless-2'),
        ],
        activeSubscriptionId: 'sub-2',
        selectedProxyTag: 'vless-3',
        preferSelectedProxyTag: true,
      );

      expect(resolved.normalized.activeSubscriptionId, 'sub-2');
      expect(resolved.normalized.selectedProxyTag, 'vless-3');
      expect(resolved.subscriptions.map((subscription) => subscription.id), [
        'sub-1',
        'sub-2',
      ]);
    },
  );

  test('normalize selection falls back to the only visible outbound', () {
    final selection = normalizeActiveSubscriptionSelection(
      _subscription(
        id: 'sub-1',
        selectedProxyTag: lowestProxyTag,
        outbounds: [_outbound('only')],
      ),
      selectedProxyTag: '',
      preferSelectedProxyTag: false,
    );

    expect(selection.activeSubscriptionId, 'sub-1');
    expect(selection.selectedProxyTag, 'only');
  });

  test(
    'normalize selection defaults an unused multi-server profile to its first choice',
    () {
      final selection = normalizeActiveSubscriptionSelection(
        _subscription(
          id: 'sub-1',
          outbounds: [_outbound('amsterdam'), _outbound('france')],
        ),
        selectedProxyTag: '',
        preferSelectedProxyTag: false,
      );

      expect(selection.activeSubscriptionId, 'sub-1');
      expect(selection.selectedProxyTag, 'amsterdam');
    },
  );

  test('metadata keeps the last server stored by each profile', () {
    final controller = SubscriptionRuntimeController();
    final resolved = controller.resolveMetadata(
      metadataSubscriptions: [
        _subscription(
          id: 'furkvpn',
          selectedProxyTag: 'amsterdam',
          outbounds: [_outbound('amsterdam'), _outbound('france')],
        ),
        _subscription(
          id: 'other',
          selectedProxyTag: 'france',
          outbounds: [_outbound('amsterdam'), _outbound('france')],
        ),
      ],
      activeSubscriptionId: 'furkvpn',
      selectedProxyTag: '',
      preferSelectedProxyTag: false,
    );

    expect(resolved.normalized.activeSubscriptionId, 'furkvpn');
    expect(resolved.normalized.selectedProxyTag, 'amsterdam');
  });

  test(
    'hydration keeps the preferred offline selection in the model and UI',
    () async {
      final controller = SubscriptionRuntimeController();
      final stored = _subscription(
        id: 'sub-1',
        selectedProxyTag: 'sweden',
        outbounds: [_outbound('sweden'), _outbound('france')],
      );

      final hydrated = await controller
          .hydrateActiveSubscriptionAndBuildProxyCache(
            metadata: stored.copyWith(outbounds: const []),
            selectedProxyTag: 'france',
            preferSelectedProxyTag: true,
            preserveRuntimeState: false,
            runtimeSnapshot: const SubscriptionRuntimeSnapshot(),
            payloadSnapshot: jsonEncode(stored.toPayloadMap()),
          );

      expect(hydrated.normalized.selectedProxyTag, 'france');
      expect(hydrated.subscription.selectedProxyTag, 'france');
      expect(hydrated.proxyCache.displayProxy?.tag, 'france');
    },
  );

  test(
    'hydration keeps protocol exclusions across subscription reloads',
    () async {
      final controller = SubscriptionRuntimeController();
      final stored =
          _subscription(
            id: 'sub-1',
            selectedProxyTag: 'provider-group',
            outbounds: [
              _outbound('vless'),
              for (final version in ['4', '5'])
                _outbound(
                  'socks-$version',
                  config: {
                    'type': 'socks',
                    'version': version,
                    'server': 'example.test',
                    'server_port': 1080,
                  },
                ),
            ],
          ).copyWith(
            groups: const [
              SubscriptionGroup(
                tag: 'provider-group',
                name: 'Provider group',
                outboundTags: ['vless', 'socks-4', 'socks-5'],
              ),
            ],
          );
      final rules = ProxyExclusionRules(
        conditions: [ProxyExclusionCondition(protocol: 'SOCKS')],
      );

      final resolved = await controller.resolveSubscriptions(
        metadataSubscriptions: [
          Subscription.fromMetadataMap(stored.toMetadataMap()),
        ],
        activeSubscriptionId: stored.id,
        selectedProxyTag: stored.selectedProxyTag,
        preserveRuntimeState: false,
        runtimeSnapshot: const SubscriptionRuntimeSnapshot(),
        payloadSnapshotFor: (_) => jsonEncode(stored.toPayloadMap()),
        exclusionRulesByProfile: {stored.id: rules},
      );

      expect(resolved.subscriptions.single.concreteServerTags, {
        'vless',
        'socks-4',
        'socks-5',
      });
      expect(resolved.proxyCache!.concreteServerTags, {'vless'});
      expect(resolved.proxyCache!.activeProxies.map((proxy) => proxy.tag), [
        'provider-group',
      ]);
      expect(
        resolved.proxyCache!.groupChildrenByTag['provider-group']!.map(
          (proxy) => proxy.tag,
        ),
        ['vless'],
      );
    },
  );

  test(
    'hydration does not retain raw subscription content in runtime',
    () async {
      final controller = SubscriptionRuntimeController();
      final stored = _subscription(
        id: 'large-subscription',
        selectedProxyTag: 'vless-1',
        outbounds: [_outbound('vless-1')],
      ).copyWith(rawContent: 'vless://stored-secret@example.test:443');
      final metadata = Subscription.fromMetadataMap(stored.toMetadataMap());

      final hydrated = await controller
          .hydrateActiveSubscriptionAndBuildProxyCache(
            metadata: metadata,
            selectedProxyTag: 'vless-1',
            preferSelectedProxyTag: true,
            preserveRuntimeState: false,
            runtimeSnapshot: const SubscriptionRuntimeSnapshot(),
            payloadSnapshot: jsonEncode(stored.toPayloadMap()),
          );

      expect(hydrated.subscription.rawContent, isEmpty);
      expect(hydrated.subscription.hasRawPayload, isTrue);
      expect(hydrated.subscription.outbounds, hasLength(1));
      expect(
        hydrated.subscription.toMetadataMap(),
        containsPair('has_raw_payload', true),
      );
    },
  );

  test('runtime fingerprint is stable for equivalent config map order', () {
    final controller = SubscriptionRuntimeController();
    final left = _subscription(
      id: 'sub-1',
      outbounds: [
        _outbound(
          'vless-1',
          config: {
            'type': 'vless',
            'server': 'example.test',
            'server_port': 443,
          },
        ),
      ],
    );
    final right = _subscription(
      id: 'sub-1',
      outbounds: [
        _outbound(
          'vless-1',
          config: {
            'server_port': 443,
            'server': 'example.test',
            'type': 'vless',
          },
        ),
      ],
    );

    expect(
      controller.subscriptionRuntimeFingerprint(left),
      controller.subscriptionRuntimeFingerprint(right),
    );
  });

  test('auto refresh failure applies backoff and then can be cleared', () {
    final now = DateTime.fromMillisecondsSinceEpoch(1_000_000);
    final controller = SubscriptionRuntimeController(now: () => now);
    final subscription = _subscription(
      id: 'sub-1',
      lastUpdated: 0,
      autoRefreshMinutes: 1,
    );

    expect(controller.dueAutoRefreshSubscriptions([subscription]), [
      subscription,
    ]);

    final backoff = controller.recordAutoRefreshFailure(subscription.id);

    expect(backoff.failures, 1);
    expect(backoff.backoffMinutes, 15);
    expect(controller.dueAutoRefreshSubscriptions([subscription]), isEmpty);
    expect(
      controller.nextAutoRefreshDelay([subscription]),
      const Duration(minutes: 15),
    );

    controller.clearAutoRefreshFailure(subscription.id);

    expect(controller.dueAutoRefreshSubscriptions([subscription]), [
      subscription,
    ]);
    expect(
      controller.nextAutoRefreshDelay([subscription]),
      const Duration(seconds: 30),
    );
  });
}

Subscription _subscription({
  required String id,
  String selectedProxyTag = '',
  int lastUpdated = 0,
  int autoRefreshMinutes = 360,
  List<Outbound>? outbounds,
}) {
  return Subscription(
    id: id,
    name: id,
    url: 'https://example.test/$id',
    selectedProxyTag: selectedProxyTag,
    lastUpdated: lastUpdated,
    autoRefreshMinutes: autoRefreshMinutes,
    outbounds:
        outbounds ??
        [_outbound(selectedProxyTag.isEmpty ? 'vless-1' : selectedProxyTag)],
  );
}

Outbound _outbound(String tag, {Map<String, dynamic>? config}) {
  return Outbound(
    tag: tag,
    name: tag,
    config:
        config ??
        {'type': 'vless', 'server': '$tag.example.test', 'server_port': 443},
  );
}
