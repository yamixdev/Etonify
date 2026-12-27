import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:meow_client/app/runtime_event_controller.dart';
import 'package:meow_client/logging/app_log_store.dart';

void main() {
  test(
    'probe stop is identified by its generation after native mode clears',
    () {
      const stoppedProbe = RuntimeStateEvent(
        running: false,
        raw: {'mode': '', 'runtimeGeneration': 7},
      );
      const stoppedVpn = RuntimeStateEvent(
        running: false,
        raw: {'mode': '', 'runtimeGeneration': 8},
      );

      expect(stoppedProbe.isStoppedProbeRuntime(7), isTrue);
      expect(stoppedVpn.isStoppedProbeRuntime(7), isFalse);
    },
  );

  test('early URLTest results wait for the matching session', () {
    const oldResult = RuntimeUrlTestResult(
      tag: 'server-a',
      measuredAtMillis: 1000,
      delay: 60,
      status: 'available',
      error: '',
      errorCode: '',
      revision: 1,
      networkGeneration: 2,
      sessionId: 7,
    );
    const newResult = RuntimeUrlTestResult(
      tag: 'server-a',
      measuredAtMillis: 1001,
      delay: 75,
      status: 'available',
      error: '',
      errorCode: '',
      revision: 2,
      networkGeneration: 2,
      sessionId: 8,
    );
    final pending = PendingRuntimeUrlTestResults();
    pending.remember(oldResult);
    pending.remember(newResult);

    expect(pending.takeForSession(8), [newResult]);
    expect(pending.takeForSession(7), isEmpty);
  });

  test(
    'early group snapshots coalesce and replay once for the same runtime',
    () {
      final pending = PendingRuntimeGroups();
      for (var i = 0; i < 50; i++) {
        pending.remember(RuntimeGroupsEvent(groups: [i], runtimeGeneration: 7));
      }
      pending.remember(
        const RuntimeGroupsEvent(groups: ['old'], runtimeGeneration: 6),
      );
      expect(pending.take(7)?.groups, [49]);
      expect(pending.take(7), isNull);
      pending.remember(
        const RuntimeGroupsEvent(groups: [1], runtimeGeneration: 7),
      );
      expect(pending.take(8), isNull);
      pending.remember(
        const RuntimeGroupsEvent(groups: [1], runtimeGeneration: 8),
      );
      pending.clear();
      expect(pending.take(8), isNull);
      pending.remember(
        const RuntimeGroupsEvent(groups: [1], runtimeGeneration: 0),
      );
      expect(pending.take(0), isNull);
    },
  );

  test('pending snapshots keep the newest network generation', () {
    final pending = PendingRuntimeGroups();
    pending.remember(
      const RuntimeGroupsEvent(
        groups: ['cellular'],
        runtimeGeneration: 7,
        networkGeneration: 12,
      ),
    );
    pending.remember(
      const RuntimeGroupsEvent(
        groups: ['wifi'],
        runtimeGeneration: 7,
        networkGeneration: 11,
      ),
    );

    expect(pending.take(7, networkGeneration: 12)?.groups, ['cellular']);

    pending.remember(
      const RuntimeGroupsEvent(
        groups: ['future'],
        runtimeGeneration: 7,
        networkGeneration: 13,
      ),
    );
    expect(pending.take(7, networkGeneration: 12), isNull);
    expect(pending.take(7, networkGeneration: 13)?.groups, ['future']);
  });

  test(
    'pending incremental frames retain measurements and latest selection',
    () {
      final pending = PendingRuntimeGroups();
      void remember(
        String selected,
        List<Map<String, Object>> items, {
        int generation = 12,
        bool incremental = true,
      }) {
        pending.remember(
          RuntimeGroupsEvent(
            groups: [
              {'tag': 'select', 'selected': selected, 'items': items},
            ],
            runtimeGeneration: 7,
            networkGeneration: generation,
            incremental: incremental,
          ),
        );
      }

      remember('a', [
        {'tag': 'a', 'time': 100, 'delay': 12},
      ], incremental: false);
      remember('b', [
        {'tag': 'b', 'time': 110, 'delay': 34},
      ]);
      remember('c', [
        {'tag': 'b', 'time': 105, 'delay': 50},
        {'tag': 'c', 'time': 120, 'delay': 45},
      ]);

      final merged = pending.take(7, networkGeneration: 12);
      expect(merged?.incremental, isFalse);
      expect(merged?.groups.single, {
        'tag': 'select',
        'selected': 'c',
        'items': [
          {'tag': 'a', 'time': 100, 'delay': 12},
          {'tag': 'b', 'time': 110, 'delay': 34},
          {'tag': 'c', 'time': 120, 'delay': 45},
        ],
      });

      remember('a', [
        {'tag': 'a', 'time': 200, 'delay': 67},
      ]);
      remember('b', [
        {'tag': 'a', 'time': 0, 'delay': 0, 'status': 'cleared'},
      ]);
      expect(
        (pending.take(7, networkGeneration: 12)?.groups.single
            as Map<Object?, Object?>)['items'],
        [
          {'tag': 'a', 'time': 0, 'delay': 0, 'status': 'cleared'},
        ],
      );

      remember('a', [
        {'tag': 'a', 'time': 200, 'delay': 67},
      ]);
      remember('b', [], generation: 13, incremental: false);
      expect(
        (pending.take(7, networkGeneration: 13)?.groups.single
            as Map<Object?, Object?>)['items'],
        isEmpty,
      );
    },
  );

  test('pending snapshots discard a generation from the previous network', () {
    final pending = PendingRuntimeGroups();
    pending.remember(
      const RuntimeGroupsEvent(
        groups: ['stale-wifi'],
        runtimeGeneration: 7,
        networkGeneration: 11,
      ),
    );

    expect(pending.take(7, networkGeneration: 12), isNull);
    // A discarded Wi-Fi snapshot must not be replayed after the cellular
    // generation has already become current.
    expect(pending.take(7, networkGeneration: 11), isNull);
  });

  tearDown(AppLogStore.clear);

  test('dispatch routes typed runtime events to callbacks', () {
    RuntimeStateEvent? state;
    Map<String, dynamic>? status;
    Map<String, dynamic>? network;
    RuntimeGroupsEvent? groups;
    RuntimeUrlTestEvent? urlTest;

    final controller = RuntimeEventController(
      events: const Stream.empty(),
      onState: (event) => state = event,
      onStatus: (event) => status = event,
      onNetwork: (event) => network = event,
      onGroups: (event) => groups = event,
      onUrlTest: (event) => urlTest = event,
      shouldRecordLog: (_) => true,
    );

    controller.dispatch({'type': 'state', 'running': true});
    controller.dispatch({'type': 'status', 'uplink': 11});
    controller.dispatch({'type': 'network', 'reason': 'default_interface'});
    controller.dispatch({
      'type': 'groups',
      'runtimeGeneration': 4,
      'networkGeneration': 9,
      'groups': [
        {'tag': 'select'},
      ],
    });
    controller.dispatch({
      'type': 'urlTest',
      'runtimeGeneration': 4,
      'result': {
        'tag': 'vless-1',
        'measuredAtMillis': 123456,
        'delay': 91,
        'status': 'available',
        'revision': 8,
        'networkGeneration': 9,
        'sessionId': 3,
      },
    });

    expect(state?.running, isTrue);
    expect(state?.hasError, isFalse);
    expect(status?['uplink'], 11);
    expect(network?['reason'], 'default_interface');
    expect(groups?.groups, [
      {'tag': 'select'},
    ]);
    expect(groups?.runtimeGeneration, 4);
    expect(groups?.networkGeneration, 9);
    expect(urlTest?.runtimeGeneration, 4);
    expect(urlTest?.result?.tag, 'vless-1');
    expect(urlTest?.result?.revision, 8);
    expect(urlTest?.result?.networkGeneration, 9);
  });

  test('nativeLog normalizes warn and records through AppLogStore', () {
    final controller = RuntimeEventController(
      events: const Stream.empty(),
      onState: (_) {},
      onStatus: (_) {},
      onNetwork: (_) {},
      onGroups: (_) {},
      shouldRecordLog: (_) => true,
    );

    controller.dispatch({
      'type': 'nativeLog',
      'level': 'warn',
      'message': 'default interface unavailable',
    });

    final entry = AppLogStore.entries.value.single;
    expect(entry.title, 'sing-box');
    expect(entry.level, 'warning');
    expect(entry.message, 'default interface unavailable');
  });

  test('logs batch filters by the actual libbox level', () {
    final controller = RuntimeEventController(
      events: const Stream.empty(),
      onState: (_) {},
      onStatus: (_) {},
      onNetwork: (_) {},
      onGroups: (_) {},
      shouldRecordLog: (level) => level != 'debug',
      now: () => DateTime.fromMillisecondsSinceEpoch(42),
    );

    controller.dispatch({
      'type': 'logs',
      'logs': [
        {'level': 5, 'message': 'dial details'},
        {'level': 2, 'message': 'connection failed'},
      ],
    });

    final entries = AppLogStore.entries.value;
    expect(entries.length, 1);
    expect(entries.single.level, 'error');
    expect(entries.single.title, 'sing-box');
    expect(entries.single.message, 'connection failed');
    expect(entries.single.timestamp, DateTime.fromMillisecondsSinceEpoch(42));
  });

  test('preserves all libbox levels and native trace', () {
    final controller = RuntimeEventController(
      events: const Stream.empty(),
      onState: (_) {},
      onStatus: (_) {},
      onNetwork: (_) {},
      onGroups: (_) {},
      shouldRecordLog: (_) => true,
    );
    controller.dispatch({
      'type': 'logs',
      'logs': [
        for (var level = 0; level <= 6; level++)
          {'level': level, 'message': 'message $level'},
      ],
    });
    controller.dispatch({
      'type': 'nativeLog',
      'level': 'trace',
      'message': 'native details',
    });
    expect(AppLogStore.entries.value.map((entry) => entry.level), [
      'panic',
      'fatal',
      'error',
      'warning',
      'info',
      'debug',
      'trace',
      'trace',
    ]);
  });

  test('nativeLog reports hard interface dial failures as runtime issues', () {
    final issues = <String>[];
    final controller = RuntimeEventController(
      events: const Stream.empty(),
      onState: (_) {},
      onStatus: (_) {},
      onNetwork: (_) {},
      onGroups: (_) {},
      shouldRecordLog: (_) => false,
      onRuntimeLogIssue: (reason, message) {
        issues.add('$reason|$message');
      },
    );

    controller.dispatch({
      'type': 'nativeLog',
      'level': 'error',
      'message':
          'connection: open connection using outbound/vless[vless-1]: '
          'dial ccmni1 (14): dial tcp 203.0.113.1:443: network is unreachable',
    });

    expect(issues, hasLength(1));
    expect(issues.single, contains('core_interface_dial_failure'));
  });

  test('nativeLog ignores remote timeout on a valid interface', () {
    final issues = <String>[];
    final controller = RuntimeEventController(
      events: const Stream.empty(),
      onState: (_) {},
      onStatus: (_) {},
      onNetwork: (_) {},
      onGroups: (_) {},
      shouldRecordLog: (_) => false,
      onRuntimeLogIssue: (reason, message) {
        issues.add('$reason|$message');
      },
    );

    controller.dispatch({
      'type': 'nativeLog',
      'level': 'error',
      'message':
          'connection: open connection using outbound/vless[vless-1]: '
          'dial wlan0 (36): dial tcp 203.0.113.1:443: i/o timeout',
    });

    expect(issues, isEmpty);
  });

  test('logs batch reports no-interface runtime issues', () {
    final issues = <String>[];
    final controller = RuntimeEventController(
      events: const Stream.empty(),
      onState: (_) {},
      onStatus: (_) {},
      onNetwork: (_) {},
      onGroups: (_) {},
      shouldRecordLog: (_) => true,
      onRuntimeLogIssue: (reason, message) {
        issues.add(reason);
      },
    );

    controller.dispatch({
      'type': 'logs',
      'logs': [
        {
          'level': 4,
          'message': 'manual URLTest skipped: no usable network interface',
        },
        {'level': 4, 'message': 'regular proxy timeout'},
      ],
    });

    expect(issues, ['core_no_usable_interface']);
  });

  test(
    'historical log batches retain the bounded journal without recovery',
    () {
      final issues = <String>[];
      final controller = RuntimeEventController(
        events: const Stream.empty(),
        onState: (_) {},
        onStatus: (_) {},
        onNetwork: (_) {},
        onGroups: (_) {},
        shouldRecordLog: (level) => level != 'debug',
        onRuntimeLogIssue: (reason, message) => issues.add(reason),
      );
      controller.dispatch({
        'type': 'logs',
        'historicalReplay': true,
        'logs': [
          for (var i = 0; i < 180; i++)
            {
              'level': 2,
              'message': 'no available network interface historical-$i',
            },
          {'level': 5, 'message': 'filtered historical debug'},
        ],
      });
      expect(issues, isEmpty);
      expect(AppLogStore.entries.value, hasLength(120));
      expect(
        AppLogStore.entries.value.last.message,
        contains('historical-179'),
      );
      final export = AppLogStore.dumpForExport();
      expect(export, contains('historical-20'));
      expect(export, isNot(contains('historical-0\n')));
      expect(export, isNot(contains('filtered historical debug')));

      controller.dispatch({'type': 'clearLogs'});
      controller.dispatch({
        'type': 'logs',
        'historicalReplay': false,
        'logs': [
          {'level': 2, 'message': 'no usable network interface NEW'},
        ],
      });
      controller.dispatch({
        'type': 'nativeLog',
        'level': 'error',
        'message': 'no available network interface native LIVE',
      });
      expect(issues, [
        'core_no_usable_interface',
        'core_no_available_interface',
      ]);
    },
  );

  test('stale runtime and replaced stream batches are journal-only', () {
    final issues = <String>[];
    final controller = RuntimeEventController(
      events: const Stream.empty(),
      onState: (_) {},
      onStatus: (_) {},
      onNetwork: (_) {},
      onGroups: (_) {},
      shouldRecordLog: (_) => true,
      onRuntimeLogIssue: (reason, message) => issues.add(reason),
      getRuntimeGeneration: () => 8,
    );
    void log(String message, {int? generation, bool stale = false}) {
      controller.dispatch({
        'type': 'logs',
        'runtimeGeneration': ?generation,
        'staleRuntime': stale,
        'historicalReplay': false,
        'logs': [
          {'level': 2, 'message': message},
        ],
      });
    }

    log('no available network interface old runtime', generation: 7);
    log(
      'no available network interface old stream',
      generation: 8,
      stale: true,
    );
    expect(issues, isEmpty);
    log('no usable network interface valid live', generation: 8);
    log('no available network interface legacy live');
    expect(issues, ['core_no_usable_interface', 'core_no_available_interface']);
    expect(
      AppLogStore.entries.value.map((entry) => entry.message),
      containsAll([
        'no available network interface old runtime',
        'no available network interface old stream',
        'no usable network interface valid live',
        'no available network interface legacy live',
      ]),
    );
  });

  test(
    'historical filtering is independent from whether logs are recorded',
    () {
      final issues = <String>[];
      final controller = RuntimeEventController(
        events: const Stream.empty(),
        onState: (_) {},
        onStatus: (_) {},
        onNetwork: (_) {},
        onGroups: (_) {},
        shouldRecordLog: (_) => false,
        onRuntimeLogIssue: (reason, message) => issues.add(reason),
      );
      controller.dispatch({
        'type': 'logs',
        'historicalReplay': true,
        'logs': [
          {'level': 2, 'message': 'no available network interface historical'},
        ],
      });
      controller.dispatch({'type': 'clearLogs'});
      // Legacy producers may not send provenance. Unknown must remain live.
      controller.dispatch({
        'type': 'logs',
        'logs': [
          {'level': 2, 'message': 'no available network interface live'},
        ],
      });
      expect(issues, ['core_no_available_interface']);
      expect(AppLogStore.entries.value, isEmpty);
    },
  );
  test('start subscribes to stream and dispose cancels subscription', () async {
    final stream = StreamController<Map<String, dynamic>>();
    addTearDown(stream.close);
    final states = <RuntimeStateEvent>[];
    final controller = RuntimeEventController(
      events: stream.stream,
      onState: states.add,
      onStatus: (_) {},
      onNetwork: (_) {},
      onGroups: (_) {},
      shouldRecordLog: (_) => true,
    );

    controller.start();
    stream.add({'type': 'state', 'running': true});
    await Future<void>.delayed(Duration.zero);

    expect(states.single.running, isTrue);

    await controller.dispose();
    stream.add({'type': 'state', 'running': false});
    await Future<void>.delayed(Duration.zero);

    expect(states.length, 1);
  });
}
