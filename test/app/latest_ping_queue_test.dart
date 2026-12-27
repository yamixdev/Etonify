import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:hive_ce/src/backend/vm/storage_backend_vm.dart';
import 'package:hive_ce/src/box/box_base_impl.dart';
import 'package:meow_client/app/coordinators/latest_ping_queue.dart';
import 'package:meow_client/data/local/secure_hive_storage.dart';
import 'package:meow_client/data/subscription/subscription_store.dart';
import 'package:meow_client/models/subscription.dart';

import '../support/windows_storage_fixture.dart';

class _DelayedWriteFailure extends Fake implements RandomAccessFile {
  _DelayedWriteFailure(this.delegate);
  final RandomAccessFile delegate;
  final entered = Completer<void>();
  final release = Completer<void>();

  @override
  Future<RandomAccessFile> flush() => delegate.flush();

  @override
  Future<RandomAccessFile> writeFrom(
    List<int> buffer, [
    int start = 0,
    int? end,
  ]) async {
    if (!entered.isCompleted) {
      entered.complete();
      await release.future;
      throw const FileSystemException('Injected delayed write failure');
    }
    return delegate.writeFrom(buffer, start, end);
  }

  @override
  Future<RandomAccessFile> setPosition(int position) =>
      delegate.setPosition(position);
  @override
  Future<RandomAccessFile> truncate(int length) => delegate.truncate(length);
  @override
  Future<int> length() => delegate.length();
  @override
  Future<void> close() => delegate.close();
}

const _profile = Subscription(
  id: 'ping-race',
  name: 'Ping race',
  url: 'https://provider.example/sub',
  outbounds: [
    Outbound(
      tag: 'overlap',
      name: 'Overlap',
      config: {'type': 'vless', 'server': 'one.example'},
    ),
    Outbound(
      tag: 'old-only',
      name: 'Old only',
      config: {'type': 'vless', 'server': 'two.example'},
    ),
  ],
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'failed older write never overwrites newer flushed tag, but retries non-overlap',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'etonify-ping-retry-',
      );
      addTearDown(() async {
        await SubscriptionStore.close();
        await Hive.close();
        await directory.delete(recursive: true);
      });
      await bootstrapWindowsStorageFixture(directory);
      Hive.init(directory.path);
      await SubscriptionStore.init();
      await SubscriptionStore.save(_profile);
      final keys = {
        for (final node in _profile.outbounds)
          node.tag: SubscriptionStore.outboundIdentityKey(node.config),
      };
      final queue = LatestPingQueue();
      void enqueue(String tag, int ping) => queue.add(
        profileId: _profile.id,
        profileToken: SubscriptionStore.latestPingWriteToken(_profile.id),
        tag: tag,
        outboundKey: keys[tag]!,
        ping: ping,
      );
      final failures = <Object>[];
      Future<void> persist(List<PendingLatestPing> entries) async {
        try {
          await SubscriptionStore.saveLatestPingsInBackground(
            _profile.id,
            {for (final entry in entries) entry.tag: entry.ping},
            expectedProfileToken: entries.first.profileToken,
            expectedOutboundKeys: {
              for (final entry in entries) entry.tag: entry.outboundKey,
            },
          );
          queue.complete(entries);
        } catch (error) {
          failures.add(error);
          queue.retry(entries);
        }
      }

      final blocks =
          await Hive.openLazyBox<dynamic>(
                'subscription_latest_ping_blocks_secure_v2',
                encryptionCipher: SecureHiveStorage.cipher,
              )
              as BoxBaseImpl<dynamic>;
      // ignore: invalid_use_of_protected_member
      final backend = blocks.backend as StorageBackendVm;
      final originalFile = backend.writeRaf;
      final fault = _DelayedWriteFailure(originalFile);
      backend.writeRaf = fault;
      try {
        enqueue('overlap', 10);
        enqueue('old-only', 20);
        final first = persist(
          queue.drain(
            SubscriptionStore.isCurrentLatestPingWriteToken,
          )[_profile.id]!,
        );
        await fault.entered.future.timeout(const Duration(seconds: 5));
        enqueue('overlap', 90);
        final second = persist(
          queue.drain(
            SubscriptionStore.isCurrentLatestPingWriteToken,
          )[_profile.id]!,
        );
        expect(queue.contains(_profile.id, 'overlap'), isFalse);
        fault.release.complete();
        await Future.wait([first, second]);
        expect(failures, [isA<FileSystemException>()]);
        final beforeRetry = (await SubscriptionStore.get(_profile.id))!;
        expect(beforeRetry.outbounds.first.info.latestPing, 90);
        final finalFlush = queue.drain(
          SubscriptionStore.isCurrentLatestPingWriteToken,
        )[_profile.id];
        expect(finalFlush!.map((entry) => entry.tag), ['old-only']);
        await persist(finalFlush);
        expect(failures, hasLength(1));
        final stored = (await SubscriptionStore.get(_profile.id))!;
        final pings = {
          for (final node in stored.outbounds) node.tag: node.info.latestPing,
        };
        expect(pings, {'overlap': 90, 'old-only': 20});
      } finally {
        if (!fault.release.isCompleted) fault.release.complete();
        backend.writeRaf = originalFile;
      }
    },
  );
  test('an older failure cannot requeue after the newer write completes', () {
    final queue = LatestPingQueue();
    final token = Object();
    void enqueue(int ping) => queue.add(
      profileId: 'p',
      profileToken: token,
      tag: 'tag',
      outboundKey: 'key',
      ping: ping,
    );
    List<PendingLatestPing> drain() =>
        queue.drain((_, candidate) => identical(candidate, token))['p']!;
    enqueue(10);
    final old = drain();
    enqueue(90);
    final recent = drain();
    queue.complete(recent);
    expect(queue.retry(old), isFalse);
    expect(queue.drain((_, _) => true), isEmpty);
  });

  test('a tag separator cannot alias a different profile and tag', () {
    final queue = LatestPingQueue();
    for (final (profile, tag) in [
      ('one', 'two\nthree'),
      ('one\ntwo', 'three'),
    ]) {
      queue.add(
        profileId: profile,
        profileToken: Object(),
        tag: tag,
        outboundKey: 'key',
        ping: 8,
      );
    }
    final batches = queue.drain((_, _) => true);
    expect(batches.keys, ['one', 'one\ntwo']);
    expect(batches['one']!.single.tag, 'two\nthree');
  });

  test(
    'matching profile IDs and tags remain isolated by newest incarnation',
    () {
      final queue = LatestPingQueue();
      final originalToken = Object();
      final replacementToken = Object();
      final otherToken = Object();
      void enqueue(String profileId, Object token, int ping) => queue.add(
        profileId: profileId,
        profileToken: token,
        tag: 'tag',
        outboundKey: 'same-key',
        ping: ping,
      );
      enqueue('reused', originalToken, 10);
      enqueue('other', otherToken, 20);
      final old = queue.drain((_, _) => true);
      enqueue('reused', replacementToken, 90);
      final replacement = queue.drain(
        (_, candidate) => identical(candidate, replacementToken),
      );
      queue.complete(replacement['reused']!);
      expect(queue.retry(old['reused']!), isFalse);
      expect(queue.retry(old['other']!), isTrue);
      expect(
        queue
            .drain((_, candidate) => identical(candidate, otherToken))['other']!
            .single
            .ping,
        20,
      );
      enqueue('reused', originalToken, 10);
      expect(
        queue.drain((_, candidate) => identical(candidate, replacementToken)),
        isEmpty,
      );
    },
  );

  test(
    'a latest failed value retains bounded automatic retries and final flush',
    () {
      final queue = LatestPingQueue();
      final token = Object();
      void enqueue(int ping) => queue.add(
        profileId: 'p',
        profileToken: token,
        tag: 'tag',
        outboundKey: 'key',
        ping: ping,
      );
      List<PendingLatestPing> drain() =>
          queue.drain((_, candidate) => identical(candidate, token))['p']!;
      enqueue(10);
      for (var retries = 0; retries <= 3; retries++) {
        final batch = drain();
        expect(batch.single.retries, retries);
        expect(queue.retry(batch), retries < 3);
      }
      expect(queue.contains('p', 'tag'), isTrue);
      final retained = drain();
      expect(retained.single.retries, 4);
      expect(retained.single.ping, 10);
      queue.complete(retained);
      expect(queue.drain((_, _) => true), isEmpty);
      enqueue(90);
      final fresh = drain();
      expect(fresh.single.retries, 0);
      expect(fresh.single.ping, 90);
      expect(queue.retry(fresh), isTrue);
    },
  );
}
