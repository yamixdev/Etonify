import 'dart:async';

import 'package:meow_client/app/bounded_task_runner.dart';
import 'package:meow_client/app/subscription_runtime_controller.dart';
import 'package:meow_client/data/subscription/subscription_store.dart';
import 'package:meow_client/logging/app_log_store.dart';
import 'package:meow_client/models/proxy_exclusion_rules.dart';
import 'package:meow_client/models/subscription.dart';
import 'package:meow_client/data/subscription/subscription_refresh_report.dart';
import 'package:meow_client/data/subscription/subscription_failure.dart';

typedef SubscriptionMetadataLoader = Future<List<Subscription>> Function();
typedef SubscriptionLoader = Future<Subscription?> Function(String id);
typedef SubscriptionRefresher = Future<Subscription> Function(String id);
typedef SubscriptionPayloadSnapshotLoader =
    FutureOr<dynamic> Function(String id);
typedef SubscriptionPayloadPreloader = Future<void> Function();

class SubscriptionAutoRefreshResult {
  const SubscriptionAutoRefreshResult({
    required this.dueCount,
    this.refreshedActiveSubscription,
    this.activeRuntimeChanged = false,
    this.entries = const [],
  });

  final int dueCount;
  final Subscription? refreshedActiveSubscription;
  final bool activeRuntimeChanged;
  final List<SubscriptionRefreshEntry> entries;
}

class SubscriptionCoordinator {
  SubscriptionCoordinator({
    required SubscriptionRuntimeController runtime,
    SubscriptionMetadataLoader? loadMetadata,
    SubscriptionLoader? loadSubscription,
    SubscriptionRefresher? refreshSubscription,
    SubscriptionPayloadSnapshotLoader? payloadSnapshotFor,
    SubscriptionPayloadPreloader? ensurePayloadReady,
  }) : _runtime = runtime,
       _loadMetadata =
           loadMetadata ?? SubscriptionStore.getAllMetadataInBackground,
       _loadSubscription =
           loadSubscription ?? SubscriptionStore.getInBackground,
       _refreshSubscription =
           refreshSubscription ??
           ((id) => SubscriptionStore.refresh(id, onlyDueSources: true)),
       _payloadSnapshotFor =
           payloadSnapshotFor ?? SubscriptionStore.payloadSnapshotFor,
       _usesStoredPayloads = payloadSnapshotFor == null && loadMetadata == null,
       _ensurePayloadReady =
           ensurePayloadReady ??
           (payloadSnapshotFor == null
               ? SubscriptionStore.ensurePayloadReady
               : null);

  final SubscriptionRuntimeController _runtime;
  final SubscriptionMetadataLoader _loadMetadata;
  final SubscriptionLoader _loadSubscription;
  final SubscriptionRefresher _refreshSubscription;
  final SubscriptionPayloadSnapshotLoader _payloadSnapshotFor;
  final bool _usesStoredPayloads;
  final SubscriptionPayloadPreloader? _ensurePayloadReady;

  int _hydrationGeneration = 0;
  Future<bool>? _activeHydrationInFlight;

  Duration? nextAutoRefreshDelay(
    List<Subscription> subscriptions, {
    bool refreshOverdueNow = false,
  }) => _runtime.nextAutoRefreshDelay(
    subscriptions,
    refreshOverdueNow: refreshOverdueNow,
  );

  String runtimeFingerprint(Subscription subscription) {
    return _runtime.subscriptionRuntimeFingerprint(subscription);
  }

  Future<String?> runtimeFingerprintFromStore(String subscriptionId) async {
    final id = subscriptionId.trim();
    if (id.isEmpty) {
      return null;
    }
    final subscription = await _loadSubscription(id);
    return subscription == null
        ? null
        : SubscriptionRuntimeController.runtimeFingerprintInBackground(
            subscription,
          );
  }

  Future<String> metadataFingerprint() async {
    return _runtime.subscriptionsMetadataFingerprint(await _loadMetadata());
  }

  Future<ResolvedSubscriptions> resolveMetadata({
    required String activeSubscriptionId,
    required String selectedProxyTag,
    bool preferSelectedProxyTag = false,
  }) async {
    return _runtime.resolveMetadata(
      metadataSubscriptions: await _loadMetadata(),
      activeSubscriptionId: activeSubscriptionId,
      selectedProxyTag: selectedProxyTag,
      preferSelectedProxyTag: preferSelectedProxyTag,
    );
  }

  Future<ResolvedSubscriptions> resolveSubscriptions({
    required String activeSubscriptionId,
    required String selectedProxyTag,
    required bool preserveRuntimeState,
    required SubscriptionRuntimeSnapshot runtimeSnapshot,
    bool buildFullProxyList = true,
    Map<String, ProxyExclusionRules> exclusionRulesByProfile = const {},
  }) async {
    await _ensurePayloadReady?.call();
    final metadata = await _loadMetadata();
    final active =
        metadata.where((item) => item.id == activeSubscriptionId).firstOrNull ??
        metadata.firstOrNull;
    final updated = active == null ? null : await _migrateStoredProfile(active);
    return _runtime.resolveSubscriptions(
      metadataSubscriptions: [
        for (final item in metadata)
          if (updated != null && item.id == updated.id) updated else item,
      ],
      activeSubscriptionId: activeSubscriptionId,
      selectedProxyTag: _selectionAfterMigration(
        active,
        updated,
        selectedProxyTag,
      ),
      preserveRuntimeState: preserveRuntimeState,
      runtimeSnapshot: runtimeSnapshot,
      payloadSnapshotFor: _payloadSnapshotFor,
      buildFullProxyList: buildFullProxyList,
      exclusionRulesByProfile: exclusionRulesByProfile,
    );
  }

  Future<HydratedActiveSubscription> hydrateActiveSubscription({
    required Subscription metadata,
    required String selectedProxyTag,
    required bool preferSelectedProxyTag,
    required bool preserveRuntimeState,
    required SubscriptionRuntimeSnapshot runtimeSnapshot,
    bool buildFullProxyList = true,
    ProxyExclusionRules? exclusionRules,
  }) async {
    await _ensurePayloadReady?.call();
    final current = await _migrateStoredProfile(metadata);
    return _runtime.hydrateActiveSubscriptionAndBuildProxyCache(
      metadata: current,
      selectedProxyTag: _selectionAfterMigration(
        metadata,
        current,
        selectedProxyTag,
      ),
      preferSelectedProxyTag: preferSelectedProxyTag,
      preserveRuntimeState: preserveRuntimeState,
      runtimeSnapshot: runtimeSnapshot,
      payloadSnapshot: await _payloadSnapshotFor(current.id),
      buildFullProxyList: buildFullProxyList,
      exclusionRules: exclusionRules,
    );
  }

  Future<Subscription> _migrateStoredProfile(Subscription metadata) async {
    if (!_usesStoredPayloads) {
      return metadata;
    }
    await SubscriptionStore.ensureProviderProfileMigration(metadata.id);
    return SubscriptionStore.getMetadata(metadata.id) ?? metadata;
  }

  static String _selectionAfterMigration(
    Subscription? previous,
    Subscription? current,
    String preferred,
  ) {
    if (previous != null &&
        current != null &&
        previous.payloadRevision != current.payloadRevision &&
        preferred == previous.selectedProxyTag) {
      return current.selectedProxyTag;
    }
    return preferred;
  }

  int beginHydration() => ++_hydrationGeneration;

  bool isHydrationCurrent(int generation) {
    return generation == _hydrationGeneration;
  }

  Future<bool> ensureActiveHydrated(
    Future<bool> Function(int generation) hydrate,
  ) {
    final inFlight = _activeHydrationInFlight;
    if (inFlight != null) {
      return inFlight;
    }
    final generation = beginHydration();
    late final Future<bool> hydration;
    hydration = hydrate(generation).whenComplete(() {
      if (identical(_activeHydrationInFlight, hydration)) {
        _activeHydrationInFlight = null;
      }
    });
    _activeHydrationInFlight = hydration;
    return hydration;
  }

  Future<SubscriptionAutoRefreshResult> refreshDue({
    required List<Subscription> subscriptions,
    required Subscription? activeSubscription,
    required int concurrency,
    bool compareActiveRuntime = true,
  }) async {
    final due = _runtime.dueAutoRefreshSubscriptions(subscriptions);
    final activeId = activeSubscription?.id;
    final dueSubscriptions = [
      ...due.where((subscription) => subscription.id == activeId),
      ...due.where((subscription) => subscription.id != activeId),
    ];
    if (dueSubscriptions.isEmpty) {
      return const SubscriptionAutoRefreshResult(dueCount: 0);
    }

    AppLogStore.info(
      'subscription refresh',
      'auto-refresh begin due=${dueSubscriptions.length} '
          'ids=${dueSubscriptions.map((subscription) => subscription.id).take(6).join(', ')}',
    );
    Subscription? refreshedActiveSubscription;
    final entries = <SubscriptionRefreshEntry>[];
    final results = await runBoundedTasks<void>([
      for (final subscription in dueSubscriptions)
        () async {
          try {
            AppLogStore.info(
              'subscription refresh',
              'refreshing id=${subscription.id} name=${subscription.name}',
            );
            final updated = await _refreshSubscription(subscription.id);
            if (updated.sources.isNotEmpty) {
              entries.addAll(_sourceRefreshEntries(subscription, updated));
            } else {
              entries.add(
                SubscriptionRefreshEntry(
                  id: subscription.id,
                  name: subscription.name,
                  time: DateTime.now().millisecondsSinceEpoch,
                ),
              );
            }
            _runtime.clearAutoRefreshFailure(subscription.id);
            if (updated.id == activeSubscription?.id) {
              refreshedActiveSubscription = updated;
            }
          } catch (error) {
            if (subscription.sources.isNotEmpty) {
              _runtime.clearAutoRefreshFailure(subscription.id);
              try {
                final updated = await _loadSubscription(subscription.id);
                if (updated != null) {
                  entries.addAll(_sourceRefreshEntries(subscription, updated));
                  if (updated.id == activeSubscription?.id) {
                    refreshedActiveSubscription = updated;
                  }
                  AppLogStore.warning(
                    'subscription refresh',
                    'source refresh failed id=${subscription.id}: $error',
                  );
                  return;
                }
              } catch (loadError) {
                AppLogStore.warning(
                  'subscription refresh',
                  'cannot reload source results id=${subscription.id}: $loadError',
                );
              }
            }
            entries.add(
              SubscriptionRefreshEntry(
                id: subscription.id,
                name: subscription.name,
                time: DateTime.now().millisecondsSinceEpoch,
                failure: classifySubscriptionFailure(error),
              ),
            );
            final backoff = subscription.sources.isEmpty
                ? _runtime.recordAutoRefreshFailure(subscription.id)
                : null;
            AppLogStore.warning(
              'subscription refresh',
              'refresh failed id=${subscription.id} name=${subscription.name} '
                  'failures=${backoff?.failures ?? 0} '
                  'backoff=${backoff?.backoffMinutes ?? 0}m: $error',
            );
          }
        },
    ], concurrency: concurrency.clamp(1, dueSubscriptions.length));
    for (final failure in results.whereType<BoundedTaskFailure<void>>()) {
      Error.throwWithStackTrace(failure.error, failure.stackTrace);
    }

    final refreshedActive = refreshedActiveSubscription;
    return SubscriptionAutoRefreshResult(
      dueCount: dueSubscriptions.length,
      entries: entries,
      refreshedActiveSubscription: refreshedActive,
      activeRuntimeChanged:
          compareActiveRuntime &&
          refreshedActive != null &&
          activeSubscription != null &&
          await SubscriptionRuntimeController.runtimeChangedInBackground(
            activeSubscription,
            refreshedActive,
          ),
    );
  }

  static Iterable<SubscriptionRefreshEntry> _sourceRefreshEntries(
    Subscription before,
    Subscription after,
  ) sync* {
    final attempts = {for (final s in before.sources) s.id: s.lastAttempt};
    for (final source in after.sources) {
      if (!source.enabled ||
          SubscriptionStore.isLocalFileImportUrl(source.url) ||
          source.lastAttempt == 0 ||
          source.lastAttempt == attempts[source.id]) {
        continue;
      }
      final code = source.lastError?.split(':');
      yield SubscriptionRefreshEntry(
        id: after.id,
        sourceId: source.id,
        name: '${after.name} / ${source.name}',
        time: source.lastAttempt,
        failure: code == null
            ? null
            : SubscriptionFailure(
                SubscriptionFailureKind.values.firstWhere(
                  (k) => k.name == code.first,
                  orElse: () => SubscriptionFailureKind.unknown,
                ),
                httpStatus: code.length > 1 ? int.tryParse(code[1]) : null,
              ),
      );
    }
  }
}
