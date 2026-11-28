import 'dart:async';

import 'package:meow_client/app/app_background_tasks.dart';
import 'package:meow_client/logging/app_log_store.dart';
import 'package:meow_client/singbox/singbox_api.g.dart' as pigeon;
import 'package:meow_client/singbox/singbox_runtime.dart';

enum RuntimeApplyPolicy { logOnly, safeCoreRestart, fullServiceRestart }

bool runtimeModeMatches(String? mode, {required bool useVpn}) =>
    mode == (useVpn ? 'vpn' : 'proxy');

class RuntimeLifecycleResult {
  const RuntimeLifecycleResult({
    required this.success,
    required this.policy,
    this.timedOut = false,
    this.recovered = false,
    this.error,
  });

  const RuntimeLifecycleResult.success({
    required RuntimeApplyPolicy policy,
    bool recovered = false,
  }) : this(success: true, policy: policy, recovered: recovered);

  const RuntimeLifecycleResult.failure({
    required RuntimeApplyPolicy policy,
    String? error,
    bool timedOut = false,
  }) : this(success: false, policy: policy, error: error, timedOut: timedOut);

  final bool success;
  final RuntimeApplyPolicy policy;
  final bool timedOut;
  final bool recovered;
  final String? error;
}

abstract interface class RuntimeLifecycleRuntime {
  Future<void> start({
    required String config,
    required bool useVpn,
    int? expectedExternalStopRevision,
  });

  Future<void> startPrepared({
    required bool useVpn,
    int? expectedExternalStopRevision,
  });

  Future<void> applyConfig({
    required String config,
    required bool useVpn,
    required bool restartCore,
    int? expectedExternalStopRevision,
  });

  Future<void> applyPreparedConfig({
    required bool useVpn,
    required bool restartCore,
    int? expectedExternalStopRevision,
  });

  Future<void> stop({required String reason});

  Future<bool> prepareVpn({required bool requiresVpn});

  Future<Map<String, dynamic>> status();

  Future<NetworkInterfaceSnapshot> getNetworkInterfaceState();

  Stream<Map<String, dynamic>> get events;
}

class SingboxRuntimeLifecycleRuntime implements RuntimeLifecycleRuntime {
  SingboxRuntimeLifecycleRuntime([SingboxRuntime? runtime])
    : _runtime = runtime ?? SingboxRuntime.instance;

  final SingboxRuntime _runtime;

  @override
  Stream<Map<String, dynamic>> get events => _runtime.events;

  @override
  Future<void> applyConfig({
    required String config,
    required bool useVpn,
    required bool restartCore,
    int? expectedExternalStopRevision,
  }) {
    return _runtime.applyConfig(
      config: config,
      useVpn: useVpn,
      restartCore: restartCore,
      expectedExternalStopRevision: expectedExternalStopRevision,
    );
  }

  @override
  Future<void> applyPreparedConfig({
    required bool useVpn,
    required bool restartCore,
    int? expectedExternalStopRevision,
  }) {
    return _runtime.applyPreparedConfig(
      useVpn: useVpn,
      restartCore: restartCore,
      expectedExternalStopRevision: expectedExternalStopRevision,
    );
  }

  @override
  Future<NetworkInterfaceSnapshot> getNetworkInterfaceState() {
    return _runtime.getNetworkInterfaceState();
  }

  @override
  Future<bool> prepareVpn({required bool requiresVpn}) {
    return _runtime.prepareVpn(requiresVpn: requiresVpn);
  }

  @override
  Future<void> start({
    required String config,
    required bool useVpn,
    int? expectedExternalStopRevision,
  }) {
    return _runtime.start(
      config: config,
      useVpn: useVpn,
      expectedExternalStopRevision: expectedExternalStopRevision,
    );
  }

  @override
  Future<void> startPrepared({
    required bool useVpn,
    int? expectedExternalStopRevision,
  }) {
    return _runtime.startPrepared(
      useVpn: useVpn,
      expectedExternalStopRevision: expectedExternalStopRevision,
    );
  }

  @override
  Future<Map<String, dynamic>> status() => _runtime.status();

  @override
  Future<void> stop({required String reason}) => _runtime.stop(reason: reason);
}

typedef RuntimeBuildHook = FutureOr<void> Function(SingboxConfigBuildResult);
typedef RuntimeVoidHook = void Function(SingboxConfigBuildResult);
typedef RuntimeLogHook = void Function(String method, String detail);
typedef RuntimeTimeoutHook =
    FutureOr<void> Function(RuntimeLifecycleResult result);

class RuntimeLifecycleController {
  RuntimeLifecycleController({
    RuntimeLifecycleRuntime? runtime,
    this.startTimeout = const Duration(seconds: 15),
    // Android's native stop path can wait 8.5 s and then verify service owner
    // release. Keep the Dart RPC deadline longer than the native contract.
    this.stopTimeout = const Duration(seconds: 12),
    this.stopVerificationTimeout = const Duration(seconds: 2),
    this.stopSettleDelay = Duration.zero,
    this.healthCheckTimeout = const Duration(seconds: 6),
  }) : _runtime = runtime ?? SingboxRuntimeLifecycleRuntime();

  final RuntimeLifecycleRuntime _runtime;
  final Duration startTimeout;
  final Duration stopTimeout;
  final Duration stopVerificationTimeout;
  final Duration stopSettleDelay;
  final Duration healthCheckTimeout;

  Timer? _startWatchdogTimer;
  int _startWatchdogGeneration = 0;
  int _handledStartTimeoutGeneration = 0;

  bool get startWatchdogActive => _startWatchdogTimer != null;

  void dispose() {
    cancelStartWatchdog();
  }

  void cancelStartWatchdog() {
    _startWatchdogGeneration++;
    _startWatchdogTimer?.cancel();
    _startWatchdogTimer = null;
  }

  Future<RuntimeLifecycleResult> startRuntimeWithBuild({
    required SingboxConfigBuildResult build,
    required bool useVpn,
    int? expectedExternalStopRevision,
    required RuntimeBuildHook promotePreparedConfig,
    required RuntimeVoidHook cacheStartedBuild,
    required RuntimeLogHook logCall,
    required void Function(String reason) trimMemory,
    required RuntimeTimeoutHook onWatchdogTimeout,
  }) async {
    trimMemory('before_runtime_start_build');
    cacheStartedBuild(build);
    Future<void> startFuture;
    if (build.hasPreparedConfig) {
      await promotePreparedConfig(build);
      logCall(
        'startPrepared',
        'reason=start runtime useVpn=$useVpn '
            'configOutbounds=${build.configOutboundCount}',
      );
      final watchdogGeneration = _armStartWatchdog(
        useVpn: useVpn,
        onTimeout: onWatchdogTimeout,
      );
      startFuture = _runtime.startPrepared(
        useVpn: useVpn,
        expectedExternalStopRevision: expectedExternalStopRevision,
      );
      return _waitForStartFuture(
        startFuture,
        watchdogGeneration: watchdogGeneration,
        useVpn: useVpn,
      );
    } else {
      logCall(
        'start',
        'reason=start runtime useVpn=$useVpn '
            'configOutbounds=${build.configOutboundCount} '
            'configChars=${build.configLength}',
      );
      final watchdogGeneration = _armStartWatchdog(
        useVpn: useVpn,
        onTimeout: onWatchdogTimeout,
      );
      startFuture = _runtime.start(
        config: build.configJson,
        useVpn: useVpn,
        expectedExternalStopRevision: expectedExternalStopRevision,
      );
      return _waitForStartFuture(
        startFuture,
        watchdogGeneration: watchdogGeneration,
        useVpn: useVpn,
      );
    }
  }

  Future<RuntimeLifecycleResult> _waitForStartFuture(
    Future<void> startFuture, {
    required int watchdogGeneration,
    required bool useVpn,
  }) async {
    final deadline = DateTime.now().add(startTimeout);
    try {
      await startFuture.timeout(startTimeout);
      final startConfirmed = await _waitForStartedRuntime(
        useVpn: useVpn,
        deadline: deadline,
      );
      if (!startConfirmed) {
        throw TimeoutException(
          'Native runtime start was not confirmed',
          startTimeout,
        );
      }
      cancelStartWatchdog();
      return const RuntimeLifecycleResult.success(
        policy: RuntimeApplyPolicy.fullServiceRestart,
      );
    } on TimeoutException catch (error, stackTrace) {
      return _handleImmediateStartTimeout(
        generation: watchdogGeneration,
        useVpn: useVpn,
        error: error,
        stackTrace: stackTrace,
      );
    } catch (error, stackTrace) {
      cancelStartWatchdog();
      AppLogStore.error(
        'sing-box',
        'runtime start failed useVpn=$useVpn error=$error\n$stackTrace',
      );
      return RuntimeLifecycleResult.failure(
        policy: RuntimeApplyPolicy.fullServiceRestart,
        error: error.toString(),
      );
    }
  }

  Future<bool> _waitForStartedRuntime({
    required bool useVpn,
    required DateTime deadline,
  }) async {
    final initialRemaining = deadline.difference(DateTime.now());
    if (initialRemaining <= Duration.zero) {
      return false;
    }

    final completer = Completer<bool>();
    var lastStatus = const <String, dynamic>{};
    var probing = false;
    var disposed = false;
    var sawIncompleteRunningEvent = false;
    var recheckAfterProbe = false;
    StreamSubscription<Map<String, dynamic>>? subscription;
    Timer? fallbackTimer;
    const followUpProbeTimeout = Duration(milliseconds: 800);

    Future<void> probeStatus(Duration maximumTimeout) async {
      if (disposed || completer.isCompleted || probing) return;
      final remaining = deadline.difference(DateTime.now());
      if (remaining <= Duration.zero) {
        completer.complete(false);
        return;
      }
      probing = true;
      try {
        final status = await _runtime.status().timeout(
          remaining < maximumTimeout ? remaining : maximumTimeout,
        );
        if (disposed || completer.isCompleted) return;
        lastStatus = status;
        if (_isStartedRuntimeStatus(status, useVpn: useVpn)) {
          AppLogStore.info(
            'runtime',
            'runtime start confirmed via status mode=${status['mode']} '
                'generation=${status['runtimeGeneration']}',
          );
          completer.complete(true);
        }
      } catch (error) {
        if (!disposed && !completer.isCompleted) {
          AppLogStore.warning(
            'runtime',
            'status probe during start check was non-fatal: $error',
          );
        }
      } finally {
        probing = false;
        if (recheckAfterProbe) {
          recheckAfterProbe = false;
          unawaited(probeStatus(followUpProbeTimeout));
        }
      }
    }

    try {
      // A running event can arrive while the first platform status is pending.
      // Let whichever confirmation arrives first advance startup.
      subscription = _runtime.events.listen(
        (event) {
          if (completer.isCompleted) return;
          final type = event['type']?.toString() ?? '';
          if (type == pigeon.runtimeEventState) {
            final running = event['running'] == true;
            final mode = event['mode']?.toString() ?? '';
            final runtimeGeneration =
                (event['runtimeGeneration'] as num?)?.toInt() ?? 0;
            if (running &&
                runtimeModeMatches(mode, useVpn: useVpn) &&
                runtimeGeneration > 0) {
              if (event['recordedServiceAlive'] == false ||
                  event['activeRuntimeOwner'] == false) {
                if (!sawIncompleteRunningEvent) {
                  // Android can emit running before publishing service
                  // ownership. Verify again without waiting for the heartbeat.
                  sawIncompleteRunningEvent = true;
                  if (probing) {
                    recheckAfterProbe = true;
                  } else {
                    unawaited(probeStatus(followUpProbeTimeout));
                  }
                }
                return;
              }
              AppLogStore.info(
                'runtime',
                'runtime start confirmed via event mode=$mode '
                    'generation=$runtimeGeneration',
              );
              completer.complete(true);
            }
          }
        },
        onError: (Object error) {
          AppLogStore.warning(
            'runtime',
            'runtime event error during start: $error',
          );
        },
      );
      unawaited(probeStatus(const Duration(seconds: 1)));

      // Low-frequency heartbeat (1.5s) to guard against dropped stream frames
      fallbackTimer = Timer.periodic(const Duration(milliseconds: 1500), (_) {
        unawaited(probeStatus(followUpProbeTimeout));
      });

      final remainingWait = deadline.difference(DateTime.now());
      if (remainingWait <= Duration.zero) {
        return false;
      }

      final confirmed = await completer.future.timeout(
        remainingWait,
        onTimeout: () => false,
      );

      if (!confirmed) {
        AppLogStore.warning(
          'runtime',
          'runtime start was not confirmed useVpn=$useVpn '
              'running=${lastStatus['running']} mode=${lastStatus['mode']} '
              'generation=${lastStatus['runtimeGeneration']} '
              'recordedServiceAlive=${lastStatus['recordedServiceAlive']} '
              'activeRuntimeOwner=${lastStatus['activeRuntimeOwner']}',
        );
      }
      return confirmed;
    } finally {
      disposed = true;
      fallbackTimer?.cancel();
      await subscription?.cancel();
    }
  }

  bool _isStartedRuntimeStatus(
    Map<String, dynamic> status, {
    required bool useVpn,
  }) {
    final runtimeGeneration =
        (status['runtimeGeneration'] as num?)?.toInt() ?? 0;
    return status['running'] == true &&
        runtimeModeMatches(status['mode']?.toString(), useVpn: useVpn) &&
        status['recordedServiceAlive'] == true &&
        status['activeRuntimeOwner'] == true &&
        runtimeGeneration > 0;
  }

  Future<RuntimeLifecycleResult> applyRuntimeBuild({
    required SingboxConfigBuildResult build,
    required bool useVpn,
    int? expectedExternalStopRevision,
    required RuntimeApplyPolicy policy,
    required RuntimeBuildHook promotePreparedConfig,
    required RuntimeVoidHook cacheStartedBuild,
    required RuntimeLogHook logCall,
    required void Function(String reason) trimMemory,
    required RuntimeTimeoutHook onWatchdogTimeout,
  }) async {
    var preparedBuildPromoted = false;

    Future<void> promotePreparedConfigOnce(
      SingboxConfigBuildResult candidate,
    ) async {
      if (preparedBuildPromoted && candidate.hasPreparedConfig) {
        return;
      }
      await promotePreparedConfig(candidate);
      preparedBuildPromoted = candidate.hasPreparedConfig;
    }

    AppLogStore.info(
      'runtime',
      'config apply policy=${policy.name} useVpn=$useVpn '
          'outbounds=${build.configOutboundCount} '
          'routeRules=${build.configRouteRuleCount}',
    );
    if (policy == RuntimeApplyPolicy.logOnly) {
      return const RuntimeLifecycleResult.success(
        policy: RuntimeApplyPolicy.logOnly,
      );
    }
    if (policy == RuntimeApplyPolicy.fullServiceRestart) {
      return fullServiceRestart(
        build: build,
        useVpn: useVpn,
        expectedExternalStopRevision: expectedExternalStopRevision,
        reason: 'config_changed',
        promotePreparedConfig: promotePreparedConfigOnce,
        cacheStartedBuild: cacheStartedBuild,
        logCall: logCall,
        trimMemory: trimMemory,
        onWatchdogTimeout: onWatchdogTimeout,
      );
    }

    final previousRuntimeGeneration = await _readActiveRuntimeGeneration(
      useVpn: useVpn,
    );
    if (previousRuntimeGeneration == null) {
      AppLogStore.warning(
        'runtime',
        'safe core restart skipped because the active runtime generation '
            'could not be confirmed',
      );
      final recovered = await fullServiceRestart(
        build: build,
        useVpn: useVpn,
        expectedExternalStopRevision: expectedExternalStopRevision,
        reason: 'safe_core_restart_precondition_failed',
        promotePreparedConfig: promotePreparedConfigOnce,
        cacheStartedBuild: cacheStartedBuild,
        logCall: logCall,
        trimMemory: trimMemory,
        onWatchdogTimeout: onWatchdogTimeout,
      );
      if (!recovered.success) {
        return recovered;
      }
      return const RuntimeLifecycleResult.success(
        policy: RuntimeApplyPolicy.safeCoreRestart,
        recovered: true,
      );
    }

    try {
      await _applyBuild(
        build: build,
        useVpn: useVpn,
        restartCore: true,
        expectedExternalStopRevision: expectedExternalStopRevision,
        promotePreparedConfig: promotePreparedConfigOnce,
        cacheStartedBuild: cacheStartedBuild,
        logCall: logCall,
      );
      final healthy = await _waitForHealthyRuntime(
        useVpn: useVpn,
        newerThanRuntimeGeneration: previousRuntimeGeneration,
      );
      if (healthy) {
        return const RuntimeLifecycleResult.success(
          policy: RuntimeApplyPolicy.safeCoreRestart,
        );
      }
      AppLogStore.warning(
        'runtime',
        'runtime_interface_recovery reason=safe_core_restart_health_failed',
      );
      final recovered = await fullServiceRestart(
        build: build,
        useVpn: useVpn,
        expectedExternalStopRevision: expectedExternalStopRevision,
        reason: 'runtime_interface_recovery',
        promotePreparedConfig: promotePreparedConfigOnce,
        cacheStartedBuild: cacheStartedBuild,
        logCall: logCall,
        trimMemory: trimMemory,
        onWatchdogTimeout: onWatchdogTimeout,
      );
      if (!recovered.success) {
        return recovered;
      }
      return const RuntimeLifecycleResult.success(
        policy: RuntimeApplyPolicy.safeCoreRestart,
        recovered: true,
      );
    } catch (error, stackTrace) {
      AppLogStore.error(
        'sing-box',
        'Failed to apply runtime config policy=${policy.name}: '
            '$error\n$stackTrace',
      );
      if (policy == RuntimeApplyPolicy.safeCoreRestart) {
        final runtimeStillHealthy = await _waitForHealthyRuntime(
          useVpn: useVpn,
        );
        if (!runtimeStillHealthy) {
          AppLogStore.warning(
            'runtime',
            'runtime_interface_recovery reason=safe_core_restart_exception',
          );
          final recovered = await fullServiceRestart(
            build: build,
            useVpn: useVpn,
            expectedExternalStopRevision: expectedExternalStopRevision,
            reason: 'safe_core_restart_exception',
            promotePreparedConfig: promotePreparedConfigOnce,
            cacheStartedBuild: cacheStartedBuild,
            logCall: logCall,
            trimMemory: trimMemory,
            onWatchdogTimeout: onWatchdogTimeout,
          );
          if (recovered.success) {
            return const RuntimeLifecycleResult.success(
              policy: RuntimeApplyPolicy.safeCoreRestart,
              recovered: true,
            );
          }
        }
      }
      return RuntimeLifecycleResult.failure(
        policy: policy,
        error: error.toString(),
        timedOut: error is TimeoutException,
      );
    }
  }

  Future<RuntimeLifecycleResult> fullServiceRestart({
    required SingboxConfigBuildResult build,
    required bool useVpn,
    int? expectedExternalStopRevision,
    required String reason,
    required RuntimeBuildHook promotePreparedConfig,
    required RuntimeVoidHook cacheStartedBuild,
    required RuntimeLogHook logCall,
    required void Function(String reason) trimMemory,
    required RuntimeTimeoutHook onWatchdogTimeout,
  }) async {
    try {
      logCall('stop', 'reason=$reason before runtime restart useVpn=$useVpn');
      final stopConfirmed = await stopRuntime(reason: reason);
      if (!stopConfirmed) {
        AppLogStore.error(
          'runtime',
          'runtime restart blocked because the previous service/TUN stop '
              'was not confirmed reason=$reason useVpn=$useVpn',
        );
        return const RuntimeLifecycleResult.failure(
          policy: RuntimeApplyPolicy.fullServiceRestart,
          error: 'runtime_stop_unconfirmed',
        );
      }
      trimMemory('before_runtime_restart');
      final granted = await _runtime.prepareVpn(requiresVpn: useVpn);
      if (!granted) {
        return const RuntimeLifecycleResult.failure(
          policy: RuntimeApplyPolicy.fullServiceRestart,
          error: 'vpn_permission_denied',
        );
      }
      return await startRuntimeWithBuild(
        build: build,
        useVpn: useVpn,
        expectedExternalStopRevision: expectedExternalStopRevision,
        promotePreparedConfig: promotePreparedConfig,
        cacheStartedBuild: cacheStartedBuild,
        logCall: logCall,
        trimMemory: trimMemory,
        onWatchdogTimeout: onWatchdogTimeout,
      );
    } catch (error, stackTrace) {
      cancelStartWatchdog();
      AppLogStore.error(
        'sing-box',
        'runtime full restart failed reason=$reason useVpn=$useVpn '
            'error=$error\n$stackTrace',
      );
      return RuntimeLifecycleResult.failure(
        policy: RuntimeApplyPolicy.fullServiceRestart,
        error: error.toString(),
      );
    }
  }

  Future<bool> stopRuntime({required String reason}) async {
    cancelStartWatchdog();
    try {
      await _runtime.stop(reason: reason).timeout(stopTimeout);
    } catch (error, stackTrace) {
      AppLogStore.warning(
        'runtime',
        'native runtime stop call failed reason=$reason error=$error\n'
            '$stackTrace',
      );
    }
    final stopped = await _waitForStoppedRuntime();
    if (!stopped) {
      AppLogStore.error(
        'runtime',
        'native runtime stop was not confirmed reason=$reason',
      );
    }
    return stopped;
  }

  Future<bool> _waitForStoppedRuntime() async {
    if (stopSettleDelay > Duration.zero) {
      await Future<void>.delayed(stopSettleDelay);
    }
    final deadline = DateTime.now().add(stopVerificationTimeout);

    final completer = Completer<bool>();
    StreamSubscription<Map<String, dynamic>>? subscription;
    Timer? fallbackTimer;
    var disposed = false;
    var probing = false;
    var probeRequested = false;

    void completeOnce(bool result) {
      if (!completer.isCompleted) {
        completer.complete(result);
      }
    }

    Future<void> probeStatus() async {
      if (disposed || completer.isCompleted) return;
      probeRequested = true;
      if (probing) return;
      probing = true;
      try {
        do {
          probeRequested = false;
          final remaining = deadline.difference(DateTime.now());
          if (remaining <= Duration.zero) {
            completeOnce(false);
            return;
          }
          try {
            final status = await _runtime.status().timeout(
              remaining < const Duration(milliseconds: 500)
                  ? remaining
                  : const Duration(milliseconds: 500),
            );
            if (!disposed && _isStoppedRuntimeStatus(status)) {
              completeOnce(true);
            }
          } catch (error) {
            if (!disposed) {
              AppLogStore.warning(
                'runtime',
                'status verification during stop was non-fatal: $error',
              );
            }
          }
        } while (probeRequested && !disposed && !completer.isCompleted);
      } finally {
        probing = false;
      }
    }

    try {
      // Subscribe before the first probe so a stop during that probe is not
      // lost. Events are hints, never authoritative cleanup acknowledgements.
      subscription = _runtime.events.listen(
        (event) {
          if (event['type'] == pigeon.runtimeEventState &&
              event['running'] == false) {
            unawaited(probeStatus());
          }
        },
        onError: (Object error) {
          AppLogStore.warning(
            'runtime',
            'runtime event error during stop: $error',
          );
        },
      );
      fallbackTimer = Timer.periodic(const Duration(milliseconds: 500), (_) {
        unawaited(probeStatus());
      });
      unawaited(probeStatus());

      final remainingWait = deadline.difference(DateTime.now());
      if (remainingWait <= Duration.zero) {
        return false;
      }

      final confirmed = await completer.future.timeout(
        remainingWait,
        onTimeout: () => false,
      );
      return confirmed;
    } finally {
      disposed = true;
      fallbackTimer?.cancel();
      await subscription?.cancel();
    }
  }

  bool _isStoppedRuntimeStatus(Map<String, dynamic> status) {
    return status['running'] == false &&
        status['recordedServiceAlive'] == false &&
        status['activeRuntimeOwner'] == false;
  }

  Future<void> _applyBuild({
    required SingboxConfigBuildResult build,
    required bool useVpn,
    required bool restartCore,
    int? expectedExternalStopRevision,
    required RuntimeBuildHook promotePreparedConfig,
    required RuntimeVoidHook cacheStartedBuild,
    required RuntimeLogHook logCall,
  }) async {
    cacheStartedBuild(build);
    // Bound the apply RPC like start/stop/status already are. Without a
    // deadline a native call that never returns pins the serial apply queue in
    // SingboxConfigCoordinator, so every later settings change queues behind it
    // and never reaches the core. Restarting the core through apply costs about
    // what a start does, so it reuses the tuned start budget; the caller's
    // catch verifies health and falls back to a full service restart.
    if (build.hasPreparedConfig) {
      await promotePreparedConfig(build);
      logCall(
        'applyPreparedConfig',
        'reason=apply runtime useVpn=$useVpn restartCore=$restartCore '
            'configOutbounds=${build.configOutboundCount}',
      );
      return _runtime
          .applyPreparedConfig(
            useVpn: useVpn,
            restartCore: restartCore,
            expectedExternalStopRevision: expectedExternalStopRevision,
          )
          .timeout(startTimeout);
    }
    logCall(
      'applyConfig',
      'reason=apply runtime useVpn=$useVpn restartCore=$restartCore '
          'configOutbounds=${build.configOutboundCount} '
          'configChars=${build.configLength}',
    );
    return _runtime
        .applyConfig(
          config: build.configJson,
          useVpn: useVpn,
          restartCore: restartCore,
          expectedExternalStopRevision: expectedExternalStopRevision,
        )
        .timeout(startTimeout);
  }

  int _armStartWatchdog({
    required bool useVpn,
    required RuntimeTimeoutHook onTimeout,
  }) {
    final generation = ++_startWatchdogGeneration;
    _startWatchdogTimer?.cancel();
    _startWatchdogTimer = Timer(
      startTimeout + const Duration(milliseconds: 250),
      () {
        unawaited(_handleStartWatchdogTimeout(generation, useVpn, onTimeout));
      },
    );
    return generation;
  }

  bool _claimStartTimeoutHandling(int generation) {
    if (generation != _startWatchdogGeneration) {
      return false;
    }
    if (_handledStartTimeoutGeneration == generation) {
      return false;
    }
    _handledStartTimeoutGeneration = generation;
    return true;
  }

  Future<void> _handleStartWatchdogTimeout(
    int generation,
    bool useVpn,
    RuntimeTimeoutHook onTimeout,
  ) async {
    if (generation != _startWatchdogGeneration) {
      return;
    }
    if (!_claimStartTimeoutHandling(generation)) {
      return;
    }
    AppLogStore.error(
      'sing-box',
      'runtime start watchdog timeout useVpn=$useVpn '
          'timeoutMs=${startTimeout.inMilliseconds}',
    );
    final status = await _runtime
        .status()
        .timeout(
          const Duration(seconds: 2),
          onTimeout: () => const <String, dynamic>{'running': false},
        )
        .catchError((_) => const <String, dynamic>{'running': false});
    if (generation != _startWatchdogGeneration) {
      return;
    }
    if (_isStartedRuntimeStatus(status, useVpn: useVpn)) {
      cancelStartWatchdog();
      return;
    }
    try {
      await _runtime
          .stop(reason: 'start_timeout')
          .timeout(const Duration(seconds: 3));
    } catch (stopError) {
      AppLogStore.warning(
        'sing-box',
        'runtime stop after watchdog timeout failed: $stopError',
      );
    }
    if (generation != _startWatchdogGeneration) {
      return;
    }
    cancelStartWatchdog();
    await onTimeout(
      const RuntimeLifecycleResult.failure(
        policy: RuntimeApplyPolicy.fullServiceRestart,
        timedOut: true,
        error: 'start_timeout',
      ),
    );
  }

  Future<RuntimeLifecycleResult> _handleImmediateStartTimeout({
    required int generation,
    required bool useVpn,
    required TimeoutException error,
    required StackTrace stackTrace,
  }) async {
    final claimed = _claimStartTimeoutHandling(generation);
    cancelStartWatchdog();
    if (!claimed) {
      final status = await _runtime
          .status()
          .timeout(
            const Duration(seconds: 2),
            onTimeout: () => const <String, dynamic>{'running': false},
          )
          .catchError((_) => const <String, dynamic>{'running': false});
      if (_isStartedRuntimeStatus(status, useVpn: useVpn)) {
        return const RuntimeLifecycleResult.success(
          policy: RuntimeApplyPolicy.fullServiceRestart,
        );
      }
      return const RuntimeLifecycleResult.failure(
        policy: RuntimeApplyPolicy.fullServiceRestart,
        timedOut: true,
        error: 'start_timeout',
      );
    }
    AppLogStore.error(
      'sing-box',
      'runtime start timeout useVpn=$useVpn '
          'timeoutMs=${startTimeout.inMilliseconds} error=$error\n'
          '$stackTrace',
    );
    final status = await _runtime
        .status()
        .timeout(
          const Duration(seconds: 2),
          onTimeout: () => const <String, dynamic>{'running': false},
        )
        .catchError((_) => const <String, dynamic>{'running': false});
    if (_isStartedRuntimeStatus(status, useVpn: useVpn)) {
      return const RuntimeLifecycleResult.success(
        policy: RuntimeApplyPolicy.fullServiceRestart,
      );
    }
    try {
      await _runtime
          .stop(reason: 'start_timeout')
          .timeout(const Duration(seconds: 3));
    } catch (stopError) {
      AppLogStore.warning(
        'sing-box',
        'runtime stop after start timeout failed: $stopError',
      );
    }
    return const RuntimeLifecycleResult.failure(
      policy: RuntimeApplyPolicy.fullServiceRestart,
      timedOut: true,
      error: 'start_timeout',
    );
  }

  Future<int?> _readActiveRuntimeGeneration({required bool useVpn}) async {
    final status = await _runtime
        .status()
        .timeout(
          const Duration(seconds: 2),
          onTimeout: () => const <String, dynamic>{},
        )
        .catchError((_) => const <String, dynamic>{});
    if (!_isStartedRuntimeStatus(status, useVpn: useVpn)) {
      return null;
    }
    return (status['runtimeGeneration'] as num?)?.toInt();
  }

  Future<bool> _waitForHealthyRuntime({
    required bool useVpn,
    int? newerThanRuntimeGeneration,
  }) async {
    final deadline = DateTime.now().add(healthCheckTimeout);
    var lastStatus = const <String, dynamic>{};
    var lastInterface = NetworkInterfaceSnapshot.unavailable;
    while (DateTime.now().isBefore(deadline)) {
      lastStatus = await _runtime
          .status()
          .timeout(
            const Duration(seconds: 2),
            onTimeout: () => const <String, dynamic>{'running': false},
          )
          .catchError((_) => const <String, dynamic>{'running': false});
      lastInterface = await _runtime
          .getNetworkInterfaceState()
          .timeout(
            const Duration(seconds: 2),
            onTimeout: () => NetworkInterfaceSnapshot.unavailable,
          )
          .catchError((_) => NetworkInterfaceSnapshot.unavailable);
      final running = lastStatus['running'] == true;
      final runtimeGeneration =
          (lastStatus['runtimeGeneration'] as num?)?.toInt() ?? 0;
      final runtimeReady = _isStartedRuntimeStatus(lastStatus, useVpn: useVpn);
      final generationAdvanced =
          newerThanRuntimeGeneration == null ||
          runtimeGeneration > newerThanRuntimeGeneration;
      AppLogStore.info(
        'runtime',
        'runtime health check running=$running '
            'runtimeReady=$runtimeReady generation=$runtimeGeneration '
            'requiredGeneration>${newerThanRuntimeGeneration ?? 0} '
            'interfaceUsable=${lastInterface.usable} '
            'interface=${lastInterface.interfaceName} '
            'index=${lastInterface.interfaceIndex} '
            'reason=${lastInterface.reason}',
      );
      if (runtimeReady && generationAdvanced && lastInterface.usable) {
        return true;
      }
      await Future<void>.delayed(const Duration(milliseconds: 350));
    }
    final running = lastStatus['running'] == true;
    final runtimeGeneration =
        (lastStatus['runtimeGeneration'] as num?)?.toInt() ?? 0;
    AppLogStore.warning(
      'runtime',
      'runtime health check failed running=$running '
          'generation=$runtimeGeneration '
          'requiredGeneration>${newerThanRuntimeGeneration ?? 0} '
          'interfaceUsable=${lastInterface.usable} '
          'interface=${lastInterface.interfaceName} '
          'index=${lastInterface.interfaceIndex} '
          'reason=${lastInterface.reason}',
    );
    return false;
  }
}
