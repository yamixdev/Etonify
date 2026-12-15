import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';

import 'package:meow_client/app/app_background_tasks.dart';
import 'package:meow_client/app/runtime_lifecycle_controller.dart';
import 'package:meow_client/data/adblock/ad_block_rule_set_service.dart';
import 'package:meow_client/data/local/app_settings_store.dart';
import 'package:meow_client/data/routing/traffic_rule_override.dart';
import 'package:meow_client/data/routing/traffic_rule_preset.dart';
import 'package:meow_client/data/routing/russia_route_data_service.dart';
import 'package:meow_client/logging/app_log_store.dart';
import 'package:meow_client/models/subscription.dart';
import 'package:meow_client/models/core_settings.dart';
import 'package:meow_client/singbox/libbox_capabilities.dart';
import 'package:meow_client/singbox/runtime_start_error.dart';
import 'package:meow_client/singbox/singbox_runtime.dart';

Future<Set<String>?> _ruleSetPathsInBackground(String content) =>
    Isolate.run(() => _ruleSetPaths(content));

Set<String>? _ruleSetPaths(String content) {
  try {
    final config = jsonDecode(content);
    if (config is! Map) return null;
    final route = config['route'];
    if (route == null) return <String>{};
    if (route is! Map) return null;
    final rules = route['rule_set'];
    if (rules == null) return <String>{};
    if (rules is! List) return null;
    return {
      for (final rule in rules)
        if (rule is Map && rule['type'] == 'local' && rule['path'] is String)
          rule['path'] as String,
    };
  } on FormatException {
    return null;
  }
}

enum SingboxConfigCoordinatorPhase {
  reconfiguring,
  stopping,
  connected,
  failed,
}

class ProbeConfigBuildResult {
  const ProbeConfigBuildResult({
    required this.build,
    required this.probeFingerprint,
    this.invalidOutbounds = const {},
  });

  final SingboxConfigBuildResult build;
  final String probeFingerprint;
  final Map<String, String> invalidOutbounds;
}

Future<String> _probeFingerprintInBackground(Map<String, dynamic> config) =>
    Isolate.run(
      () => probeFingerprintForConfig(config),
      debugName: 'meow-probe-fingerprint',
    );

/// Hashes probe-relevant configuration without the current selector choice or
/// local inbounds. The same physical servers can continue after TUN startup.
String probeFingerprintForConfig(Map<String, dynamic> config) {
  final outbounds = (config['outbounds'] as List? ?? const <Object>[])
      .whereType<Map<String, dynamic>>()
      .map((outbound) {
        final normalized = Map<String, dynamic>.from(outbound);
        if (normalized['type'] == 'selector') normalized.remove('default');
        return normalized;
      })
      .toList(growable: false);
  final route = Map<String, dynamic>.from(config['route'] as Map? ?? const {});
  final dns = Map<String, dynamic>.from(config['dns'] as Map? ?? const {});
  // The builder emits this only when the TUN inbound is enabled. It controls
  // application DNS behavior, not whether a proxy endpoint can be probed.
  dns.remove('strategy');
  route['rules'] = (route['rules'] as List? ?? const <Object>[])
      .whereType<Map<String, dynamic>>()
      .where((rule) => rule['inbound'] != 'tun-in')
      .toList(growable: false);
  return sha256
      .convert(
        utf8.encode(
          jsonEncode(<String, Object?>{
            'outbounds': outbounds,
            'dns': dns,
            'route': route,
            'experimental': config['experimental'],
          }),
        ),
      )
      .toString();
}

enum SingboxConfigApplyStatus {
  validated,
  applied,
  skipped,
  superseded,
  failed,
}

class SingboxConfigApplyResult {
  const SingboxConfigApplyResult({
    required this.status,
    required this.reason,
    this.generation = 0,
    this.error = '',
    this.runtimeGeneration = 0,
  });

  final SingboxConfigApplyStatus status;
  final String reason;
  final int generation;
  final String error;
  final int runtimeGeneration;

  bool get success =>
      status == SingboxConfigApplyStatus.validated ||
      status == SingboxConfigApplyStatus.applied ||
      status == SingboxConfigApplyStatus.skipped;

  bool get superseded => status == SingboxConfigApplyStatus.superseded;
}

class SingboxConfigCoordinatorSnapshot {
  const SingboxConfigCoordinatorSnapshot({
    required this.connected,
    required this.runtimeTransitionInProgress,
    this.externalStopRevision,
    required this.activeSubscription,
    this.coreSettings = const CoreSettings(),
    required this.selectedProxyTag,
    required this.excludedOutboundTags,
    required this.vpnInboundEnabled,
    required this.vpnMtu,
    required this.vpnStrictRoute,
    this.vpnEnableIpv6 = false,
    required this.vpnTunImplementation,
    required this.proxyInboundEnabled,
    required this.proxyMixedListen,
    required this.proxyMixedPort,
    this.proxyUsername = defaultProxyUsername,
    this.proxyPassword = '',
    required this.dnsDirectResolver,
    required this.dnsProxyResolver,
    this.dnsSecureOnly = false,
    this.dnsDirectThroughProxy = false,
    required this.urlTestUrl,
    required this.urlTestIntervalSeconds,
    required this.urlTestTimeoutSeconds,
    required this.urlTestConcurrency,
    required this.urlTestUnavailableCheckIntervalSeconds,
    required this.blockLeaks,
    required this.adBlockEnabled,
    required this.adBlockBlockRuleSetPath,
    required this.adBlockAllowRuleSetPath,
    required this.useRussiaRouteData,
    required this.routeDataAvailable,
    required this.routeDataSourceKind,
    required this.routeDataRelease,
    required this.russiaGeositeRuBlockedPath,
    required this.russiaGeositeRuAvailableOnlyInsidePath,
    required this.russiaGeositeCategoryRuPath,
    required this.russiaGeoipRuBlockedPath,
    required this.russiaGeoipRuWhitelistPath,
    required this.russiaGeoipRuPath,
    required this.russiaCuratedDirectServicesPath,
    required this.russiaAiServicesPath,
    this.russiaSocialServicesPath,
    this.trafficRulePreset = TrafficRulePreset.none,
    this.trafficRuleOverrides = const <TrafficRuleOverride>[],
    required this.bypassLocalNetwork,
    required this.splitRoutingMode,
    required this.splitRoutingPackages,
    required this.logLevel,
    required this.tcpFastOpenEnabled,
    required this.tcpMultiPathEnabled,
    required this.tlsFragmentationMode,
    this.allowUntrustedProxyCertificates = false,
    required this.interruptExistingConnections,
    required this.urlTestStrictTolerance,
    this.experimentalFakeIpEnabled = false,
    required this.markAllServersRussia,
    this.capabilities = LibboxCapabilities.bundledLegacy,
  });

  final bool connected;
  final bool runtimeTransitionInProgress;
  final int? externalStopRevision;
  final Subscription? activeSubscription;
  final CoreSettings coreSettings;
  final String selectedProxyTag;
  final Set<String> excludedOutboundTags;
  final bool vpnInboundEnabled;
  final int vpnMtu;
  final bool vpnStrictRoute;
  final bool vpnEnableIpv6;
  final TunImplementationPreference vpnTunImplementation;
  final bool proxyInboundEnabled;
  final String proxyMixedListen;
  final int proxyMixedPort;
  final String proxyUsername;
  final String proxyPassword;
  final String dnsDirectResolver;
  final String dnsProxyResolver;
  final bool dnsSecureOnly;
  final bool dnsDirectThroughProxy;
  final String urlTestUrl;
  final int urlTestIntervalSeconds;
  final int urlTestTimeoutSeconds;
  final int urlTestConcurrency;
  final int urlTestUnavailableCheckIntervalSeconds;
  final bool blockLeaks;
  final bool adBlockEnabled;
  final String? adBlockBlockRuleSetPath;
  final String? adBlockAllowRuleSetPath;
  final bool useRussiaRouteData;
  final bool routeDataAvailable;
  final String routeDataSourceKind;
  final String? routeDataRelease;
  final String? russiaGeositeRuBlockedPath;
  final String? russiaGeositeRuAvailableOnlyInsidePath;
  final String? russiaGeositeCategoryRuPath;
  final String? russiaGeoipRuBlockedPath;
  final String? russiaGeoipRuWhitelistPath;
  final String? russiaGeoipRuPath;
  final String? russiaCuratedDirectServicesPath;
  final String? russiaAiServicesPath;
  final String? russiaSocialServicesPath;
  final TrafficRulePreset trafficRulePreset;
  final List<TrafficRuleOverride> trafficRuleOverrides;
  final bool bypassLocalNetwork;
  final SplitRoutingMode splitRoutingMode;
  final List<String> splitRoutingPackages;
  final String logLevel;
  final bool tcpFastOpenEnabled;
  final bool tcpMultiPathEnabled;
  final TlsFragmentationMode tlsFragmentationMode;
  final bool allowUntrustedProxyCertificates;
  final bool interruptExistingConnections;
  final bool urlTestStrictTolerance;
  final bool experimentalFakeIpEnabled;
  final bool markAllServersRussia;
  final LibboxCapabilities capabilities;

  bool get routeDataPathsValid =>
      russiaGeositeRuBlockedPath?.isNotEmpty == true &&
      russiaGeositeRuAvailableOnlyInsidePath?.isNotEmpty == true &&
      russiaGeositeCategoryRuPath?.isNotEmpty == true &&
      russiaGeoipRuBlockedPath?.isNotEmpty == true &&
      russiaGeoipRuWhitelistPath?.isNotEmpty == true &&
      russiaGeoipRuPath?.isNotEmpty == true;
}

typedef SingboxConfigCoordinatorSnapshotReader =
    SingboxConfigCoordinatorSnapshot Function();
typedef SingboxConfigHydrationHook = Future<bool> Function();
typedef SingboxConfigStartupValidation =
    bool Function(SingboxConfigBuildResult build, String reason);
typedef SingboxConfigPhaseSetter =
    void Function(SingboxConfigCoordinatorPhase phase);
typedef SingboxConfigRuntimeFailureNotifier =
    void Function({required bool timedOut});
typedef SingboxRuntimeStatusReader = Future<Map<String, dynamic>> Function();
typedef SingboxConfigPathReader = Future<String?> Function();
typedef SingboxConfigCapabilitiesRefresher =
    Future<LibboxCapabilities> Function();

class SingboxConfigCoordinator {
  SingboxConfigCoordinator({
    required SingboxConfigCoordinatorSnapshotReader readSnapshot,
    required bool Function() isMounted,
    required SingboxConfigHydrationHook ensureActiveSubscriptionHydrated,
    Future<void> Function()? ensureConfigDataReady,
    required RuntimeLifecycleController runtimeLifecycle,
    required SingboxConfigStartupValidation applyStartupValidationResult,
    required void Function() showNoValidOutboundsWarning,
    required SingboxConfigPhaseSetter setPhase,
    required SingboxConfigRuntimeFailureNotifier showRuntimeFailure,
    required RuntimeLogHook logCall,
    required void Function(String reason) trimRuntimeStartMemory,
    required RuntimeTimeoutHook onRuntimeLifecycleTimeout,
    required RuntimeVoidHook cacheStartedBuild,
    required Future<void> Function() syncRuntimeState,
    SingboxRuntimeStatusReader? readRuntimeStatus,
    SingboxConfigPathReader? readConfigPath,
    SingboxConfigCapabilitiesRefresher? refreshCapabilities,
    bool Function()? allowRuntimeApply,
    Future<void> Function(Iterable<String>)? cleanupRouteData,
    this.fullServiceRestartDebounce = const Duration(milliseconds: 450),
  }) : _readSnapshot = readSnapshot,
       _isMounted = isMounted,
       _ensureActiveSubscriptionHydrated = ensureActiveSubscriptionHydrated,
       _ensureConfigDataReady = ensureConfigDataReady,
       _runtimeLifecycle = runtimeLifecycle,
       _applyStartupValidationResult = applyStartupValidationResult,
       _showNoValidOutboundsWarning = showNoValidOutboundsWarning,
       _setPhase = setPhase,
       _showRuntimeFailure = showRuntimeFailure,
       _logCall = logCall,
       _trimRuntimeStartMemory = trimRuntimeStartMemory,
       _onRuntimeLifecycleTimeout = onRuntimeLifecycleTimeout,
       _cacheStartedBuild = cacheStartedBuild,
       _syncRuntimeState = syncRuntimeState,
       _readRuntimeStatus = readRuntimeStatus ?? SingboxRuntime.instance.status,
       _readConfigPath =
           readConfigPath ?? SingboxRuntime.instance.getConfigPath,
       _refreshCapabilities = refreshCapabilities,
       _allowRuntimeApply = allowRuntimeApply ?? (() => true),
       _cleanupRouteData =
           cleanupRouteData ??
           ((paths) async {
             final protected = paths.toSet();
             await RussiaRouteDataService.instance.cleanupSupersededDomainLists(
               protectedRuleSetPaths: protected,
             );
             await AdBlockRuleSetService.instance.cleanupSupersededGenerations(
               protectedRuleSetPaths: protected,
             );
           });

  final Duration fullServiceRestartDebounce;

  final SingboxConfigCoordinatorSnapshotReader _readSnapshot;
  final bool Function() _isMounted;
  final SingboxConfigHydrationHook _ensureActiveSubscriptionHydrated;
  final Future<void> Function()? _ensureConfigDataReady;
  final RuntimeLifecycleController _runtimeLifecycle;
  final SingboxConfigStartupValidation _applyStartupValidationResult;
  final void Function() _showNoValidOutboundsWarning;
  final SingboxConfigPhaseSetter _setPhase;
  final SingboxConfigRuntimeFailureNotifier _showRuntimeFailure;
  final RuntimeLogHook _logCall;
  final void Function(String reason) _trimRuntimeStartMemory;
  final RuntimeTimeoutHook _onRuntimeLifecycleTimeout;
  final RuntimeVoidHook _cacheStartedBuild;
  final Future<void> Function() _syncRuntimeState;
  final SingboxRuntimeStatusReader _readRuntimeStatus;
  final SingboxConfigPathReader _readConfigPath;
  final SingboxConfigCapabilitiesRefresher? _refreshCapabilities;
  final bool Function() _allowRuntimeApply;
  final Future<void> Function(Iterable<String>) _cleanupRouteData;
  Set<String>? _confirmedRuleSetPaths;
  int _confirmedRuntimeGeneration = 0;
  final Map<int, Set<String>> _pendingRoutePaths = {};
  final Expando<int> _routeBuildGenerations = Expando<int>();

  int _runtimeConfigApplyGeneration = 0;
  int _singboxConfigBuildGeneration = 0;
  final Expando<int> _preparedBuildGenerations = Expando<int>();
  Future<String?>? _singboxConfigPathFuture;
  bool _verifyRuleFilesOnNextBuild = false;
  Future<void> _runtimeConfigApplyQueue = Future<void>.value();
  Timer? _fullServiceRestartDebounceTimer;
  SingboxConfigApplyResult _lastApplyResult = const SingboxConfigApplyResult(
    status: SingboxConfigApplyStatus.skipped,
    reason: 'not_applied_yet',
  );
  int _lastApplyAtMillis = 0;

  SingboxConfigApplyResult get lastApplyResult => _lastApplyResult;
  int get lastApplyAtMillis => _lastApplyAtMillis;

  bool isCurrentApplyResult(SingboxConfigApplyResult result) =>
      identical(_lastApplyResult, result) && _isCurrentApply(result.generation);

  void dispose() {
    _runtimeConfigApplyGeneration++;
    _singboxConfigBuildGeneration++;
    _fullServiceRestartDebounceTimer?.cancel();
    _fullServiceRestartDebounceTimer = null;
  }

  /// Invalidates config work that has not reached the native runtime yet.
  ///
  /// The worker isolate itself cannot be interrupted, but its result is
  /// discarded as soon as it returns. Runtime apply jobs use a separate
  /// generation so a queued settings update cannot restart a VPN after the
  /// user explicitly pressed stop.
  void cancelPendingWork({required String reason}) {
    _singboxConfigBuildGeneration++;
    _runtimeConfigApplyGeneration++;
    _fullServiceRestartDebounceTimer?.cancel();
    _fullServiceRestartDebounceTimer = null;
    AppLogStore.info('runtime', 'pending config work cancelled: $reason');
  }

  void emitCurrentConfigLog(
    String reason, {
    bool restartRuntime = true,
    bool forceFullServiceRestart = false,
  }) {
    if (forceFullServiceRestart && fullServiceRestartDebounce > Duration.zero) {
      _fullServiceRestartDebounceTimer?.cancel();
      _fullServiceRestartDebounceTimer = Timer(fullServiceRestartDebounce, () {
        _fullServiceRestartDebounceTimer = null;
        unawaited(
          emitCurrentConfigLogAsync(
            reason,
            restartRuntime: restartRuntime,
            forceFullServiceRestart: true,
          ).then<void>((_) {}),
        );
      });
      return;
    }
    unawaited(
      emitCurrentConfigLogAsync(
        reason,
        restartRuntime: restartRuntime,
        forceFullServiceRestart: forceFullServiceRestart,
      ).then<void>((_) {}),
    );
  }

  Future<SingboxConfigApplyResult> emitCurrentConfigLogAsync(
    String reason, {
    required bool restartRuntime,
    bool applyWhenNativeRunning = false,
    bool forceFullServiceRestart = false,
    bool refreshCachedConfig = false,
  }) async {
    var snapshot = _readSnapshot();
    final expectedExternalStopRevision = snapshot.externalStopRevision;
    if (!_allowRuntimeApply()) {
      return const SingboxConfigApplyResult(
        status: SingboxConfigApplyStatus.superseded,
        reason: 'startup_migration_pending',
      );
    }
    var applyToRuntime =
        snapshot.connected || snapshot.runtimeTransitionInProgress;
    if (!applyToRuntime &&
        (applyWhenNativeRunning || forceFullServiceRestart)) {
      final status = await _runtimeStatusSnapshot(
        reason: 'config_emit_native_running',
      );
      applyToRuntime = status['running'] == true;
    }
    var generation = applyToRuntime ? ++_runtimeConfigApplyGeneration : 0;
    if (applyToRuntime && _isMounted()) {
      _setPhase(SingboxConfigCoordinatorPhase.reconfiguring);
    }
    final SingboxConfigBuildResult? build;
    try {
      build = await buildCurrentSingboxConfigInBackground(
        prepareConfig: applyToRuntime || refreshCachedConfig,
        returnConfig: applyToRuntime,
      );
      if (!applyToRuntime && refreshCachedConfig && build != null) {
        // Building can take time; a native tile may start the service meanwhile.
        final status = await _runtimeStatusSnapshot(
          reason: 'cached_config_promotion',
        );
        applyToRuntime =
            status['running'] == true ||
            status['recordedServiceAlive'] == true ||
            status['runtimeIntentFresh'] == true;
        if (applyToRuntime) {
          generation = ++_runtimeConfigApplyGeneration;
        } else {
          await promotePreparedConfigBuild(build);
        }
      }
    } catch (error, stackTrace) {
      AppLogStore.error(
        'sing-box config',
        'Failed to build or validate config reason=$reason: $error\n'
            '$stackTrace',
      );
      if (applyToRuntime) {
        await _restorePhaseAfterRejectedConfig(
          generation,
          wasConnected: snapshot.connected,
        );
      }
      return _recordApplyResult(
        SingboxConfigApplyResult(
          status: SingboxConfigApplyStatus.failed,
          reason: reason,
          generation: generation,
          error: error.toString(),
        ),
      );
    }
    if (build == null) {
      if (applyToRuntime && _isMounted() && _isCurrentApply(generation)) {
        _setPhase(SingboxConfigCoordinatorPhase.connected);
      }
      return _recordApplyResult(
        SingboxConfigApplyResult(
          status: applyToRuntime
              ? SingboxConfigApplyStatus.superseded
              : SingboxConfigApplyStatus.skipped,
          reason: reason,
          generation: generation,
        ),
      );
    }
    if (applyToRuntime && !_applyStartupValidationResult(build, reason)) {
      discardPreparedConfigCandidate(build);
      if (await _restorePhaseAfterRejectedConfig(
        generation,
        wasConnected: snapshot.connected,
      )) {
        _showNoValidOutboundsWarning();
      }
      return _recordApplyResult(
        SingboxConfigApplyResult(
          status: SingboxConfigApplyStatus.failed,
          reason: reason,
          generation: generation,
          error: 'no_valid_outbounds',
        ),
      );
    }
    recordBuiltConfigLog(reason, build);
    if (!applyToRuntime) {
      discardPreparedConfigCandidate(build);
      return _recordApplyResult(
        SingboxConfigApplyResult(
          status: SingboxConfigApplyStatus.validated,
          reason: reason,
          generation: generation,
        ),
      );
    }
    snapshot = _readSnapshot();
    return applyRuntimeConfig(
      build: build,
      useVpn: snapshot.vpnInboundEnabled,
      restartRuntime: restartRuntime,
      forceFullServiceRestart: forceFullServiceRestart,
      generation: generation,
      expectedExternalStopRevision: expectedExternalStopRevision,
    );
  }

  Future<bool> _restorePhaseAfterRejectedConfig(
    int generation, {
    required bool wasConnected,
  }) async {
    if (!_isMounted() ||
        !_isCurrentApply(generation) ||
        !_allowRuntimeApply()) {
      return false;
    }
    final status = await _runtimeStatusSnapshot(reason: 'config_emit_failed');
    if (!_isMounted() ||
        !_isCurrentApply(generation) ||
        !_allowRuntimeApply()) {
      return false;
    }
    final running =
        status['running'] == true ||
        (status['running'] == null && wasConnected);
    _setPhase(
      running
          ? SingboxConfigCoordinatorPhase.connected
          : SingboxConfigCoordinatorPhase.failed,
    );
    return true;
  }

  Future<SingboxConfigApplyResult> applyRuntimeConfig({
    required SingboxConfigBuildResult build,
    required bool useVpn,
    required bool restartRuntime,
    bool forceFullServiceRestart = false,
    int? generation,
    int? expectedExternalStopRevision,
  }) {
    final stopRevision =
        expectedExternalStopRevision ?? _readSnapshot().externalStopRevision;
    final applyGeneration = generation ?? ++_runtimeConfigApplyGeneration;
    final operation = _runtimeConfigApplyQueue.then(
      (_) => _applyRuntimeConfigSerially(
        build: build,
        useVpn: useVpn,
        restartRuntime: restartRuntime,
        forceFullServiceRestart: forceFullServiceRestart,
        generation: applyGeneration,
        expectedExternalStopRevision: stopRevision,
      ),
    );
    _runtimeConfigApplyQueue = operation.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return operation;
  }

  Future<SingboxConfigApplyResult> _applyRuntimeConfigSerially({
    required SingboxConfigBuildResult build,
    required bool useVpn,
    required bool restartRuntime,
    required bool forceFullServiceRestart,
    required int generation,
    int? expectedExternalStopRevision,
  }) async {
    var preparedBuildPromoted = false;
    _PreparedConfigTransaction? preparedConfigTransaction;
    var runtimeApplySucceeded = false;
    final currentPaths = await _ruleSetPathsForBuild(build);
    final previousPaths = await _previousRuntimeRuleSetPaths();
    try {
      if (!_allowRuntimeApply() ||
          !_isMounted() ||
          !_isCurrentApply(generation)) {
        return _recordApplyResult(
          SingboxConfigApplyResult(
            status: SingboxConfigApplyStatus.superseded,
            reason: 'runtime_apply',
            generation: generation,
          ),
        );
      }
      final policy = await _resolveRuntimeApplyPolicy(
        useVpn: useVpn,
        restartRuntime: restartRuntime,
        forceFullServiceRestart: forceFullServiceRestart,
      );
      if (!_allowRuntimeApply() ||
          !_isMounted() ||
          !_isCurrentApply(generation)) {
        return _recordApplyResult(
          SingboxConfigApplyResult(
            status: SingboxConfigApplyStatus.superseded,
            reason: 'runtime_apply',
            generation: generation,
          ),
        );
      }
      if (policy == RuntimeApplyPolicy.logOnly) {
        AppLogStore.info(
          'runtime',
          'config apply skipped because runtime is not running useVpn=$useVpn',
        );
        return _recordApplyResult(
          SingboxConfigApplyResult(
            status: SingboxConfigApplyStatus.validated,
            reason: 'runtime_not_running',
            generation: generation,
          ),
        );
      }
      _setPhase(
        policy == RuntimeApplyPolicy.fullServiceRestart
            ? SingboxConfigCoordinatorPhase.stopping
            : SingboxConfigCoordinatorPhase.reconfiguring,
      );
      final result = await _runtimeLifecycle.applyRuntimeBuild(
        build: build,
        useVpn: useVpn,
        policy: policy,
        expectedExternalStopRevision: expectedExternalStopRevision,
        promotePreparedConfig: (candidate) async {
          preparedConfigTransaction = await _beginPreparedConfigTransaction(
            candidate,
            generation: generation,
          );
          preparedBuildPromoted = candidate.hasPreparedConfig;
        },
        cacheStartedBuild: _cacheStartedBuild,
        logCall: _logCall,
        trimMemory: _trimRuntimeStartMemory,
        onWatchdogTimeout: _onRuntimeLifecycleTimeout,
      );
      if (result.success) {
        // The native core is now serving this build, so the promoted file is
        // authoritative. Rolling it back because a newer apply was requested
        // mid-flight would leave the disk behind the running core, and the
        // next service restart would silently restore superseded settings.
        runtimeApplySucceeded = true;
        await preparedConfigTransaction?.commit();
        preparedConfigTransaction = null;
        // Native events can be suppressed during a full restart. Publish the
        // confirmed replacement before doing any rule-set housekeeping.
        if (_isMounted() && _isCurrentApply(generation)) {
          _setPhase(SingboxConfigCoordinatorPhase.connected);
        }
        await _cleanupAfterConfirmedApply(
          build,
          currentPaths,
          previousPaths,
          generation,
        );
      }
      if (!_isMounted() || !_isCurrentApply(generation)) {
        return _recordApplyResult(
          SingboxConfigApplyResult(
            status: SingboxConfigApplyStatus.superseded,
            reason: 'runtime_apply',
            generation: generation,
          ),
        );
      }
      if (!result.success) {
        await preparedConfigTransaction?.rollback();
        preparedConfigTransaction = null;
        if (await _restorePhaseAfterRejectedConfig(
          generation,
          wasConnected: false,
        )) {
          _showRuntimeFailure(timedOut: result.timedOut);
        }
        return _recordApplyResult(
          SingboxConfigApplyResult(
            status: SingboxConfigApplyStatus.failed,
            reason: 'runtime_apply',
            generation: generation,
            error: result.error?.toString() ?? 'runtime_apply_failed',
          ),
        );
      }
      if (result.policy == RuntimeApplyPolicy.safeCoreRestart &&
          result.recovered) {
        AppLogStore.info(
          'runtime',
          'safe core restart recovered with one full service restart',
        );
      }
      unawaited(
        Future<void>.delayed(
          const Duration(milliseconds: 500),
          _syncRuntimeState,
        ),
      );
      return _recordApplyResult(
        SingboxConfigApplyResult(
          status: SingboxConfigApplyStatus.applied,
          reason: 'runtime_apply',
          generation: generation,
        ),
      );
    } catch (error, stackTrace) {
      await preparedConfigTransaction?.rollback();
      preparedConfigTransaction = null;
      AppLogStore.error(
        'sing-box',
        'Failed to apply config: $error\n$stackTrace',
      );
      if (await _restorePhaseAfterRejectedConfig(
        generation,
        wasConnected: false,
      )) {
        _showRuntimeFailure(timedOut: false);
      }
      return _recordApplyResult(
        SingboxConfigApplyResult(
          status: SingboxConfigApplyStatus.failed,
          reason: 'runtime_apply',
          generation: generation,
          error: error.toString(),
        ),
      );
    } finally {
      _releaseRouteBuild(build);
      // Applying a prepared build consumes its staged file. If the operation
      // became stale or failed before promotion, remove the orphan candidate.
      if (!preparedBuildPromoted) {
        discardPreparedConfigCandidate(build);
      }
      if (!runtimeApplySucceeded) {
        await preparedConfigTransaction?.rollback();
      }
    }
  }

  SingboxConfigApplyResult _recordApplyResult(SingboxConfigApplyResult result) {
    if (!result.superseded &&
        (result.generation == 0 || _isCurrentApply(result.generation))) {
      _lastApplyResult = result;
      _lastApplyAtMillis = DateTime.now().millisecondsSinceEpoch;
    }
    return result;
  }

  Future<RuntimeLifecycleResult> startRuntimeWithBuild(
    SingboxConfigBuildResult build, {
    required bool useVpn,
    int? expectedExternalStopRevision,
  }) async {
    if (!_allowRuntimeApply()) {
      discardPreparedConfigCandidate(build);
      return const RuntimeLifecycleResult.failure(
        policy: RuntimeApplyPolicy.fullServiceRestart,
        error: 'startup_migration_pending',
      );
    }
    final generation = ++_runtimeConfigApplyGeneration;
    final currentPaths = await _ruleSetPathsForBuild(build);
    final previousPaths = await _previousRuntimeRuleSetPaths();
    try {
      final result = await _runtimeLifecycle.startRuntimeWithBuild(
        build: build,
        useVpn: useVpn,
        expectedExternalStopRevision: expectedExternalStopRevision,
        promotePreparedConfig: promotePreparedConfigBuild,
        cacheStartedBuild: _cacheStartedBuild,
        logCall: _logCall,
        trimMemory: _trimRuntimeStartMemory,
        onWatchdogTimeout: _onRuntimeLifecycleTimeout,
      );
      if (result.success) {
        await _cleanupAfterConfirmedApply(
          build,
          currentPaths,
          previousPaths,
          generation,
        );
      } else {
        _releaseRouteBuild(build);
      }
      // The lifecycle only reports success after native status/event confirmation.
      // A late startup must not overwrite a newer configuration's diagnostics.
      if (_isMounted() && _isCurrentApply(generation) && _allowRuntimeApply()) {
        _recordApplyResult(
          SingboxConfigApplyResult(
            status: result.success
                ? SingboxConfigApplyStatus.applied
                : SingboxConfigApplyStatus.failed,
            reason: 'runtime_start',
            generation: generation,
            error: result.error ?? '',
          ),
        );
      }
      return result;
    } catch (error) {
      _releaseRouteBuild(build);
      // Preparation happens before the lifecycle's native-start error handler.
      // Preserve exception propagation while keeping the last attempt truthful.
      if (_isMounted() && _isCurrentApply(generation) && _allowRuntimeApply()) {
        _recordApplyResult(
          SingboxConfigApplyResult(
            status: SingboxConfigApplyStatus.failed,
            reason: 'runtime_start',
            generation: generation,
            error: error.toString(),
          ),
        );
      }
      rethrow;
    }
  }

  Future<SingboxConfigBuildResult> buildRoutingPreviewConfig({
    ({Subscription subscription, String selectedTag})? subscriptionOverride,
  }) async {
    await _ensureConfigDataReady?.call();
    return buildSingboxConfigInBackground(
      _currentSingboxConfigBuildInput(
        returnConfig: true,
        subscriptionOverride: subscriptionOverride,
      ),
    );
  }

  Future<ProbeConfigBuildResult?> buildProbeConfig({
    bool validateConfig = true,
    Future<void> Function(String)? checkConfig,
    bool Function()? isCurrent,
  }) async {
    var capabilities = _readSnapshot().capabilities;
    if (!capabilities.isCompatible && _refreshCapabilities != null) {
      capabilities = await _refreshCapabilities();
    }
    if (!capabilities.isCompatible) {
      throw StateError(
        'Incompatible libbox contract: ${capabilities.contractError}',
      );
    }
    if (!await _ensureActiveSubscriptionHydrated() || !_isMounted()) {
      return null;
    }
    final generation = ++_singboxConfigBuildGeneration;
    await _ensureConfigDataReady?.call();
    if (!_isMounted() || generation != _singboxConfigBuildGeneration) {
      return null;
    }
    final rejectedByCore = <String, String>{};
    SingboxConfigBuildInput probeInput({required bool returnConfig}) =>
        _currentSingboxConfigBuildInput(
          returnConfig: returnConfig,
          capabilitiesOverride: capabilities,
          probeOnly: true,
          additionalExcludedOutboundTags: rejectedByCore.keys,
        );
    final input = probeInput(returnConfig: true);
    final initialFingerprint = await singboxConfigFingerprintInBackground(
      input,
    );
    bool current() =>
        _isMounted() &&
        generation == _singboxConfigBuildGeneration &&
        (isCurrent?.call() ?? true);
    var build = await buildSingboxConfigInBackground(input);
    final invalidOutbounds = <String, String>{
      for (final outbound in build.invalidOutbounds)
        outbound.tag: outbound.reason,
    };
    final validate = checkConfig ?? SingboxRuntime.instance.checkConfig;
    while (current() &&
        validateConfig &&
        (checkConfig != null || capabilities.supportsConfigCheck) &&
        build.plan.urlTestOutboundTags.isNotEmpty) {
      try {
        await validate(build.configJson);
        break;
      } catch (error) {
        if (!current()) return null;
        final message = error is PlatformException ? error.message : null;
        final invalid = parseRuntimeInvalidOutboundError(
          message ?? error.toString(),
        );
        if (invalid == null) rethrow;
        final outbounds = build.plan.config['outbounds'] as List;
        final index = invalid.outboundIndex;
        final outbound = index < outbounds.length ? outbounds[index] : null;
        final tag = outbound is Map ? outbound['tag'] : null;
        if (tag is! String ||
            !build.plan.urlTestOutboundTags.contains(tag) ||
            rejectedByCore.containsKey(tag)) {
          rethrow;
        }
        rejectedByCore[tag] = invalid.reason;
        build = await buildSingboxConfigInBackground(
          probeInput(returnConfig: true),
        );
        invalidOutbounds.addEntries(
          build.invalidOutbounds.map(
            (outbound) => MapEntry(outbound.tag, outbound.reason),
          ),
        );
      }
    }
    if (!current()) return null;
    final currentFingerprint = await singboxConfigFingerprintInBackground(
      _currentSingboxConfigBuildInput(
        returnConfig: false,
        probeOnly: true,
        capabilitiesOverride: capabilities,
      ),
    );
    if (!current() || currentFingerprint != initialFingerprint) {
      return null;
    }
    final probeFingerprint = await _probeFingerprintInBackground(
      build.plan.config,
    );
    if (!current()) return null;
    return ProbeConfigBuildResult(
      build: build,
      probeFingerprint: probeFingerprint,
      invalidOutbounds: Map.unmodifiable({
        ...invalidOutbounds,
        ...rejectedByCore,
      }),
    );
  }

  Future<SingboxConfigBuildResult?> buildCurrentSingboxConfigInBackground({
    bool dropStale = true,
    bool prepareConfig = true,
    bool returnConfig = false,
    bool validateConfig = true,
  }) async {
    final preparationWatch = Stopwatch()..start();
    var capabilities = _readSnapshot().capabilities;
    if (!capabilities.isCompatible && _refreshCapabilities != null) {
      capabilities = await _refreshCapabilities();
    }
    if (!capabilities.isCompatible) {
      throw StateError(
        'Incompatible libbox contract: ${capabilities.contractError}',
      );
    }
    if (!await _ensureActiveSubscriptionHydrated()) {
      return null;
    }
    final generation = ++_singboxConfigBuildGeneration;
    await _ensureConfigDataReady?.call();
    if (!_isMounted() ||
        (dropStale && generation != _singboxConfigBuildGeneration)) {
      return null;
    }
    final configPath = prepareConfig ? await ensureSingboxConfigPath() : null;
    if (!_isMounted()) {
      return null;
    }
    if (dropStale && generation != _singboxConfigBuildGeneration) {
      return null;
    }
    final stagedConfigPath = configPath == null
        ? null
        : '$configPath.pending.$generation';
    while (RussiaRouteDataService.instance.generationCleanupInFlight != null) {
      await RussiaRouteDataService.instance.generationCleanupInFlight;
    }
    while (AdBlockRuleSetService.instance.generationCleanupInFlight != null) {
      await AdBlockRuleSetService.instance.generationCleanupInFlight;
    }
    final input = _currentSingboxConfigBuildInput(
      outputConfigPath: stagedConfigPath,
      // A validation-only build has no file to read back. Always return JSON
      // in that mode so checkConfig/logging cannot fail with an artificial
      // "Generated config is unavailable" error.
      returnConfig: returnConfig || stagedConfigPath == null,
      capabilitiesOverride: capabilities,
    );
    _pendingRoutePaths[generation] = {
      ?input.adBlockBlockRuleSetPath,
      ?input.adBlockAllowRuleSetPath,
      ?input.russiaGeositeRuBlockedPath,
      ?input.russiaGeositeRuAvailableOnlyInsidePath,
      ?input.russiaGeositeCategoryRuPath,
      ?input.russiaGeoipRuBlockedPath,
      ?input.russiaGeoipRuWhitelistPath,
      ?input.russiaGeoipRuPath,
      ?input.russiaCuratedDirectServicesPath,
      ?input.russiaAiServicesPath,
      ?input.russiaSocialServicesPath,
    };
    late final SingboxConfigBuildResult result;
    try {
      final inputReadyMs = preparationWatch.elapsedMilliseconds;
      final deferRuleVerification = !_verifyRuleFilesOnNextBuild;
      if (configPath != null) _verifyRuleFilesOnNextBuild = false;
      result = configPath == null
          ? await buildSingboxConfigInBackground(input)
          : await buildOrReuseSingboxConfigInBackground(
              input,
              cachePath: '$configPath.build-cache',
              verifyRulesOnPromotion: deferRuleVerification,
            );
      final builtMs = preparationWatch.elapsedMilliseconds;
      if (validateConfig && input.capabilities.supportsConfigCheck) {
        await SingboxRuntime.instance.checkConfig(
          await _configContentForValidation(result),
        );
      }
      AppLogStore.info(
        'config performance',
        'inputMs=$inputReadyMs buildMs=${builtMs - inputReadyMs} '
            'cacheHit=${result.reusedConfig} '
            'validationMs=${preparationWatch.elapsedMilliseconds - builtMs} '
            'totalMs=${preparationWatch.elapsedMilliseconds}',
      );
    } catch (_) {
      _pendingRoutePaths.remove(generation);
      _deletePreparedConfigCandidate(stagedConfigPath);
      rethrow;
    }
    if (!_isMounted()) {
      _pendingRoutePaths.remove(generation);
      _deletePreparedConfigCandidate(stagedConfigPath);
      return null;
    }
    if (dropStale && generation != _singboxConfigBuildGeneration) {
      _pendingRoutePaths.remove(generation);
      _deletePreparedConfigCandidate(stagedConfigPath);
      return null;
    }
    try {
      if (!await _matchesCurrentConfigInputs(
            result,
            verifyRuleFiles: !result.hasPreparedConfig,
          ) ||
          !_isMounted() ||
          (dropStale && generation != _singboxConfigBuildGeneration)) {
        _deletePreparedConfigCandidate(stagedConfigPath);
        _pendingRoutePaths.remove(generation);
        return null;
      }
    } catch (_) {
      _pendingRoutePaths.remove(generation);
      _deletePreparedConfigCandidate(stagedConfigPath);
      rethrow;
    }
    if (dropStale) _preparedBuildGenerations[result] = generation;
    _routeBuildGenerations[result] = generation;
    return result;
  }

  Future<bool> _matchesCurrentConfigInputs(
    SingboxConfigBuildResult build, {
    required bool verifyRuleFiles,
  }) async {
    final fingerprint = build.inputFingerprint;
    if (fingerprint == null) return true;
    final current = await singboxConfigFingerprintInBackground(
      _currentSingboxConfigBuildInput(returnConfig: false),
      preparedRuleHashes: verifyRuleFiles ? null : build.ruleFileHashes,
    );
    return fingerprint == current || build.fallbackInputFingerprint == current;
  }

  Future<void> _requireCurrentConfigInputs(
    SingboxConfigBuildResult build,
  ) async {
    final matches = await _matchesCurrentConfigInputs(
      build,
      verifyRuleFiles: true,
    );
    final generation = _preparedBuildGenerations[build];
    if (!matches ||
        !_isMounted() ||
        (generation != null && generation != _singboxConfigBuildGeneration)) {
      if (!matches && build.reusedConfig) {
        _verifyRuleFilesOnNextBuild = true;
      }
      discardPreparedConfigCandidate(build);
      throw StateError(
        'Config inputs changed before activation. Retry connection.',
      );
    }
  }

  Future<String> _configContentForValidation(
    SingboxConfigBuildResult result,
  ) async {
    if (result.configJson.isNotEmpty) {
      return result.configJson;
    }
    final path = result.configPath?.trim() ?? '';
    if (path.isEmpty) {
      throw StateError('Generated config is unavailable for validation.');
    }
    return File(path).readAsString();
  }

  Future<void> promotePreparedConfigBuild(
    SingboxConfigBuildResult build,
  ) async {
    if (!build.hasPreparedConfig) {
      return;
    }
    final targetPath = await ensureSingboxConfigPath();
    if (targetPath == null || targetPath.trim().isEmpty) {
      throw StateError('Prepared config target path is unavailable.');
    }
    await _requireCurrentConfigInputs(build);
    _promotePreparedConfigCandidate(
      sourcePath: build.configPath!,
      targetPath: targetPath,
    );
  }

  /// Updates only the next-start snapshot, never the running native instance.
  Future<void> persistCachedConfigSnapshot({
    required bool hasEligibleServers,
    bool Function()? isCurrent,
  }) async {
    if (isCurrent?.call() == false) return;
    if (!hasEligibleServers) {
      // Existing flows stay alive, but a tile/recovery must not revive a
      // manually selected server which is now excluded.
      await invalidateCachedRuntimeConfig(isCurrent: isCurrent);
      return;
    }
    final build = await buildCurrentSingboxConfigInBackground(
      returnConfig: false,
    );
    if (build == null) throw StateError('Config snapshot was superseded');
    try {
      if (isCurrent?.call() == false) return;
      await promotePreparedConfigBuild(build);
    } finally {
      discardPreparedConfigCandidate(build);
    }
  }

  /// Removes the next-start snapshot only. It never stops an active instance.
  Future<void> invalidateCachedRuntimeConfig({
    bool Function()? isCurrent,
  }) async {
    final path = await ensureSingboxConfigPath();
    if (path == null || path.trim().isEmpty) return;
    final file = File(path);
    if (isCurrent != null) {
      // Check and unlink in one event-loop turn, after the asynchronous path
      // lookup; an old policy must not delete a newer profile's snapshot.
      if (isCurrent() && file.existsSync()) file.deleteSync();
      return;
    }
    if (await file.exists()) await file.delete();
  }

  Future<_PreparedConfigTransaction?> _beginPreparedConfigTransaction(
    SingboxConfigBuildResult build, {
    required int generation,
  }) async {
    if (!build.hasPreparedConfig) return null;
    final targetPath = await ensureSingboxConfigPath();
    if (targetPath == null || targetPath.trim().isEmpty) {
      throw StateError('Prepared config target path is unavailable.');
    }
    final source = File(build.configPath!);
    final target = File(targetPath);
    final backup = File('$targetPath.rollback.$generation');
    target.parent.createSync(recursive: true);
    if (backup.existsSync()) backup.deleteSync();
    final previous = target.statSync();
    final hadTarget = previous.type != FileSystemEntityType.notFound;
    var promotionAttempted = false;
    try {
      if (hadTarget) await target.copy(backup.path);
      // Revalidate after the asynchronous copy, immediately before promotion.
      await _requireCurrentConfigInputs(build);
      final current = target.statSync();
      if (!_isCurrentApply(generation) ||
          previous.type != current.type ||
          previous.size != current.size ||
          previous.modified != current.modified ||
          previous.changed != current.changed) {
        throw StateError('Active config changed while preparing rollback.');
      }
      promotionAttempted = true;
      source.renameSync(target.path);
      return _PreparedConfigTransaction(
        target: target,
        backup: backup,
        hadTarget: hadTarget,
      );
    } catch (_) {
      if (promotionAttempted &&
          hadTarget &&
          !target.existsSync() &&
          backup.existsSync()) {
        backup.renameSync(target.path);
      } else if (await backup.exists()) {
        await backup.delete();
      }
      rethrow;
    }
  }

  void discardPreparedConfigCandidate(SingboxConfigBuildResult build) {
    _releaseRouteBuild(build);
    if (!build.hasPreparedConfig) {
      return;
    }
    _deletePreparedConfigCandidate(build.configPath);
  }

  void _releaseRouteBuild(SingboxConfigBuildResult build) {
    _pendingRoutePaths.remove(_routeBuildGenerations[build]);
  }

  Future<Set<String>?> _ruleSetPathsForBuild(
    SingboxConfigBuildResult build,
  ) async {
    final generation = _routeBuildGenerations[build];
    final known = _pendingRoutePaths[generation];
    if (known != null) return known;
    try {
      return await _ruleSetPathsInBackground(
        await _configContentForValidation(build),
      );
    } on FileSystemException {
      return null;
    } on StateError {
      return null;
    }
  }

  Future<Set<String>?> _previousRuntimeRuleSetPaths() async {
    if (_confirmedRuleSetPaths != null) return _confirmedRuleSetPaths;
    try {
      final path = await ensureSingboxConfigPath();
      if (path == null) return null;
      final file = File(path);
      return await file.exists()
          ? await _ruleSetPathsInBackground(await file.readAsString())
          : <String>{};
    } catch (_) {
      return null;
    }
  }

  Future<void> _cleanupAfterConfirmedApply(
    SingboxConfigBuildResult build,
    Set<String>? current,
    Set<String>? previous,
    int generation,
  ) async {
    _releaseRouteBuild(build);
    if (generation <= _confirmedRuntimeGeneration) return;
    final rollback = _confirmedRuleSetPaths ?? previous;
    _confirmedRuntimeGeneration = generation;
    _confirmedRuleSetPaths = current;
    if (current == null || rollback == null) return;
    try {
      await _cleanupRouteData({
        ...current,
        ...rollback,
        for (final paths in _pendingRoutePaths.values) ...paths,
      });
    } catch (error) {
      AppLogStore.info('routing', 'Skipped superseded rule cleanup: $error');
    }
  }

  Future<void> logCurrentSingboxConfig(String reason) async {
    final build = await buildCurrentSingboxConfigInBackground(
      prepareConfig: false,
      returnConfig: true,
    );
    if (build == null) {
      return;
    }
    try {
      recordBuiltConfigLog(reason, build);
    } finally {
      discardPreparedConfigCandidate(build);
    }
  }

  void recordBuiltConfigLog(String reason, SingboxConfigBuildResult build) {
    final snapshot = _readSnapshot();
    AppLogStore.info(
      'sing-box config diagnostics',
      'reason=$reason '
          'useRussiaRouteData=${snapshot.useRussiaRouteData} '
          'trafficRulePreset=${snapshot.trafficRulePreset.storageValue} '
          'routeDataAvailable=${snapshot.routeDataAvailable} '
          'routeDataPathsValid=${snapshot.routeDataPathsValid} '
          'routeDataSource=${snapshot.routeDataSourceKind} '
          'routeDataRelease=${snapshot.routeDataRelease ?? ''} '
          'activeSubscription=${snapshot.activeSubscription?.id ?? ''} '
          'selectedProxy=${snapshot.selectedProxyTag} '
          'outbounds=${build.configOutboundCount} '
          'inbounds=${build.configInboundCount} '
          'routeRules=${build.configRouteRuleCount}',
    );
    if (build.configJson.isNotEmpty) {
      final decoded = jsonDecode(build.configJson);
      if (decoded is Map<String, dynamic>) {
        decoded.remove(androidVpnProfileConfigKey);
        decoded.remove(androidVpnServerLabelsConfigKey);
        decoded.remove(androidVpnTileLabelsConfigKey);
        decoded.remove(androidVpnSelectionAliasesConfigKey);
        AppLogStore.config(reason, decoded);
        return;
      }
    }
    if (build.hasReturnedConfig) {
      AppLogStore.config(reason, build.plan.config);
      return;
    }
    AppLogStore.info(
      'sing-box config ($reason)',
      'config omitted: ${build.configOutboundCount} outbounds, '
          '${build.configInboundCount} inbounds, '
          '${build.configRouteRuleCount} route rules, '
          '${build.configLength} chars',
    );
  }

  Future<String?> ensureSingboxConfigPath() async {
    final pending = _singboxConfigPathFuture ??= _readConfigPath();
    try {
      return await pending;
    } catch (_) {
      // Only a successful read may be memoised. The host can answer
      // getConfigPath with a transient PlatformException, for example while
      // an Activity recreation occupies the native lane; caching that
      // rejection would disable prepared-config promotion for the rest of the
      // process lifetime.
      if (identical(_singboxConfigPathFuture, pending)) {
        _singboxConfigPathFuture = null;
      }
      rethrow;
    }
  }

  Future<RuntimeApplyPolicy> _resolveRuntimeApplyPolicy({
    required bool useVpn,
    required bool restartRuntime,
    required bool forceFullServiceRestart,
  }) async {
    final status = await _runtimeStatusSnapshot(reason: 'config_apply_policy');
    final running = status['running'] == true;
    final currentMode = status['mode']?.toString().toLowerCase();
    final targetMode = useVpn ? 'vpn' : 'proxy';
    final recordedServiceAlive = status['recordedServiceAlive'] == true;
    final runtimeIntentFresh = status['runtimeIntentFresh'] == true;
    final transitionInProgress = _readSnapshot().runtimeTransitionInProgress;
    final serviceMayBeAlive =
        running ||
        recordedServiceAlive ||
        runtimeIntentFresh ||
        transitionInProgress;
    final policy = forceFullServiceRestart && serviceMayBeAlive
        ? RuntimeApplyPolicy.fullServiceRestart
        : running && runtimeModeMatches(currentMode, useVpn: useVpn)
        ? RuntimeApplyPolicy.safeCoreRestart
        : (serviceMayBeAlive || restartRuntime
              ? RuntimeApplyPolicy.fullServiceRestart
              : RuntimeApplyPolicy.logOnly);
    AppLogStore.info(
      'runtime',
      'config apply policy resolved policy=${policy.name} '
          'requestedRestart=$restartRuntime running=$running '
          'forceFullServiceRestart=$forceFullServiceRestart '
          'mode=${currentMode ?? ''} target=$targetMode '
          'recordedServiceAlive=$recordedServiceAlive '
          'runtimeIntentFresh=$runtimeIntentFresh',
    );
    return policy;
  }

  Future<Map<String, dynamic>> _runtimeStatusSnapshot({
    required String reason,
  }) async {
    try {
      return await _readRuntimeStatus().timeout(const Duration(seconds: 2));
    } catch (error) {
      AppLogStore.warning(
        'runtime',
        'status snapshot failed reason=$reason error=$error',
      );
      return const <String, dynamic>{};
    }
  }

  bool _isCurrentApply(int generation) {
    return generation == _runtimeConfigApplyGeneration;
  }

  SingboxConfigBuildInput _currentSingboxConfigBuildInput({
    String? outputConfigPath,
    required bool returnConfig,
    LibboxCapabilities? capabilitiesOverride,
    bool probeOnly = false,
    Iterable<String> additionalExcludedOutboundTags = const [],
    ({Subscription subscription, String selectedTag})? subscriptionOverride,
  }) {
    final snapshot = _readSnapshot();
    return SingboxConfigBuildInput(
      activeSubscription:
          subscriptionOverride?.subscription ?? snapshot.activeSubscription,
      includeAndroidProfileId:
          Platform.isAndroid && !probeOnly && snapshot.vpnInboundEnabled,
      selectedProxyTag:
          subscriptionOverride?.selectedTag ?? snapshot.selectedProxyTag,
      excludedOutboundTags: {
        ...snapshot.excludedOutboundTags,
        ...additionalExcludedOutboundTags,
      },
      vpnInboundEnabled: !probeOnly && snapshot.vpnInboundEnabled,
      vpnMtu: snapshot.vpnMtu,
      vpnStrictRoute: snapshot.vpnStrictRoute,
      vpnEnableIpv6: snapshot.vpnEnableIpv6,
      vpnTunImplementation: snapshot.vpnTunImplementation,
      proxyInboundEnabled: !probeOnly && snapshot.proxyInboundEnabled,
      proxyMixedListen: snapshot.proxyMixedListen,
      proxyMixedPort: snapshot.proxyMixedPort,
      proxyUsername: snapshot.proxyUsername,
      proxyPassword: snapshot.proxyPassword,
      dnsDirectResolver: snapshot.dnsDirectResolver,
      dnsProxyResolver: snapshot.dnsProxyResolver,
      dnsSecureOnly: snapshot.dnsSecureOnly,
      dnsDirectThroughProxy: snapshot.dnsDirectThroughProxy,
      urlTestUrl: snapshot.urlTestUrl,
      urlTestIntervalSeconds: snapshot.urlTestIntervalSeconds,
      urlTestTimeoutSeconds: snapshot.urlTestTimeoutSeconds,
      urlTestConcurrency: snapshot.urlTestConcurrency,
      urlTestUnavailableCheckIntervalSeconds:
          snapshot.urlTestUnavailableCheckIntervalSeconds,
      blockLeaks: snapshot.blockLeaks,
      adBlockEnabled: snapshot.adBlockEnabled,
      adBlockBlockRuleSetPath: snapshot.adBlockBlockRuleSetPath,
      adBlockAllowRuleSetPath: snapshot.adBlockAllowRuleSetPath,
      useRussiaRouteData: snapshot.useRussiaRouteData,
      russiaGeositeRuBlockedPath: snapshot.russiaGeositeRuBlockedPath,
      russiaGeositeRuAvailableOnlyInsidePath:
          snapshot.russiaGeositeRuAvailableOnlyInsidePath,
      russiaGeositeCategoryRuPath: snapshot.russiaGeositeCategoryRuPath,
      russiaGeoipRuBlockedPath: snapshot.russiaGeoipRuBlockedPath,
      russiaGeoipRuWhitelistPath: snapshot.russiaGeoipRuWhitelistPath,
      russiaGeoipRuPath: snapshot.russiaGeoipRuPath,
      russiaCuratedDirectServicesPath: snapshot.russiaCuratedDirectServicesPath,
      russiaAiServicesPath: snapshot.russiaAiServicesPath,
      russiaSocialServicesPath: snapshot.russiaSocialServicesPath,
      trafficRulePreset: snapshot.trafficRulePreset,
      trafficRuleOverrides: snapshot.trafficRuleOverrides,
      bypassLocalNetwork: snapshot.bypassLocalNetwork,
      splitRoutingMode: snapshot.splitRoutingMode,
      splitRoutingPackages: snapshot.splitRoutingPackages,
      logLevel: snapshot.logLevel,
      tcpFastOpenEnabled: snapshot.tcpFastOpenEnabled,
      tcpMultiPathEnabled: snapshot.tcpMultiPathEnabled,
      tlsFragmentationMode: snapshot.tlsFragmentationMode,
      allowUntrustedProxyCertificates: snapshot.allowUntrustedProxyCertificates,
      interruptExistingConnections: snapshot.interruptExistingConnections,
      urlTestStrictTolerance: snapshot.urlTestStrictTolerance,
      experimentalFakeIpEnabled: snapshot.experimentalFakeIpEnabled,
      markAllServersRussia:
          subscriptionOverride?.subscription.markAllServersRussia ??
          snapshot.markAllServersRussia,
      capabilities: capabilitiesOverride ?? snapshot.capabilities,
      coreSettings: snapshot.coreSettings,
      outputConfigPath: outputConfigPath,
      returnConfig: returnConfig,
    );
  }

  void _promotePreparedConfigCandidate({
    required String sourcePath,
    required String targetPath,
  }) {
    if (sourcePath == targetPath) {
      return;
    }
    final source = File(sourcePath);
    final target = File(targetPath);
    target.parent.createSync(recursive: true);
    // Never delete the previous valid config when replacement fails.
    source.renameSync(target.path);
  }

  void _deletePreparedConfigCandidate(String? path) {
    if (path == null || path.trim().isEmpty) {
      return;
    }
    try {
      final file = File(path);
      if (file.existsSync()) {
        file.deleteSync();
      }
    } catch (_) {}
  }
}

class _PreparedConfigTransaction {
  _PreparedConfigTransaction({
    required this.target,
    required this.backup,
    required this.hadTarget,
  });

  final File target;
  final File backup;
  final bool hadTarget;
  bool _finished = false;

  Future<void> commit() async {
    if (_finished) return;
    _finished = true;
    if (backup.existsSync()) backup.deleteSync();
  }

  Future<void> rollback() async {
    if (_finished) return;
    _finished = true;
    if (hadTarget && backup.existsSync()) {
      backup.renameSync(target.path);
    } else {
      if (!hadTarget && target.existsSync()) target.deleteSync();
      if (backup.existsSync()) backup.deleteSync();
    }
  }
}
