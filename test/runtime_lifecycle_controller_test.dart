import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:meow_client/app/app_background_tasks.dart';
import 'package:meow_client/app/runtime_lifecycle_controller.dart';
import 'package:meow_client/singbox/singbox_config_builder.dart';
import 'package:meow_client/singbox/singbox_runtime.dart';

void main() {
  test(
    'confirmed VPN status satisfies startup without restarting the service',
    () async {
      final runtime = _FakeRuntime(
        running: false,
        confirmStartImmediately: false,
      );
      runtime.statusResponse = () async => <String, dynamic>{
        'running': true,
        'mode': 'vpn',
        'runtimeGeneration': 2,
        'recordedServiceAlive': true,
        'activeRuntimeOwner': true,
      };
      final controller = RuntimeLifecycleController(
        runtime: runtime,
        startTimeout: const Duration(milliseconds: 50),
      );
      addTearDown(controller.dispose);
      final result = await controller.startRuntimeWithBuild(
        build: _build(),
        useVpn: true,
        promotePreparedConfig: (_) {},
        cacheStartedBuild: (_) {},
        logCall: (_, _) {},
        trimMemory: (_) {},
        onWatchdogTimeout: (_) {},
      );
      expect(result.success, isTrue);
      expect(runtime.stopCalls, 0);
      expect(runtime.startPreparedCalls, 1);
    },
  );

  test(
    'safe restart preserves its stop revision across delayed promotion',
    () async {
      final runtime = _FakeRuntime();
      final controller = RuntimeLifecycleController(runtime: runtime);
      addTearDown(controller.dispose);
      final promoted = Completer<void>();
      final applying = controller.applyRuntimeBuild(
        build: _build(),
        useVpn: true,
        policy: RuntimeApplyPolicy.safeCoreRestart,
        expectedExternalStopRevision: 8,
        promotePreparedConfig: (_) => promoted.future,
        cacheStartedBuild: (_) {},
        logCall: (_, _) {},
        trimMemory: (_) {},
        onWatchdogTimeout: (_) {},
      );
      await Future<void>.delayed(Duration.zero);
      expect(runtime.applyPreparedConfigCalls, 0);
      promoted.complete();
      expect((await applying).success, isTrue);
      expect(runtime.lastExpectedExternalStopRevision, 8);
    },
  );

  test('start confirmation catches events during the first probe', () async {
    final probing = Completer<void>();
    final initialProbe = Completer<Map<String, dynamic>>();
    final rechecking = Completer<void>();
    final followUpProbe = Completer<Map<String, dynamic>>();
    final runtime = _FakeRuntime(running: false, confirmStartImmediately: false)
      ..statusResponse = () {
        if (!probing.isCompleted) {
          probing.complete();
          return initialProbe.future;
        }
        if (!rechecking.isCompleted) rechecking.complete();
        return followUpProbe.future;
      };
    final controller = RuntimeLifecycleController(runtime: runtime);
    addTearDown(controller.dispose);
    addTearDown(runtime.dispose);
    final starting = controller.startRuntimeWithBuild(
      build: _build(),
      useVpn: true,
      promotePreparedConfig: (_) {},
      cacheStartedBuild: (_) {},
      logCall: (_, _) {},
      trimMemory: (_) {},
      onWatchdogTimeout: (_) {},
    );
    await probing.future;
    expect(runtime.statusCalls, 1);

    // A transient running notification during service registration does
    // not report ownership yet.
    runtime.runtimeGeneration = 1;
    var completed = false;
    unawaited(
      starting.then((_) {
        completed = true;
      }),
    );
    runtime.emitStateEvent(
      running: true,
      recordedServiceAlive: true,
      activeRuntimeOwner: false,
    );
    await Future<void>.delayed(Duration.zero);
    expect(completed, isFalse);
    expect(runtime.statusCalls, 1);
    initialProbe.complete({'running': false});
    await rechecking.future.timeout(const Duration(milliseconds: 500));

    runtime.confirmStarted(useVpn: true);
    final confirmedWhileStatusWasPending = await starting
        .then((result) => result.success)
        .timeout(const Duration(milliseconds: 500), onTimeout: () => false);
    followUpProbe.complete({
      'running': true,
      'mode': 'vpn',
      'runtimeGeneration': runtime.runtimeGeneration,
      'recordedServiceAlive': true,
      'activeRuntimeOwner': true,
    });
    await starting;

    expect(confirmedWhileStatusWasPending, isTrue);
  });

  test(
    'default stop verifies cleanup as soon as native stop returns',
    () async {
      final runtime = _FakeRuntime();
      final controller = RuntimeLifecycleController(runtime: runtime);
      addTearDown(controller.dispose);
      addTearDown(runtime.dispose);
      final stopping = controller.stopRuntime(reason: 'test');
      final observedBeforeSettleDelay = await stopping.timeout(
        const Duration(milliseconds: 100),
        onTimeout: () => false,
      );
      await stopping;

      expect(observedBeforeSettleDelay, isTrue);
      expect(runtime.statusCalls, 1);
    },
  );

  test(
    'prepared start preserves the operation stop revision across promotion',
    () async {
      final runtime = _FakeRuntime(running: false);
      final controller = RuntimeLifecycleController(runtime: runtime);
      addTearDown(controller.dispose);
      final promoted = Completer<void>();
      final starting = controller.startRuntimeWithBuild(
        build: _build(),
        useVpn: true,
        expectedExternalStopRevision: 7,
        promotePreparedConfig: (_) => promoted.future,
        cacheStartedBuild: (_) {},
        logCall: (_, _) {},
        trimMemory: (_) {},
        onWatchdogTimeout: (_) {},
      );
      await Future<void>.delayed(Duration.zero);
      expect(runtime.startPreparedCalls, 0);
      promoted.complete();
      expect((await starting).success, isTrue);
      expect(runtime.lastExpectedExternalStopRevision, 7);
    },
  );

  test('safe core restart applies prepared config without full stop', () async {
    final runtime = _FakeRuntime();
    final controller = RuntimeLifecycleController(
      runtime: runtime,
      healthCheckTimeout: const Duration(milliseconds: 20),
    );
    addTearDown(controller.dispose);

    final result = await controller.applyRuntimeBuild(
      build: _build(),
      useVpn: true,
      policy: RuntimeApplyPolicy.safeCoreRestart,
      promotePreparedConfig: (_) {},
      cacheStartedBuild: (_) {},
      logCall: (_, _) {},
      trimMemory: (_) {},
      onWatchdogTimeout: (_) {},
    );

    expect(result.success, isTrue);
    expect(runtime.applyPreparedConfigCalls, 1);
    expect(runtime.lastRestartCore, isTrue);
    expect(runtime.stopCalls, 0);
    expect(runtime.startPreparedCalls, 0);
  });

  test(
    'apply RPC is bounded so a hung native call cannot pin the apply queue',
    () async {
      final runtime = _FakeRuntime(hangApply: true);
      final controller = RuntimeLifecycleController(
        runtime: runtime,
        startTimeout: const Duration(milliseconds: 10),
        healthCheckTimeout: const Duration(milliseconds: 20),
      );
      addTearDown(controller.dispose);

      final result = await controller
          .applyRuntimeBuild(
            build: _build(),
            useVpn: true,
            policy: RuntimeApplyPolicy.safeCoreRestart,
            promotePreparedConfig: (_) {},
            cacheStartedBuild: (_) {},
            logCall: (_, _) {},
            trimMemory: (_) {},
            onWatchdogTimeout: (_) {},
          )
          .timeout(
            const Duration(seconds: 5),
            onTimeout: () =>
                throw StateError('applyRuntimeBuild never returned'),
          );

      expect(result.success, isFalse);
      expect(result.timedOut, isTrue);
      expect(runtime.applyPreparedConfigCalls, 1);
    },
  );

  test(
    'safe core restart waits for a newer native runtime generation',
    () async {
      final runtime = _FakeRuntime(confirmApplyImmediately: false);
      final controller = RuntimeLifecycleController(
        runtime: runtime,
        healthCheckTimeout: const Duration(milliseconds: 500),
      );
      addTearDown(controller.dispose);

      var completed = false;
      final resultFuture = controller
          .applyRuntimeBuild(
            build: _build(),
            useVpn: true,
            policy: RuntimeApplyPolicy.safeCoreRestart,
            promotePreparedConfig: (_) {},
            cacheStartedBuild: (_) {},
            logCall: (_, _) {},
            trimMemory: (_) {},
            onWatchdogTimeout: (_) {},
          )
          .then((result) {
            completed = true;
            return result;
          });

      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(completed, isFalse);

      runtime.confirmStarted(useVpn: true);
      final result = await resultFuture;

      expect(result.success, isTrue);
      expect(result.recovered, isFalse);
      expect(runtime.stopCalls, 0);
      expect(runtime.runtimeGeneration, 2);
    },
  );

  test(
    'unusable interface after safe restart runs one full recovery restart',
    () async {
      final runtime = _FakeRuntime(interfaceUsable: false);
      final controller = RuntimeLifecycleController(
        runtime: runtime,
        healthCheckTimeout: const Duration(milliseconds: 20),
      );
      addTearDown(controller.dispose);

      var promoteCalls = 0;
      final result = await controller.applyRuntimeBuild(
        build: _build(),
        useVpn: true,
        policy: RuntimeApplyPolicy.safeCoreRestart,
        promotePreparedConfig: (_) => promoteCalls++,
        cacheStartedBuild: (_) {},
        logCall: (_, _) {},
        trimMemory: (_) {},
        onWatchdogTimeout: (_) {},
      );

      expect(result.success, isTrue);
      expect(result.recovered, isTrue);
      expect(runtime.applyPreparedConfigCalls, 1);
      expect(runtime.stopCalls, 1);
      expect(runtime.prepareVpnCalls, 1);
      expect(runtime.startPreparedCalls, 1);
      expect(promoteCalls, 1);
    },
  );

  test(
    'safe restart exception recovers when the runtime also stopped',
    () async {
      final runtime = _FakeRuntime(failApplyAndStopRuntime: true);
      final controller = RuntimeLifecycleController(
        runtime: runtime,
        healthCheckTimeout: const Duration(milliseconds: 20),
      );
      addTearDown(controller.dispose);
      var promoteCalls = 0;

      final result = await controller.applyRuntimeBuild(
        build: _build(),
        useVpn: true,
        policy: RuntimeApplyPolicy.safeCoreRestart,
        promotePreparedConfig: (_) => promoteCalls++,
        cacheStartedBuild: (_) {},
        logCall: (_, _) {},
        trimMemory: (_) {},
        onWatchdogTimeout: (_) {},
      );

      expect(result.success, isTrue);
      expect(result.recovered, isTrue);
      expect(runtime.stopCalls, 1);
      expect(runtime.startPreparedCalls, 1);
      expect(promoteCalls, 1);
    },
  );

  test(
    'start watchdog timeout reports failure without localization context',
    () async {
      final runtime = _FakeRuntime(running: false, startCompletes: false);
      final controller = RuntimeLifecycleController(
        runtime: runtime,
        startTimeout: const Duration(milliseconds: 10),
      );
      addTearDown(controller.dispose);

      final result = await controller.startRuntimeWithBuild(
        build: _build(),
        useVpn: true,
        promotePreparedConfig: (_) {},
        cacheStartedBuild: (_) {},
        logCall: (_, _) {},
        trimMemory: (_) {},
        onWatchdogTimeout: (_) {},
      );

      expect(result.success, isFalse);
      expect(result.timedOut, isTrue);
      expect(runtime.stopCalls, 1);
    },
  );

  test('start waits for the native runtime owner before succeeding', () async {
    final runtime = _FakeRuntime(
      running: false,
      confirmStartImmediately: false,
    );
    final controller = RuntimeLifecycleController(
      runtime: runtime,
      startTimeout: const Duration(milliseconds: 500),
    );
    addTearDown(controller.dispose);

    var completed = false;
    final resultFuture = controller
        .startRuntimeWithBuild(
          build: _build(),
          useVpn: true,
          promotePreparedConfig: (_) {},
          cacheStartedBuild: (_) {},
          logCall: (_, _) {},
          trimMemory: (_) {},
          onWatchdogTimeout: (_) {},
        )
        .then((result) {
          completed = true;
          return result;
        });

    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(completed, isFalse);

    runtime.confirmStarted(useVpn: true);
    final result = await resultFuture;

    expect(result.success, isTrue);
    expect(runtime.statusCalls, greaterThanOrEqualTo(1));
  });

  test(
    'running without a native runtime owner is not a successful start',
    () async {
      final runtime = _FakeRuntime(
        running: false,
        confirmStartImmediately: false,
      );
      final controller = RuntimeLifecycleController(
        runtime: runtime,
        startTimeout: const Duration(milliseconds: 30),
      );
      addTearDown(controller.dispose);

      runtime.running = true;
      final result = await controller.startRuntimeWithBuild(
        build: _build(),
        useVpn: true,
        promotePreparedConfig: (_) {},
        cacheStartedBuild: (_) {},
        logCall: (_, _) {},
        trimMemory: (_) {},
        onWatchdogTimeout: (_) {},
      );

      expect(result.success, isFalse);
      expect(result.timedOut, isTrue);
      expect(runtime.stopCalls, 1);
    },
  );

  test(
    'full restart refuses to start over an unconfirmed native stop',
    () async {
      final runtime = _FakeRuntime(ignoreStop: true);
      final controller = RuntimeLifecycleController(
        runtime: runtime,
        stopVerificationTimeout: const Duration(milliseconds: 20),
        stopSettleDelay: Duration.zero,
      );
      addTearDown(controller.dispose);

      final result = await controller.applyRuntimeBuild(
        build: _build(),
        useVpn: true,
        policy: RuntimeApplyPolicy.fullServiceRestart,
        promotePreparedConfig: (_) {},
        cacheStartedBuild: (_) {},
        logCall: (_, _) {},
        trimMemory: (_) {},
        onWatchdogTimeout: (_) {},
      );

      expect(result.success, isFalse);
      expect(result.error, 'runtime_stop_unconfirmed');
      expect(runtime.stopCalls, 1);
      expect(runtime.startPreparedCalls, 0);
    },
  );

  test(
    'explicit stop waits until service and runtime ownership are gone',
    () async {
      final runtime = _FakeRuntime();
      final controller = RuntimeLifecycleController(
        runtime: runtime,
        stopSettleDelay: Duration.zero,
      );
      addTearDown(controller.dispose);

      final stopped = await controller.stopRuntime(reason: 'profile_switch');

      expect(stopped, isTrue);
      expect(runtime.stopCalls, 1);
      expect(runtime.statusCalls, greaterThanOrEqualTo(1));
      expect(runtime.running, isFalse);
      expect(runtime.recordedServiceAlive, isFalse);
      expect(runtime.activeRuntimeOwner, isFalse);
    },
  );

  test('start service confirms reactively via events stream', () async {
    final runtime = _FakeRuntime(
      running: false,
      confirmStartImmediately: false,
    );
    final controller = RuntimeLifecycleController(
      runtime: runtime,
      startTimeout: const Duration(seconds: 2),
    );
    addTearDown(() {
      controller.dispose();
      runtime.dispose();
    });

    final startFuture = controller.startRuntimeWithBuild(
      build: _build(),
      useVpn: true,
      promotePreparedConfig: (_) {},
      cacheStartedBuild: (_) {},
      logCall: (_, _) {},
      trimMemory: (_) {},
      onWatchdogTimeout: (_) {},
    );

    // Emit started event from stream
    await Future<void>.delayed(const Duration(milliseconds: 20));
    runtime.confirmStarted(useVpn: true);

    final result = await startFuture;
    expect(result.success, isTrue);
    expect(result.policy, RuntimeApplyPolicy.fullServiceRestart);
    expect(runtime.running, isTrue);
  });

  test(
    'start service falls back to heartbeat status poll if event dropped',
    () async {
      final runtime = _FakeRuntime(
        running: false,
        confirmStartImmediately: false,
      );
      final controller = RuntimeLifecycleController(
        runtime: runtime,
        startTimeout: const Duration(seconds: 3),
      );
      addTearDown(() {
        controller.dispose();
        runtime.dispose();
      });

      final startFuture = controller.startRuntimeWithBuild(
        build: _build(),
        useVpn: true,
        promotePreparedConfig: (_) {},
        cacheStartedBuild: (_) {},
        logCall: (_, _) {},
        trimMemory: (_) {},
        onWatchdogTimeout: (_) {},
      );

      // Update status WITHOUT emitting on events stream
      await Future<void>.delayed(const Duration(milliseconds: 50));
      runtime.running = true;
      runtime.mode = 'vpn';
      runtime.recordedServiceAlive = true;
      runtime.activeRuntimeOwner = true;
      runtime.runtimeGeneration = 1;

      final result = await startFuture;
      expect(result.success, isTrue);
      expect(result.policy, RuntimeApplyPolicy.fullServiceRestart);
    },
  );

  test('stop runtime confirms stopped reactively from event stream', () async {
    final runtime = _FakeRuntime(running: true, ignoreStop: true);
    final controller = RuntimeLifecycleController(
      runtime: runtime,
      stopSettleDelay: Duration.zero,
      stopVerificationTimeout: const Duration(seconds: 3),
    );
    addTearDown(() {
      controller.dispose();
      runtime.dispose();
    });

    final stopFuture = controller.stopRuntime(reason: 'test_reactive_stop');

    await Future<void>.delayed(const Duration(milliseconds: 20));
    runtime.confirmStopped();

    final stopped = await stopFuture;
    expect(stopped, isTrue);
    expect(runtime.stopCalls, 1);
  });

  test(
    'stop runtime does not confirm stop when running is false but cleanup is pending',
    () async {
      final runtime = _FakeRuntime(running: true, ignoreStop: true);
      final controller = RuntimeLifecycleController(
        runtime: runtime,
        stopSettleDelay: Duration.zero,
        stopVerificationTimeout: const Duration(seconds: 3),
      );
      addTearDown(() {
        controller.dispose();
        runtime.dispose();
      });

      final stopFuture = controller.stopRuntime(reason: 'test_pending_cleanup');

      await Future<void>.delayed(const Duration(milliseconds: 20));
      // Simulate fail() where running=false is emitted, but service is still cleaning up
      runtime.running = false;
      runtime.recordedServiceAlive = true;
      runtime.activeRuntimeOwner = true;
      runtime.emitStateEvent(
        running: false,
        recordedServiceAlive: true,
        activeRuntimeOwner: true,
        error: 'test_fail',
      );

      // Give it a short delay: stopFuture must NOT have completed yet
      var completedEarly = false;
      unawaited(stopFuture.then((_) => completedEarly = true));
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(completedEarly, isFalse);

      // Now complete the actual service cleanup
      runtime.confirmStopped();

      final stopped = await stopFuture;
      expect(stopped, isTrue);
      expect(runtime.stopCalls, 1);
    },
  );

  test(
    'stop runtime falls back to heartbeat status poll if event dropped',
    () async {
      final runtime = _FakeRuntime(running: true, ignoreStop: true);
      final controller = RuntimeLifecycleController(
        runtime: runtime,
        stopSettleDelay: Duration.zero,
        stopVerificationTimeout: const Duration(seconds: 3),
      );
      addTearDown(() {
        controller.dispose();
        runtime.dispose();
      });

      final stopFuture = controller.stopRuntime(
        reason: 'test_fallback_heartbeat',
      );

      // Update state directly without emitting event
      await Future<void>.delayed(const Duration(milliseconds: 50));
      runtime.running = false;
      runtime.recordedServiceAlive = false;
      runtime.activeRuntimeOwner = false;

      final stopped = await stopFuture;
      expect(stopped, isTrue);
      expect(runtime.stopCalls, 1);
    },
  );

  test(
    'stale stopped event cannot override current native ownership',
    () async {
      final runtime = _FakeRuntime(ignoreStop: true);
      final controller = RuntimeLifecycleController(
        runtime: runtime,
        stopSettleDelay: Duration.zero,
        stopVerificationTimeout: const Duration(milliseconds: 100),
      );
      addTearDown(controller.dispose);
      addTearDown(runtime.dispose);
      final stopping = controller.stopRuntime(reason: 'stale_event');
      await Future<void>.delayed(const Duration(milliseconds: 10));
      runtime.emitStateEvent(
        running: false,
        recordedServiceAlive: false,
        activeRuntimeOwner: false,
      );
      expect(await stopping, isFalse);
      expect(runtime.statusCalls, greaterThanOrEqualTo(2));
    },
  );

  test('incomplete status never confirms native cleanup', () async {
    final runtime = _FakeRuntime(ignoreStop: true)
      ..statusResponse = () async => <String, dynamic>{'running': false};
    final controller = RuntimeLifecycleController(
      runtime: runtime,
      stopSettleDelay: Duration.zero,
      stopVerificationTimeout: const Duration(milliseconds: 50),
    );
    addTearDown(controller.dispose);
    addTearDown(runtime.dispose);
    expect(await controller.stopRuntime(reason: 'incomplete_status'), isFalse);
  });

  test(
    'events during initial probe are coalesced into one follow-up',
    () async {
      final firstProbe = Completer<Map<String, dynamic>>();
      final runtime = _FakeRuntime(ignoreStop: true);
      runtime.statusResponse = () => firstProbe.future;
      final controller = RuntimeLifecycleController(
        runtime: runtime,
        stopSettleDelay: Duration.zero,
        stopVerificationTimeout: const Duration(milliseconds: 400),
      );
      addTearDown(controller.dispose);
      addTearDown(runtime.dispose);
      final stopping = controller.stopRuntime(reason: 'event_burst');
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(runtime.statusCalls, 1);
      runtime.confirmStopped();
      for (var i = 0; i < 50; i++) {
        runtime.emitStateEvent(running: false);
      }
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(runtime.statusCalls, 1);
      runtime.statusResponse = null;
      firstProbe.complete(<String, dynamic>{
        'running': true,
        'recordedServiceAlive': true,
        'activeRuntimeOwner': true,
      });
      expect(await stopping, isTrue);
      expect(runtime.statusCalls, 2);
    },
  );

  test('hung initial probe respects stop verification deadline', () async {
    final pending = Completer<Map<String, dynamic>>();
    final runtime = _FakeRuntime(ignoreStop: true)
      ..statusResponse = () => pending.future;
    final controller = RuntimeLifecycleController(
      runtime: runtime,
      stopSettleDelay: Duration.zero,
      stopVerificationTimeout: const Duration(milliseconds: 30),
    );
    addTearDown(controller.dispose);
    addTearDown(runtime.dispose);
    expect(
      await controller
          .stopRuntime(reason: 'hung_status')
          .timeout(const Duration(milliseconds: 200)),
      isFalse,
    );
    pending.complete(<String, dynamic>{
      'running': false,
      'recordedServiceAlive': false,
      'activeRuntimeOwner': false,
    });
    await Future<void>.delayed(Duration.zero);
    expect(runtime.statusCalls, 1);
  });

  test(
    'early failure event does not allow full restart over old core',
    () async {
      final runtime = _FakeRuntime(ignoreStop: true);
      final controller = RuntimeLifecycleController(
        runtime: runtime,
        stopSettleDelay: Duration.zero,
        stopVerificationTimeout: const Duration(milliseconds: 80),
      );
      addTearDown(controller.dispose);
      addTearDown(runtime.dispose);
      final restarting = controller.applyRuntimeBuild(
        build: _build(),
        useVpn: true,
        policy: RuntimeApplyPolicy.fullServiceRestart,
        promotePreparedConfig: (_) {},
        cacheStartedBuild: (_) {},
        logCall: (_, _) {},
        trimMemory: (_) {},
        onWatchdogTimeout: (_) {},
      );
      await Future<void>.delayed(const Duration(milliseconds: 10));
      runtime.running = false;
      runtime.emitStateEvent(running: false, error: 'close_failed');
      final result = await restarting;
      expect(result.success, isFalse);
      expect(runtime.startPreparedCalls, 0);
      expect(runtime.prepareVpnCalls, 0);
    },
  );

  test('stop runtime returns false if stop verification times out', () async {
    final runtime = _FakeRuntime(running: true, ignoreStop: true);
    final controller = RuntimeLifecycleController(
      runtime: runtime,
      stopSettleDelay: Duration.zero,
      stopVerificationTimeout: const Duration(milliseconds: 100),
    );
    addTearDown(() {
      controller.dispose();
      runtime.dispose();
    });

    final stopped = await controller.stopRuntime(reason: 'test_timeout');
    expect(stopped, isFalse);
    expect(runtime.stopCalls, 1);
  });
}

SingboxConfigBuildResult _build() {
  return const SingboxConfigBuildResult(
    plan: SingboxBuildPlan(
      config: <String, dynamic>{},
      proxyOutboundTagsByIndex: <int, String>{0: 'vless-1'},
      visibleProxyOutboundCount: 1,
    ),
    configJson: '',
    configPath: 'prepared.json',
    configLength: 2,
    configOutboundCount: 1,
    configInboundCount: 1,
    configRouteRuleCount: 4,
    invalidOutbounds: <InvalidStartupOutbound>[],
    invalidOutboundCount: 0,
    selectedProxyInvalid: false,
    startableOutboundCount: 1,
  );
}

class _FakeRuntime implements RuntimeLifecycleRuntime {
  _FakeRuntime({
    this.running = true,
    this.interfaceUsable = true,
    this.startCompletes = true,
    this.failApplyAndStopRuntime = false,
    this.ignoreStop = false,
    this.confirmStartImmediately = true,
    this.confirmApplyImmediately = true,
    this.hangApply = false,
  }) : recordedServiceAlive = running,
       activeRuntimeOwner = running,
       runtimeGeneration = running ? 1 : 0;

  bool running;
  String mode = 'vpn';
  bool interfaceUsable;
  bool startCompletes;
  bool failApplyAndStopRuntime;
  bool ignoreStop;
  bool confirmStartImmediately;
  bool confirmApplyImmediately;
  bool hangApply;
  bool recordedServiceAlive;
  bool activeRuntimeOwner;
  int runtimeGeneration;
  int applyPreparedConfigCalls = 0;
  int applyConfigCalls = 0;
  int stopCalls = 0;
  int prepareVpnCalls = 0;
  int startPreparedCalls = 0;
  int? lastExpectedExternalStopRevision;
  int statusCalls = 0;
  Future<Map<String, dynamic>> Function()? statusResponse;
  bool? lastRestartCore;

  final StreamController<Map<String, dynamic>> _eventsController =
      StreamController<Map<String, dynamic>>.broadcast();

  @override
  Stream<Map<String, dynamic>> get events => _eventsController.stream;

  void dispose() {
    _eventsController.close();
  }

  @override
  Future<void> applyConfig({
    required String config,
    required bool useVpn,
    required bool restartCore,
    int? expectedExternalStopRevision,
  }) async {
    lastExpectedExternalStopRevision = expectedExternalStopRevision;
    applyConfigCalls++;
    lastRestartCore = restartCore;
    running = true;
    mode = useVpn ? 'vpn' : 'proxy';
    if (restartCore && confirmApplyImmediately) {
      confirmStarted(useVpn: useVpn);
    }
  }

  @override
  Future<void> applyPreparedConfig({
    required bool useVpn,
    required bool restartCore,
    int? expectedExternalStopRevision,
  }) async {
    lastExpectedExternalStopRevision = expectedExternalStopRevision;
    applyPreparedConfigCalls++;
    lastRestartCore = restartCore;
    if (hangApply) {
      await Completer<void>().future;
    }
    if (failApplyAndStopRuntime) {
      failApplyAndStopRuntime = false;
      running = false;
      throw StateError('runtime stopped during safe restart');
    }
    running = true;
    mode = useVpn ? 'vpn' : 'proxy';
    if (restartCore && confirmApplyImmediately) {
      confirmStarted(useVpn: useVpn);
    }
  }

  @override
  Future<NetworkInterfaceSnapshot> getNetworkInterfaceState() async {
    if (!interfaceUsable) {
      return NetworkInterfaceSnapshot.unavailable;
    }
    return const NetworkInterfaceSnapshot(
      available: true,
      interfaceName: 'wlan0',
      interfaceIndex: 1,
      generation: 1,
      reason: 'test',
      updatedAtMillis: 1,
    );
  }

  @override
  Future<bool> prepareVpn({required bool requiresVpn}) async {
    prepareVpnCalls++;
    return true;
  }

  @override
  Future<void> start({
    required String config,
    required bool useVpn,
    int? expectedExternalStopRevision,
  }) async {
    lastExpectedExternalStopRevision = expectedExternalStopRevision;
    if (!startCompletes) {
      await Future<void>.delayed(const Duration(minutes: 1));
    }
    mode = useVpn ? 'vpn' : 'proxy';
    if (confirmStartImmediately) {
      confirmStarted(useVpn: useVpn);
    }
  }

  @override
  Future<void> startPrepared({
    required bool useVpn,
    int? expectedExternalStopRevision,
  }) async {
    lastExpectedExternalStopRevision = expectedExternalStopRevision;
    startPreparedCalls++;
    if (!startCompletes) {
      await Future<void>.delayed(const Duration(minutes: 1));
    }
    mode = useVpn ? 'vpn' : 'proxy';
    if (confirmStartImmediately) {
      confirmStarted(useVpn: useVpn);
    }
  }

  @override
  Future<Map<String, dynamic>> status() async {
    statusCalls++;
    if (statusResponse != null) return statusResponse!();
    return <String, dynamic>{
      'running': running,
      'mode': mode,
      'runtimeGeneration': runtimeGeneration,
      'recordedServiceAlive': recordedServiceAlive,
      'activeRuntimeOwner': activeRuntimeOwner,
    };
  }

  @override
  Future<void> stop({required String reason}) async {
    stopCalls++;
    if (!ignoreStop) {
      running = false;
      recordedServiceAlive = false;
      activeRuntimeOwner = false;
      runtimeGeneration = 0;
    }
  }

  void confirmStarted({required bool useVpn}) {
    running = true;
    mode = useVpn ? 'vpn' : 'proxy';
    recordedServiceAlive = true;
    activeRuntimeOwner = true;
    runtimeGeneration++;
    _eventsController.add(<String, dynamic>{
      'type': 'state',
      'running': true,
      'mode': mode,
      'runtimeGeneration': runtimeGeneration,
      'error': null,
    });
  }

  void emitStateEvent({
    required bool running,
    bool? recordedServiceAlive,
    bool? activeRuntimeOwner,
    String? error,
  }) {
    _eventsController.add(<String, dynamic>{
      'type': 'state',
      'running': running,
      'mode': mode,
      'runtimeGeneration': runtimeGeneration,
      'recordedServiceAlive': recordedServiceAlive ?? this.recordedServiceAlive,
      'activeRuntimeOwner': activeRuntimeOwner ?? this.activeRuntimeOwner,
      'error': error,
    });
  }

  void confirmStopped() {
    running = false;
    recordedServiceAlive = false;
    activeRuntimeOwner = false;
    runtimeGeneration = 0;
    _eventsController.add(<String, dynamic>{
      'type': 'state',
      'running': false,
      'mode': mode,
      'runtimeGeneration': runtimeGeneration,
      'recordedServiceAlive': false,
      'activeRuntimeOwner': false,
      'error': null,
    });
  }
}
