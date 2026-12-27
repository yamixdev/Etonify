import 'dart:async';
import 'dart:collection';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import 'package:meow_client/app/latency_coordinator.dart';
import 'package:meow_client/app/startup_url_test_handoff.dart';
import 'package:meow_client/logging/app_log_store.dart';
import 'package:meow_client/singbox/libbox_capabilities.dart';

const _testPolicy = LatencyUiPolicy(
  rpcAckTimeout: Duration(milliseconds: 80),
  initialEventTimeout: Duration(milliseconds: 60),
  eventInactivityTimeout: Duration(milliseconds: 25),
  hardWatchdog: Duration(milliseconds: 500),
);

void main() {
  for (final reversed in [false, true]) {
    test(
      '1000 grouped results settle only on the last distinct tag (reverse=$reversed)',
      () async {
        final tags = List.generate(1000, (i) => 'server-$i');
        final order = reversed ? tags.reversed.toList() : tags;
        final coordinator = _coordinator(
          runTest: (_) async {},
          expectedTags: () => tags,
        );
        addTearDown(coordinator.dispose);
        final finished = coordinator.runFull(reason: 'manual');
        final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
        bool record(String tag, int time) => coordinator.handleGroupEvent(
          tag: tag,
          timeSeconds: time,
          available: true,
        );
        for (final tag in order.take(order.length - 1)) {
          expect(record(tag, now), isTrue);
        }
        expect(record(order.first, now), isFalse);
        expect(record(order.first, now + 1), isTrue);
        expect(record('not-in-this-sweep', now), isFalse);
        expect(coordinator.isRunning, isTrue);
        expect(record(order.last, now), isTrue);
        expect(coordinator.isRunning, isFalse);
        expect(await finished, isTrue);
      },
    );
  }

  test(
    'a rejected provisional native result is missing again in the group snapshot',
    () async {
      final coordinator = _coordinator(
        runTest: (_) async {},
        expectedTags: () => ['a', 'b'],
        capabilities: _v3Capabilities,
      );
      addTearDown(coordinator.dispose);
      final finished = coordinator.runFull(reason: 'manual');
      final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      expect(
        coordinator.handleCoreResult(
          tag: 'a',
          sessionId: 7,
          revision: 1,
          available: true,
        ),
        isTrue,
      );
      expect(
        coordinator.handleCoreSession(
          sessionId: 8,
          groupTag: 'select',
          targetTag: '',
          mode: 'manual',
          state: 'running',
          terminalReason: '',
          available: 0,
        ),
        isTrue,
      );
      expect(
        coordinator.handleGroupEvent(
          tag: 'b',
          timeSeconds: now,
          available: false,
        ),
        isTrue,
      );
      expect(coordinator.isRunning, isTrue);
      expect(
        coordinator.handleGroupEvent(
          tag: 'a',
          timeSeconds: now,
          available: true,
        ),
        isTrue,
      );
      expect(await finished, isTrue);
    },
  );

  test(
    'manual row checks run up to the configured limit and reuse taps',
    () async {
      final requests = <LatencyTestRequest>[];
      final coordinator = _coordinator(
        runTest: (request) async => requests.add(request),
        concurrency: () => 2,
        capabilities: _v3Capabilities,
      );
      addTearDown(coordinator.dispose);

      Future<bool> tap(String tag) =>
          coordinator.runTarget(targetOutboundTag: tag, reason: 'manual_row');
      final a = tap('a');
      final b = tap('b');
      final c = tap('c');
      final repeat = tap('c');
      final d = tap('d');
      await Future<void>.delayed(Duration.zero);
      expect(requests.map((request) => request.targetOutboundTag), ['a', 'b']);
      expect(coordinator.isChecking('c'), isTrue);

      coordinator.handleCoreResult(
        tag: 'a',
        sessionId: 1,
        revision: 1,
        available: true,
      );
      await Future<void>.delayed(Duration.zero);
      expect(requests.map((request) => request.targetOutboundTag), [
        'a',
        'b',
        'c',
      ]);
      expect(await a, isTrue);
      expect(coordinator.isChecking('b'), isTrue);

      coordinator.cancel();
      expect(await Future.wait([b, c, repeat, d]), everyElement(isFalse));
      expect(coordinator.isChecking('c'), isFalse);
      expect(coordinator.isChecking('d'), isFalse);
    },
  );
  test(
    'exclusions filter full checks and prevent excluded targeted checks',
    () async {
      final requests = <LatencyTestRequest>[];
      final coordinator = _coordinator(
        expectedTags: () => ['proxy-1', 'allowed'],
        excludedTags: () => ['proxy-1'],
        runTest: (request) async {
          requests.add(request);
          throw PlatformException(code: 'controlled_dispatch_failure');
        },
      );
      addTearDown(coordinator.dispose);
      expect(
        await coordinator.runTarget(
          targetOutboundTag: 'proxy-1',
          reason: 'test',
        ),
        isFalse,
      );
      expect(requests, isEmpty);
      await coordinator.runFull(reason: 'test');
      expect(requests.single.includeOutboundTags, ['allowed']);
      expect(requests.single.priorityOutboundTag, isEmpty);
    },
  );

  test(
    'all excluded never falls back to a profile wide native sweep',
    () async {
      var dispatches = 0;
      final coordinator = _coordinator(
        expectedTags: () => ['proxy-1'],
        excludedTags: () => ['proxy-1'],
        runTest: (_) async {
          dispatches++;
        },
      );
      addTearDown(coordinator.dispose);
      expect(await coordinator.runFull(reason: 'test'), isFalse);
      expect(
        await coordinator.runFull(
          reason: 'test',
          includeOutboundTags: ['proxy-1'],
        ),
        isFalse,
      );
      expect(dispatches, 0);
    },
  );
  test(
    'startup reprepare sees released coordinator and dispatches original coverage',
    () async {
      final requests = <LatencyTestRequest>[];
      var prepares = 0;
      late LatencyCoordinator coordinator;
      coordinator = _coordinator(
        capabilities: _v3Capabilities,
        runTest: (request) async {
          requests.add(request);
          if (requests.length == 1) {
            throw PlatformException(code: 'startup_lease_expired');
          }
          coordinator.handleCoreSession(
            sessionId: 8,
            groupTag: 'select',
            targetTag: '',
            mode: 'manual',
            state: 'running',
            terminalReason: '',
            available: 0,
          );
          for (final (index, tag) in request.includeOutboundTags.indexed) {
            coordinator.handleCoreResult(
              tag: tag,
              sessionId: 8,
              revision: 18 + index,
              available: true,
            );
          }
          coordinator.handleCoreSession(
            sessionId: 8,
            groupTag: 'select',
            targetTag: '',
            mode: 'manual',
            state: 'completed',
            terminalReason: 'completed',
            available: 2,
          );
        },
      );
      addTearDown(coordinator.dispose);
      final result = await runStartupUrlTestHandoff(
        runtimeGeneration: 7,
        networkGeneration: 3,
        coveredTags: ['leaf', 'other'],
        prepare: (tags) async {
          expect(coordinator.canStartSession, isTrue);
          expect(tags, ['leaf', 'other']);
          prepares++;
          return {
            'valid': true,
            'runtimeGeneration': 7,
            'networkGeneration': 3,
            'borrowedTag': '',
            'startupLeaseToken': prepares,
          };
        },
        isCurrent: () => true,
        runRemaining: (tags, token) => coordinator.runFull(
          reason: 'runtime_diagnostics_ready',
          includeOutboundTags: tags,
          startupLeaseToken: token,
        ),
      );
      expect(result, isTrue);
      expect(prepares, 2);
      expect(requests.map((request) => request.startupLeaseToken), [1, 2]);
      expect(requests.map((request) => request.includeOutboundTags), [
        ['leaf', 'other'],
        ['leaf', 'other'],
      ]);
    },
  );

  test(
    'expired parallel startup target releases only its own reservation',
    () async {
      final coordinator = _coordinator(
        capabilities: _v3Capabilities,
        runTest: (request) async {
          if (request.targetOutboundTag.isNotEmpty) {
            throw PlatformException(code: 'startup_lease_expired');
          }
        },
      );
      addTearDown(coordinator.dispose);
      final full = coordinator.runFull(reason: 'periodic', mode: 'background');
      await Future<void>.delayed(Duration.zero);
      await expectLater(
        coordinator.runTarget(
          targetOutboundTag: 'proxy-1',
          reason: 'startup',
          startupLeaseToken: 42,
        ),
        throwsA(isA<StartupUrlTestLeaseExpired>()),
      );
      expect(coordinator.isRunning, isTrue);
      expect(coordinator.hasActiveTargetCheck('proxy-1'), isFalse);
      coordinator.cancel();
      expect(await full, isFalse);
    },
  );
  for (final targeted in [false, true]) {
    test(
      'startup expiry propagates only after ${targeted ? "target" : "full"} cleanup',
      () async {
        final requests = <LatencyTestRequest>[];
        final coordinator = _coordinator(
          capabilities: _v3Capabilities,
          runTest: (request) async {
            requests.add(request);
            throw PlatformException(code: 'startup_lease_expired');
          },
        );
        addTearDown(coordinator.dispose);
        final attempt = targeted
            ? coordinator.runTarget(
                targetOutboundTag: 'proxy-1',
                reason: 'startup',
                startupLeaseToken: 42,
              )
            : coordinator.runFull(reason: 'startup', startupLeaseToken: 42);
        await expectLater(attempt, throwsA(isA<StartupUrlTestLeaseExpired>()));
        expect(requests.single.startupLeaseToken, 42);
        expect(coordinator.isRunning, isFalse);
        expect(coordinator.canStartSession, isTrue);
        expect(coordinator.hasActiveTargetCheck('proxy-1'), isFalse);
        // An ordinary/manual diagnostic still has the existing boolean failure contract.
        expect(await coordinator.runFull(reason: 'manual'), isFalse);
        expect(requests.last.startupLeaseToken, 0);
      },
    );
  }
  for (final (reason, expected) in [
    ('manual', true),
    ('offline_manual', true),
    ('manual_group', false),
    ('manual_active_fallback', false),
    ('periodic', false),
  ]) {
    test('only user full sweeps own header progress ($reason)', () async {
      final coordinator = _coordinator(runTest: (_) async {});
      addTearDown(coordinator.dispose);
      final result = coordinator.runFull(reason: reason);
      expect(coordinator.isCurrentSessionUserSweep, expected);
      coordinator.cancel();
      expect(coordinator.isCurrentSessionUserSweep, isFalse);
      await result;
    });
  }
  group('concrete group checks', () {
    late List<LatencyTestRequest> requests;
    late Set<String> fresh;
    late Set<String> available;
    late LatencyCoordinator coordinator;

    setUp(() {
      requests = [];
      fresh = {'a'};
      available = {'a'};
      coordinator = _coordinator(
        runTest: (request) async => requests.add(request),
        expectedTags: () => const ['a', 'b', 'outside'],
        capabilities: _v3Capabilities,
      );
    });
    tearDown(() => coordinator.dispose());

    Future<bool> check({bool force = false, bool Function()? isCurrent}) =>
        coordinator.runMembers(
          tags: const ['a', 'b', 'a'],
          reason: force ? 'manual_group' : 'automatic_selected_group',
          force: force,
          hasFreshResult: fresh.contains,
          isAvailable: available.contains,
          isCurrent: isCurrent ?? () => true,
        );

    void finish(int id, Iterable<String> tags, {bool success = true}) {
      coordinator.handleCoreSession(
        sessionId: id,
        groupTag: 'select',
        targetTag: '',
        mode: 'manual',
        state: 'running',
        terminalReason: '',
        available: 0,
      );
      for (final tag in tags) {
        fresh.add(tag);
        if (success) available.add(tag);
        coordinator.handleCoreResult(
          tag: tag,
          sessionId: id,
          revision: id,
          available: success,
        );
      }
      coordinator.handleCoreSession(
        sessionId: id,
        groupTag: 'select',
        targetTag: '',
        mode: 'manual',
        state: 'completed',
        terminalReason: 'completed',
        available: success ? tags.length : 0,
      );
    }

    test(
      'selection reuses fresh results and only tests missing leaves',
      () async {
        final result = check();
        await Future<void>.delayed(Duration.zero);
        expect(requests.single.includeOutboundTags, ['b']);
        finish(1, ['b']);
        expect(await result, isTrue);
      },
    );

    test('fresh complete group does not dispatch another test', () async {
      fresh.add('b');
      expect(await check(), isTrue);
      expect(requests, isEmpty);
    });

    test(
      'manual group tests all unique leaves despite cached results',
      () async {
        fresh.add('b');
        final result = check(force: true);
        await Future<void>.delayed(Duration.zero);
        expect(requests.single.includeOutboundTags, ['a', 'b']);
        finish(1, ['a', 'b']);
        expect(await result, isTrue);
      },
    );

    test('joins a full sweep without duplicating probes', () async {
      final sweep = coordinator.runFull(reason: 'periodic');
      final result = check(force: true);
      await Future<void>.delayed(Duration.zero);
      expect(requests, hasLength(1));
      finish(1, ['a', 'b', 'outside']);
      expect(await sweep, isTrue);
      expect(await result, isTrue);
      expect(requests, hasLength(1));
    });

    for (final cancel in [false, true]) {
      test(
        'group joins a pending parallel target after full sweep (cancel=$cancel)',
        () async {
          final sweep = coordinator.runFull(reason: 'periodic');
          await Future<void>.delayed(Duration.zero);
          final target = coordinator.runTarget(
            targetOutboundTag: 'a',
            reason: 'manual_tap',
            force: true,
          );
          await target;
          final result = check(force: true);
          finish(1, ['b', 'outside']);
          await sweep;
          await Future<void>.delayed(Duration.zero);
          expect(coordinator.hasActiveTargetCheck('a'), isTrue);
          expect(requests, hasLength(2));
          if (cancel) {
            coordinator.cancel();
            expect(await result, isFalse);
          } else {
            fresh.add('a');
            available.add('a');
            expect(
              coordinator.handleCoreResult(
                tag: 'a',
                sessionId: 2,
                revision: 2,
                available: true,
              ),
              isTrue,
            );
            expect(await result, isTrue);
          }
          expect(requests, hasLength(2));
        },
      );
    }

    test(
      'manual group reruns finished members but joins still pending probes',
      () async {
        final sweep = coordinator.runFull(reason: 'periodic');
        await Future<void>.delayed(Duration.zero);
        coordinator.handleCoreSession(
          sessionId: 1,
          groupTag: 'select',
          targetTag: '',
          mode: 'manual',
          state: 'running',
          terminalReason: '',
          available: 0,
        );
        coordinator.handleCoreResult(
          tag: 'a',
          sessionId: 1,
          revision: 1,
          available: true,
        );
        final result = check(force: true);
        finish(1, ['a', 'b', 'outside']);
        await sweep;
        await Future<void>.delayed(Duration.zero);
        expect(requests, hasLength(2));
        expect(requests.last.includeOutboundTags, ['a']);
        finish(2, ['a']);
        expect(await result, isTrue);
      },
    );

    test(
      'partial running sweep is followed only by uncovered members',
      () async {
        final sweep = coordinator.runFull(
          reason: 'manual_other_group',
          includeOutboundTags: ['a'],
        );
        final result = check(force: true);
        await Future<void>.delayed(Duration.zero);
        finish(1, ['a']);
        expect(await sweep, isTrue);
        await Future<void>.delayed(Duration.zero);
        expect(requests, hasLength(2));
        expect(requests.last.includeOutboundTags, ['b']);
        finish(2, ['b']);
        expect(await result, isTrue);
      },
    );

    test('cancel prevents delayed follow-up tests', () async {
      final sweep = coordinator.runFull(
        reason: 'manual_other_group',
        includeOutboundTags: ['a'],
      );
      final result = check();
      await Future<void>.delayed(Duration.zero);
      coordinator.cancel();
      expect(await sweep, isFalse);
      expect(await result, isFalse);
      expect(requests, hasLength(1));
    });

    test(
      'selection or network context change prevents delayed follow-up',
      () async {
        var current = true;
        final sweep = coordinator.runFull(
          reason: 'manual_other_group',
          includeOutboundTags: ['a'],
        );
        final result = check(isCurrent: () => current);
        await Future<void>.delayed(Duration.zero);
        current = false;
        finish(1, ['a']);
        await sweep;
        expect(await result, isFalse);
        expect(requests, hasLength(1));
      },
    );

    test(
      'unavailable complete group is not reported as a working choice',
      () async {
        fresh.add('b');
        available.clear();
        expect(await check(), isFalse);
        expect(requests, isEmpty);
      },
    );
  });

  testWidgets('targeted check reads only its own baseline in a large profile', (
    tester,
  ) async {
    final baselineTime = DateTime.now().millisecondsSinceEpoch ~/ 1000 - 60;
    final times = _ObservedEventTimes({
      for (var i = 0; i < 3000; i++) 'proxy-$i': baselineTime,
    });
    var countReads = 0;
    final requests = <LatencyTestRequest>[];
    final coordinator = _coordinator(
      runTest: (request) async => requests.add(request),
      eventBaselineTimes: () => times,
      outboundCount: () {
        countReads++;
        return 3000;
      },
      capabilities: LibboxCapabilities.parseOrLegacy(
        '{"api_version":1,"supports_targeted_url_test":true}',
      ),
    );
    addTearDown(coordinator.dispose);
    final result = coordinator.runTarget(
      targetOutboundTag: 'proxy-2',
      reason: 'manual_active',
    );
    await tester.pump();
    expect(requests.single.targetOutboundTag, 'proxy-2');
    expect(times.bulkReads, 0);
    expect(countReads, 0);
    expect(
      coordinator.handleGroupEvent(
        tag: 'proxy-2',
        timeSeconds: baselineTime,
        available: true,
      ),
      isFalse,
    );
    // The captured target timestamp must still be a snapshot, not a live map.
    final resultTime = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    times['proxy-2'] = resultTime + 10;
    expect(
      coordinator.handleGroupEvent(
        tag: 'proxy-2',
        timeSeconds: resultTime,
        available: true,
      ),
      isTrue,
    );
    expect(await result, isTrue);
  });

  test(
    'parallel target publishes a local change without rebuilding a full sweep',
    () async {
      final changes = <String>[];
      final sessionChanges = <bool>[];
      final coordinator = LatencyCoordinator(
        runTest: (_) async {},
        isConnected: () => true,
        isForeground: () => true,
        activeOutboundTag: () => 'active',
        testUrl: () => 'https://example.com/generate_204',
        outboundCount: () => 3000,
        timeoutSeconds: () => 15,
        concurrency: () => 8,
        expectedTags: () => const ['active', 'other'],
        capabilities: _v3Capabilities,
        onSessionChanged: (running, _, _) => sessionChanges.add(running),
        onTargetCheckChanged: changes.add,
      );
      addTearDown(coordinator.dispose);
      final full = coordinator.runFull(reason: 'manual');
      await Future<void>.delayed(Duration.zero);
      coordinator.handleCoreSession(
        sessionId: 10,
        groupTag: 'select',
        targetTag: '',
        mode: 'manual',
        state: 'running',
        terminalReason: '',
        available: 0,
      );
      await coordinator.runTarget(
        targetOutboundTag: 'active',
        reason: 'manual_active',
      );
      expect(sessionChanges, [true]);
      expect(changes, ['active']);
      expect(coordinator.hasActiveTargetCheck('active'), isTrue);
      coordinator.handleCoreResult(
        tag: 'active',
        sessionId: 11,
        revision: 1,
        available: true,
      );
      expect(changes, ['active', 'active']);
      expect(sessionChanges, [true]);
      expect(coordinator.hasActiveTargetCheck('active'), isFalse);
      expect(coordinator.isRunning, isTrue);
      coordinator.cancel();
      expect(await full, isFalse);
      expect(sessionChanges, [true, false]);
    },
  );

  test('offline manual sweep is not cancelled with automatic checks', () async {
    final coordinator = _coordinator(
      runTest: (_) async {},
      capabilities: _v3Capabilities,
    );
    addTearDown(coordinator.dispose);
    final sweep = coordinator.runFull(reason: 'offline_manual');
    await Future<void>.delayed(Duration.zero);

    coordinator.cancelAutomaticSession();

    expect(coordinator.isRunning, isTrue);
    expect(coordinator.isCurrentSessionManual, isTrue);
    coordinator.cancel();
    expect(await sweep, isFalse);
  });

  test(
    'subscription apply waits for the full sweep even in background',
    () async {
      var foreground = true;
      final coordinator = _coordinator(
        runTest: (_) async {},
        capabilities: _v3Capabilities,
        isForeground: () => foreground,
        expectedTags: () => const ['a', 'b'],
      );
      addTearDown(coordinator.dispose);
      final sweep = coordinator.runFull(reason: 'manual');
      await Future<void>.delayed(Duration.zero);
      coordinator.handleCoreSession(
        sessionId: 7,
        groupTag: 'select',
        targetTag: '',
        mode: 'manual',
        state: 'running',
        terminalReason: '',
        available: 0,
      );
      var applyAllowed = false;
      final wait = coordinator.waitForCurrentSession().then((_) {
        applyAllowed = true;
      });
      foreground = false;
      coordinator.handleCoreResult(
        tag: 'a',
        sessionId: 7,
        revision: 1,
        available: true,
      );
      await Future<void>.delayed(Duration.zero);
      expect(coordinator.isRunning, isTrue);
      expect(applyAllowed, isFalse);

      coordinator.handleCoreSession(
        sessionId: 7,
        groupTag: 'select',
        targetTag: '',
        mode: 'manual',
        state: 'completed',
        terminalReason: 'completed',
        available: 1,
      );
      expect(await sweep, isTrue);
      await wait;
      expect(applyAllowed, isTrue);
    },
  );

  test(
    'validated startup borrow accepts the native leaf before groups arrive',
    () {
      final coordinator = _coordinator(
        runTest: (_) async {},
        capabilities: _v3Capabilities,
      );
      addTearDown(coordinator.dispose);
      expect(
        coordinator.handleCoreResult(
          tag: 'native-leaf-B',
          sessionId: 41,
          revision: 9,
          available: true,
          borrowedStartupResult: true,
        ),
        isTrue,
      );
      expect(coordinator.isRunning, isFalse);
      expect(
        coordinator.handleCoreResult(
          tag: 'native-leaf-B',
          sessionId: 41,
          revision: 9,
          available: true,
          borrowedStartupResult: true,
        ),
        isFalse,
      );
    },
  );

  test('native notification probe updates only the selected server', () {
    final coordinator = _coordinator(
      runTest: (_) async {},
      capabilities: _v3Capabilities,
    );
    addTearDown(coordinator.dispose);

    expect(
      coordinator.handleCoreResult(
        tag: 'proxy-1',
        sessionId: 41,
        revision: 9,
        available: true,
      ),
      isTrue,
    );
    expect(coordinator.isRunning, isFalse);
    expect(
      coordinator.handleCoreResult(
        tag: 'proxy-1',
        sessionId: 41,
        revision: 9,
        available: true,
      ),
      isFalse,
    );
    expect(
      coordinator.handleCoreResult(
        tag: 'another-proxy',
        sessionId: 42,
        revision: 10,
        available: true,
      ),
      isFalse,
    );
  });

  test('native notification probe is ignored after VPN disconnects', () {
    final coordinator = _coordinator(
      runTest: (_) async {},
      isConnected: () => false,
      capabilities: _v3Capabilities,
    );
    addTearDown(coordinator.dispose);

    expect(
      coordinator.handleCoreResult(
        tag: 'proxy-1',
        sessionId: 41,
        revision: 9,
        available: true,
      ),
      isFalse,
    );
  });

  test(
    'notification result does not advance a concurrent full sweep',
    () async {
      final coordinator = _coordinator(
        runTest: (_) async {},
        expectedTags: () => const ['proxy-1', 'another-proxy'],
        capabilities: _v3Capabilities,
      );
      addTearDown(coordinator.dispose);

      final full = coordinator.runFull(reason: 'manual');
      await Future<void>.delayed(Duration.zero);
      expect(
        coordinator.handleCoreSession(
          sessionId: 10,
          groupTag: 'select',
          targetTag: '',
          mode: 'manual',
          state: 'running',
          terminalReason: '',
          available: 0,
        ),
        isTrue,
      );
      expect(
        coordinator.handleCoreResult(
          tag: 'proxy-1',
          sessionId: 11,
          revision: 5,
          available: true,
        ),
        isTrue,
      );
      expect(coordinator.isChecking('proxy-1'), isTrue);
      coordinator.cancel();
      expect(await full, isFalse);
    },
  );

  test(
    'resumed full test requests only pending tags with handoff identity',
    () async {
      final requests = <LatencyTestRequest>[];
      final coordinator = _coordinator(
        runTest: (request) async => requests.add(request),
        expectedTags: () => ['already-tested', 'pending'],
        capabilities: _v3Capabilities,
      );
      addTearDown(coordinator.dispose);

      final result = coordinator.runFull(
        reason: 'vpn_handoff',
        includeOutboundTags: ['pending'],
        logicalSessionId: 'manual-42',
        physicalNetworkEpoch: 7,
      );
      await Future<void>.delayed(Duration.zero);
      expect(requests.single.includeOutboundTags, ['pending']);
      expect(requests.single.logicalSessionId, 'manual-42');
      expect(requests.single.physicalNetworkEpoch, 7);
      expect(coordinator.isChecking('already-tested'), isFalse);
      expect(coordinator.isChecking('pending'), isTrue);
      coordinator.cancel();
      expect(await result, isFalse);
    },
  );

  test(
    'full session accepts partial results and executes targeted probe with force',
    () async {
      final calls = <LatencyTestRequest>[];
      final coordinator = _coordinator(
        runTest: (request) async {
          calls.add(request);
        },
        expectedTags: () => ['a', 'b', 'c'],
        capabilities: LibboxCapabilities.parseOrLegacy('''{
        "api_version": 2, "core_version": "1.14.0",
        "supports_targeted_url_test": true,
        "supports_url_test_queue_priority": true
      }'''),
      );
      addTearDown(coordinator.dispose);
      final full = coordinator.runFull(reason: 'test');
      await Future<void>.delayed(Duration.zero);
      final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      coordinator.handleGroupEvent(tag: 'a', timeSeconds: now, available: true);
      expect(coordinator.isChecking('a'), isFalse);
      expect(coordinator.isChecking('b'), isTrue);
      expect(coordinator.isRunning, isTrue);
      await coordinator.runTarget(targetOutboundTag: 'c', reason: 'tap');
      expect(calls, hasLength(2));
      expect(calls.last.targetOutboundTag, 'c');
      expect(calls.last.force, isTrue);
      coordinator.handleGroupEvent(
        tag: 'c',
        timeSeconds: now,
        available: false,
      );
      expect(coordinator.isChecking('c'), isFalse);
      await coordinator.runTarget(targetOutboundTag: 'c', reason: 'repeat');
      expect(calls, hasLength(3));
      expect(calls.last.targetOutboundTag, 'c');
      coordinator.handleGroupEvent(tag: 'b', timeSeconds: now, available: true);
      expect(await full, isTrue);
    },
  );

  test(
    'unknown expected tags stop checking each proxy as its result arrives',
    () async {
      final coordinator = _coordinator(
        runTest: (_) async {},
        expectedTags: () => const <String>[],
      );
      addTearDown(coordinator.dispose);

      final result = coordinator.runFull(reason: 'manual');
      await Future<void>.delayed(Duration.zero);

      expect(coordinator.isChecking('proxy-a'), isTrue);
      expect(coordinator.isChecking('proxy-b'), isTrue);

      final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;

      expect(
        coordinator.handleGroupEvent(
          tag: 'proxy-a',
          timeSeconds: now,
          available: true,
        ),
        isTrue,
      );

      expect(coordinator.isChecking('proxy-a'), isFalse);
      expect(coordinator.isChecking('proxy-b'), isTrue);
      expect(coordinator.isRunning, isTrue);

      coordinator.cancel();
      expect(await result, isFalse);
    },
  );

  test(
    'parallel targeted check executes concurrently during full session without blocking',
    () async {
      final calls = <LatencyTestRequest>[];
      final coordinator = _coordinator(
        runTest: (request) async => calls.add(request),
        expectedTags: () => ['p-1', 'p-2', 'p-active'],
        capabilities: LibboxCapabilities.parseOrLegacy('''{
        "api_version": 2, "core_version": "1.14.0",
        "supports_targeted_url_test": true,
        "supports_url_test_queue_priority": true
      }'''),
      );
      addTearDown(coordinator.dispose);

      final fullFuture = coordinator.runFull(reason: 'test_all');
      await Future<void>.delayed(Duration.zero);
      expect(coordinator.isRunning, isTrue);
      expect(coordinator.isChecking('p-active'), isTrue);

      final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      coordinator.handleGroupEvent(
        tag: 'p-active',
        timeSeconds: now,
        available: true,
      );
      expect(coordinator.isChecking('p-active'), isFalse);
      expect(coordinator.isRunning, isTrue);

      final targetOk = await coordinator.runTarget(
        targetOutboundTag: 'p-active',
        reason: 'manual_active',
      );
      expect(targetOk, isTrue);
      expect(calls, hasLength(2));
      expect(calls.last.targetOutboundTag, 'p-active');
      expect(coordinator.isChecking('p-active'), isTrue);

      coordinator.handleGroupEvent(
        tag: 'p-active',
        timeSeconds: now + 1,
        available: true,
      );
      expect(coordinator.isChecking('p-active'), isFalse);
      expect(coordinator.isRunning, isTrue);

      coordinator.handleGroupEvent(
        tag: 'p-1',
        timeSeconds: now + 1,
        available: true,
      );
      coordinator.handleGroupEvent(
        tag: 'p-2',
        timeSeconds: now + 1,
        available: true,
      );
      expect(await fullFuture, isTrue);
      expect(coordinator.isRunning, isFalse);
    },
  );

  test(
    'automatic target joins full queue without forcing a duplicate',
    () async {
      final calls = <LatencyTestRequest>[];
      final coordinator = _coordinator(
        runTest: (request) async => calls.add(request),
        expectedTags: () => const ['active', 'other'],
        capabilities: LibboxCapabilities.parseOrLegacy('''{
        "api_version": 2,
        "supports_targeted_url_test": true,
        "supports_url_test_queue_priority": true
      }'''),
      );
      addTearDown(coordinator.dispose);
      final full = coordinator.runFull(reason: 'manual');
      await Future<void>.delayed(Duration.zero);

      expect(
        await coordinator.runTarget(
          targetOutboundTag: 'active',
          reason: 'automatic_selected',
          force: false,
        ),
        isTrue,
      );
      expect(calls, hasLength(2));
      expect(calls.last.force, isFalse);
      coordinator.cancel();
      await full;
    },
  );

  test('unrelated group events cannot complete a targeted session', () async {
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final coordinator = _coordinator(
      runTest: (_) async {},
      expectedTags: () => const ['target'],
      capabilities: LibboxCapabilities.parseOrLegacy('''{
        "api_version": 2, "core_version": "1.14.0",
        "supports_targeted_url_test": true
      }'''),
    );
    addTearDown(coordinator.dispose);

    final result = coordinator.runTarget(
      targetOutboundTag: 'target',
      reason: 'test',
    );
    await Future<void>.delayed(Duration.zero);

    expect(
      coordinator.handleGroupEvent(
        tag: 'unrelated',
        timeSeconds: now + 1,
        available: true,
      ),
      isFalse,
    );
    expect(coordinator.isRunning, isTrue);

    coordinator.handleGroupEvent(
      tag: 'target',
      timeSeconds: now + 1,
      available: true,
    );
    expect(await result, isTrue);
  });

  test('parallel target captures its own latest event baseline', () async {
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    var baseline = <String, int>{'target': now};
    final coordinator = _coordinator(
      runTest: (_) async {},
      expectedTags: () => const ['target', 'other'],
      eventBaselineTimes: () => baseline,
      capabilities: LibboxCapabilities.parseOrLegacy('''{
        "api_version": 2, "core_version": "1.14.0",
        "supports_targeted_url_test": true,
        "supports_url_test_queue_priority": true
      }'''),
    );
    addTearDown(coordinator.dispose);

    unawaited(coordinator.runFull(reason: 'all'));
    await Future<void>.delayed(Duration.zero);
    baseline = <String, int>{'target': now + 5};
    expect(
      await coordinator.runTarget(
        targetOutboundTag: 'target',
        reason: 'manual',
      ),
      isTrue,
    );

    expect(
      coordinator.handleGroupEvent(
        tag: 'target',
        timeSeconds: now + 1,
        available: true,
      ),
      isFalse,
    );
    expect(coordinator.isChecking('target'), isTrue);
    expect(
      coordinator.handleGroupEvent(
        tag: 'target',
        timeSeconds: now + 6,
        available: true,
      ),
      isTrue,
    );
    expect(coordinator.isChecking('target'), isFalse);
  });
  testWidgets('missing expected results release the session before watchdog', (
    tester,
  ) async {
    final coordinator = _coordinator(
      runTest: (_) async {},
      expectedTags: () => ['never-reached'],
      outboundCount: () => 900,
      timeoutSeconds: () => 1,
      uiPolicy: const LatencyUiPolicy(hardWatchdog: Duration(seconds: 125)),
    );
    addTearDown(coordinator.dispose);
    final result = coordinator.runFull(reason: 'no events');
    await tester.pump();
    await tester.pump(const Duration(seconds: 5));
    expect(coordinator.isChecking('never-reached'), isTrue);
    await tester.pump(const Duration(seconds: 15));
    expect(coordinator.isRunning, isFalse);
    expect(await result, isFalse);
    expect(coordinator.isChecking('never-reached'), isFalse);
  });

  test(
    'manual session event run releases when the core stays silent',
    () async {
      final coordinator = _coordinator(
        runTest: (_) async {},
        expectedTags: () => const ['a', 'b'],
        capabilities: _v3Capabilities,
        uiPolicy: const LatencyUiPolicy(
          rpcAckTimeout: Duration(milliseconds: 20),
          initialEventTimeout: Duration(milliseconds: 20),
          eventInactivityTimeout: Duration(milliseconds: 20),
          hardWatchdog: Duration(milliseconds: 60),
        ),
      );
      addTearDown(coordinator.dispose);

      // The core acknowledges the URLTest and then emits nothing, for example
      // because the service reloaded mid-test. Without a watchdog the session
      // would report isRunning forever and block every automatic check.
      final result = coordinator.runFull(reason: 'manual');
      await Future<void>.delayed(const Duration(milliseconds: 150));

      expect(coordinator.isRunning, isFalse);
      expect(await result, isFalse);
    },
  );

  test(
    'manual exhaustive sweep stays active while results keep arriving',
    () async {
      final coordinator = _coordinator(
        runTest: (_) async {},
        expectedTags: () => const ['a', 'b', 'c'],
        capabilities: _v3Capabilities,
        uiPolicy: const LatencyUiPolicy(
          rpcAckTimeout: Duration(milliseconds: 20),
          initialEventTimeout: Duration(milliseconds: 20),
          eventInactivityTimeout: Duration(milliseconds: 20),
          hardWatchdog: Duration(milliseconds: 180),
        ),
      );
      addTearDown(coordinator.dispose);

      final completed = coordinator.runFull(reason: 'manual');
      await Future<void>.delayed(Duration.zero);
      coordinator.handleCoreSession(
        sessionId: 3,
        groupTag: 'select',
        targetTag: '',
        mode: 'manual',
        state: 'running',
        terminalReason: '',
        available: 0,
      );
      await Future<void>.delayed(const Duration(milliseconds: 110));
      coordinator.handleCoreResult(
        tag: 'a',
        sessionId: 3,
        revision: 1,
        available: true,
      );
      await Future<void>.delayed(const Duration(milliseconds: 110));
      coordinator.handleCoreResult(
        tag: 'b',
        sessionId: 3,
        revision: 2,
        available: true,
      );
      expect(coordinator.isRunning, isTrue);
      coordinator.handleCoreSession(
        sessionId: 3,
        groupTag: 'select',
        targetTag: '',
        mode: 'manual',
        state: 'completed',
        terminalReason: 'completed',
        available: 2,
      );
      expect(await completed, isTrue);
    },
  );

  test(
    '900 queued proxies keep checking across gaps between batches',
    () async {
      final tags = List.generate(900, (index) => 'proxy-$index');
      final coordinator = _coordinator(
        runTest: (_) async {},
        expectedTags: () => tags,
        outboundCount: () => tags.length,
      );
      addTearDown(coordinator.dispose);
      final result = coordinator.runFull(reason: 'large subscription');
      expect(tags.every(coordinator.isChecking), isTrue);
      expect(coordinator.isChecking('excluded-proxy'), isFalse);

      // The queue must outlive both the first-event and inactivity heuristics.
      await Future<void>.delayed(const Duration(milliseconds: 90));
      expect(coordinator.isChecking(tags.last), isTrue);
      final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      coordinator.handleGroupEvent(
        tag: tags.first,
        timeSeconds: now,
        available: true,
      );
      coordinator.handleGroupEvent(
        tag: tags[1],
        timeSeconds: now,
        available: false,
      );
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(coordinator.isRunning, isTrue);
      expect(coordinator.isChecking(tags.first), isFalse);
      expect(coordinator.isChecking(tags[1]), isFalse);
      expect(coordinator.isChecking(tags.last), isTrue);
      coordinator.cancel();
      expect(await result, isFalse);
      expect(tags.any(coordinator.isChecking), isFalse);
    },
  );

  test(
    'deadline releases untested queue without fabricating success',
    () async {
      final coordinator = _coordinator(
        runTest: (_) async {},
        expectedTags: () => ['never-reached'],
      );
      addTearDown(coordinator.dispose);
      expect(await coordinator.runFull(reason: 'deadline'), isFalse);
      expect(coordinator.isChecking('never-reached'), isFalse);
      expect(coordinator.isRunning, isFalse);
    },
  );

  test('bundled core capabilities do not advertise unsupported controls', () {
    const capabilities = LibboxCapabilities.bundledLegacy;

    expect(capabilities.supportsTargetedUrlTest, isFalse);
    expect(capabilities.supportsUrlTestTimeout, isFalse);
    expect(capabilities.supportsUrlTestConcurrency, isFalse);
    expect(capabilities.supportsUrlTestDeadline, isFalse);
    expect(capabilities.supportsUrlTestForce, isFalse);
    expect(
      capabilities.urlTestCompletionModel,
      UrlTestCompletionModel.groupEvents,
    );
  });

  test('targeted session checks only the selected concrete outbound', () async {
    final requests = <LatencyTestRequest>[];
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final coordinator = _coordinator(
      runTest: (request) async => requests.add(request),
      capabilities: LibboxCapabilities.parseOrLegacy(
        '{"api_version":1,"supports_targeted_url_test":true}',
      ),
    );
    addTearDown(coordinator.dispose);

    final result = coordinator.runTarget(
      targetOutboundTag: 'proxy-2',
      reason: 'home',
    );
    await Future<void>.delayed(Duration.zero);

    expect(requests, hasLength(1));
    expect(requests.single.groupTag, 'select');
    expect(requests.single.targetOutboundTag, 'proxy-2');
    expect(requests.single.priorityOutboundTag, 'proxy-2');
    expect(requests.single.concurrency, 1);
    expect(coordinator.kind, LatencySessionKind.targeted);
    expect(coordinator.isChecking('proxy-2'), isTrue);
    expect(coordinator.isChecking('proxy-1'), isFalse);
    expect(
      coordinator.handleGroupEvent(
        tag: 'proxy-2',
        timeSeconds: now,
        available: true,
      ),
      isTrue,
    );
    expect(await result, isTrue);
  });

  test(
    'manual checks use configured and core-bounded URLTest limits',
    () async {
      final requests = <LatencyTestRequest>[];
      final coordinator = _coordinator(
        runTest: (request) async => requests.add(request),
        outboundCount: () => 10,
        timeoutSeconds: () => 7,
        concurrency: () => 3,
      );
      addTearDown(coordinator.dispose);

      final result = coordinator.runFull(reason: 'manual');
      await Future<void>.delayed(Duration.zero);

      expect(requests, hasLength(1));
      expect(requests.single.timeoutMillis, 7000);
      expect(requests.single.concurrency, 3);
      // 4 batches * 7000ms + 10000ms headroom = 38000ms
      expect(requests.single.deadlineMillis, 38000);
      coordinator.cancel();
      expect(await result, isFalse);

      final boundedRequests = <LatencyTestRequest>[];
      final boundedCoordinator = _coordinator(
        runTest: (request) async => boundedRequests.add(request),
        outboundCount: () => 1000,
        timeoutSeconds: () => 90,
        concurrency: () => 99,
      );
      addTearDown(boundedCoordinator.dispose);

      final boundedResult = boundedCoordinator.runFull(reason: 'bounded');
      await Future<void>.delayed(Duration.zero);

      expect(boundedRequests.single.timeoutMillis, 30000);
      expect(boundedRequests.single.concurrency, 16);
      expect(boundedRequests.single.deadlineMillis, 1800000);
      boundedCoordinator.cancel();
      expect(await boundedResult, isFalse);
    },
  );

  test(
    'RPC acceptance without fresh events does not fabricate success',
    () async {
      var completed = false;
      final coordinator = _coordinator(runTest: (_) async {});
      addTearDown(coordinator.dispose);

      final result = coordinator.runFull(reason: 'manual').then((value) {
        completed = true;
        return value;
      });
      await Future<void>.delayed(Duration.zero);

      expect(coordinator.isRunning, isTrue);
      expect(coordinator.phase, LatencySessionPhase.collectingEvents);
      expect(completed, isFalse);

      await Future<void>.delayed(const Duration(milliseconds: 15));
      expect(completed, isFalse);
      expect(await result, isFalse);
      expect(coordinator.isRunning, isFalse);
    },
  );

  test('only fresh per-tag events extend a running session', () async {
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final coordinator = _coordinator(
      runTest: (_) async {},
      eventBaselineTimes: () => <String, int>{
        'proxy-1': now,
        'proxy-2': now - 5,
      },
    );
    addTearDown(coordinator.dispose);

    final result = coordinator.runFull(reason: 'manual');
    await Future<void>.delayed(Duration.zero);

    expect(
      coordinator.handleGroupEvent(
        tag: 'proxy-1',
        timeSeconds: now,
        available: true,
      ),
      isFalse,
    );
    expect(
      coordinator.handleGroupEvent(
        tag: 'proxy-2',
        timeSeconds: now,
        available: true,
      ),
      isTrue,
    );
    expect(
      coordinator.handleGroupEvent(
        tag: 'proxy-2',
        timeSeconds: now,
        available: true,
      ),
      isFalse,
    );
    expect(await result, isTrue);
  });

  test('all expected terminal results settle immediately', () async {
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final coordinator = _coordinator(
      runTest: (_) async {},
      expectedTags: () => const <String>{'proxy-1', 'proxy-2'},
    );
    addTearDown(coordinator.dispose);

    var completed = false;
    final result = coordinator.runFull(reason: 'manual').then((value) {
      completed = true;
      return value;
    });
    await Future<void>.delayed(Duration.zero);

    expect(coordinator.isChecking('proxy-1'), isTrue);
    expect(coordinator.isChecking('proxy-2'), isTrue);
    expect(coordinator.isChecking('not-expected'), isFalse);
    expect(coordinator.shouldIgnoreGroupResult('proxy-1', now - 1), isTrue);
    expect(
      coordinator.shouldIgnoreGroupResult('not-expected', now - 1),
      isFalse,
    );

    expect(
      coordinator.handleGroupEvent(
        tag: 'proxy-1',
        timeSeconds: now,
        available: true,
      ),
      isTrue,
    );
    expect(coordinator.isChecking('proxy-1'), isFalse);
    expect(coordinator.isChecking('proxy-2'), isTrue);
    expect(coordinator.shouldIgnoreGroupResult('proxy-1', now), isTrue);
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(completed, isFalse);
    expect(
      coordinator.handleGroupEvent(
        tag: 'proxy-2',
        timeSeconds: now,
        available: true,
      ),
      isTrue,
    );
    expect(await result, isTrue);
    expect(completed, isTrue);
    expect(coordinator.isChecking('proxy-2'), isFalse);
  });

  test(
    'a second request is not queued while a session is collecting',
    () async {
      final coordinator = _coordinator(runTest: (_) async {});
      addTearDown(coordinator.dispose);

      final first = coordinator.runFull(reason: 'manual');
      await Future<void>.delayed(Duration.zero);
      expect(await coordinator.runFull(reason: 'manual_repeat'), isFalse);

      final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      expect(
        coordinator.handleGroupEvent(
          tag: 'proxy-1',
          timeSeconds: now,
          available: true,
        ),
        isTrue,
      );
      expect(await first, isTrue);
    },
  );

  test(
    'native command timeout ends UI without starting another command',
    () async {
      final blocker = Completer<void>();
      var calls = 0;
      final coordinator = _coordinator(
        runTest: (_) {
          calls++;
          return blocker.future;
        },
      );
      addTearDown(coordinator.dispose);

      expect(await coordinator.runFull(reason: 'manual'), isFalse);
      expect(coordinator.isRunning, isFalse);
      expect(
        await coordinator.runFull(reason: 'repeat_after_ui_timeout'),
        isFalse,
      );
      expect(calls, 1);

      blocker.complete();
      await Future<void>.delayed(Duration.zero);
    },
  );

  test('unavailable terminal results never fabricate success', () async {
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final coordinator = _coordinator(
      runTest: (_) async {},
      expectedTags: () => const <String>{'proxy-1', 'proxy-2'},
    );
    addTearDown(coordinator.dispose);

    final result = coordinator.runFull(reason: 'manual');
    await Future<void>.delayed(Duration.zero);

    coordinator.handleGroupEvent(
      tag: 'proxy-1',
      timeSeconds: now,
      available: false,
    );
    coordinator.handleGroupEvent(
      tag: 'proxy-2',
      timeSeconds: now,
      available: false,
    );

    expect(await result, isFalse);
  });

  test('a mixed terminal batch succeeds when one proxy has a delay', () async {
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final coordinator = _coordinator(
      runTest: (_) async {},
      expectedTags: () => const <String>{'proxy-1', 'proxy-2'},
    );
    addTearDown(coordinator.dispose);

    final result = coordinator.runFull(reason: 'manual');
    await Future<void>.delayed(Duration.zero);

    coordinator.handleGroupEvent(
      tag: 'proxy-1',
      timeSeconds: now,
      available: false,
    );
    coordinator.handleGroupEvent(
      tag: 'proxy-2',
      timeSeconds: now,
      available: true,
    );

    expect(await result, isTrue);
  });

  test('does not start tests in background or while disconnected', () async {
    var connected = false;
    var foreground = true;
    var calls = 0;
    final coordinator = _coordinator(
      runTest: (_) async => calls++,
      isConnected: () => connected,
      isForeground: () => foreground,
    );
    addTearDown(coordinator.dispose);

    expect(await coordinator.runFull(reason: 'disconnected'), isFalse);
    connected = true;
    foreground = false;
    expect(await coordinator.runFull(reason: 'background'), isFalse);
    expect(calls, 0);
  });

  test('late RPC completion from an old runtime is discarded', () async {
    final blocker = Completer<void>();
    var operationGeneration = 1;
    final coordinator = _coordinator(
      runTest: (_) => blocker.future,
      operationGeneration: () => operationGeneration,
    );
    addTearDown(coordinator.dispose);

    final result = coordinator.runFull(reason: 'old_runtime');
    await Future<void>.delayed(Duration.zero);
    operationGeneration++;
    blocker.complete();

    expect(await result, isFalse);
    expect(coordinator.isRunning, isFalse);
  });

  test('manual cancellation waits for the native command lane', () async {
    final blocker = Completer<void>();
    final coordinator = _coordinator(runTest: (_) => blocker.future);
    addTearDown(coordinator.dispose);

    final active = coordinator.runFull(reason: 'manual');
    await Future<void>.delayed(Duration.zero);
    var waitFinished = false;
    final wait = coordinator.cancelAndWait().then((_) => waitFinished = true);
    await Future<void>.delayed(Duration.zero);
    expect(waitFinished, isFalse);
    expect(coordinator.canStartSession, isFalse);

    blocker.complete();
    await wait;
    expect(await active, isFalse);
    expect(waitFinished, isTrue);
    expect(coordinator.canStartSession, isTrue);
  });

  test(
    'full check uses the root selector for complete subscription coverage',
    () async {
      final requests = <LatencyTestRequest>[];
      final coordinator = _coordinator(
        runTest: (request) async => requests.add(request),
      );
      addTearDown(coordinator.dispose);

      unawaited(coordinator.runFull(reason: 'test'));
      await Future<void>.delayed(Duration.zero);
      expect(requests, hasLength(1));
      expect(requests.single.groupTag, 'select');
    },
  );

  test(
    'URLTest v3 publishes progressive results and settles on status',
    () async {
      final requests = <LatencyTestRequest>[];
      final coordinator = _coordinator(
        runTest: (request) async => requests.add(request),
        expectedTags: () => const ['a', 'b'],
        capabilities: _v3Capabilities,
      );
      addTearDown(coordinator.dispose);

      final completed = coordinator.runFull(reason: 'manual');
      await Future<void>.delayed(Duration.zero);
      expect(requests.single.mode, 'manual');
      expect(requests.single.deadlineMillis, 0);
      expect(coordinator.isChecking('a'), isTrue);

      expect(
        coordinator.handleCoreSession(
          sessionId: 4,
          groupTag: 'select',
          targetTag: '',
          mode: 'manual',
          state: 'running',
          terminalReason: '',
          available: 0,
        ),
        isTrue,
      );
      expect(
        coordinator.handleCoreResult(
          tag: 'a',
          sessionId: 3,
          revision: 9,
          available: true,
        ),
        isFalse,
      );
      expect(
        coordinator.handleCoreResult(
          tag: 'a',
          sessionId: 4,
          revision: 10,
          available: true,
        ),
        isTrue,
      );
      expect(coordinator.isChecking('a'), isFalse);
      expect(coordinator.isRunning, isTrue);
      // A duplicate revision cannot revive or overwrite the row.
      expect(
        coordinator.handleCoreResult(
          tag: 'a',
          sessionId: 4,
          revision: 10,
          available: false,
        ),
        isFalse,
      );
      coordinator.handleCoreSession(
        sessionId: 4,
        groupTag: 'select',
        targetTag: '',
        mode: 'manual',
        state: 'completed',
        terminalReason: 'completed',
        available: 1,
      );
      expect(await completed, isTrue);
    },
  );

  test('URLTest v3 background work is bounded and cancellable', () async {
    final requests = <LatencyTestRequest>[];
    final cancellations = <String>[];
    final coordinator = LatencyCoordinator(
      runTest: (request) async => requests.add(request),
      cancelTest: (group, target) async => cancellations.add('$group|$target'),
      isConnected: () => true,
      isForeground: () => true,
      activeOutboundTag: () => 'a',
      testUrl: () => '',
      outboundCount: () => 5000,
      timeoutSeconds: () => 15,
      concurrency: () => 10,
      capabilities: _v3Capabilities,
      onSessionChanged: (_, _, _) {},
      uiPolicy: _testPolicy,
    );
    addTearDown(coordinator.dispose);

    final completed = coordinator.runFull(
      reason: 'startup',
      mode: 'background',
    );
    await Future<void>.delayed(Duration.zero);
    expect(requests.single.mode, 'background');
    expect(requests.single.concurrency, 10);
    expect(requests.single.deadlineMillis, 1800000);
    coordinator.cancel();
    await Future<void>.delayed(Duration.zero);
    expect(cancellations, ['select|']);
    expect(await completed, isFalse);
  });

  test(
    'background deadline dynamically scales for large subscription',
    () async {
      final requests = <LatencyTestRequest>[];
      final coordinator = LatencyCoordinator(
        runTest: (request) async => requests.add(request),
        isConnected: () => true,
        isForeground: () => true,
        activeOutboundTag: () => 'a',
        testUrl: () => '',
        outboundCount: () => 215,
        timeoutSeconds: () => 6,
        concurrency: () => 10,
        capabilities: _v3Capabilities,
        onSessionChanged: (_, _, _) {},
        uiPolicy: _testPolicy,
      );
      addTearDown(coordinator.dispose);

      final completed = coordinator.runFull(
        reason: 'startup',
        mode: 'background',
      );
      await Future<void>.delayed(Duration.zero);
      expect(requests.single.mode, 'background');
      expect(requests.single.concurrency, 10);
      // 22 batches * 6000ms + 22000ms headroom = 154000ms (> 120s old cap)
      expect(requests.single.deadlineMillis, 154000);
      coordinator.cancel();
      await completed;
    },
  );

  test(
    'background session watchdog never outlives its configured hard limit',
    () async {
      const policy = LatencyUiPolicy(
        rpcAckTimeout: Duration(milliseconds: 80),
        initialEventTimeout: Duration(milliseconds: 60),
        eventInactivityTimeout: Duration(milliseconds: 25),
        hardWatchdog: Duration(milliseconds: 50),
      );
      final coordinator = LatencyCoordinator(
        runTest: (_) async {},
        isConnected: () => true,
        isForeground: () => true,
        activeOutboundTag: () => 'a',
        testUrl: () => '',
        outboundCount: () => 1,
        timeoutSeconds: () => 1,
        concurrency: () => 1,
        capabilities: _v3Capabilities,
        onSessionChanged: (_, _, _) {},
        uiPolicy: policy,
      );
      addTearDown(coordinator.dispose);

      final completed = coordinator.runFull(
        reason: 'startup',
        mode: 'background',
      );

      expect(
        await completed.timeout(const Duration(milliseconds: 500)),
        isFalse,
      );
      expect(coordinator.isRunning, isFalse);
    },
  );

  test(
    'runFull defaults to exhaustive manual mode and supports automatic session cancellation',
    () async {
      final requests = <LatencyTestRequest>[];
      final cancellations = <String>[];
      final coordinator = LatencyCoordinator(
        runTest: (request) async => requests.add(request),
        cancelTest: (group, target) async =>
            cancellations.add('$group|$target'),
        isConnected: () => true,
        isForeground: () => true,
        activeOutboundTag: () => 'a',
        testUrl: () => '',
        outboundCount: () => 100,
        timeoutSeconds: () => 5,
        concurrency: () => 10,
        capabilities: _v3Capabilities,
        onSessionChanged: (_, _, _) {},
        uiPolicy: _testPolicy,
      );
      addTearDown(coordinator.dispose);

      final autoCompleted = coordinator.runFull(reason: 'connect');
      await Future<void>.delayed(Duration.zero);
      expect(requests.single.mode, 'manual');
      expect(requests.single.deadlineMillis, 0);
      expect(coordinator.isCurrentSessionAutomatic, isTrue);
      expect(coordinator.isCurrentSessionManual, isFalse);

      coordinator.cancelAutomaticSession();
      expect(await autoCompleted, isFalse);
      expect(coordinator.isRunning, isFalse);

      requests.clear();
      final manualCompleted = coordinator.runFull(reason: 'manual_button');
      await Future<void>.delayed(Duration.zero);
      expect(requests.single.mode, 'manual');
      expect(coordinator.isCurrentSessionManual, isTrue);
      expect(coordinator.isCurrentSessionAutomatic, isFalse);

      // cancelAutomaticSession should NOT cancel manual session
      coordinator.cancelAutomaticSession();
      expect(coordinator.isRunning, isTrue);
      coordinator.cancel();
      expect(await manualCompleted, isFalse);
    },
  );

  test(
    'full session continues while forced target completes independently with a distinct sessionId',
    () async {
      final requests = <LatencyTestRequest>[];
      final coordinator = _coordinator(
        runTest: (request) async => requests.add(request),
        expectedTags: () => const ['server-1', 'server-2'],
        capabilities: _v3Capabilities,
      );
      addTearDown(coordinator.dispose);

      final fullCompleted = coordinator.runFull(reason: 'manual');
      await Future<void>.delayed(Duration.zero);
      expect(requests.first.mode, 'manual');
      expect(coordinator.isChecking('server-1'), isTrue);
      expect(coordinator.isChecking('server-2'), isTrue);

      expect(
        coordinator.handleCoreSession(
          sessionId: 15,
          groupTag: 'select',
          targetTag: '',
          mode: 'manual',
          state: 'running',
          terminalReason: '',
          available: 0,
        ),
        isTrue,
      );

      final targetResult = coordinator.runTarget(
        targetOutboundTag: 'server-1',
        reason: 'manual_tap',
      );
      await Future<void>.delayed(Duration.zero);
      expect(requests, hasLength(2));
      expect(requests.last.mode, 'targeted');
      expect(requests.last.targetOutboundTag, 'server-1');
      expect(requests.last.force, isTrue);
      expect(coordinator.isChecking('server-1'), isTrue);
      expect(coordinator.hasActiveTargetCheck('server-1'), isTrue);

      expect(
        coordinator.handleCoreResult(
          tag: 'server-1',
          sessionId: 16,
          revision: 101,
          available: true,
        ),
        isTrue,
      );

      expect(coordinator.isChecking('server-1'), isFalse);
      expect(coordinator.hasActiveTargetCheck('server-1'), isFalse);
      expect(coordinator.isChecking('server-2'), isTrue);
      expect(coordinator.isRunning, isTrue);
      expect(await targetResult, isTrue);

      expect(
        coordinator.handleCoreResult(
          tag: 'server-2',
          sessionId: 15,
          revision: 102,
          available: true,
        ),
        isTrue,
      );
      expect(coordinator.isChecking('server-2'), isFalse);

      coordinator.handleCoreSession(
        sessionId: 15,
        groupTag: 'select',
        targetTag: '',
        mode: 'manual',
        state: 'completed',
        terminalReason: 'completed',
        available: 2,
      );
      expect(await fullCompleted, isTrue);
      expect(coordinator.isRunning, isFalse);
    },
  );

  test('v3 results that arrive before the running event still count', () async {
    final coordinator = _coordinator(
      runTest: (_) async {},
      expectedTags: () => const ['a', 'b'],
      capabilities: _v3Capabilities,
    );
    addTearDown(coordinator.dispose);

    final completed = coordinator.runFull(reason: 'manual');
    await Future<void>.delayed(Duration.zero);
    expect(coordinator.awaitingCoreSession, isTrue);

    // The core can finish a probe before the session status event reaches
    // the client. Dropping it made a finished sweep look unfinished.
    expect(
      coordinator.handleCoreResult(
        tag: 'a',
        sessionId: 7,
        revision: 1,
        available: true,
      ),
      isTrue,
    );
    expect(coordinator.isChecking('a'), isFalse);
    expect(coordinator.isChecking('b'), isTrue);

    // A result from a different session is still rejected.
    expect(
      coordinator.handleCoreResult(
        tag: 'b',
        sessionId: 6,
        revision: 1,
        available: true,
      ),
      isFalse,
    );

    // The status event stays authoritative and re-pins the session.
    expect(
      coordinator.handleCoreSession(
        sessionId: 8,
        groupTag: 'select',
        targetTag: '',
        mode: 'manual',
        state: 'running',
        terminalReason: '',
        available: 0,
      ),
      isTrue,
    );
    expect(coordinator.awaitingCoreSession, isFalse);
    expect(
      coordinator.handleCoreResult(
        tag: 'b',
        sessionId: 7,
        revision: 2,
        available: true,
      ),
      isFalse,
    );
    expect(
      coordinator.handleCoreResult(
        tag: 'b',
        sessionId: 8,
        revision: 2,
        available: true,
      ),
      isTrue,
    );
    coordinator.handleCoreSession(
      sessionId: 8,
      groupTag: 'select',
      targetTag: '',
      mode: 'manual',
      state: 'completed',
      terminalReason: 'completed',
      available: 2,
    );
    expect(await completed, isTrue);
  });

  test('early targeted result does not pin the full session ID', () async {
    final coordinator = _coordinator(
      runTest: (_) async {},
      expectedTags: () => const ['a', 'b'],
      capabilities: _v3Capabilities,
    );
    addTearDown(coordinator.dispose);

    final full = coordinator.runFull(reason: 'manual');
    await Future<void>.delayed(Duration.zero);
    final targeted = coordinator.runTarget(
      targetOutboundTag: 'a',
      reason: 'manual_tap',
    );
    await Future<void>.delayed(Duration.zero);
    expect(
      coordinator.handleCoreResult(
        tag: 'a',
        sessionId: 16,
        revision: 1,
        available: true,
      ),
      isTrue,
    );
    expect(coordinator.awaitingCoreSession, isTrue);
    expect(
      coordinator.handleCoreSession(
        sessionId: 15,
        groupTag: 'select',
        targetTag: '',
        mode: 'manual',
        state: 'running',
        terminalReason: '',
        available: 0,
      ),
      isTrue,
    );
    coordinator.handleCoreSession(
      sessionId: 15,
      groupTag: 'select',
      targetTag: '',
      mode: 'manual',
      state: 'completed',
      terminalReason: 'completed',
      available: 1,
    );
    expect(await targeted, isTrue);
    expect(await full, isTrue);
  });

  test(
    'a delayed result from another session does not count in a new sweep',
    () async {
      final coordinator = _coordinator(
        runTest: (_) async {},
        expectedTags: () => const ['a'],
        capabilities: _v3Capabilities,
      );
      addTearDown(coordinator.dispose);

      final completed = coordinator.runFull(reason: 'manual');
      await Future<void>.delayed(Duration.zero);
      expect(
        coordinator.handleCoreResult(
          tag: 'a',
          sessionId: 7,
          revision: 1,
          available: true,
        ),
        isTrue,
      );
      expect(
        coordinator.handleCoreSession(
          sessionId: 8,
          groupTag: 'select',
          targetTag: '',
          mode: 'manual',
          state: 'running',
          terminalReason: '',
          available: 0,
        ),
        isTrue,
      );
      expect(coordinator.isChecking('a'), isTrue);
      coordinator.handleCoreSession(
        sessionId: 8,
        groupTag: 'select',
        targetTag: '',
        mode: 'manual',
        state: 'completed',
        terminalReason: 'completed',
        available: 0,
      );
      expect(await completed, isFalse);
    },
  );

  test(
    'settling reports measurements the core took but events missed',
    () async {
      AppLogStore.clear();
      addTearDown(AppLogStore.clear);
      final startedAt = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final coreMeasurements = <String, int>{};
      final coordinator = _coordinator(
        runTest: (_) async {},
        expectedTags: () => const ['a', 'b', 'c'],
        eventBaselineTimes: () => Map<String, int>.from(coreMeasurements),
        capabilities: _v3Capabilities,
      );
      addTearDown(coordinator.dispose);

      final completed = coordinator.runFull(reason: 'manual');
      await Future<void>.delayed(Duration.zero);

      expect(
        coordinator.handleCoreResult(
          tag: 'a',
          sessionId: 1,
          revision: 1,
          available: true,
        ),
        isTrue,
      );
      // Two further probes finished inside the core, and only one of them is
      // newer than the measurement this session started from.
      coreMeasurements
        ..['a'] = startedAt + 5
        ..['b'] = startedAt + 5
        ..['c'] = startedAt - 60;
      coordinator.handleCoreSession(
        sessionId: 1,
        groupTag: 'select',
        targetTag: '',
        mode: 'manual',
        state: 'completed',
        terminalReason: 'completed',
        available: 1,
      );
      expect(await completed, isTrue);

      final settled = AppLogStore.dump()
          .split('\n')
          .lastWhere((line) => line.contains('latency session settled'));
      expect(settled, contains('expected=3'));
      expect(settled, contains('received=2'));
    },
  );
}

class _ObservedEventTimes extends MapView<String, int> {
  _ObservedEventTimes(super.map);

  int bulkReads = 0;

  @override
  Iterable<String> get keys {
    bulkReads++;
    return super.keys;
  }

  @override
  void forEach(void Function(String, int) action) {
    bulkReads++;
    super.forEach(action);
  }
}

final _v3Capabilities = LibboxCapabilities.parseOrLegacy('''
{
  "api_version": 3,
  "core_version": "1.15.0-alpha.3-etonify",
  "supports_targeted_url_test": true,
  "supports_group_url_test_sessions": true,
  "supports_structured_probe_errors": true,
  "supports_url_test_timeout": true,
  "supports_url_test_concurrency": true,
  "supports_url_test_deadline": true,
  "supports_url_test_force": true,
  "supports_url_test_failover": true,
  "supports_url_test_delta_stream": true,
  "supports_url_test_session_status": true,
  "supports_url_test_result_revision": true,
  "supports_url_test_network_generation": true,
  "supports_url_test_exhaustive": true,
  "supports_url_test_cancel": true,
  "url_test_completion_model": "session_events"
}
''');

LatencyCoordinator _coordinator({
  required LatencyTestRunner runTest,
  LatencyBoolReader? isConnected,
  LatencyBoolReader? isForeground,
  LatencyIntReader? outboundCount,
  LatencyIntReader? timeoutSeconds,
  LatencyIntReader? concurrency,
  LatencyEventTimesReader? eventBaselineTimes,
  LatencyIntReader? operationGeneration,
  LatencyExpectedTagsReader? expectedTags,
  LatencyExpectedTagsReader? excludedTags,
  LibboxCapabilities capabilities = LibboxCapabilities.bundledLegacy,
  LatencyUiPolicy uiPolicy = _testPolicy,
}) {
  return LatencyCoordinator(
    runTest: runTest,
    isConnected: isConnected ?? () => true,
    isForeground: isForeground ?? () => true,
    activeOutboundTag: () => 'proxy-1',
    testUrl: () => 'https://example.com/generate_204',
    outboundCount: outboundCount ?? () => 12,
    timeoutSeconds: timeoutSeconds ?? () => 15,
    concurrency: concurrency ?? () => 8,
    eventBaselineTimes: eventBaselineTimes,
    expectedTags: expectedTags,
    excludedTags: excludedTags,
    operationGeneration: operationGeneration,
    capabilities: capabilities,
    onSessionChanged: (_, _, _) {},
    uiPolicy: uiPolicy,
  );
}
