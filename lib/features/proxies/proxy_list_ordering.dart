import 'package:flutter/foundation.dart';
import 'package:meow_client/core/lowest_proxy_groups.dart';
import 'package:meow_client/models/app_view_models.dart';
import 'package:meow_client/models/proxy_runtime_visual_state.dart';

typedef ProxyRuntimeStateResolver =
    ProxyRuntimeVisualState? Function(String tag);

enum ProxyListEntryType { currentChoice, tile, addChain, divider }

class ProxyListEntry {
  const ProxyListEntry._(this.type, [this.proxy]);
  const ProxyListEntry.tile(AppProxySummary proxy)
    : this._(ProxyListEntryType.tile, proxy);
  const ProxyListEntry.currentChoice(AppProxySummary proxy)
    : this._(ProxyListEntryType.currentChoice, proxy);
  const ProxyListEntry.addChain() : this._(ProxyListEntryType.addChain);
  const ProxyListEntry.divider() : this._(ProxyListEntryType.divider);
  final ProxyListEntryType type;
  final AppProxySummary? proxy;
  Key get key => switch (type) {
    ProxyListEntryType.currentChoice => const ValueKey(
      'proxy-current-choice-row',
    ),
    ProxyListEntryType.tile => ValueKey('proxy-row-${proxy!.tag}'),
    ProxyListEntryType.addChain => const ValueKey('proxy-add-chain-row'),
    ProxyListEntryType.divider => const ValueKey('proxy-divider-row'),
  };
}

class ProxyListPresentationInput {
  const ProxyListPresentationInput({
    required this.proxies,
    required this.sort,
    required this.selectedTag,
    this.hideUnavailable = false,
    this.activeProxy,
    this.canAddChain = false,
    this.searchQuery = '',
    this.groupMembers = false,
    this.chainTags = const {},
    this.userPinnedTags = const {},
    this.runtimeStates = const {},
  });
  final List<AppProxySummary> proxies;
  final ProxySort sort;
  final bool hideUnavailable;
  final String selectedTag;
  final AppProxySummary? activeProxy;
  final bool canAddChain;
  final String searchQuery;
  final bool groupMembers;
  final Set<String> chainTags;
  final Set<String> userPinnedTags;
  final Map<String, ProxyRuntimeVisualState> runtimeStates;
}

class ProxyListPresentation {
  const ProxyListPresentation(
    this.items,
    this.entries,
    this.indexes,
    this.workerElapsed,
  );
  final List<AppProxySummary> items;
  final List<ProxyListEntry> entries;
  final Map<Key, int> indexes;
  final Duration workerElapsed;
}

Future<ProxyListPresentation> buildProxyListPresentationInBackground(
  ProxyListPresentationInput input,
) => compute(
  buildProxyListPresentation,
  input,
  debugLabel: 'etonify-proxy-list-presentation',
);

/// Filtering, sorting, section placement and the sliver index share one worker.
ProxyListPresentation buildProxyListPresentation(
  ProxyListPresentationInput input,
) {
  final timer = Stopwatch()..start();
  final query = input.searchQuery.trim().toLowerCase();
  bool pinned(AppProxySummary proxy) =>
      isLowestProxyTag(proxy.tag) || input.chainTags.contains(proxy.tag);
  final items = input.proxies
      .where(
        (proxy) =>
            (input.groupMembers || (proxy.parentGroupTag?.isEmpty ?? true)) &&
            (query.isEmpty ||
                '${proxy.displayName} ${proxy.tag} ${proxy.countryCode} '
                        '${proxy.protocolLabel} ${proxy.endpointLabel}'
                    .toLowerCase()
                    .contains(query)) &&
            (pinned(proxy) ||
                shouldShowProxyForSort(
                  proxy,
                  input.sort,
                  hideUnavailable: input.hideUnavailable,
                  runtimeState: input.runtimeStates[proxy.tag],
                )),
      )
      .toList();
  sortProxySummaries(
    items,
    input.sort,
    runtimeStateFor: (tag) => input.runtimeStates[tag],
  );
  if (input.groupMembers) {
    final entries = [
      for (final item in items)
        if (input.userPinnedTags.contains(item.tag)) ProxyListEntry.tile(item),
      for (final item in items)
        if (!input.userPinnedTags.contains(item.tag)) ProxyListEntry.tile(item),
    ];
    return ProxyListPresentation(items, entries, {
      for (var i = 0; i < entries.length; i++) entries[i].key: i,
    }, timer.elapsed);
  }
  final selected =
      input.activeProxy ??
      input.proxies
          .where((proxy) => proxy.tag == input.selectedTag)
          .firstOrNull;
  final primary = <AppProxySummary>[];
  final chains = <AppProxySummary>[];
  final userPinned = <AppProxySummary>[];
  final rest = <AppProxySummary>[];
  for (final proxy in items) {
    if (isLowestProxyTag(proxy.tag)) {
      primary.add(proxy);
    } else if (input.chainTags.contains(proxy.tag)) {
      chains.add(proxy);
    } else if (input.userPinnedTags.contains(proxy.tag)) {
      userPinned.add(proxy);
    } else {
      rest.add(proxy);
    }
  }
  primary.sort(
    (a, b) => pinnedProxyTagOrder(a.tag).compareTo(pinnedProxyTagOrder(b.tag)),
  );
  final hasHeader =
      primary.isNotEmpty || chains.isNotEmpty || input.canAddChain;
  final entries = <ProxyListEntry>[
    if (selected != null) ProxyListEntry.currentChoice(selected),
    for (final proxy in primary) ProxyListEntry.tile(proxy),
    for (final proxy in chains) ProxyListEntry.tile(proxy),
    if (input.canAddChain) const ProxyListEntry.addChain(),
    if ((userPinned.isNotEmpty || rest.isNotEmpty) && hasHeader)
      const ProxyListEntry.divider(),
    for (final proxy in userPinned) ProxyListEntry.tile(proxy),
    for (final proxy in rest) ProxyListEntry.tile(proxy),
  ];
  return ProxyListPresentation(items, entries, {
    for (var i = 0; i < entries.length; i++) entries[i].key: i,
  }, timer.elapsed);
}

void sortProxySummaries(
  List<AppProxySummary> items,
  ProxySort sort, {
  bool keepPinnedFirst = true,
  String prioritizedTag = '',
  ProxyRuntimeStateResolver? runtimeStateFor,
}) {
  if (items.length < 2) {
    return;
  }

  if (sort != ProxySort.source) {
    // Resolve mutable runtime state and pinned ranks once per row. A
    // comparator is invoked O(N log N) times, so doing these lookups from
    // inside it makes a mass URLTest needlessly expensive for large
    // subscriptions.
    final prepared = List<_PreparedProxySort>.generate(
      items.length,
      (index) => _PreparedProxySort(
        items[index],
        sort: sort,
        keepPinnedFirst: keepPinnedFirst,
        runtimeState:
            sort == ProxySort.latency ||
                sort == ProxySort.working ||
                sort == ProxySort.country
            ? runtimeStateFor?.call(items[index].tag)
            : null,
      ),
      growable: false,
    );
    prepared.sort((a, b) => a.compareTo(b, sort));
    for (var index = 0; index < items.length; index++) {
      items[index] = prepared[index].proxy;
    }
  }

  _moveProxyToFront(items, prioritizedTag.trim());
}

void _moveProxyToFront(List<AppProxySummary> items, String tag) {
  if (tag.isEmpty || items.first.tag == tag) {
    return;
  }
  final selectedIndex = items.indexWhere((proxy) => proxy.tag == tag);
  if (selectedIndex <= 0) {
    return;
  }
  final selected = items[selectedIndex];
  // The input is often fixed-length. Shift entries in place instead of using
  // remove/insert, which would throw for those lists.
  for (var index = selectedIndex; index > 0; index--) {
    items[index] = items[index - 1];
  }
  items[0] = selected;
}

class _PreparedProxySort {
  _PreparedProxySort(
    AppProxySummary source, {
    required ProxySort sort,
    required bool keepPinnedFirst,
    required ProxyRuntimeVisualState? runtimeState,
  }) : proxy = source,
       countryCode =
           runtimeState?.presentation?.countryCode ?? source.countryCode,
       pinned = keepPinnedFirst && isPinnedProxyTag(source.tag),
       pinnedOrder = keepPinnedFirst ? pinnedProxyTagOrder(source.tag) : 0,
       latencyRank = sort == ProxySort.latency || sort == ProxySort.working
           ? _latencyRank(source, runtimeState)
           : 0,
       latency = runtimeState == null ? source.latency : runtimeState.latency;

  final AppProxySummary proxy;
  final String countryCode;
  final bool pinned;
  final int pinnedOrder;
  final int latencyRank;
  final int? latency;

  int compareTo(_PreparedProxySort other, ProxySort sort) {
    if (pinned && other.pinned) {
      return pinnedOrder.compareTo(other.pinnedOrder);
    }
    if (pinned) {
      return -1;
    }
    if (other.pinned) {
      return 1;
    }

    return switch (sort) {
      ProxySort.source => 0,
      ProxySort.name => proxy.displayName.compareTo(other.proxy.displayName),
      ProxySort.country => countryCode.compareTo(other.countryCode),
      ProxySort.latency || ProxySort.working => _compareLatencyTo(other),
    };
  }

  int _compareLatencyTo(_PreparedProxySort other) {
    final rankOrder = latencyRank.compareTo(other.latencyRank);
    if (rankOrder != 0) {
      return rankOrder;
    }
    if (latencyRank == 0 || latencyRank == 2) {
      final latencyOrder = (latency ?? 1 << 30).compareTo(
        other.latency ?? 1 << 30,
      );
      if (latencyOrder != 0) {
        return latencyOrder;
      }
    }
    return proxy.displayName.compareTo(other.proxy.displayName);
  }
}

int compareProxySummaries(
  AppProxySummary a,
  AppProxySummary b, {
  required ProxySort sort,
  bool keepPinnedFirst = true,
  ProxyRuntimeStateResolver? runtimeStateFor,
}) {
  final pinnedOrder = _comparePinned(a, b, keepPinnedFirst);
  if (pinnedOrder != null) {
    return pinnedOrder;
  }
  return switch (sort) {
    ProxySort.source => 0,
    ProxySort.name => a.displayName.compareTo(b.displayName),
    ProxySort.country => a.countryCode.compareTo(b.countryCode),
    ProxySort.latency => _compareLatency(
      a,
      b,
      aState: runtimeStateFor?.call(a.tag),
      bState: runtimeStateFor?.call(b.tag),
    ),
    ProxySort.working => _compareLatency(
      a,
      b,
      aState: runtimeStateFor?.call(a.tag),
      bState: runtimeStateFor?.call(b.tag),
    ),
  };
}

/// The "working only" mode deliberately hides only a server that URLTest has
/// confirmed as unavailable. Untested and in-progress rows stay visible, so a
/// newly imported subscription never looks empty before its first check.
bool shouldShowProxyForSort(
  AppProxySummary proxy,
  ProxySort sort, {
  bool hideUnavailable = false,
  ProxyRuntimeVisualState? runtimeState,
}) {
  if (!hideUnavailable && sort != ProxySort.working) {
    return true;
  }
  return !(runtimeState?.latencyUnavailable ?? proxy.latencyUnavailable);
}

int _compareLatency(
  AppProxySummary a,
  AppProxySummary b, {
  ProxyRuntimeVisualState? aState,
  ProxyRuntimeVisualState? bState,
}) {
  final aRank = _latencyRank(a, aState);
  final bRank = _latencyRank(b, bState);
  final rankOrder = aRank.compareTo(bRank);
  if (rankOrder != 0) {
    return rankOrder;
  }
  if (aRank == 0 || aRank == 2) {
    final aLatency = aState == null ? a.latency : aState.latency;
    final bLatency = bState == null ? b.latency : bState.latency;
    final latencyOrder = (aLatency ?? 1 << 30).compareTo(bLatency ?? 1 << 30);
    if (latencyOrder != 0) {
      return latencyOrder;
    }
  }
  return a.displayName.compareTo(b.displayName);
}

int? _comparePinned(
  AppProxySummary a,
  AppProxySummary b,
  bool keepPinnedFirst,
) {
  if (!keepPinnedFirst) {
    return null;
  }
  final aPinned = isPinnedProxyTag(a.tag);
  final bPinned = isPinnedProxyTag(b.tag);
  if (aPinned && bPinned) {
    return pinnedProxyTagOrder(a.tag).compareTo(pinnedProxyTagOrder(b.tag));
  }
  if (aPinned) {
    return -1;
  }
  if (bPinned) {
    return 1;
  }
  return null;
}

int _latencyRank(AppProxySummary proxy, ProxyRuntimeVisualState? runtimeState) {
  final checking = runtimeState?.latencyChecking ?? proxy.latencyChecking;
  final unavailable =
      runtimeState?.latencyUnavailable ?? proxy.latencyUnavailable;
  final fresh = runtimeState?.latencyFresh ?? proxy.latencyFresh;
  final latency = runtimeState == null ? proxy.latency : runtimeState.latency;
  if (checking) {
    return 1;
  }
  if (unavailable) {
    return 4;
  }
  if (fresh && latency != null) {
    return 0;
  }
  if (latency != null) {
    return 2;
  }
  return 3;
}
