import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:meow_client/app/subscription_profile_import_controller.dart';
import 'package:meow_client/data/backup/etonify_backup_service.dart';
import 'package:meow_client/models/subscription.dart';

void main() {
  Subscription profile({
    required String id,
    required String name,
    required String url,
    int? sortOrder,
    String selectedProxyTag = '',
    List<Outbound> outbounds = const <Outbound>[],
  }) {
    return Subscription(
      id: id,
      name: name,
      url: url,
      sortOrder: sortOrder,
      selectedProxyTag: selectedProxyTag,
      outbounds: outbounds,
    );
  }

  test(
    'empty import does not touch persistence or refresh the client',
    () async {
      var loadCalls = 0;
      var saveCalls = 0;
      var appliedCalls = 0;
      final controller = SubscriptionProfileImportController(
        loadExisting: () async {
          loadCalls++;
          return const <Subscription>[];
        },
        save: (_) async => saveCalls++,
        onApplied: () async => appliedCalls++,
      );

      final result = await controller.apply(const <Subscription>[]);

      expect(result.subscriptions, isEmpty);
      expect(loadCalls, 0);
      expect(saveCalls, 0);
      expect(appliedCalls, 0);
    },
  );

  test('existing profile keeps identity, position and selected server', () {
    final existing = profile(
      id: 'stored-id',
      name: 'Stored',
      url: 'https://example.com/profile',
      sortOrder: 7,
      selectedProxyTag: 'stored-node',
    );
    final imported = profile(
      id: 'backup-id',
      name: 'Imported',
      url: 'https://example.com/profile',
    );

    final result = SubscriptionProfileImportController.merge(
      existing: [existing],
      imported: [imported],
    );

    expect(result.addedCount, 0);
    expect(result.updatedCount, 1);
    expect(result.subscriptions.single.id, 'stored-id');
    expect(result.subscriptions.single.sortOrder, 7);
    expect(result.subscriptions.single.selectedProxyTag, 'stored-node');
    expect(result.subscriptions.single.name, 'Imported');
  });

  test(
    'remote URL wins over a conflicting local ID and remaps chain targets',
    () {
      final a = profile(id: 'a', name: 'Local A', url: 'https://example.com/a');
      final b = profile(
        id: 'b',
        name: 'Local B',
        url: 'https://example.com/b',
        sortOrder: 3,
      );
      final result = SubscriptionProfileImportController.merge(
        existing: [a, b],
        imported: [
          b.copyWith(
            id: 'a',
            name: 'Restored B',
            proxyChains: const [
              SubscriptionProxyChain(
                tag: 'chain',
                name: 'Chain',
                targetTag: 'exit',
                detourTag: 'entry',
                targetSubscriptionId: 'a',
              ),
            ],
          ),
        ],
      );
      expect(result.addedCount, 0);
      expect(result.updatedCount, 1);
      expect(result.subscriptions.single.id, 'b');
      expect(result.subscriptions.single.sortOrder, 3);
      expect(
        result.subscriptions.single.proxyChains.single.targetSubscriptionId,
        'b',
      );
    },
  );

  test('unmatched remote URL cannot overwrite an unrelated profile ID', () {
    final a = profile(id: 'a', name: 'Local A', url: 'https://example.com/a');
    final result = SubscriptionProfileImportController.merge(
      existing: [a],
      imported: [a.copyWith(url: 'https://example.com/new')],
      generateId: () => 'new-id',
    );
    expect(result.addedCount, 1);
    expect(result.updatedCount, 0);
    expect(result.subscriptions.single.id, 'new-id');
  });

  test(
    'backup with one ID for unrelated profiles is rejected before writes',
    () async {
      final a = profile(id: 'a', name: 'A', url: 'https://example.com/a');
      final b = profile(id: 'a', name: 'B', url: 'https://example.com/b');
      var writes = 0;
      final controller = SubscriptionProfileImportController(
        loadExisting: () async => [a],
        save: (_) async => writes++,
        onApplied: () async {},
        generateId: () => 'new-id',
      );
      await expectLater(controller.apply([a, b]), throwsStateError);
      expect(writes, 0);
    },
  );

  test('an exact ID and URL match retains identity if URLs are duplicated', () {
    final a = profile(id: 'a', name: 'A', url: 'https://example.com/same');
    final b = profile(id: 'b', name: 'B', url: a.url);
    final result = SubscriptionProfileImportController.merge(
      existing: [a, b],
      imported: [a.copyWith(name: 'A restored')],
    );
    expect(result.subscriptions.single.id, 'a');
  });

  for (final name in ['config.txt', 'clipboard', 'QR']) {
    test('local imports named $name only match by profile ID', () {
      final url = 'meow-file://$name';
      final first = profile(id: 'a', name: 'First', url: url);
      final second = profile(id: 'b', name: 'Second', url: url);
      final restored = SubscriptionProfileImportController.merge(
        existing: const [],
        imported: [first, second],
      );
      expect(restored.addedCount, 2);
      expect(restored.subscriptions.map((p) => p.id), ['a', 'b']);

      final repeated = SubscriptionProfileImportController.merge(
        existing: [first],
        imported: [
          second,
          first.copyWith(name: 'New'),
        ],
      );
      expect(repeated.addedCount, 1);
      expect(repeated.updatedCount, 1);
      expect(repeated.subscriptions.map((p) => (p.id, p.name)), [
        ('b', 'Second'),
        ('a', 'New'),
      ]);
    });
  }

  test(
    'restore remaps own and later chain targets but keeps external ones',
    () {
      final owner = profile(id: 'a', name: 'A', url: 'https://example.com/a');
      final target = profile(id: 'b', name: 'B', url: 'https://example.com/b');
      final chains = [
        for (final id in ['a', 'b', 'external', ''])
          SubscriptionProxyChain(
            tag: 'chain-$id',
            name: 'Chain',
            targetTag: 'exit',
            detourTag: 'entry',
            targetSubscriptionId: id,
          ),
      ];
      final result = SubscriptionProfileImportController.merge(
        existing: [
          owner.copyWith(id: 'stored-a'),
          target.copyWith(id: 'stored-b'),
        ],
        imported: [
          owner.copyWith(proxyChains: chains),
          target,
        ],
      );
      expect(
        result.subscriptions.first.proxyChains.map(
          (c) => c.targetSubscriptionId,
        ),
        ['stored-a', 'stored-b', 'external', ''],
      );
      expect(chains.first.targetSubscriptionId, 'a');
    },
  );

  test('new profiles append after existing profiles in backup order', () {
    final result = SubscriptionProfileImportController.merge(
      existing: [
        profile(
          id: 'existing',
          name: 'Existing',
          url: 'https://example.com/existing',
          sortOrder: 12,
        ),
      ],
      imported: [
        profile(
          id: 'first',
          name: 'First',
          url: 'https://example.com/first',
          sortOrder: 1,
        ),
        profile(
          id: 'second',
          name: 'Second',
          url: 'https://example.com/second',
          sortOrder: 0,
        ),
      ],
    );

    expect(result.addedCount, 2);
    expect(result.updatedCount, 0);
    expect(result.subscriptions.map((item) => item.id), ['first', 'second']);
    expect(result.subscriptions.map((item) => item.sortOrder), [13, 14]);
  });

  test('duplicate imported identities are persisted once with latest data', () {
    final result = SubscriptionProfileImportController.merge(
      existing: const <Subscription>[],
      imported: [
        profile(
          id: 'duplicate',
          name: 'First value',
          url: 'https://example.com/duplicate',
        ),
        profile(
          id: 'duplicate',
          name: 'Latest value',
          url: 'https://example.com/duplicate',
        ),
      ],
    );

    expect(result.addedCount, 1);
    expect(result.updatedCount, 0);
    expect(result.subscriptions, hasLength(1));
    expect(result.subscriptions.single.name, 'Latest value');
    expect(result.subscriptions.single.sortOrder, 0);
  });

  test(
    'decoded backup applies profiles without mixing their servers',
    () async {
      const codec = EtonifyBackupService();
      final source = [
        profile(
          id: 'first',
          name: 'First profile',
          url: 'https://example.com/first',
          outbounds: const [
            Outbound(
              tag: 'first-node',
              name: 'First node',
              config: {'type': 'vless'},
            ),
          ],
        ),
        profile(
          id: 'second',
          name: 'Second profile',
          url: 'https://example.com/second',
          outbounds: const [
            Outbound(
              tag: 'second-node',
              name: 'Second node',
              config: {'type': 'trojan'},
            ),
          ],
        ),
      ];
      final encoded = codec.buildProfileExport(
        subscriptions: source,
        clientVersion: '0.3.0',
        encryption: EtonifyProfileEncryption.plain,
      );
      final decoded = codec.parseProfileExport(
        bytes: utf8.encode(encoded),
        currentClientVersion: '0.3.0',
      );
      final saved = <Subscription>[];
      var applied = false;
      final controller = SubscriptionProfileImportController(
        loadExisting: () async => const <Subscription>[],
        save: (subscription) async => saved.add(subscription),
        onApplied: () async => applied = true,
      );

      final result = await controller.apply(decoded.subscriptions);

      expect(result.addedCount, 2);
      expect(saved, hasLength(2));
      expect(saved[0].outbounds.single.tag, 'first-node');
      expect(saved[1].outbounds.single.tag, 'second-node');
      expect(applied, isTrue);
    },
  );
}
