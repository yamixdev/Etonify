import 'dart:async';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:meow_client/data/subscription/subscription_store.dart';
import 'package:meow_client/models/subscription.dart';
import 'package:meow_client/data/backup/etonify_backup_service.dart';
import 'dart:convert';
import 'support/windows_storage_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  late HttpServer server;
  var secondFails = false;
  var firstNode = 'first.test';
  var providerIntervals = <String, int>{};
  Completer<void>? started;
  Completer<void>? release;
  final overlappingRequests = <String, Completer<void>>{};
  final requestCounts = <String, int>{};
  Completer<void>? releaseOverlappingRequests;
  String node(String host) =>
      'vless://11111111-1111-4111-8111-111111111111@$host:443?security=tls&type=tcp#Same';
  setUpAll(() async {
    HttpOverrides.global = null;
    directory = await Directory.systemTemp.createTemp('sources');
    await bootstrapWindowsStorageFixture(directory);
    Hive.init(directory.path);
    await SubscriptionStore.init();
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      requestCounts.update(
        request.uri.path,
        (count) => count + 1,
        ifAbsent: () => 1,
      );
      final overlappingRequest = overlappingRequests[request.uri.path];
      if (overlappingRequest != null && !overlappingRequest.isCompleted) {
        overlappingRequest.complete();
        await releaseOverlappingRequests!.future;
      }
      final interval = providerIntervals[request.uri.path];
      if (interval != null) {
        request.response.headers.set('profile-update-interval', interval);
      }
      if (request.uri.path == '/two' && started != null) {
        started!.complete();
        await release!.future;
      }
      if (request.uri.path == '/two' && secondFails) {
        request.response.statusCode = 503;
      } else {
        request.response.write(
          node(request.uri.path == '/two' ? 'second.test' : firstNode),
        );
      }
      await request.response.close();
    });
  });
  tearDownAll(() async {
    await server.close(force: true);
    await Hive.close();
    await directory.delete(recursive: true);
  });
  String url(String path) => 'http://127.0.0.1:${server.port}/$path';

  test('only the first remote addition enables automatic refresh', () async {
    final local = (await SubscriptionStore.addFromContent(
      node('file.test'),
    )).subscription;
    expect(local.hasRefreshableSources, isFalse);
    expect(local.disableAutoUpdate, isTrue);
    final mixed = (await SubscriptionStore.addFromUrl(
      url('mixed'),
      targetProfileId: local.id,
    )).subscription;
    expect(mixed.disableAutoUpdate, isFalse);
    expect(mixed.nextAutoRefreshAtMillis(), isNotNull);
    await SubscriptionStore.updateMetadata(
      mixed.id,
      (profile) => profile.copyWith(disableAutoUpdate: true),
    );

    void expectDisabled() {
      final saved = SubscriptionStore.getMetadata(mixed.id)!;
      expect(saved.disableAutoUpdate, isTrue);
      expect(saved.nextAutoRefreshAtMillis(), isNull);
    }

    final remoteId = mixed.sources.last.id;
    expect(
      SubscriptionStore.getMetadata(mixed.id)!.hasRefreshableSources,
      isTrue,
    );
    await SubscriptionStore.refreshSource(mixed.id, remoteId);
    expectDisabled();
    await SubscriptionStore.setSourceEnabled(mixed.id, remoteId, false);
    expectDisabled();
    expect(
      SubscriptionStore.getMetadata(mixed.id)!.hasRefreshableSources,
      isFalse,
    );
    await SubscriptionStore.addFromUrl(
      url('mixed-two'),
      targetProfileId: mixed.id,
    );
    expectDisabled();
    expect(
      SubscriptionStore.getMetadata(mixed.id)!.hasRefreshableSources,
      isTrue,
    );
    await SubscriptionStore.setSourceEnabled(mixed.id, remoteId, true);
    expectDisabled();
    await SubscriptionStore.refresh(mixed.id);
    expectDisabled();
  });

  test(
    'scheduled refresh reuses an unchanged due source and leaves fresh sources alone',
    () async {
      final first = (await SubscriptionStore.addFromUrl(
        url('schedule-primary'),
      )).subscription;
      await SubscriptionStore.addFromUrl(
        url('schedule-secondary'),
        targetProfileId: first.id,
      );
      final before = SubscriptionStore.getMetadata(first.id)!;
      final secondary = before.sources.last;
      await SubscriptionStore.saveMetadata(
        before.copyWith(
          autoRefreshMinutes: 180,
          sources: [
            before.sources.first.copyWith(
              snapshot: before.sources.first.snapshot.copyWith(lastUpdated: 1),
            ),
            secondary,
          ],
        ),
      );

      final updated = await SubscriptionStore.refresh(
        first.id,
        onlyDueSources: true,
      );

      expect(requestCounts['/schedule-primary'], 2);
      expect(requestCounts['/schedule-secondary'], 1);
      expect(updated.sources.first.lastUpdated, greaterThan(1));
      expect(updated.sources.last.lastUpdated, secondary.lastUpdated);
      expect(updated.payloadRevision, before.payloadRevision);
      expect(updated.payloadGeneration, before.payloadGeneration);
      expect(
        (await SubscriptionStore.get(
          first.id,
        ))!.sources.first.snapshot.rawContent,
        isNotEmpty,
      );
    },
  );

  for (final overridden in [false, true]) {
    test(
      'primary source refresh honors provider interval unless manual override=$overridden',
      () async {
        providerIntervals = {
          '/interval-primary': 24,
          '/interval-secondary': 12,
        };
        final first = (await SubscriptionStore.addFromUrl(
          url('interval-primary'),
        )).subscription;
        final combined = (await SubscriptionStore.addFromUrl(
          url('interval-secondary'),
          targetProfileId: first.id,
        )).subscription;
        await SubscriptionStore.save(
          combined.copyWith(
            autoRefreshMinutes: overridden ? 180 : 1440,
            autoRefreshOverridden: overridden,
          ),
        );
        providerIntervals['/interval-primary'] = 1;
        final updated = await SubscriptionStore.refreshSource(
          first.id,
          'primary',
        );
        expect(updated.autoRefreshMinutes, overridden ? 180 : 60);
        expect(updated.autoRefreshOverridden, overridden);
        expect(updated.sources.first.snapshot.autoRefreshMinutes, 60);
        expect(
          (await SubscriptionStore.get(first.id))!.autoRefreshMinutes,
          overridden ? 180 : 60,
        );

        providerIntervals['/interval-secondary'] = 2;
        final secondary = await SubscriptionStore.refreshSource(
          first.id,
          combined.sources.last.id,
        );
        expect(secondary.autoRefreshMinutes, overridden ? 180 : 60);
        expect(secondary.sources.last.snapshot.autoRefreshMinutes, 120);
        providerIntervals = {};
      },
    );
  }

  test(
    'profile refresh overlaps downloads and publishes one metadata write',
    () async {
      final first = (await SubscriptionStore.addFromUrl(
        url('parallel-one'),
      )).subscription;
      final combined = (await SubscriptionStore.addFromUrl(
        url('two'),
        targetProfileId: first.id,
      )).subscription;
      final metadataChanges = <BoxEvent>[];
      final changes = Hive.box<dynamic>(
        'subscriptions_secure_v1',
      ).watch(key: first.id).listen(metadataChanges.add);
      final firstRequest = Completer<void>();
      final secondRequest = Completer<void>();
      final releaseRequests = Completer<void>();
      overlappingRequests
        ..['/parallel-one'] = firstRequest
        ..['/two'] = secondRequest;
      releaseOverlappingRequests = releaseRequests;
      final refresh = SubscriptionStore.refresh(first.id);
      try {
        await Future.wait([
          firstRequest.future,
          secondRequest.future,
        ]).timeout(const Duration(seconds: 3));
        expect(metadataChanges, isEmpty);
      } finally {
        releaseRequests.complete();
        overlappingRequests.clear();
        releaseOverlappingRequests = null;
        try {
          final updated = await refresh;
          expect(
            updated.sources.map((source) => source.id),
            combined.sources.map((source) => source.id),
          );
          expect(
            updated.sources.every((source) => source.lastAttempt > 0),
            isTrue,
          );
          expect(metadataChanges, hasLength(1));
        } finally {
          await changes.cancel();
        }
      }
    },
  );

  test(
    'profile refresh does not start queued sources after its budget expires',
    () async {
      final fixture = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final releaseSlow = Completer<void>();
      var block = false;
      final counts = <String, int>{};
      addTearDown(() async {
        if (!releaseSlow.isCompleted) releaseSlow.complete();
        await fixture.close(force: true);
      });
      fixture.listen((request) async {
        final path = request.uri.path;
        counts.update(path, (count) => count + 1, ifAbsent: () => 1);
        if (block && path != '/third') await releaseSlow.future;
        try {
          request.response.write(node('${path.substring(1)}.test'));
          await request.response.close();
        } catch (_) {
          // Requests which exceeded the shared budget may already be closed.
        }
      });
      String endpoint(String path) => 'http://127.0.0.1:${fixture.port}/$path';
      final profile = (await SubscriptionStore.addFromUrl(
        endpoint('first'),
      )).subscription;
      await SubscriptionStore.addFromUrl(
        endpoint('second'),
        targetProfileId: profile.id,
      );
      await SubscriptionStore.addFromUrl(
        endpoint('third'),
        targetProfileId: profile.id,
      );
      final before = (await SubscriptionStore.get(profile.id))!;
      block = true;
      final releaseTimer = Timer(
        const Duration(seconds: 3),
        () => releaseSlow.complete(),
      );
      try {
        await expectLater(
          SubscriptionStore.refresh(
            profile.id,
            operationTimeout: const Duration(seconds: 1),
          ),
          throwsA(isA<TimeoutException>()),
        );
        expect(releaseSlow.isCompleted, isFalse);
        expect(counts['/first'], 2);
        expect(counts['/second'], 2);
        expect(counts['/third'], 1);
        final after = (await SubscriptionStore.get(profile.id))!;
        expect(after.payloadRevision, before.payloadRevision);
        expect(
          after.outbounds.map((node) => node.tag),
          before.outbounds.map((node) => node.tag),
        );
      } finally {
        releaseTimer.cancel();
      }
    },
  );

  test('recording implicit primary failure preserves its payload', () async {
    final first = (await SubscriptionStore.addFromUrl(
      url('implicit-primary-failure'),
    )).subscription;
    expect(first.sources, isEmpty);
    await SubscriptionStore.recordSourceFailure(
      first.id,
      'primary',
      TimeoutException('provider timeout'),
    );

    final restored = (await SubscriptionStore.get(first.id))!;
    final source = restored.sources.single;
    expect(source.lastError, 'timeout');
    expect(source.snapshot.rawContent, first.rawContent);
    expect(
      source.snapshot.outbounds.single.config,
      first.outbounds.single.config,
    );
  });

  test(
    'legacy profile gains sources and refresh replaces only its own servers',
    () async {
      final first = (await SubscriptionStore.addFromUrl(
        url('one'),
      )).subscription;
      final oldTag = first.outbounds.single.tag;
      final added = (await SubscriptionStore.addFromUrl(
        url('two'),
        targetProfileId: first.id,
      )).subscription;
      expect(added.sources.length, 2);
      expect(added.outbounds.length, 2);
      expect(added.outbounds.map((o) => o.tag).toSet().length, 2);
      expect(added.outbounds.map((o) => o.tag), contains(oldTag));
      final restored = Subscription.fromMap(added.toMap());
      expect(restored.sources[1].snapshot.outbounds.length, 1);
      firstNode = 'replaced.test';
      secondFails = true;
      final updated = await SubscriptionStore.refresh(first.id);
      expect(updated.outbounds.length, 2);
      expect(
        updated.outbounds.map((o) => o.config['server']),
        containsAll(['replaced.test', 'second.test']),
      );
      expect(updated.sources[1].lastError, isNotNull);
      expect(updated.sources.first.lastError, isNull);
      secondFails = false;
      final again = await SubscriptionStore.refresh(first.id);
      expect(again.outbounds.length, 2);
      expect(again.sources[1].lastError, isNull);
      await expectLater(
        SubscriptionStore.addFromUrl(url('two'), targetProfileId: first.id),
        throwsStateError,
      );
      expect((await SubscriptionStore.get(first.id))!.sources.length, 2);
    },
  );

  test(
    'manual servers survive remote refresh and disabling a source is reversible',
    () async {
      final first = (await SubscriptionStore.addFromUrl(
        url('one'),
      )).subscription;
      final added = (await SubscriptionStore.addFromContent(
        node('manual.test'),
        targetProfileId: first.id,
      )).subscription;
      final localId = added.sources.last.id;
      expect((await SubscriptionStore.refresh(first.id)).outbounds.length, 2);
      expect(
        (await SubscriptionStore.setSourceEnabled(
          first.id,
          localId,
          false,
        )).outbounds.length,
        1,
      );
      expect(
        (await SubscriptionStore.setSourceEnabled(
          first.id,
          localId,
          true,
        )).outbounds.length,
        2,
      );
      expect(
        (await SubscriptionStore.removeSource(
          first.id,
          localId,
        )).outbounds.length,
        1,
      );
      await expectLater(
        SubscriptionStore.removeSource(first.id, 'primary'),
        throwsStateError,
      );
    },
  );

  test('reparse and encrypted backup retain every source payload', () async {
    final first = (await SubscriptionStore.addFromUrl(url('one'))).subscription;
    final added = (await SubscriptionStore.addFromContent(
      node('manual.test'),
      targetProfileId: first.id,
    )).subscription;
    final reparsed = await SubscriptionStore.reparseFromRaw(first.id);
    expect(reparsed.outbounds.length, 2);
    const service = EtonifyBackupService();
    final export = service.buildProfileExport(
      subscriptions: [reparsed],
      clientVersion: '0.3.11',
      encryption: EtonifyProfileEncryption.encrypted,
      password: 'test-password',
    );
    final restored = service
        .parseProfileExport(
          bytes: utf8.encode(export),
          currentClientVersion: '0.3.11',
          password: 'test-password',
        )
        .subscriptions
        .single;
    expect(restored.sources.length, 2);
    expect(
      restored.sources.last.snapshot.rawContent,
      added.sources.last.snapshot.rawContent,
    );
    expect(
      restored.sources.last.snapshot.outbounds.single.config['server'],
      'manual.test',
    );
  });

  test(
    'primary request edits update source metadata and survive refresh',
    () async {
      final first = (await SubscriptionStore.addFromUrl(
        url('one'),
      )).subscription;
      await SubscriptionStore.addFromContent(
        node('manual.test'),
        targetProfileId: first.id,
      );
      await SubscriptionStore.updateMetadata(
        first.id,
        (p) => p.copyWith(
          url: url('three'),
          info: (p.info ?? const SubscriptionInfo()).copyWith(
            customUserAgent: 'source-agent',
          ),
        ),
      );
      final before = (await SubscriptionStore.get(first.id))!;
      expect(before.sources.first.url, url('three'));
      expect(
        before.sources.first.snapshot.info!.customUserAgent,
        'source-agent',
      );
      final updated = await SubscriptionStore.refreshSource(
        first.id,
        'primary',
      );
      expect(updated.url, url('three'));
      expect(updated.info!.customUserAgent, 'source-agent');
      expect(updated.outbounds.length, 2);
    },
  );

  test('late response never restores a removed source', () async {
    final first = (await SubscriptionStore.addFromUrl(url('one'))).subscription;
    final added = (await SubscriptionStore.addFromUrl(
      url('two'),
      targetProfileId: first.id,
    )).subscription;
    started = Completer<void>();
    release = Completer<void>();
    final refresh = SubscriptionStore.refreshSource(
      first.id,
      added.sources.last.id,
    );
    final failed = expectLater(refresh, throwsStateError);
    await started!.future;
    await SubscriptionStore.removeSource(first.id, added.sources.last.id);
    release!.complete();
    await failed;
    started = null;
    release = null;
    final remaining = (await SubscriptionStore.get(first.id))!;
    expect(remaining.sources.length, 1);
    expect(remaining.outbounds.length, 1);
  });

  test(
    'primary interval change does not reject an in-flight secondary refresh',
    () async {
      providerIntervals = {'/concurrent-primary': 24, '/two': 12};
      final first = (await SubscriptionStore.addFromUrl(
        url('concurrent-primary'),
      )).subscription;
      final added = (await SubscriptionStore.addFromUrl(
        url('two'),
        targetProfileId: first.id,
      )).subscription;
      started = Completer<void>();
      release = Completer<void>();
      final secondary = SubscriptionStore.refreshSource(
        first.id,
        added.sources.last.id,
      );
      final completed = expectLater(secondary, completes);
      await started!.future;
      providerIntervals['/concurrent-primary'] = 1;
      await SubscriptionStore.refreshSource(first.id, 'primary');
      release!.complete();
      await completed;
      started = null;
      release = null;
      providerIntervals = {};
      final stored = (await SubscriptionStore.get(first.id))!;
      expect(stored.autoRefreshMinutes, 60);
      expect(stored.sources.last.lastError, isNull);
      expect(stored.sources.last.snapshot.autoRefreshMinutes, 720);
    },
  );
}
