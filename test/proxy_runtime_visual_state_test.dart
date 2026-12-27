import 'package:flutter_test/flutter_test.dart';
import 'package:meow_client/models/proxy_runtime_visual_state.dart';

void main() {
  test(
    'visual store releases notifiers for proxies no longer in the profile',
    () {
      final store = ProxyRuntimeVisualStore();
      addTearDown(store.dispose);

      store.listenableFor('old-server');
      store.replaceAll(const {
        'old-server': ProxyRuntimeVisualState(latency: 120),
      });

      expect(store.retainedNotifierCount, 1);

      store.replaceAll(const {
        'new-server': ProxyRuntimeVisualState(latency: 80),
      });

      expect(store.retainedNotifierCount, 0);
      expect(store.valueFor('old-server'), isNull);
      expect(store.valueFor('new-server')?.latency, 80);
    },
  );

  test('visual store publishes the offline network state', () {
    final store = ProxyRuntimeVisualStore();
    addTearDown(store.dispose);

    final listenable = store.listenableFor('server');
    store.replaceAll(const {'server': ProxyRuntimeVisualState(latency: 120)});
    store.replaceAll(const {
      'server': ProxyRuntimeVisualState(latency: 120, networkUnavailable: true),
    });

    expect(listenable.value?.networkUnavailable, isTrue);
  });

  test('small visual updates do not force a global resort revision', () {
    final store = ProxyRuntimeVisualStore();
    addTearDown(store.dispose);
    final active = store.listenableFor('active');
    store.replaceAll(const {
      'active': ProxyRuntimeVisualState(latency: 120),
      'other': ProxyRuntimeVisualState(latency: 80),
    });
    final revisionBefore = store.revision.value;

    store.updateTags(const {
      'active': ProxyRuntimeVisualState(),
    }, notifyRevision: false);

    expect(active.value?.latency, isNull);
    expect(store.valueFor('other')?.latency, 80);
    expect(store.revision.value, revisionBefore);
  });

  test('resolver retains only pinned and currently observed proxy states', () {
    final store = ProxyRuntimeVisualStore();
    addTearDown(store.dispose);
    final observed = store.listenableFor('visible');
    void listener() {}

    observed.addListener(listener);
    store.replaceResolver(
      (tag) => ProxyRuntimeVisualState(latency: tag.length),
      pinnedTags: const ['active'],
    );

    expect(store.valueFor('visible')?.latency, 7);
    expect(store.valueFor('offscreen')?.latency, 9);
    expect(store.retainedStateCount, 2);

    observed.removeListener(listener);
    store.pruneUnobserved();

    expect(store.retainedNotifierCount, 0);
    expect(store.retainedStateCount, 1);
    expect(store.valueFor('active')?.latency, 6);
  });

  test('an observed unavailable row receives a later resolved state', () {
    final store = ProxyRuntimeVisualStore();
    addTearDown(store.dispose);
    var available = false;
    final observed = store.listenableFor('visible');
    void listener() {}

    observed.addListener(listener);
    store.replaceResolver(
      (_) => available ? const ProxyRuntimeVisualState(latency: 95) : null,
    );

    expect(observed.value, isNull);

    available = true;
    store.refreshTags(const ['visible']);

    expect(observed.value?.latency, 95);
    observed.removeListener(listener);
  });

  test('scrolling releases detached rows without runtime events', () async {
    final store = ProxyRuntimeVisualStore();
    addTearDown(store.dispose);
    store.replaceResolver(
      (tag) => ProxyRuntimeVisualState(latency: tag.length),
    );
    final revisionBefore = store.revision.value;

    void listener() {}
    for (var batch = 0; batch < 30; batch++) {
      for (var row = 0; row < 100; row++) {
        final listenable = store.listenableFor('server-$batch-$row');
        listenable.addListener(listener);
        listenable.removeListener(listener);
      }
      // Flutter may detach and reattach a row within the same synchronous turn.
      expect(store.retainedNotifierCount, 100);
      await Future<void>.delayed(Duration.zero);
      expect(store.retainedNotifierCount, 0);
      expect(store.retainedStateCount, 0);
    }
    expect(store.revision.value, revisionBefore);
    expect(store.valueFor('server-0-0')?.latency, 10);
  });

  test('reattaching before cleanup preserves the notifier', () async {
    final store = ProxyRuntimeVisualStore();
    addTearDown(store.dispose);
    var latency = 90;
    store.replaceResolver((_) => ProxyRuntimeVisualState(latency: latency));
    final listenable = store.listenableFor('visible');
    var notifications = 0;
    void listener() => notifications++;

    listenable.addListener(listener);
    listenable.removeListener(listener);
    listenable.addListener(listener);
    await Future<void>.delayed(Duration.zero);
    expect(store.listenableFor('visible'), same(listenable));
    latency = 10;
    store.refreshTags(const ['visible']);
    expect(notifications, 1);
    expect(listenable.value?.latency, 10);

    listenable.removeListener(listener);
    await Future<void>.delayed(Duration.zero);
    expect(store.retainedNotifierCount, 0);
  });

  test(
    'auto cleanup preserves pins and newly issued startup listenables',
    () async {
      final store = ProxyRuntimeVisualStore();
      addTearDown(store.dispose);
      store.replaceResolver(
        (tag) => ProxyRuntimeVisualState(latency: tag.length),
        pinnedTags: const ['active'],
      );
      final pinned = store.listenableFor('active');
      final startup = store.listenableFor('startup');
      final detached = store.listenableFor('detached');
      void listener() {}
      for (final listenable in [pinned, detached]) {
        listenable.addListener(listener);
        listenable.removeListener(listener);
      }
      await Future<void>.delayed(Duration.zero);

      expect(store.retainedNotifierCount, 2);
      expect(store.retainedStateCount, 2);
      expect(store.listenableFor('active'), same(pinned));
      expect(store.listenableFor('startup'), same(startup));
      startup.addListener(listener);
      expect(startup.value?.latency, 7);
      startup.removeListener(listener);
      await Future<void>.delayed(Duration.zero);
      expect(store.retainedNotifierCount, 1);
    },
  );

  test('last listener can detach from within a notification safely', () async {
    final store = ProxyRuntimeVisualStore();
    addTearDown(store.dispose);
    store.replaceResolver((_) => const ProxyRuntimeVisualState(latency: 20));
    final listenable = store.listenableFor('visible');
    void listener() => listenable.removeListener(listener);
    listenable.addListener(listener);
    store.updateTags(const {'visible': ProxyRuntimeVisualState(latency: 30)});
    expect(store.retainedNotifierCount, 1);
    await Future<void>.delayed(Duration.zero);
    expect(store.retainedNotifierCount, 0);
  });

  test(
    'removing an unknown callback does not detach a real observer',
    () async {
      final store = ProxyRuntimeVisualStore();
      addTearDown(store.dispose);
      store.replaceResolver((_) => const ProxyRuntimeVisualState(latency: 20));
      final listenable = store.listenableFor('visible');
      void listener() {}
      void unknown() {}
      listenable.addListener(listener);
      listenable.removeListener(unknown);
      await Future<void>.delayed(Duration.zero);
      store.pruneUnobserved();
      expect(store.listenableFor('visible'), same(listenable));
      listenable.removeListener(listener);
      await Future<void>.delayed(Duration.zero);
      expect(store.retainedNotifierCount, 0);
    },
  );

  test('duplicate registrations retain the row until both detach', () async {
    final store = ProxyRuntimeVisualStore();
    addTearDown(store.dispose);
    final listenable = store.listenableFor('visible');
    void listener() {}
    listenable.addListener(listener);
    listenable.addListener(listener);
    listenable.removeListener(listener);
    await Future<void>.delayed(Duration.zero);
    expect(store.listenableFor('visible'), same(listenable));
    listenable.removeListener(listener);
    await Future<void>.delayed(Duration.zero);
    expect(store.retainedNotifierCount, 0);
  });

  test('explicit cleanup pins are respected by pending cleanup', () async {
    final store = ProxyRuntimeVisualStore();
    addTearDown(store.dispose);
    final listenable = store.listenableFor('display');
    void listener() {}
    listenable.addListener(listener);
    listenable.removeListener(listener);
    store.pruneUnobserved(additionalPinnedTags: const ['display']);
    await Future<void>.delayed(Duration.zero);
    expect(store.listenableFor('display'), same(listenable));
    store.pruneUnobserved();
    expect(store.retainedNotifierCount, 0);
  });

  test(
    'pending cleanup cannot dispose a replacement or a closed store',
    () async {
      final store = ProxyRuntimeVisualStore();
      final listenable = store.listenableFor('server');
      void listener() {}
      listenable.addListener(listener);
      listenable.removeListener(listener);
      store.pruneUnobserved();
      final replacement = store.listenableFor('server');
      await Future<void>.delayed(Duration.zero);
      expect(store.listenableFor('server'), same(replacement));

      replacement.addListener(listener);
      replacement.removeListener(listener);
      store.dispose();
      await Future<void>.delayed(Duration.zero);
      expect(store.retainedNotifierCount, 0);
    },
  );
}
