import 'package:flutter/foundation.dart';
import 'package:meow_client/core/lowest_proxy_groups.dart';
import 'package:meow_client/core/proxy_selection_catalog.dart';
import 'package:meow_client/logging/app_log_store.dart';
import 'package:meow_client/models/subscription.dart';

typedef StaleLatencyResultFilter = bool Function(String tag, int timeSeconds);

class ProxyRuntimeGroupUpdateInput {
  const ProxyRuntimeGroupUpdateInput({
    required this.rawGroups,
    required this.activeSubscription,
    required this.selectedProxyTag,
    required this.pendingRuntimeSelectTag,
    required this.currentResolvedActiveOutboundTag,
    required this.activeOutboundTags,
    required this.latencySessionRunning,
    required this.shouldIgnoreLatencyResult,
    required this.proxyCacheContainsTag,
    required this.visibleGroupProxyCacheMissingChild,
  });

  final List<dynamic> rawGroups;
  final Subscription activeSubscription;
  final String selectedProxyTag;
  final String? pendingRuntimeSelectTag;
  final String? currentResolvedActiveOutboundTag;
  final Set<String> activeOutboundTags;
  final bool latencySessionRunning;
  final StaleLatencyResultFilter shouldIgnoreLatencyResult;
  final bool Function(String? tag) proxyCacheContainsTag;
  final bool Function(String groupTag, String childTag)
  visibleGroupProxyCacheMissingChild;
}

class ProxyRuntimeGroupUpdateResult {
  const ProxyRuntimeGroupUpdateResult({
    required this.changed,
    required this.requiresRootRebuild,
    required this.shouldRebuildProxyCache,
    required this.shouldClearRuntimeProxySelectionGuard,
    required this.realOutboundRuntimeStateChanged,
    required this.affectedProxyTags,
    required this.latencyEvents,
  });

  static const noChanges = ProxyRuntimeGroupUpdateResult(
    changed: false,
    requiresRootRebuild: false,
    shouldRebuildProxyCache: false,
    shouldClearRuntimeProxySelectionGuard: false,
    realOutboundRuntimeStateChanged: false,
    affectedProxyTags: <String>{},
    latencyEvents: <ProxyRuntimeLatencyEvent>[],
  );

  final bool changed;
  final bool requiresRootRebuild;
  final bool shouldRebuildProxyCache;
  final bool shouldClearRuntimeProxySelectionGuard;
  final bool realOutboundRuntimeStateChanged;

  /// Outbounds whose URLTest state changed in this event. The UI can update
  /// only these rows (plus their derived groups) instead of recreating visual
  /// state for every proxy in a large subscription.
  final Set<String> affectedProxyTags;
  final List<ProxyRuntimeLatencyEvent> latencyEvents;
}

class ProxyRuntimeLatencyEvent {
  const ProxyRuntimeLatencyEvent({
    required this.tag,
    required this.timeSeconds,
    required this.available,
  });

  final String tag;
  final int timeSeconds;
  final bool available;
}

class ProxyRuntimeController {
  static const urlTestStatusUnavailable = 'unavailable';
  static const _urlTestStatusCleared = 'cleared';
  static const startupUrlTestNoDataError =
      'No URLTest result received after VPN startup';

  static bool effectiveLatencyUnavailable({
    required bool urlTestUnavailable,
    required bool endpointFallbackReachable,
  }) {
    // Endpoint probing only proves that the host:port accepted a TCP socket.
    // It must not turn a failed sing-box URLTest into a healthy proxy ping:
    // VLESS/Trojan TLS/Reality/WS can still fail after the port opens.
    return urlTestUnavailable;
  }

  static String? effectiveLatencyError({
    required String? urlTestError,
    required bool endpointFallbackReachable,
  }) {
    return urlTestError;
  }

  int? lowestLatency;
  String? runtimeLowestOutboundTag;
  final Map<String, String> runtimeLowestSelections = <String, String>{};
  final Map<String, int> runtimeLatencies = <String, int>{};
  final Map<String, int> runtimeLatencyTimes = <String, int>{};
  final Map<String, int> runtimeLatencyRevisions = <String, int>{};
  final Set<String> unavailableLatencyTags = <String>{};
  final Set<String> invalidatedLatencyTags = <String>{};
  final Set<String> _clearedLatencyTags = <String>{};
  final Map<String, String> latencyErrors = <String, String>{};
  final Map<String, int> latencyFailureCounts = <String, int>{};
  final Map<String, String> runtimeGroupSelections = <String, String>{};

  bool _updatesFrozen = false;

  bool get updatesFrozen => _updatesFrozen;

  void dispose() {}

  void beginTransition() {
    if (_updatesFrozen) {
      return;
    }
    _updatesFrozen = true;
    AppLogStore.info(
      'proxy',
      'urlTest updates frozen during runtime transition',
    );
  }

  void endTransition() {
    if (!_updatesFrozen) {
      return;
    }
    _updatesFrozen = false;
    AppLogStore.info(
      'proxy',
      'urlTest updates unfrozen after runtime transition',
    );
  }

  void reset() {
    _updatesFrozen = false;
    runtimeLatencies.clear();
    runtimeLatencyTimes.clear();
    runtimeLatencyRevisions.clear();
    unavailableLatencyTags.clear();
    invalidatedLatencyTags.clear();
    _clearedLatencyTags.clear();
    latencyErrors.clear();
    latencyFailureCounts.clear();
    runtimeGroupSelections.clear();
    runtimeLowestSelections.clear();
    lowestLatency = null;
    runtimeLowestOutboundTag = null;
  }

  /// URLTest revisions belong to one native service instance. Preserve the
  /// last measurements when the probe hands off to VPN on the same network,
  /// but accept revisions starting from one in the new instance.
  void beginNewNativeRuntime() {
    runtimeLatencyRevisions.clear();
  }

  /// Marks only proxies that produced no terminal URLTest telemetry during the
  /// startup grace period. Existing latency and explicit failure results are
  /// preserved, and a later native or manual URLTest result can replace this
  /// synthetic failure normally.
  Set<String> markMissingStartupMeasurementsUnavailable(
    Iterable<String> expectedTags,
  ) {
    final affectedTags = <String>{};
    for (final rawTag in expectedTags) {
      final tag = rawTag.trim();
      if (tag.isEmpty ||
          affectedTags.contains(tag) ||
          (runtimeLatencies[tag] ?? 0) > 0 ||
          unavailableLatencyTags.contains(tag) ||
          (latencyErrors[tag]?.trim().isNotEmpty ?? false)) {
        continue;
      }
      affectedTags.add(tag);
      invalidatedLatencyTags.remove(tag);
      runtimeLatencies.remove(tag);
      unavailableLatencyTags.add(tag);
      latencyErrors[tag] = startupUrlTestNoDataError;
      latencyFailureCounts[tag] = 1;
    }
    if (affectedTags.isNotEmpty) {
      lowestLatency = _computeLowestLatency(
        runtimeLatencies,
        unavailableLatencyTags,
        invalidatedLatencyTags,
      );
    }
    return Set<String>.unmodifiable(affectedTags);
  }

  void recordUrlTestRejections(Map<String, String> reasons) {
    if (reasons.isEmpty) return;
    for (final entry in reasons.entries) {
      runtimeLatencies.remove(entry.key);
      runtimeLatencyTimes.remove(entry.key);
      invalidatedLatencyTags.remove(entry.key);
      unavailableLatencyTags.add(entry.key);
      latencyErrors[entry.key] = entry.value;
      latencyFailureCounts[entry.key] = 1;
    }
    lowestLatency = _computeLowestLatency(
      runtimeLatencies,
      unavailableLatencyTags,
      invalidatedLatencyTags,
    );
  }

  /// Drops measurements that belong to a previous Android network while
  /// keeping selector choices intact. Until fresh URLTest telemetry arrives,
  /// callers must not fall back to the persisted ping for these tags.
  bool invalidateNetworkMeasurements(
    Iterable<String> tags, {
    bool preserveUnrelatedMeasurements = false,
  }) {
    final nextInvalidatedTags = tags
        .map((tag) => tag.trim())
        .where((tag) => tag.isNotEmpty)
        .toSet();
    if (preserveUnrelatedMeasurements) {
      var changed = false;
      for (final tag in nextInvalidatedTags) {
        changed = runtimeLatencyTimes.remove(tag) != null || changed;
        changed = runtimeLatencyRevisions.remove(tag) != null || changed;
        changed = unavailableLatencyTags.remove(tag) || changed;
        changed = latencyErrors.remove(tag) != null || changed;
        changed = latencyFailureCounts.remove(tag) != null || changed;
        changed = invalidatedLatencyTags.add(tag) || changed;
      }
      if (nextInvalidatedTags.contains(runtimeLowestOutboundTag)) {
        lowestLatency = null;
      }
      return changed;
    }
    final changed =
        runtimeLatencyTimes.isNotEmpty ||
        unavailableLatencyTags.isNotEmpty ||
        latencyErrors.isNotEmpty ||
        latencyFailureCounts.isNotEmpty ||
        lowestLatency != null ||
        !setEquals(invalidatedLatencyTags, nextInvalidatedTags);

    runtimeLatencies.removeWhere(
      (tag, _) => !nextInvalidatedTags.contains(tag),
    );
    runtimeLatencyTimes.clear();
    runtimeLatencyRevisions.clear();
    unavailableLatencyTags.clear();
    invalidatedLatencyTags
      ..clear()
      ..addAll(nextInvalidatedTags);
    latencyErrors.clear();
    latencyFailureCounts.clear();
    lowestLatency = null;
    return changed;
  }

  bool isLatencyInvalidated(String tag) {
    return invalidatedLatencyTags.contains(tag.trim());
  }

  bool isLatencyCleared(String tag) => _clearedLatencyTags.contains(tag);

  /// Applies one compact URLTest v3 result. Revisions are monotonic across the
  /// native runtime, so a result is never rejected merely because two probes
  /// completed during the same wall-clock second.
  Set<String> applyUrlTestResult({
    required String tag,
    required int measuredAtMillis,
    required int delay,
    required String status,
    required String error,
    required int revision,
  }) {
    final normalizedTag = tag.trim();
    if (_updatesFrozen || normalizedTag.isEmpty || revision <= 0) {
      return const <String>{};
    }
    if (revision <= (runtimeLatencyRevisions[normalizedTag] ?? 0)) {
      return const <String>{};
    }
    runtimeLatencyRevisions[normalizedTag] = revision;
    if (measuredAtMillis > 0) {
      runtimeLatencyTimes[normalizedTag] = measuredAtMillis ~/ 1000;
    }
    final normalizedStatus = status.trim().toLowerCase();
    final normalizedError = error.trim();
    final available = delay > 0 && normalizedStatus != urlTestStatusUnavailable;
    final previousDelay = runtimeLatencies[normalizedTag];
    invalidatedLatencyTags.remove(normalizedTag);
    if (available) {
      _clearedLatencyTags.remove(normalizedTag);
      runtimeLatencies[normalizedTag] = delay;
      unavailableLatencyTags.remove(normalizedTag);
      latencyErrors.remove(normalizedTag);
      latencyFailureCounts.remove(normalizedTag);
    } else {
      runtimeLatencies.remove(normalizedTag);
      unavailableLatencyTags.add(normalizedTag);
      latencyErrors[normalizedTag] = normalizedError.isEmpty
          ? 'URL test failed'
          : normalizedError;
      latencyFailureCounts[normalizedTag] =
          (latencyFailureCounts[normalizedTag] ?? 0) + 1;
    }
    final previousLowest = lowestLatency;
    if (available && (previousLowest == null || delay < previousLowest)) {
      lowestLatency = delay;
    } else if (previousDelay != null &&
        previousDelay == previousLowest &&
        (!available || delay > previousDelay)) {
      lowestLatency = _computeLowestLatency(
        runtimeLatencies,
        unavailableLatencyTags,
        invalidatedLatencyTags,
      );
    }
    return Set<String>.unmodifiable(<String>{normalizedTag});
  }

  String? runtimeLowestOutboundTagFor(String lowestTag) {
    final selected = runtimeLowestSelections[lowestTag];
    if (selected != null && selected.isNotEmpty) {
      return selected;
    }
    if (lowestTag == lowestProxyTag) {
      return runtimeLowestOutboundTag;
    }
    return null;
  }

  ProxyRuntimeGroupUpdateResult applyGroupUpdates(
    ProxyRuntimeGroupUpdateInput input,
  ) {
    final rawGroups = input.rawGroups;
    if (rawGroups.isEmpty) {
      return ProxyRuntimeGroupUpdateResult.noChanges;
    }
    if (_updatesFrozen) {
      AppLogStore.debug(
        'proxy',
        'ignored URLTest group update while runtime transition is active '
            'groups=${rawGroups.length}',
      );
      return ProxyRuntimeGroupUpdateResult.noChanges;
    }

    final delays = <String, int?>{};
    final statuses = <String, String>{};
    final errors = <String, String>{};
    // Keep only timestamps changed by this snapshot. Cloning the complete
    // latency timestamp map for every coalesced groups event creates avoidable
    // UI-isolate allocation pressure on large subscriptions.
    final updatedTimes = <String, int>{};
    String? runtimeSelected;
    final subscriptionGroups = {
      for (final group in input.activeSubscription.groups) group.tag: group,
    };
    final groupSelections = Map<String, String>.fromEntries(
      runtimeGroupSelections.entries.where(
        (entry) => subscriptionGroups.containsKey(entry.key),
      ),
    );
    final lowestSelections = Map<String, String>.fromEntries(
      runtimeLowestSelections.entries.where(
        (entry) => isLowestProxyTag(entry.key),
      ),
    );

    for (final rawGroup in rawGroups) {
      if (rawGroup is! Map) {
        continue;
      }
      // EventChannel has already materialized this read-only map. Copying every
      // group would only create another short-lived hash map.
      final group = rawGroup;
      final tag = group['tag']?.toString() ?? '';
      if (tag == 'select') {
        runtimeSelected = group['selected']?.toString();
      } else if (isLowestProxyTag(tag)) {
        final selected = group['selected']?.toString() ?? '';
        if (selected.isNotEmpty && !isLowestProxyTag(selected)) {
          lowestSelections[tag] = selected;
        } else {
          lowestSelections.remove(tag);
        }
      } else if (subscriptionGroups.containsKey(tag)) {
        if (group['selected'] case final String selected) {
          final childTag = selected.trim();
          if (childTag.isEmpty) {
            groupSelections.remove(tag);
          } else {
            groupSelections[tag] = childTag;
          }
        }
      }
      final items = (group['items'] as List?) ?? const [];
      for (final rawItem in items) {
        if (rawItem is! Map) {
          continue;
        }
        // A URLTest snapshot can contain thousands of items. Read the existing
        // platform map directly instead of allocating one map per proxy.
        final item = rawItem;
        final itemTag = item['tag']?.toString() ?? '';
        if (itemTag.isEmpty || isLowestProxyTag(itemTag)) {
          continue;
        }
        final status = (item['status']?.toString() ?? '').trim().toLowerCase();
        final error = (item['error']?.toString() ?? '').trim();
        final delay = (item['delay'] as num?)?.toInt();
        final time = (item['time'] as num?)?.toInt();
        final currentTime =
            updatedTimes[itemTag] ?? runtimeLatencyTimes[itemTag];
        final nextTime = time != null && time > 0 ? time : null;
        final cleared = status == _urlTestStatusCleared;
        if (cleared &&
            nextTime != null &&
            currentTime != null &&
            nextTime < currentTime) {
          continue;
        }
        final positiveDelay = delay != null && delay > 0;
        final terminalFailure =
            status == urlTestStatusUnavailable ||
            (error.isNotEmpty && !positiveDelay);
        if (nextTime != null &&
            (positiveDelay || terminalFailure) &&
            input.shouldIgnoreLatencyResult(itemTag, nextTime)) {
          continue;
        }
        final hasTerminalTelemetry = positiveDelay || terminalFailure;
        final stateChangedWithoutTimestamp =
            nextTime == null &&
            terminalFailure &&
            (!unavailableLatencyTags.contains(itemTag) ||
                latencyErrors[itemTag] !=
                    (error.isNotEmpty ? error : 'URL test failed'));
        final shouldReplace = hasTerminalTelemetry
            ? (nextTime != null
                  ? currentTime == null || nextTime > currentTime
                  : stateChangedWithoutTimestamp)
            : true;
        if (!shouldReplace) {
          continue;
        }
        if (status.isNotEmpty) {
          statuses[itemTag] = status;
        } else {
          statuses.remove(itemTag);
        }
        if (error.isNotEmpty) {
          errors[itemTag] = error;
        } else {
          errors.remove(itemTag);
        }
        if (cleared) {
          updatedTimes.remove(itemTag);
        } else if (nextTime != null && hasTerminalTelemetry) {
          updatedTimes[itemTag] = nextTime;
        }
        delays[itemTag] = delay != null && delay > 0 ? delay : null;
      }
    }

    _logUrlTestGroupUpdateSummary(
      groupCount: rawGroups.length,
      delays: delays,
      statuses: statuses,
      errors: errors,
      runtimeSelected: runtimeSelected,
      activeOutboundTag: input.currentResolvedActiveOutboundTag,
      latencySessionRunning: input.latencySessionRunning,
    );

    if (delays.isEmpty &&
        statuses.isEmpty &&
        runtimeSelected == null &&
        mapEquals(runtimeLowestSelections, lowestSelections) &&
        mapEquals(runtimeGroupSelections, groupSelections)) {
      return ProxyRuntimeGroupUpdateResult.noChanges;
    }

    // Every accepted item writes a delay entry (including null for failures),
    // so its keys are the complete and smallest touched-tag set.
    final touchedTags = delays.keys.toSet();

    bool unavailableAfterUpdate(String tag) {
      final delay = delays[tag];
      final hasPositiveDelay = delay != null && delay > 0;
      final error = errors[tag]?.trim() ?? '';
      final terminalFailure =
          statuses[tag] == urlTestStatusUnavailable ||
          (error.isNotEmpty && !hasPositiveDelay);
      if (terminalFailure) {
        return true;
      }
      if (hasPositiveDelay) {
        return false;
      }
      return unavailableLatencyTags.contains(tag) ||
          latencyErrors.containsKey(tag);
    }

    // Do not keep presenting a child that the same URLTest update has already
    // marked unavailable. For nested provider groups, validate the confirmed
    // leaf selection rather than only the group tag.
    lowestSelections.removeWhere((_, selectedTag) {
      final leaf = resolveRuntimeGroupLeaf(
        subscriptionGroups,
        selectedTag,
        groupSelections,
      );
      return unavailableAfterUpdate(leaf ?? selectedTag);
    });

    final pendingRuntimeSelectTag = input.pendingRuntimeSelectTag;
    // The app owns the persisted `select` choice. Native status is used only
    // to confirm a user action; a URLTest group's background failover must not
    // silently replace a manually selected outbound in the profile.
    final runtimeSelectionConfirmsPending =
        pendingRuntimeSelectTag != null &&
        runtimeSelected == pendingRuntimeSelectTag;
    final runtimeSelectionIsStaleDuringPending =
        pendingRuntimeSelectTag != null &&
        runtimeSelected != null &&
        runtimeSelected.isNotEmpty &&
        runtimeSelected != pendingRuntimeSelectTag &&
        input.selectedProxyTag == pendingRuntimeSelectTag;
    if (runtimeSelectionIsStaleDuringPending) {
      AppLogStore.info(
        'proxy',
        'ignored stale runtime selected outbound tag=$runtimeSelected '
            'while pending tag=$pendingRuntimeSelectTag',
      );
    }

    final lowestSelectionsChanged = !mapEquals(
      runtimeLowestSelections,
      lowestSelections,
    );
    final groupSelectionsChanged = !mapEquals(
      runtimeGroupSelections,
      groupSelections,
    );
    final realOutboundRuntimeStateChanged =
        touchedTags.any(input.activeOutboundTags.contains) ||
        lowestSelectionsChanged ||
        groupSelectionsChanged;

    final nextRuntimeLowestOutboundTag = lowestSelections[lowestProxyTag];
    final shouldRebuildProxyCache =
        lowestSelections.values.any(
          (tag) => !input.proxyCacheContainsTag(tag),
        ) ||
        groupSelections.entries.any(
          (entry) =>
              input.visibleGroupProxyCacheMissingChild(entry.key, entry.value),
        );
    final requiresRootRebuild =
        lowestSelectionsChanged || groupSelectionsChanged;

    // This method runs synchronously on the UI isolate, so no observer can see
    // a partially applied snapshot. Mutate only the tags carried by this event
    // instead of cloning, comparing, clearing, and repopulating every latency
    // collection. On large subscriptions this removes the remaining O(N)
    // allocation churn from the URLTest hot path.
    var latencyCollectionsChanged = false;
    for (final tag in touchedTags) {
      final status = statuses[tag];
      final delay = delays[tag];
      final hasPositiveDelay = delay != null && delay > 0;
      final error = errors[tag]?.trim() ?? '';
      final terminalFailure =
          status == urlTestStatusUnavailable ||
          (error.isNotEmpty && !hasPositiveDelay);
      if (status == _urlTestStatusCleared) {
        // Keep the direct URLTest revision fence. This snapshot invalidates
        // display history without finishing a probe or creating an error.
        latencyCollectionsChanged =
            runtimeLatencies.remove(tag) != null || latencyCollectionsChanged;
        latencyCollectionsChanged =
            runtimeLatencyTimes.remove(tag) != null ||
            latencyCollectionsChanged;
        latencyCollectionsChanged =
            unavailableLatencyTags.remove(tag) || latencyCollectionsChanged;
        latencyCollectionsChanged =
            latencyErrors.remove(tag) != null || latencyCollectionsChanged;
        latencyCollectionsChanged =
            latencyFailureCounts.remove(tag) != null ||
            latencyCollectionsChanged;
        latencyCollectionsChanged =
            invalidatedLatencyTags.add(tag) || latencyCollectionsChanged;
        latencyCollectionsChanged =
            _clearedLatencyTags.add(tag) || latencyCollectionsChanged;
        continue;
      }
      if (terminalFailure) {
        latencyCollectionsChanged =
            invalidatedLatencyTags.remove(tag) || latencyCollectionsChanged;
        latencyFailureCounts[tag] = (latencyFailureCounts[tag] ?? 0) + 1;
        latencyCollectionsChanged = true;
        latencyCollectionsChanged =
            runtimeLatencies.remove(tag) != null || latencyCollectionsChanged;
        latencyCollectionsChanged =
            unavailableLatencyTags.add(tag) || latencyCollectionsChanged;
        final nextError = error.isNotEmpty ? error : 'URL test failed';
        if (latencyErrors[tag] != nextError) {
          latencyErrors[tag] = nextError;
          latencyCollectionsChanged = true;
        }
        final time = updatedTimes[tag];
        if (time != null && runtimeLatencyTimes[tag] != time) {
          runtimeLatencyTimes[tag] = time;
          latencyCollectionsChanged = true;
        }
        continue;
      }
      if (!hasPositiveDelay) {
        continue;
      }
      latencyCollectionsChanged =
          invalidatedLatencyTags.remove(tag) || latencyCollectionsChanged;
      latencyCollectionsChanged =
          _clearedLatencyTags.remove(tag) || latencyCollectionsChanged;
      if (runtimeLatencies[tag] != delay) {
        runtimeLatencies[tag] = delay;
        latencyCollectionsChanged = true;
      }
      latencyCollectionsChanged =
          unavailableLatencyTags.remove(tag) || latencyCollectionsChanged;
      latencyCollectionsChanged =
          latencyErrors.remove(tag) != null || latencyCollectionsChanged;
      latencyCollectionsChanged =
          latencyFailureCounts.remove(tag) != null || latencyCollectionsChanged;
      final time = updatedTimes[tag];
      if (time != null && runtimeLatencyTimes[tag] != time) {
        runtimeLatencyTimes[tag] = time;
        latencyCollectionsChanged = true;
      }
    }

    final nextLowestLatency = _computeLowestLatency(
      runtimeLatencies,
      unavailableLatencyTags,
      invalidatedLatencyTags,
    );
    final latencyStateChanged =
        latencyCollectionsChanged ||
        lowestLatency != nextLowestLatency ||
        lowestSelectionsChanged ||
        groupSelectionsChanged;
    if (!runtimeSelectionConfirmsPending && !latencyStateChanged) {
      return ProxyRuntimeGroupUpdateResult.noChanges;
    }

    if (groupSelectionsChanged) {
      runtimeGroupSelections
        ..clear()
        ..addAll(groupSelections);
    }
    if (lowestSelectionsChanged) {
      runtimeLowestSelections
        ..clear()
        ..addAll(lowestSelections);
    }
    lowestLatency = nextLowestLatency;
    runtimeLowestOutboundTag = nextRuntimeLowestOutboundTag;
    final latencyEvents = <ProxyRuntimeLatencyEvent>[
      for (final tag in touchedTags)
        if ((updatedTimes[tag] ?? 0) > 0)
          ProxyRuntimeLatencyEvent(
            tag: tag,
            timeSeconds: updatedTimes[tag]!,
            available:
                (delays[tag] ?? 0) > 0 &&
                statuses[tag] != urlTestStatusUnavailable &&
                (errors[tag]?.isEmpty ?? true),
          ),
    ];
    return ProxyRuntimeGroupUpdateResult(
      changed: true,
      requiresRootRebuild: requiresRootRebuild,
      shouldRebuildProxyCache: shouldRebuildProxyCache,
      shouldClearRuntimeProxySelectionGuard: runtimeSelectionConfirmsPending,
      realOutboundRuntimeStateChanged: realOutboundRuntimeStateChanged,
      affectedProxyTags: Set<String>.unmodifiable(touchedTags),
      latencyEvents: List<ProxyRuntimeLatencyEvent>.unmodifiable(latencyEvents),
    );
  }

  static int? _computeLowestLatency(
    Map<String, int> latencies,
    Set<String> unavailableTags, [
    Set<String> invalidatedTags = const <String>{},
  ]) {
    int? result;
    for (final entry in latencies.entries) {
      if (unavailableTags.contains(entry.key) ||
          invalidatedTags.contains(entry.key)) {
        continue;
      }
      if (result == null || entry.value < result) {
        result = entry.value;
      }
    }
    return result;
  }

  void _logUrlTestGroupUpdateSummary({
    required int groupCount,
    required Map<String, int?> delays,
    required Map<String, String> statuses,
    required Map<String, String> errors,
    required String? runtimeSelected,
    required String? activeOutboundTag,
    required bool latencySessionRunning,
  }) {
    final positiveDelays = delays.entries
        .where((entry) => entry.value != null && entry.value! > 0)
        .toList();
    if (positiveDelays.isEmpty && !latencySessionRunning) {
      return;
    }
    MapEntry<String, int?>? minEntry;
    MapEntry<String, int?>? maxEntry;
    for (final entry in positiveDelays) {
      if (minEntry == null || entry.value! < minEntry.value!) {
        minEntry = entry;
      }
      if (maxEntry == null || entry.value! > maxEntry.value!) {
        maxEntry = entry;
      }
    }
    final maxDelay = maxEntry?.value ?? 0;
    if (!latencySessionRunning && maxDelay < 1000) {
      return;
    }
    final unavailableCount = statuses.values
        .where((status) => status == urlTestStatusUnavailable)
        .length;
    final errorSummary = errors.entries
        .take(4)
        .map((entry) => '${entry.key}=${entry.value}')
        .join('; ');
    final message =
        'urlTest group update groups=$groupCount '
        'delays=${positiveDelays.length}/${delays.length} '
        'min=${minEntry?.key ?? ''}:${minEntry?.value ?? ''} '
        'max=${maxEntry?.key ?? ''}:$maxDelay '
        'unavailable=$unavailableCount '
        'selected=${runtimeSelected ?? ''} '
        'active=${activeOutboundTag ?? ''}'
        '${errorSummary.isEmpty ? '' : ' errors=$errorSummary'}';
    if (maxDelay >= 1000) {
      AppLogStore.warning('proxy', message);
    } else {
      AppLogStore.info('proxy', message);
    }
  }
}
