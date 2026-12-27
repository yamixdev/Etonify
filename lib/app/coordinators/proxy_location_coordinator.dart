import 'dart:async';
import 'dart:collection';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:meow_client/data/subscription/subscription_store.dart';
import 'package:meow_client/logging/app_log_store.dart';
import 'package:meow_client/models/subscription.dart';
import 'package:meow_client/singbox/singbox_runtime.dart';

class ResolvedExternalIpInfo {
  const ResolvedExternalIpInfo({
    required this.ip,
    this.countryCode,
    this.profileToken,
  });

  final String ip;
  final String? countryCode;
  final Object? profileToken;

  ResolvedExternalIpInfo forProfile(Object token) => ResolvedExternalIpInfo(
    ip: ip,
    countryCode: countryCode,
    profileToken: token,
  );

  static ResolvedExternalIpInfo? fromResponse(
    Map<String, dynamic> response, {
    required String Function(String? value) normalizeCountryCode,
  }) {
    final ip =
        (response['ip']?.toString() ?? response['query']?.toString() ?? '')
            .trim();
    if (ip.isEmpty) {
      return null;
    }
    final normalizedCountry = normalizeCountryCode(
      response['countryCode']?.toString() ??
          response['country_code']?.toString() ??
          response['cc']?.toString(),
    );
    return ResolvedExternalIpInfo(
      ip: ip,
      countryCode: normalizedCountry.isEmpty ? null : normalizedCountry,
    );
  }

  static String normalizeCountryCode(String? countryCode) {
    final normalized = countryCode?.trim().toUpperCase() ?? '';
    return RegExp(r'^[A-Z]{2}$').hasMatch(normalized) ? normalized : '';
  }
}

class LocationLookupSlot {
  LocationLookupSlot(this._onRelease);

  final VoidCallback _onRelease;
  bool _released = false;

  void release() {
    if (_released) {
      return;
    }
    _released = true;
    _onRelease();
  }
}

typedef ApplyResolvedExternalIpInfosCallback =
    Future<void> Function({
      required String subscriptionId,
      required Map<String, ResolvedExternalIpInfo> resolvedByTag,
      required Map<String, String> expectedOutboundKeys,
    });

/// Coalesces row lookups so a quick scroll does not rebuild and persist the
/// whole subscription once for every returned country.
class ProxyLocationResultBatcher {
  ProxyLocationResultBatcher({
    required this.onApplyResolvedInfos,
    this.delay = const Duration(milliseconds: 250),
  });

  final ApplyResolvedExternalIpInfosCallback onApplyResolvedInfos;
  final Duration delay;
  final Map<String, ResolvedExternalIpInfo> _pending = {};
  final Map<String, String> _pendingOutboundKeys = {};
  Timer? _timer;
  String? _subscriptionId;
  bool _applying = false;
  bool _disposed = false;

  void add({
    required String subscriptionId,
    required String outboundTag,
    required ResolvedExternalIpInfo info,
    required String outboundIdentityKey,
  }) {
    if (_disposed) return;
    if (_subscriptionId != null && _subscriptionId != subscriptionId) {
      _timer?.cancel();
      _timer = null;
      _pending.clear();
      _pendingOutboundKeys.clear();
    }
    _subscriptionId = subscriptionId;
    _pending[outboundTag] = info;
    _pendingOutboundKeys[outboundTag] = outboundIdentityKey;
    if (!_applying) _schedule();
  }

  void _schedule() {
    _timer ??= Timer(delay, () => unawaited(_flush()));
  }

  Future<void> _flush() async {
    _timer = null;
    if (_disposed || _applying || _pending.isEmpty) return;
    _applying = true;
    final subscriptionId = _subscriptionId!;
    final batch = Map<String, ResolvedExternalIpInfo>.of(_pending);
    final keys = Map<String, String>.of(_pendingOutboundKeys);
    _pending.clear();
    _pendingOutboundKeys.clear();
    try {
      await onApplyResolvedInfos(
        subscriptionId: subscriptionId,
        resolvedByTag: batch,
        expectedOutboundKeys: keys,
      );
    } catch (error) {
      AppLogStore.warning('proxy', 'location batch apply failed: $error');
    } finally {
      _applying = false;
      if (!_disposed && _pending.isNotEmpty) _schedule();
    }
  }

  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _timer = null;
    _pending.clear();
    _pendingOutboundKeys.clear();
  }
}

class ProxyLocationCoordinator {
  ProxyLocationCoordinator({
    required SingboxRuntime runtime,
    required ValueGetter<int> getLocationLookupLimit,
    required ValueGetter<int> getLocationLookupTimeoutSeconds,
    required ValueGetter<int> getLocationLookupConcurrency,
    required ValueGetter<bool> isConnected,
    required ValueGetter<bool> isForegroundLifecycleActive,
    required ValueGetter<bool> isMarkAllServersRussia,
    required ValueGetter<bool> isProxyPanelInteractionActive,
    required ValueGetter<int> getDiagnosticGeneration,
    required ValueGetter<Subscription?> getActiveSubscription,
    required ValueGetter<List<Outbound>> getBestOutbounds,
    required bool Function(Outbound outbound) hasResolvedExternalLocation,
    required int? Function(Outbound outbound) getEffectiveOutboundLatency,
    required ApplyResolvedExternalIpInfosCallback onApplyResolvedInfos,
  }) : _runtime = runtime,
       _getLocationLookupLimit = getLocationLookupLimit,
       _getLocationLookupTimeoutSeconds = getLocationLookupTimeoutSeconds,
       _getLocationLookupConcurrency = getLocationLookupConcurrency,
       _isConnected = isConnected,
       _isForegroundLifecycleActive = isForegroundLifecycleActive,
       _isMarkAllServersRussia = isMarkAllServersRussia,
       _isProxyPanelInteractionActive = isProxyPanelInteractionActive,
       _getDiagnosticGeneration = getDiagnosticGeneration,
       _getActiveSubscription = getActiveSubscription,
       _getBestOutbounds = getBestOutbounds,
       _hasResolvedExternalLocation = hasResolvedExternalLocation,
       _getEffectiveOutboundLatency = getEffectiveOutboundLatency,
       _onApplyResolvedInfos = onApplyResolvedInfos;

  final SingboxRuntime _runtime;
  final ValueGetter<int> _getLocationLookupLimit;
  final ValueGetter<int> _getLocationLookupTimeoutSeconds;
  final ValueGetter<int> _getLocationLookupConcurrency;
  final ValueGetter<bool> _isConnected;
  final ValueGetter<bool> _isForegroundLifecycleActive;
  final ValueGetter<bool> _isMarkAllServersRussia;
  final ValueGetter<bool> _isProxyPanelInteractionActive;
  final ValueGetter<int> _getDiagnosticGeneration;
  final ValueGetter<Subscription?> _getActiveSubscription;
  final ValueGetter<List<Outbound>> _getBestOutbounds;
  final bool Function(Outbound outbound) _hasResolvedExternalLocation;
  final int? Function(Outbound outbound) _getEffectiveOutboundLatency;
  final ApplyResolvedExternalIpInfosCallback _onApplyResolvedInfos;

  Timer? _locationLookupTimer;
  bool _locationLookupInFlight = false;
  int _locationLookupActiveRequests = 0;
  int _locationLookupGeneration = 0;
  bool _locationLookupRefreshRequested = false;
  final Queue<Completer<bool>> _locationLookupWaiters =
      Queue<Completer<bool>>();
  String _lastLocationLookupSignature = '';
  final Map<(int, String, String, Object?), Future<Map<String, dynamic>>>
  _externalInfoLookups = {};
  final Map<(int, String, String, Object), List<ValueGetter<bool>>>
  _visibleInterests = {};
  bool _disposed = false;

  void invalidateSignature() {
    _lastLocationLookupSignature = '';
  }

  void pumpLocationLookupWaiters() {
    _pumpLocationLookupWaiters();
  }

  void reset() {
    _locationLookupTimer?.cancel();
    _locationLookupTimer = null;
    _locationLookupGeneration++;
    _locationLookupInFlight = false;
    _locationLookupRefreshRequested = false;
    _cancelQueuedLocationLookups();
  }

  void dispose() {
    _disposed = true;
    _locationLookupTimer?.cancel();
    _locationLookupTimer = null;
    _locationLookupRefreshRequested = false;
    _cancelQueuedLocationLookups();
    _externalInfoLookups.clear();
    _visibleInterests.clear();
  }

  void scheduleBestOutboundLocationRefresh({
    Duration delay = const Duration(seconds: 1),
  }) {
    if (_disposed || !_isForegroundLifecycleActive()) {
      _locationLookupTimer?.cancel();
      _locationLookupRefreshRequested = false;
      return;
    }
    if (_locationLookupInFlight) {
      _locationLookupRefreshRequested = true;
      return;
    }
    _locationLookupTimer?.cancel();
    final generation = ++_locationLookupGeneration;
    if (!_isConnected() ||
        _getLocationLookupLimit() <= 0 ||
        _isMarkAllServersRussia()) {
      _locationLookupRefreshRequested = false;
      return;
    }
    final effectiveDelay = _isProxyPanelInteractionActive()
        ? delay + const Duration(seconds: 3)
        : delay;
    _locationLookupTimer = Timer(effectiveDelay, () {
      unawaited(_refreshBestOutboundLocations(generation: generation));
    });
  }

  Future<void> _refreshBestOutboundLocations({required int generation}) async {
    if (_disposed ||
        _locationLookupInFlight ||
        !_isConnected() ||
        !_isForegroundLifecycleActive() ||
        generation != _locationLookupGeneration ||
        _getLocationLookupLimit() <= 0 ||
        _isMarkAllServersRussia()) {
      return;
    }
    if (_isProxyPanelInteractionActive()) {
      scheduleBestOutboundLocationRefresh(delay: const Duration(seconds: 3));
      return;
    }
    final activeSubscription = _getActiveSubscription();
    if (activeSubscription == null) {
      return;
    }
    final targets = _getBestOutbounds();
    if (targets.isEmpty) {
      return;
    }
    final limit = _getLocationLookupLimit();
    final targetTags = targets
        .take(limit)
        .where((outbound) => !_hasResolvedExternalLocation(outbound))
        .map((outbound) => outbound.tag)
        .toList(growable: false);
    if (targetTags.isEmpty) {
      return;
    }
    final targetTagSet = targetTags.toSet();
    final expectedOutboundKeys = <String, String>{
      for (final outbound in targets)
        if (targetTagSet.contains(outbound.tag))
          outbound.tag: SubscriptionStore.outboundIdentityKey(outbound.config),
    };
    final outboundsByTag = <String, Outbound>{
      for (final o in targets) o.tag: o,
    };
    final signature =
        '${activeSubscription.id}|${activeSubscription.payloadGeneration}|$limit|'
        '${targetTags.map((tag) {
          final outbound = outboundsByTag[tag];
          return '$tag:${expectedOutboundKeys[tag] ?? ''}:${outbound == null ? '' : _getEffectiveOutboundLatency(outbound) ?? ''}';
        }).join('|')}';
    if (signature == _lastLocationLookupSignature) {
      return;
    }
    _lastLocationLookupSignature = signature;
    _locationLookupInFlight = true;
    final profileToken = SubscriptionStore.latestPingWriteToken(
      activeSubscription.id,
    );
    try {
      final resolvedByTag = await _fetchExternalIpInfoBatch(
        targetTags,
        subscriptionId: activeSubscription.id,
        generation: generation,
        expectedOutboundKeys: expectedOutboundKeys,
        profileToken: profileToken,
      );
      if (resolvedByTag.isEmpty ||
          _disposed ||
          !_isConnected() ||
          generation != _locationLookupGeneration ||
          !SubscriptionStore.isCurrentLatestPingWriteToken(
            activeSubscription.id,
            profileToken,
          )) {
        return;
      }
      await _onApplyResolvedInfos(
        subscriptionId: activeSubscription.id,
        resolvedByTag: resolvedByTag,
        expectedOutboundKeys: expectedOutboundKeys,
      );
    } finally {
      final refreshRequested = _locationLookupRefreshRequested;
      _locationLookupRefreshRequested = false;
      _locationLookupInFlight = false;
      if (!_disposed &&
          _isConnected() &&
          (refreshRequested || generation != _locationLookupGeneration) &&
          _getLocationLookupLimit() > 0) {
        scheduleBestOutboundLocationRefresh(
          delay: _isProxyPanelInteractionActive()
              ? const Duration(seconds: 3)
              : Duration.zero,
        );
      }
    }
  }

  Future<Map<String, ResolvedExternalIpInfo>> _fetchExternalIpInfoBatch(
    List<String> outboundTags, {
    required String subscriptionId,
    required int generation,
    required Map<String, String> expectedOutboundKeys,
    required Object profileToken,
  }) async {
    final resolvedByTag = <String, ResolvedExternalIpInfo>{};
    var nextIndex = 0;
    final concurrency = _getLocationLookupConcurrency();
    final workerCount = min(outboundTags.length, concurrency);
    Future<void> worker() async {
      while (!_disposed &&
          _isConnected() &&
          generation == _locationLookupGeneration &&
          _getActiveSubscription()?.id == subscriptionId &&
          SubscriptionStore.isCurrentLatestPingWriteToken(
            subscriptionId,
            profileToken,
          )) {
        final index = nextIndex;
        nextIndex++;
        if (index >= outboundTags.length) {
          return;
        }
        final tag = outboundTags[index];
        final resolved = await fetchExternalIpInfo(
          outboundTag: tag,
          outboundIdentityKey: expectedOutboundKeys[tag] ?? '',
          profileToken: profileToken,
        );
        if (resolved != null) {
          resolvedByTag[tag] = resolved;
        }
      }
    }

    await Future.wait(List.generate(workerCount, (_) => worker()));
    return resolvedByTag;
  }

  /// Only the first visible row queues work and submits its result. Other
  /// rows for the same endpoint can keep that request alive while scrolling.
  Future<ResolvedExternalIpInfo?> fetchVisibleExternalIpInfo({
    required String outboundTag,
    required String outboundIdentityKey,
    required Object profileToken,
    required ValueGetter<bool> isVisible,
  }) async {
    final generation = _getDiagnosticGeneration();
    final key = (generation, outboundTag, outboundIdentityKey, profileToken);
    final interests = _visibleInterests[key] ??= [];
    interests.add(isVisible);
    if (interests.length > 1) return null;
    bool current() => !_disposed && generation == _getDiagnosticGeneration();
    try {
      final result = await fetchExternalIpInfo(
        outboundTag: outboundTag,
        outboundIdentityKey: outboundIdentityKey,
        profileToken: profileToken,
        shouldStart: () =>
            current() &&
            _isConnected() &&
            _isForegroundLifecycleActive() &&
            interests.any((visible) => visible()),
      );
      return current() ? result : null;
    } finally {
      _visibleInterests.remove(key);
    }
  }

  Future<ResolvedExternalIpInfo?> fetchExternalIpInfo({
    required String outboundTag,
    String outboundIdentityKey = '',
    bool highPriority = false,
    bool Function()? shouldStart,
    Object? profileToken,
  }) async {
    if (shouldStart?.call() == false) return null;
    LocationLookupSlot? slot;
    if (!highPriority) {
      slot = await _acquireLocationLookupSlot();
      if (slot == null) {
        return null;
      }
    }
    if (shouldStart?.call() == false) {
      slot?.release();
      return null;
    }
    final lookup = _sharedExternalInfoLookup(
      outboundTag,
      outboundIdentityKey: outboundIdentityKey,
      profileToken: profileToken,
    );
    if (slot != null) {
      unawaited(
        lookup.whenComplete(slot.release).then<void>((_) {}, onError: (_) {}),
      );
    }
    try {
      final timeoutSeconds = _getLocationLookupTimeoutSeconds();
      final response = await lookup.timeout(Duration(seconds: timeoutSeconds));
      final result = ResolvedExternalIpInfo.fromResponse(
        response,
        normalizeCountryCode: ResolvedExternalIpInfo.normalizeCountryCode,
      );
      return profileToken == null ? result : result?.forProfile(profileToken);
    } on TimeoutException {
      AppLogStore.debug(
        'proxy',
        'outbound_ip_rpc tag=$outboundTag error=timeout',
      );
      return null;
    } catch (error) {
      AppLogStore.debug(
        'proxy',
        'outbound_ip_rpc tag=$outboundTag error=core_error '
            'detail=$error',
      );
      return null;
    }
  }

  Future<Map<String, dynamic>> _sharedExternalInfoLookup(
    String outboundTag, {
    required String outboundIdentityKey,
    required Object? profileToken,
  }) {
    final normalizedTag = outboundTag.trim();
    final key = (
      _getDiagnosticGeneration(),
      normalizedTag,
      outboundIdentityKey,
      profileToken,
    );
    final existing = _externalInfoLookups[key];
    if (existing != null) {
      return existing;
    }
    final lookup = _runtime.lookupOutboundExternalInfo(
      outboundTag: normalizedTag,
    );
    _externalInfoLookups[key] = lookup;
    unawaited(
      lookup
          .whenComplete(() {
            if (identical(_externalInfoLookups[key], lookup)) {
              _externalInfoLookups.remove(key);
            }
          })
          .then<void>((_) {}, onError: (_) {}),
    );
    return lookup;
  }

  Future<LocationLookupSlot?> _acquireLocationLookupSlot() async {
    final concurrency = _getLocationLookupConcurrency();
    if (_locationLookupActiveRequests >= concurrency) {
      final waiter = Completer<bool>();
      _locationLookupWaiters.add(waiter);
      final acquired = await waiter.future;
      if (!acquired || _disposed) {
        return null;
      }
    } else {
      _locationLookupActiveRequests++;
    }
    return LocationLookupSlot(_releaseLocationLookupSlot);
  }

  void _releaseLocationLookupSlot() {
    _locationLookupActiveRequests = max(0, _locationLookupActiveRequests - 1);
    _pumpLocationLookupWaiters();
  }

  void _pumpLocationLookupWaiters() {
    final concurrency = _getLocationLookupConcurrency();
    while (_locationLookupWaiters.isNotEmpty &&
        _locationLookupActiveRequests < concurrency) {
      final waiter = _locationLookupWaiters.removeFirst();
      if (waiter.isCompleted) {
        continue;
      }
      _locationLookupActiveRequests++;
      waiter.complete(true);
    }
  }

  void _cancelQueuedLocationLookups() {
    while (_locationLookupWaiters.isNotEmpty) {
      final waiter = _locationLookupWaiters.removeFirst();
      if (!waiter.isCompleted) {
        waiter.complete(false);
      }
    }
  }
}
