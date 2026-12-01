import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:math';
import 'dart:ui';

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:meow_client/core/formatting.dart';
import 'package:meow_client/core/lowest_proxy_groups.dart';
import 'package:meow_client/core/widgets/app_notice.dart';
import 'package:meow_client/data/subscription/subscription_store.dart';
import 'package:meow_client/l10n/generated/app_localizations.dart';
import 'package:meow_client/logging/app_log_store.dart';
import 'package:meow_client/models/app_view_models.dart';
import 'package:meow_client/models/proxy_runtime_visual_state.dart';
import 'package:meow_client/models/subscription.dart';
import 'package:meow_client/models/url_test_progress.dart';
import 'package:meow_client/widgets/app_bottom_sheet_surface.dart';
import 'package:meow_client/widgets/app_loading_indicator.dart';
import 'package:meow_client/widgets/country_flag_badge.dart';
import 'package:meow_client/widgets/floating_navigation_insets.dart';
import 'package:meow_client/widgets/ip_refresh_dots.dart';
import 'package:meow_client/widgets/progressive_blur_scaffold.dart';

import 'package:meow_client/features/proxies/proxy_latency_button.dart';
import 'package:meow_client/features/proxies/proxy_list_ordering.dart';
import 'package:meow_client/features/proxies/proxy_panel_shell.dart';

part 'proxies_page_chains.dart';
part 'proxies_page_browser.dart';
part 'proxies_page_group_sheet.dart';
part 'proxies_page_header.dart';
part 'proxies_page_share.dart';
part 'proxy_tile.dart';

const _kProxySheetHeaderHeight = 116.0;

// The progress column must finish above the backdrop's translucent edge,
// including when the header is collapsed and both status lines are visible.
const _kProxySheetCompactHeaderHeight = 100.0;
const _kProxyToolbarActionWidth = 44.0;
const _kProxyToolbarActionHeight = 48.0;
const _kProxyToolbarTitleStart = 64.0;
const _kProxyToolbarActionsInset = 12.0;
const _kProxyToolbarTitleGap = 8.0;
const _kProxyGroupSheetListTopReserve = 144.0;
const _kProxySheetRowExtent = proxyPanelRowExtent;
// Prepare upcoming rows before a fast swipe reaches them. The buffer scales
// with the viewport rather than the subscription size, keeping long lists lazy.
const _kProxyListScrollCacheExtent = ScrollCacheExtent.viewport(0.5);
const _kProxySheetHeaderCollapseDistance = 48.0;
const _kProxySheetHeaderBlurStart = 0.0;

Duration _runtimeResortInterval(int proxyCount) {
  if (proxyCount >= 2000) {
    return const Duration(milliseconds: 900);
  }
  if (proxyCount >= 500) {
    return const Duration(milliseconds: 600);
  }
  return const Duration(milliseconds: 80);
}

enum _ProxyChainAction { edit, rename, remove }

enum _ProxyGroupAction { members, latency, share, pin }

String _proxySortLabel(AppLocalizations l10n, ProxySort sort) => switch (sort) {
  ProxySort.source => l10n.sortByDefault,
  ProxySort.latency => l10n.sortByLatency,
  ProxySort.working => l10n.sortByWorking,
  ProxySort.name => l10n.sortByName,
  ProxySort.country => l10n.sortByCountry,
};

String _localizedLowestBaseLabel(AppLocalizations l10n, String tag) =>
    l10n.proxyLowestName;

String? _lowestSelectedDisplayName(AppProxySummary proxy) {
  final selected = proxy.selectedChildName?.trim() ?? '';
  if (selected.isNotEmpty) {
    return selected;
  }
  final technicalBase = lowestProxyBaseLabel(proxy.tag);
  final prefix = '$technicalBase · ';
  return proxy.displayName.startsWith(prefix)
      ? proxy.displayName.substring(prefix.length).trim()
      : null;
}

String _localizedProxyTitle(AppLocalizations l10n, AppProxySummary proxy) {
  if (!isLowestProxyTag(proxy.tag)) {
    // A group's current member belongs in its detail panel, not in the root
    // list title. Runtime snapshots also select members of inactive groups.
    return proxy.displayName;
  }
  final base = _localizedLowestBaseLabel(l10n, proxy.tag);
  final selected = _lowestSelectedDisplayName(proxy);
  return selected == null || selected.isEmpty ? base : '$base · $selected';
}

String _localizedProxySubtitle(AppLocalizations l10n, AppProxySummary proxy) {
  return _localizedProxyTechnicalText(l10n, proxy, proxy.protocolLabel.trim());
}

String _localizedProxyDetail(AppLocalizations l10n, AppProxySummary proxy) {
  return _localizedProxyTechnicalText(l10n, proxy, proxy.detailText.trim());
}

String _localizedProxyTechnicalText(
  AppLocalizations l10n,
  AppProxySummary proxy,
  String value,
) {
  if (proxy.isGroup && !isLowestProxyTag(proxy.tag) && proxy.childCount > 0) {
    return '${l10n.proxyAutomaticSelectionLabel} · '
        '${l10n.subscriptionServersCount(proxy.childCount)}';
  }
  const urlTestPrefix = 'URLTest · ';
  if (value == 'URLTest' || value == 'URLTest · auto') {
    return l10n.proxyAutomaticSelectionLabel;
  }
  if (value.startsWith(urlTestPrefix)) {
    final detail = value.substring(urlTestPrefix.length).trim();
    return detail.isEmpty
        ? l10n.proxyAutomaticSelectionLabel
        : '${l10n.proxyAutomaticSelectionLabel} · $detail';
  }
  const chainPrefix = 'Chain · ';
  if (value == 'Chain') {
    return l10n.proxyChainLabel;
  }
  if (value.startsWith(chainPrefix)) {
    return '${l10n.proxyChainLabel} · ${value.substring(chainPrefix.length)}';
  }
  if (proxy.isGroup && proxy.childCount > 0 && value.isEmpty) {
    return '${l10n.proxyAutomaticSelectionLabel} · '
        '${l10n.subscriptionServersCount(proxy.childCount)}';
  }
  return value;
}

IconData _proxySortIcon(ProxySort sort) => switch (sort) {
  ProxySort.source => FluentIcons.list_24_regular,
  ProxySort.latency => FluentIcons.timer_24_regular,
  ProxySort.working => FluentIcons.checkmark_circle_24_regular,
  ProxySort.name => FluentIcons.text_sort_ascending_24_regular,
  ProxySort.country => FluentIcons.globe_24_regular,
};

Future<void> _showProxySortPicker(
  BuildContext context, {
  required AppLocalizations l10n,
  required ProxySort current,
  required ValueChanged<ProxySort> onSelected,
  required bool hideUnavailable,
  required ValueChanged<bool> onHideUnavailableChanged,
}) async {
  var pendingSort = current == ProxySort.working ? ProxySort.latency : current;
  var pendingFilter = hideUnavailable || current == ProxySort.working;
  final result =
      await showModalBottomSheet<({ProxySort sort, bool hideUnavailable})>(
        context: context,
        showDragHandle: true,
        isScrollControlled: true,
        builder: (context) {
          final theme = Theme.of(context);
          return SafeArea(
            top: false,
            child: SingleChildScrollView(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                child: StatefulBuilder(
                  builder: (context, update) => Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
                        child: Text(
                          l10n.sort,
                          style: theme.textTheme.titleLarge,
                        ),
                      ),
                      RadioGroup<ProxySort>(
                        groupValue: pendingSort,
                        onChanged: (value) {
                          if (value != null) update(() => pendingSort = value);
                        },
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            for (final sort in ProxySort.values.where(
                              (value) => value != ProxySort.working,
                            ))
                              RadioListTile<ProxySort>(
                                value: sort,
                                secondary: Icon(_proxySortIcon(sort)),
                                title: Text(_proxySortLabel(l10n, sort)),
                                contentPadding: EdgeInsets.zero,
                              ),
                          ],
                        ),
                      ),
                      const Divider(),
                      SwitchListTile(
                        key: const ValueKey('proxy-hide-unavailable'),
                        title: Text(l10n.proxyHideUnavailable),
                        value: pendingFilter,
                        contentPadding: EdgeInsets.zero,
                        onChanged: (value) =>
                            update(() => pendingFilter = value),
                      ),
                      Align(
                        alignment: AlignmentDirectional.centerEnd,
                        child: FilledButton(
                          onPressed: () => Navigator.of(context).pop((
                            sort: pendingSort,
                            hideUnavailable: pendingFilter,
                          )),
                          child: Text(l10n.proxyListApply),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      );
  if (result == null || !context.mounted) return;
  if (result.sort != current) onSelected(result.sort);
  if (result.hideUnavailable != hideUnavailable) {
    onHideUnavailableChanged(result.hideUnavailable);
  }
}

class _ProxyLatencyLabel extends StatelessWidget {
  const _ProxyLatencyLabel({
    required this.text,
    required this.color,
    required this.checking,
    required this.unavailable,
    required this.unavailableLabel,
    required this.emphasized,
    this.animate = true,
    this.tooltip,
  });

  final String text;
  final Color color;
  final bool checking;
  final bool unavailable;
  final String unavailableLabel;
  final bool emphasized;
  final bool animate;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.labelMedium?.copyWith(
      color: color,
      fontWeight: emphasized ? FontWeight.w700 : FontWeight.w600,
    );
    if (checking) {
      return Center(child: ProxyLatencyDots(color: color));
    }
    final content = unavailable
        ? Icon(
            Icons.warning_amber_rounded,
            key: const ValueKey('proxy-latency-unavailable'),
            color: color,
            size: 25,
            semanticLabel: unavailableLabel,
          )
        : Text(
            text,
            key: ValueKey(text),
            textAlign: TextAlign.end,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: style,
          );
    final child = !animate
        ? content
        : AnimatedSwitcher(
            duration: const Duration(milliseconds: 160),
            switchInCurve: Curves.easeOutCubic,
            switchOutCurve: Curves.easeOutCubic,
            transitionBuilder: (child, animation) {
              return FadeTransition(opacity: animation, child: child);
            },
            child: content,
          );
    final message = tooltip?.trim();
    if (message == null || message.isEmpty) {
      return child;
    }
    return Tooltip(message: message, child: child);
  }
}

String? _latencyErrorTooltip(String? error) {
  final text = error?.trim();
  if (text == null || text.isEmpty) {
    return null;
  }
  return text.length <= 180 ? text : '${text.substring(0, 177)}...';
}

class ProxyLatencyDots extends StatefulWidget {
  const ProxyLatencyDots({super.key, required this.color});

  final Color color;

  @override
  State<ProxyLatencyDots> createState() => _ProxyLatencyDotsState();
}

class _ProxyLatencyClock {
  static const _stepDuration = Duration(milliseconds: 300);

  final Set<VoidCallback> _listeners = <VoidCallback>{};
  Timer? _timer;
  int visibleCount = 1;

  void addListener(VoidCallback listener) {
    if (!_listeners.add(listener)) {
      return;
    }
    _timer ??= Timer.periodic(_stepDuration, _advance);
  }

  void removeListener(VoidCallback listener) {
    _listeners.remove(listener);
    if (_listeners.isEmpty) {
      _timer?.cancel();
      _timer = null;
    }
  }

  void _advance(Timer _) {
    visibleCount = visibleCount % 3 + 1;
    for (final listener in List<VoidCallback>.of(_listeners)) {
      listener();
    }
  }
}

final _proxyLatencyClock = _ProxyLatencyClock();

class _ProxyLatencyDotsState extends State<ProxyLatencyDots> {
  late final VoidCallback _clockListener;
  bool _active = false;

  @override
  void initState() {
    super.initState();
    _clockListener = _onClockTick;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _setActive(TickerMode.valuesOf(context).enabled);
  }

  void _setActive(bool active) {
    if (_active == active) {
      return;
    }
    _active = active;
    if (active) {
      _proxyLatencyClock.addListener(_clockListener);
    } else {
      _proxyLatencyClock.removeListener(_clockListener);
    }
  }

  void _onClockTick() {
    if (mounted && _active) {
      setState(() {});
    }
  }

  @override
  void dispose() {
    _proxyLatencyClock.removeListener(_clockListener);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.labelMedium?.copyWith(
      color: widget.color,
      fontWeight: FontWeight.w700,
    );
    return Text(
      '.' * _proxyLatencyClock.visibleCount,
      key: ValueKey(_proxyLatencyClock.visibleCount),
      textAlign: TextAlign.center,
      style: style,
    );
  }
}

class _VisibleProxyLocationLease extends StatefulWidget {
  const _VisibleProxyLocationLease({
    super.key,
    required this.tag,
    required this.onRequest,
    required this.child,
  });

  final String tag;
  final void Function(String tag, ValueGetter<bool> isVisible) onRequest;
  final Widget child;

  @override
  State<_VisibleProxyLocationLease> createState() =>
      _VisibleProxyLocationLeaseState();
}

class _VisibleProxyLocationLeaseState
    extends State<_VisibleProxyLocationLease> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onRequest(widget.tag, () => mounted);
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class ProxiesPage extends StatefulWidget {
  const ProxiesPage({
    super.key,
    this.profileId = '',
    this.pinnedProxyTags = const {},
    required this.proxies,
    required this.selectedTag,
    this.activeProxy,
    this.hideProxyChains = false,
    this.activeProxyHideIp = false,
    required this.connected,
    this.serverCount = 0,
    this.topLevelProxyCount,
    this.urlTestInFlight = false,
    this.urlTestInFlightListenable,
    this.urlTestProgressListenable,
    this.hapticEnabled = true,
    this.speedBytesPerSecond = 0,
    this.trafficBytes = 0,
    this.trafficListenable,
    this.initialSort = ProxySort.source,
    this.onSortChanged,
    this.hideUnavailable = false,
    this.onHideUnavailableChanged,
    required this.progressiveBlurEnabled,
    required this.onSelected,
    required this.onUrlTest,
    this.onProxyUrlTest,
    this.onAddProxy,
    this.onEditExclusions,
    this.hasProxyExclusions = false,
    this.onVisibleProxyNeedsLocation,
    this.outboundForTag,
    this.onLocalListChanged,
    this.onProxyPinChanged,
    this.loadProxyChainTargetSources,
    this.loadProxyChainTargetsForSource,
    this.onAddProxyChain,
    this.onChangeProxyChainDetour,
    this.onRenameProxyChain,
    this.onRemoveProxyChain,
    this.isProxyChainTag,
    this.proxyChainForTag,
    this.onActiveProxyHideIpChanged,
    this.onActiveProxyIpRefresh,
    this.embedded = false,
    this.browserMode = false,
    this.browserActive = true,
    this.catalogReady = true,
    this.browserRequest,
    this.onBackAtRoot,
    this.sheetMetricsListenable,
    this.scrollController,
    this.sheetAtMaxExtent = false,
    this.sheetCanFillScreen = false,
    this.sheetExtent = 0,
    this.collapsedSheetExtent = 0,
    this.expandedHeaderExtent = 1,
    this.sheetCornerRadius = 0,
    this.onHeaderTap,
    this.runtimeStates,
    this.loading = false,
    this.groupChildrenByTag = const <String, List<AppProxySummary>>{},
    this.showGroupMembers = false,
  });

  final VoidCallback? onAddProxy;
  final VoidCallback? onEditExclusions;
  final bool hasProxyExclusions;
  final String profileId;
  final Set<String> pinnedProxyTags;
  final List<AppProxySummary> proxies;
  final String selectedTag;
  final AppProxySummary? activeProxy;
  final bool hideProxyChains;
  final bool activeProxyHideIp;
  final bool connected;
  final int serverCount;
  final int? topLevelProxyCount;
  final bool urlTestInFlight;
  final ValueListenable<bool>? urlTestInFlightListenable;
  final ValueListenable<UrlTestProgressState>? urlTestProgressListenable;
  final bool hapticEnabled;
  final double speedBytesPerSecond;
  final double trafficBytes;
  final ValueListenable<TrafficUiSnapshot>? trafficListenable;
  final ProxySort initialSort;
  final ValueChanged<ProxySort>? onSortChanged;
  final bool hideUnavailable;
  final ValueChanged<bool>? onHideUnavailableChanged;
  final bool progressiveBlurEnabled;
  final ValueChanged<String> onSelected;
  final Future<void> Function() onUrlTest;
  final Future<void> Function(String tag)? onProxyUrlTest;
  final void Function(String tag, ValueGetter<bool> isVisible)?
  onVisibleProxyNeedsLocation;
  final Outbound? Function(String tag)? outboundForTag;
  final ValueChanged<String>? onLocalListChanged;
  final Future<bool> Function(String tag, bool pinned)? onProxyPinChanged;
  final Future<List<AppProfileSummary>> Function()? loadProxyChainTargetSources;
  final Future<List<AppProxySummary>> Function(String subscriptionId)?
  loadProxyChainTargetsForSource;
  final Future<void> Function(String detourTag, String targetTag)?
  onAddProxyChain;
  final Future<void> Function(String chainTag, String detourTag)?
  onChangeProxyChainDetour;
  final Future<void> Function(String chainTag, String name)? onRenameProxyChain;
  final Future<void> Function(String chainTag)? onRemoveProxyChain;
  final bool Function(String tag)? isProxyChainTag;
  final SubscriptionProxyChain? Function(String tag)? proxyChainForTag;
  final ValueChanged<bool>? onActiveProxyHideIpChanged;
  final VoidCallback? onActiveProxyIpRefresh;
  final bool embedded;
  final bool browserMode;
  final bool browserActive;
  final bool catalogReady;
  final ({int serial, String? groupTag})? browserRequest;
  final VoidCallback? onBackAtRoot;
  final ValueListenable<ProxyPanelMetrics>? sheetMetricsListenable;
  final ScrollController? scrollController;
  final bool sheetAtMaxExtent;
  final bool sheetCanFillScreen;
  final double sheetExtent;
  final double collapsedSheetExtent;
  final double expandedHeaderExtent;
  final double sheetCornerRadius;
  final VoidCallback? onHeaderTap;
  final ProxyRuntimeVisualStore? runtimeStates;
  final bool loading;
  final Map<String, List<AppProxySummary>> groupChildrenByTag;
  final bool showGroupMembers;

  @override
  State<ProxiesPage> createState() => _ProxiesPageState();
}

class _GroupPanelSnapshot {
  const _GroupPanelSnapshot({
    required this.proxies,
    required this.childrenByTag,
    required this.selectedTag,
  });

  final List<AppProxySummary> proxies;
  final Map<String, List<AppProxySummary>> childrenByTag;
  final String selectedTag;

  AppProxySummary? groupFor(String tag) {
    for (final proxy in proxies) {
      if (proxy.tag == tag) return proxy;
    }
    return null;
  }
}

class _ProxiesPageState extends State<ProxiesPage> {
  late ProxySort _sort;
  late bool _hideUnavailable;
  List<AppProxySummary> _visibleItems = const [];
  Timer? _runtimeResortTimer;
  bool _listScrollActive = false;
  bool _runtimeResortPending = false;
  bool _proxyDataRefreshPending = false;
  ValueListenable<ProxyPanelMetrics>? _observedSheetMetrics;
  final ValueNotifier<double> _proxySheetHeaderScrollCollapse =
      ValueNotifier<double>(0);
  bool _groupSheetOpen = false;
  final ValueNotifier<_GroupPanelSnapshot?> _groupPanelSnapshot = ValueNotifier(
    null,
  );
  bool _groupPanelRefreshScheduled = false;
  int _groupPanelGeneration = 0;
  List<_ProxyListEntry>? _visibleEntriesCache;
  Map<Key, int> _visibleEntryIndexes = const <Key, int>{};
  bool _embeddedListActivated = false;
  bool? _visibleEntriesCanAddChainCache;
  String? _visibleEntriesSelectedTagCache;
  int _presentationGeneration = 0;
  bool _presentationInFlight = false;
  bool _presentationPending = false;
  bool _presentationLoading = false;
  Object? _presentationProfileId;
  final _browserSearch = TextEditingController();
  var _browserScroll = ScrollController();
  final _browserPath = <String>[];
  final _browserLocations = <String, ({double offset, String query})>{};
  Timer? _browserSearchTimer;
  String _browserQuery = '';
  double? _browserPendingOffset;
  ({int serial, String? groupTag})? _appliedBrowserRequest;
  AppProxySummary? _browserBaseGroup;
  final _browserAncestors = <String, AppProxySummary>{};
  ProxiesPage? _browserBeforePause;
  int? _browserPausedRevision;
  bool _browserPresentationStale = false;
  ProxyRuntimeVisualStore? _runtimeRevisionSource;

  bool get _presentationUsesRuntime =>
      _hideUnavailable ||
      _sort == ProxySort.latency ||
      _sort == ProxySort.working ||
      _sort == ProxySort.country;

  List<AppProxySummary> get _presentationProxies {
    final proxies = widget.browserMode && _browserPath.isNotEmpty
        ? widget.groupChildrenByTag[_browserPath.last] ??
              const <AppProxySummary>[]
        : widget.proxies;
    return widget.hideProxyChains
        ? proxies
              .where((proxy) => !_isProxyChain(proxy))
              .toList(growable: false)
        : proxies;
  }

  String get _presentationSelectedTag =>
      widget.browserMode && _browserPath.isNotEmpty
      ? _browserGroup?.selectedChildTag ?? widget.selectedTag
      : widget.selectedTag;

  AppProxySummary? get _presentationActiveProxy {
    final proxy = widget.activeProxy;
    return widget.hideProxyChains && proxy != null && _isProxyChain(proxy)
        ? null
        : proxy;
  }

  bool get _canAddChain =>
      !widget.hideProxyChains &&
      widget.onAddProxyChain != null &&
      (!widget.browserMode ||
          (_browserPath.isEmpty &&
              _browserQuery.isEmpty &&
              widget.proxies.isNotEmpty));

  bool _isProxyChain(AppProxySummary proxy) =>
      widget.isProxyChainTag?.call(proxy.tag) ?? false;

  void _updateBrowser(VoidCallback update) => setState(update);

  ProxyPanelMetrics? get _sheetMetrics => widget.sheetMetricsListenable?.value;

  bool get _effectiveSheetAtMaxExtent =>
      _sheetMetrics?.atMaxExtent ?? widget.sheetAtMaxExtent;

  @override
  void initState() {
    super.initState();
    _sort = widget.initialSort;
    _hideUnavailable = widget.hideUnavailable || _sort == ProxySort.working;
    _bindRuntimeRevision();
    _bindSheetMetricsListenable(widget.sheetMetricsListenable);
    if (widget.browserMode && widget.browserActive) _applyBrowserRequest();
    _rebuildVisibleItems();
  }

  @override
  void didUpdateWidget(covariant ProxiesPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    _bindRuntimeRevision();
    if (widget.browserMode && !widget.browserActive) {
      if (oldWidget.browserActive) _pauseBrowser(oldWidget);
      return;
    }
    final previous = _browserBeforePause ?? oldWidget;
    final resumed = widget.browserMode && !oldWidget.browserActive;
    final previousBrowserQuery = _browserQuery;
    final pausedRevision = _browserPausedRevision;
    _browserBeforePause = null;
    _browserPausedRevision = null;

    var rebuild = _browserPresentationStale;
    _browserPresentationStale = false;
    if (widget.browserMode) {
      if (previous.catalogReady &&
          !widget.catalogReady &&
          previous.profileId == widget.profileId) {
        if (!resumed) _rememberBrowserLocation();
        _browserPendingOffset =
            _browserLocations[_browserLocation]?.offset ?? 0;
      }
      if (previous.profileId != widget.profileId) {
        _browserPath.clear();
        _browserBaseGroup = null;
        _browserAncestors.clear();
        _browserLocations.clear();
        _appliedBrowserRequest = widget.browserRequest;
        _restoreBrowserLocation();
      } else if (_appliedBrowserRequest != widget.browserRequest) {
        if (!resumed) _rememberBrowserLocation();
        _applyBrowserRequest();
        rebuild = true;
      } else if (resumed) {
        _restoreBrowserLocation();
      }
      final browserDataChanged =
          previous.groupChildrenByTag != widget.groupChildrenByTag ||
          previous.proxies != widget.proxies ||
          previous.showGroupMembers != widget.showGroupMembers ||
          previous.catalogReady != widget.catalogReady ||
          previous.loading != widget.loading;
      if (browserDataChanged && _browserPath.isNotEmpty) {
        rebuild = _validateBrowserPath() || rebuild;
      }
      rebuild =
          rebuild ||
          (browserDataChanged &&
              (previous.catalogReady != widget.catalogReady ||
                  _browserPath.isNotEmpty)) ||
          previousBrowserQuery != _browserQuery ||
          (resumed &&
              pausedRevision != widget.runtimeStates?.revision.value &&
              (_presentationUsesRuntime || _browserPath.isNotEmpty));
    }
    if (_groupSheetOpen &&
        (previous.proxies != widget.proxies ||
            previous.groupChildrenByTag != widget.groupChildrenByTag ||
            !setEquals(previous.pinnedProxyTags, widget.pinnedProxyTags) ||
            previous.selectedTag != widget.selectedTag)) {
      _scheduleGroupPanelRefresh();
    }
    if (oldWidget.sheetMetricsListenable != widget.sheetMetricsListenable) {
      _bindSheetMetricsListenable(widget.sheetMetricsListenable);
    } else if (widget.embedded && !widget.browserMode) {
      _activateEmbeddedListIfNeeded();
    }
    final chainVisibilityChanged =
        previous.hideProxyChains != widget.hideProxyChains;
    if (chainVisibilityChanged) {
      _visibleItems = const [];
      _invalidateVisibleEntries();
    }
    if (chainVisibilityChanged ||
        previous.profileId != widget.profileId ||
        !setEquals(previous.pinnedProxyTags, widget.pinnedProxyTags) ||
        previous.selectedTag != widget.selectedTag ||
        previous.activeProxy?.tag != widget.activeProxy?.tag ||
        previous.isProxyChainTag != widget.isProxyChainTag ||
        previous.runtimeStates != widget.runtimeStates) {
      _proxyDataRefreshPending = false;
      _runtimeResortPending = false;
      rebuild = true;
    } else if (previous.proxies != widget.proxies) {
      // Runtime labels update through per-tag listenables. Keep the collection
      // stable through both drag and ballistic scrolling, including parent
      // refreshes (for example, newly resolved flags).
      if (_listScrollActive) {
        _proxyDataRefreshPending = true;
        _runtimeResortPending = true;
      } else {
        _proxyDataRefreshPending = false;
        rebuild = true;
      }
    }
    if (previous.initialSort != widget.initialSort &&
        widget.initialSort != _sort) {
      _sort = widget.initialSort;
      _runtimeResortPending = false;
      _proxyDataRefreshPending = false;
      rebuild = true;
    }
    if (previous.hideUnavailable != widget.hideUnavailable) {
      _hideUnavailable = widget.hideUnavailable;
      rebuild = true;
    }
    if (rebuild) _rebuildVisibleItems();
    if (resumed) {
      // The scrollable was detached while hidden. Give its first layout the
      // saved offset so reopening does not visibly paint the top of the list.
      final offset = _browserPendingOffset;
      if (!_browserScroll.hasClients && offset != null) {
        _browserScroll.dispose();
        _browserScroll = ScrollController(initialScrollOffset: offset);
      }
      _restoreBrowserScrollAfterLayout();
    }
    if (!_effectiveSheetAtMaxExtent &&
        _proxySheetHeaderScrollCollapse.value != 0) {
      _proxySheetHeaderScrollCollapse.value = 0;
    }
  }

  void _bindRuntimeRevision() {
    final source = !widget.browserMode || widget.browserActive
        ? widget.runtimeStates
        : null;
    if (identical(_runtimeRevisionSource, source)) return;
    _runtimeRevisionSource?.revision.removeListener(_onRuntimeStatesChanged);
    _runtimeRevisionSource = source;
    source?.revision.addListener(_onRuntimeStatesChanged);
  }

  void _pauseBrowser(ProxiesPage previous) {
    _rememberBrowserLocation();
    _browserBeforePause = previous;
    _browserPausedRevision = previous.runtimeStates?.revision.value;
    _browserPresentationStale =
        _presentationInFlight ||
        _presentationLoading ||
        _runtimeResortPending ||
        _proxyDataRefreshPending ||
        (_runtimeResortTimer?.isActive ?? false);
    ++_presentationGeneration;
    _presentationPending = false;
    _presentationLoading = false;
    _listScrollActive = false;
    _runtimeResortTimer?.cancel();
    _runtimeResortTimer = null;
    _browserSearchTimer?.cancel();
  }

  @override
  void dispose() {
    ++_presentationGeneration;
    _runtimeResortTimer?.cancel();
    _runtimeRevisionSource?.revision.removeListener(_onRuntimeStatesChanged);
    _observedSheetMetrics?.removeListener(_onSheetMetricsChanged);
    _proxySheetHeaderScrollCollapse.dispose();
    _groupPanelSnapshot.dispose();
    _browserSearchTimer?.cancel();
    _browserSearch.dispose();
    _browserScroll.dispose();
    super.dispose();
  }

  void _publishGroupPanelSnapshot() {
    _groupPanelSnapshot.value = _GroupPanelSnapshot(
      proxies: widget.proxies,
      childrenByTag: widget.groupChildrenByTag,
      selectedTag: widget.selectedTag,
    );
  }

  void _scheduleGroupPanelRefresh() {
    if (_groupPanelRefreshScheduled) return;
    _groupPanelRefreshScheduled = true;
    // The modal is a sibling route, so it cannot be marked dirty while this
    // page's didUpdateWidget is running. Coalesce metadata refreshes per frame.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _groupPanelRefreshScheduled = false;
      if (mounted && _groupSheetOpen) _publishGroupPanelSnapshot();
    });
  }

  void _bindSheetMetricsListenable(
    ValueListenable<ProxyPanelMetrics>? listenable,
  ) {
    _observedSheetMetrics?.removeListener(_onSheetMetricsChanged);
    _observedSheetMetrics = listenable;
    listenable?.addListener(_onSheetMetricsChanged);
    _activateEmbeddedListIfNeeded();
  }

  void _onSheetMetricsChanged() {
    final metrics = _sheetMetrics;
    final atMaxExtent = metrics?.atMaxExtent ?? widget.sheetAtMaxExtent;
    final activateList = !_embeddedListActivated && atMaxExtent;
    final deactivateList =
        _embeddedListActivated &&
        metrics != null &&
        !metrics.dragging &&
        !metrics.animating &&
        metrics.progress <= 0.001;
    final resetHeaderCollapse =
        !atMaxExtent && _proxySheetHeaderScrollCollapse.value != 0;
    if (!activateList && !deactivateList && !resetHeaderCollapse) {
      return;
    }
    if (!mounted) {
      if (activateList) {
        _embeddedListActivated = true;
        _rebuildVisibleItems();
      } else if (deactivateList) {
        _releaseEmbeddedListPresentation();
      }
      if (resetHeaderCollapse) {
        _proxySheetHeaderScrollCollapse.value = 0;
      }
      return;
    }
    if (resetHeaderCollapse) {
      _proxySheetHeaderScrollCollapse.value = 0;
    }
    if (activateList || deactivateList) {
      setState(() {
        if (activateList) {
          _embeddedListActivated = true;
          _rebuildVisibleItems();
        } else if (deactivateList) {
          _releaseEmbeddedListPresentation();
        }
      });
    }
  }

  void _activateEmbeddedListIfNeeded({bool notify = false}) {
    if (_embeddedListActivated || !_effectiveSheetAtMaxExtent) {
      return;
    }
    if (!notify || !mounted) {
      _embeddedListActivated = true;
      _rebuildVisibleItems();
      return;
    }
    setState(() {
      _embeddedListActivated = true;
      _rebuildVisibleItems();
    });
  }

  void _releaseEmbeddedListPresentation() {
    ++_presentationGeneration;
    _presentationPending = false;
    _presentationLoading = false;
    _runtimeResortTimer?.cancel();
    _runtimeResortTimer = null;
    _listScrollActive = false;
    _runtimeResortPending = false;
    _proxyDataRefreshPending = false;
    _proxySheetHeaderScrollCollapse.value = 0;
    _embeddedListActivated = false;
    _visibleItems = const <AppProxySummary>[];
    _invalidateVisibleEntries();
  }

  void _onRuntimeStatesChanged() {
    if (widget.browserMode && !widget.browserActive) return;
    if (widget.browserMode &&
        _browserPath.isNotEmpty &&
        _visibleEntriesSelectedTagCache != _presentationSelectedTag) {
      _proxyDataRefreshPending = true;
    }
    if (!mounted ||
        (widget.embedded && !_embeddedListActivated) ||
        (!_proxyDataRefreshPending && !_presentationUsesRuntime)) {
      return;
    }
    if (_listScrollActive) {
      _runtimeResortPending = true;
      _runtimeResortTimer?.cancel();
      _runtimeResortTimer = null;
      return;
    }
    if (_runtimeResortTimer?.isActive ?? false) {
      return;
    }
    final interval = _runtimeResortInterval(widget.proxies.length);
    _runtimeResortTimer = Timer(interval, () {
      _runtimeResortTimer = null;
      if (!mounted ||
          (widget.embedded && !_embeddedListActivated) ||
          (!_proxyDataRefreshPending && !_presentationUsesRuntime)) {
        return;
      }
      if (_listScrollActive) {
        _runtimeResortPending = true;
        return;
      }
      _runtimeResortPending = false;
      _proxyDataRefreshPending = false;
      if (_rebuildVisibleItems()) {
        setState(() {});
      }
    });
  }

  void _setSort(ProxySort value) {
    if (_sort == value) {
      return;
    }
    setState(() {
      _sort = value;
      _runtimeResortPending = false;
      _proxyDataRefreshPending = false;
      _rebuildVisibleItems();
    });
    widget.onSortChanged?.call(value);
  }

  void _setHideUnavailable(bool value) {
    if (!mounted || _hideUnavailable == value) return;
    setState(() {
      _hideUnavailable = value;
      _rebuildVisibleItems();
    });
    widget.onHideUnavailableChanged?.call(value);
  }

  bool _rebuildVisibleItems() {
    if (widget.browserMode && !widget.browserActive) {
      _browserPresentationStale = true;
      return false;
    }
    if (widget.browserMode && !widget.catalogReady) {
      ++_presentationGeneration;
      _presentationPending = false;
      _presentationLoading = true;
      _visibleItems = const [];
      _invalidateVisibleEntries();
      return false;
    }
    if (widget.embedded && !_embeddedListActivated) {
      _visibleItems = const <AppProxySummary>[];
      _invalidateVisibleEntries();
      return false;
    }
    ++_presentationGeneration;
    final scope = (
      widget.profileId,
      widget.browserMode ? _browserPath.lastOrNull : null,
    );
    if (_presentationProfileId != scope) {
      _visibleItems = const [];
      _invalidateVisibleEntries();
    }
    _presentationProfileId = scope;
    final proxies = _presentationProxies;
    if (proxies.length >= 500 ||
        (proxies.length >= 256 &&
            (_presentationUsesRuntime || _browserQuery.isNotEmpty))) {
      _presentationLoading = _visibleItems.isEmpty;
      _presentationPending = true;
      unawaited(_prepareLargePresentation());
      return false;
    }
    _presentationPending = false;
    _presentationLoading = false;
    return _applyPresentation(
      buildProxyListPresentation(
        ProxyListPresentationInput(
          proxies: proxies,
          sort: _sort,
          hideUnavailable: _hideUnavailable,
          selectedTag: _presentationSelectedTag,
          activeProxy: _presentationActiveProxy,
          canAddChain: _canAddChain,
          searchQuery: widget.browserMode ? _browserQuery : '',
          groupMembers: widget.browserMode && _browserPath.isNotEmpty,
          userPinnedTags: widget.pinnedProxyTags,
          chainTags: {
            if (!widget.hideProxyChains)
              for (final proxy in proxies)
                if (_isProxyChain(proxy)) proxy.tag,
          },
          runtimeStates: {
            if (_presentationUsesRuntime)
              for (final proxy in proxies)
                proxy.tag: ?widget.runtimeStates?.valueFor(proxy.tag),
          },
        ),
      ),
    );
  }

  Future<void> _prepareLargePresentation() async {
    if (_presentationInFlight) return;
    _presentationInFlight = true;
    try {
      while (_presentationPending && mounted) {
        _presentationPending = false;
        final generation = _presentationGeneration;
        final preparationTimer = Stopwatch()..start();
        final proxies = _presentationProxies;
        final sort = _sort;
        final hideUnavailable = _hideUnavailable;
        final selectedTag = _presentationSelectedTag;
        final activeProxy = _presentationActiveProxy;
        final canAddChain = _canAddChain;
        final query = widget.browserMode ? _browserQuery : '';
        final groupMembers = widget.browserMode && _browserPath.isNotEmpty;
        final chainPredicate = widget.hideProxyChains
            ? null
            : widget.isProxyChainTag;
        final runtimeStates = widget.runtimeStates;
        final usesRuntime = _presentationUsesRuntime;
        final states = <String, ProxyRuntimeVisualState>{};
        final chains = <String>{};
        // Resolver callbacks belong to the UI isolate. Snapshot them in small
        // batches, yielding between batches, then send only values to compute.
        for (var start = 0; start < proxies.length; start += 128) {
          await Future<void>.delayed(Duration.zero);
          if (!mounted || generation != _presentationGeneration) break;
          for (var i = start; i < min(start + 128, proxies.length); i++) {
            final proxy = proxies[i];
            if (chainPredicate?.call(proxy.tag) ?? false) chains.add(proxy.tag);
            if (usesRuntime) {
              final state = runtimeStates?.valueFor(proxy.tag);
              if (state != null) states[proxy.tag] = state;
            }
          }
        }
        if (!mounted || generation != _presentationGeneration) continue;
        final result = await buildProxyListPresentationInBackground(
          ProxyListPresentationInput(
            proxies: proxies,
            sort: sort,
            hideUnavailable: hideUnavailable,
            selectedTag: selectedTag,
            activeProxy: activeProxy,
            canAddChain: canAddChain,
            searchQuery: query,
            groupMembers: groupMembers,
            userPinnedTags: widget.pinnedProxyTags,
            chainTags: chains,
            runtimeStates: states,
          ),
        );
        if (!mounted || generation != _presentationGeneration) continue;
        if (_listScrollActive) {
          _runtimeResortPending = true;
          _proxyDataRefreshPending = true;
          continue;
        }
        final applyTimer = Stopwatch()..start();
        final wasLoading = _presentationLoading;
        _presentationLoading = false;
        final changed = _applyPresentation(result);
        if (changed || wasLoading) setState(() {});
        AppLogStore.debug(
          'proxy presentation',
          'rows=${proxies.length} sort=${sort.name} '
              'prepareElapsedMs=${preparationTimer.elapsedMilliseconds} '
              'workerMs=${result.workerElapsed.inMilliseconds} '
              'applyUiUs=${applyTimer.elapsedMicroseconds}',
        );
      }
    } catch (error, stack) {
      if (mounted && !_presentationPending) {
        setState(() => _presentationLoading = false);
      }
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stack,
          library: 'proxy list preparation',
        ),
      );
    } finally {
      _presentationInFlight = false;
      if (mounted && _presentationPending) {
        unawaited(_prepareLargePresentation());
      }
    }
  }

  bool _applyPresentation(ProxyListPresentation result) {
    final changed =
        !listEquals(_visibleItems, result.items) ||
        !mapEquals(_visibleEntryIndexes, result.indexes) ||
        _visibleEntriesCache?.firstOrNull?.proxy !=
            result.entries.firstOrNull?.proxy ||
        _visibleEntriesSelectedTagCache != _presentationSelectedTag ||
        _visibleEntriesCanAddChainCache != _canAddChain;
    _visibleItems = result.items;
    _visibleEntriesCache = result.entries;
    _visibleEntryIndexes = result.indexes;
    _visibleEntriesSelectedTagCache = _presentationSelectedTag;
    _visibleEntriesCanAddChainCache = _canAddChain;
    if (widget.browserMode) _restoreBrowserScrollAfterLayout();
    return changed;
  }

  List<_ProxyListEntry> _visibleEntries() {
    if (kDebugMode) {
      return developer.Timeline.timeSync(
        'ProxiesPage._visibleEntries',
        _visibleEntriesImpl,
        arguments: <String, Object?>{
          'visibleItems': _visibleItems.length,
          'embedded': widget.embedded,
        },
      );
    }
    return _visibleEntriesImpl();
  }

  List<_ProxyListEntry> _visibleEntriesImpl() {
    // Keep the previous complete presentation interactive while its replacement
    // is prepared. Never reconstruct thousands of entries during build().
    return _visibleEntriesCache ?? const [];
  }

  void _invalidateVisibleEntries() {
    _visibleEntriesCache = null;
    _visibleEntryIndexes = const <Key, int>{};
    _visibleEntriesSelectedTagCache = null;
    _visibleEntriesCanAddChainCache = null;
  }

  List<AppProxySummary> _groupChildren(AppProxySummary group) {
    if (group.childTags.isEmpty) {
      return const [];
    }
    final cachedChildren = widget.groupChildrenByTag[group.tag];
    if (cachedChildren != null) {
      final children = cachedChildren.toList(growable: false);
      _sortItems(children, keepLowestFirst: false);
      return children;
    }
    final childByTag = <String, AppProxySummary>{
      for (final proxy in widget.proxies)
        if (proxy.parentGroupTag == group.tag) proxy.tag: proxy,
    };
    final children = group.childTags
        .map((tag) => childByTag[tag])
        .whereType<AppProxySummary>()
        .toList(growable: false);
    _sortItems(children, keepLowestFirst: false);
    return children;
  }

  Future<void> _openGroupOutbounds(AppProxySummary group, Rect _) async {
    if (!widget.showGroupMembers) return;
    if (widget.browserMode) {
      _openBrowserGroup(group);
      return;
    }
    final children = _groupChildren(group);
    if (children.isEmpty) {
      return;
    }
    if (widget.hapticEnabled) {
      unawaited(HapticFeedback.selectionClick());
    }
    final generation = ++_groupPanelGeneration;
    final profileId = widget.profileId;
    _publishGroupPanelSnapshot();
    setState(() {
      _groupSheetOpen = true;
    });
    try {
      final route = PageRouteBuilder<void>(
        opaque: false,
        barrierDismissible: true,
        barrierColor: Colors.transparent,
        barrierLabel: MaterialLocalizations.of(
          context,
        ).modalBarrierDismissLabel,
        transitionDuration: const Duration(milliseconds: 440),
        reverseTransitionDuration: const Duration(milliseconds: 500),
        pageBuilder: (context, animation, secondaryAnimation) =>
            ValueListenableBuilder<_GroupPanelSnapshot?>(
              valueListenable: _groupPanelSnapshot,
              builder: (context, snapshot, _) {
                if (snapshot == null || profileId != widget.profileId) {
                  return const SizedBox.shrink();
                }
                return _GroupOutboundsSheet(
                  group: snapshot.groupFor(group.tag) ?? group,
                  children: snapshot.childrenByTag[group.tag] ?? children,
                  groupChildrenByTag: snapshot.childrenByTag,
                  selectedTag: snapshot.selectedTag,
                  pinButton: _groupPinButton(
                    group,
                    AppLocalizations.of(context),
                  ),
                  progressiveBlurEnabled: widget.progressiveBlurEnabled,
                  runtimeStates: widget.runtimeStates,
                  routeAnimation: animation,
                  onSelected: widget.onSelected,
                  onProxyUrlTest: widget.onProxyUrlTest,
                  onVisibleProxyNeedsLocation: widget.connected
                      ? widget.onVisibleProxyNeedsLocation
                      : null,
                  pinnedTags: widget.pinnedProxyTags,
                  onOpenProxyActions: (proxy, openMembers) async {
                    if (profileId != widget.profileId) return;
                    await _openProxyActions(
                      proxy,
                      allowNestedPin: true,
                      openMembers: openMembers,
                    );
                  },
                  initialSort: _sort,
                  hideUnavailable: _hideUnavailable,
                  onHideUnavailableChanged: _setHideUnavailable,
                  onSortChanged: (value) {
                    if (_sort != value && mounted) {
                      setState(() {
                        _sort = value;
                        _rebuildVisibleItems();
                      });
                    }
                    widget.onSortChanged?.call(value);
                  },
                );
              },
            ),
        transitionsBuilder: (context, animation, secondaryAnimation, child) {
          return child;
        },
      );
      unawaited(
        route.completed.then((_) {
          if (mounted && generation == _groupPanelGeneration) {
            _groupPanelSnapshot.value = null;
          }
        }),
      );
      await Navigator.of(context).push<void>(route);
    } finally {
      if (mounted) {
        setState(() {
          _groupSheetOpen = false;
        });
      }
    }
  }

  Future<void> _openProxyShareSheet(
    AppProxySummary proxy, {
    required Outbound? outbound,
    Future<bool> Function()? onTogglePin,
  }) async {
    if (outbound == null) {
      return;
    }
    if (widget.hapticEnabled) {
      unawaited(HapticFeedback.selectionClick());
    }
    await showProxyShareSheet(
      context,
      proxy: proxy,
      outbound: outbound,
      sourceProfileId: widget.profileId,
      onLocalListChanged: widget.onLocalListChanged,
      pinned: widget.pinnedProxyTags.contains(proxy.tag),
      onTogglePin: onTogglePin,
    );
  }

  Future<bool> Function()? _pinAction(
    AppProxySummary proxy, {
    bool allowNestedPin = false,
  }) {
    final change = widget.onProxyPinChanged;
    final visibleInGroup =
        allowNestedPin || (widget.browserMode && _browserPath.isNotEmpty);
    if (change == null ||
        isReservedProxyTag(proxy.tag) ||
        (!visibleInGroup &&
            !widget.proxies.any(
              (row) => row.tag == proxy.tag && !row.isGroupChild,
            ))) {
      return null;
    }
    final pinned = widget.pinnedProxyTags.contains(proxy.tag);
    final profileId = widget.profileId;
    return () async {
      if (!mounted || profileId != widget.profileId) return false;
      return change(proxy.tag, !pinned);
    };
  }

  Widget? _groupPinButton(AppProxySummary group, AppLocalizations l10n) {
    final togglePin = _pinAction(group);
    if (togglePin == null) return null;
    final pinned = widget.pinnedProxyTags.contains(group.tag);
    return IconButton(
      tooltip: pinned ? l10n.proxyUnpin : l10n.proxyPin,
      icon: Icon(pinned ? Icons.push_pin_rounded : Icons.push_pin_outlined),
      onPressed: () async {
        await togglePin();
      },
    );
  }

  Future<void> _openProxyActions(
    AppProxySummary proxy, {
    bool allowNestedPin = false,
    VoidCallback? openMembers,
  }) async {
    if (_isProxyChain(proxy)) {
      await _openProxyChainActionSheet(proxy);
      return;
    }
    if (!proxy.isGroup) {
      final togglePin = _pinAction(proxy, allowNestedPin: allowNestedPin);
      final outbound = widget.outboundForTag?.call(proxy.tag);
      if (outbound != null) {
        await _openProxyShareSheet(
          proxy,
          outbound: outbound,
          onTogglePin: togglePin,
        );
        return;
      }
      if (togglePin == null) return;
      final profileId = widget.profileId;
      final pinned = widget.pinnedProxyTags.contains(proxy.tag);
      final confirmed = await showModalBottomSheet<bool>(
        context: context,
        showDragHandle: true,
        builder: (context) {
          final l10n = AppLocalizations.of(context);
          return SafeArea(
            child: ListTile(
              leading: Icon(
                pinned ? Icons.push_pin_rounded : Icons.push_pin_outlined,
              ),
              title: Text(pinned ? l10n.proxyUnpin : l10n.proxyPin),
              subtitle: Text(_localizedProxyTitle(l10n, proxy)),
              onTap: () => Navigator.pop(context, true),
            ),
          );
        },
      );
      if (confirmed == true && mounted && profileId == widget.profileId) {
        await togglePin();
      }
      return;
    }
    final profileId = widget.profileId;
    final checkLatency = widget.onProxyUrlTest;
    final togglePin = _pinAction(proxy, allowNestedPin: allowNestedPin);
    final pinned = widget.pinnedProxyTags.contains(proxy.tag);
    final effective =
        widget.runtimeStates?.valueFor(proxy.tag)?.presentation ?? proxy;
    final members = _groupChildren(proxy);
    final selected = members
        .where((member) => member.tag == effective.selectedChildTag)
        .firstOrNull;
    final selectedOutbound = selected == null || selected.isGroup
        ? null
        : widget.outboundForTag?.call(selected.tag);
    final canOpenMembers =
        widget.showGroupMembers &&
        proxy.membersSelectable &&
        members.isNotEmpty &&
        (!allowNestedPin || openMembers != null);
    if (!canOpenMembers &&
        checkLatency == null &&
        selectedOutbound == null &&
        togglePin == null) {
      return;
    }
    if (widget.hapticEnabled) {
      unawaited(HapticFeedback.selectionClick());
    }
    final action = await showModalBottomSheet<_ProxyGroupAction>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheetContext) {
        final l10n = AppLocalizations.of(sheetContext);
        Widget option(_ProxyGroupAction action, IconData icon, String label) =>
            ListTile(
              leading: Icon(icon),
              title: Text(label),
              onTap: () => Navigator.of(sheetContext).pop(action),
            );
        return SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _ProxyShareSummary(proxy: effective),
                if (canOpenMembers)
                  option(
                    _ProxyGroupAction.members,
                    Icons.list_rounded,
                    l10n.proxyGroupOpenMembers,
                  ),
                if (checkLatency != null)
                  option(
                    _ProxyGroupAction.latency,
                    Icons.bolt_rounded,
                    l10n.refreshLatency,
                  ),
                if (selectedOutbound != null)
                  option(
                    _ProxyGroupAction.share,
                    Icons.share_outlined,
                    l10n.shareProxyTitle,
                  ),
                if (togglePin != null)
                  option(
                    _ProxyGroupAction.pin,
                    pinned ? Icons.push_pin_rounded : Icons.push_pin_outlined,
                    pinned ? l10n.proxyUnpin : l10n.proxyPin,
                  ),
              ],
            ),
          ),
        );
      },
    );
    if (!mounted || profileId != widget.profileId) return;
    switch (action) {
      case _ProxyGroupAction.members:
        if (openMembers != null) {
          openMembers();
        } else {
          await _openGroupOutbounds(proxy, Rect.zero);
        }
      case _ProxyGroupAction.latency:
        await checkLatency!(proxy.tag);
      case _ProxyGroupAction.share:
        await _openProxyShareSheet(selected!, outbound: selectedOutbound);
      case _ProxyGroupAction.pin:
        await togglePin!();
      case null:
        break;
    }
  }

  void _sortItems(List<AppProxySummary> items, {bool keepLowestFirst = true}) {
    sortProxySummaries(
      items,
      _sort,
      keepPinnedFirst: keepLowestFirst,
      runtimeStateFor: widget.runtimeStates?.valueFor,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.browserMode && !widget.browserActive) {
      return const SizedBox.expand();
    }
    final l10n = AppLocalizations.of(context);

    final theme = Theme.of(context);
    if (widget.browserMode) return _buildBrowser(context, l10n);
    if (widget.embedded) {
      return LayoutBuilder(
        builder: (context, constraints) {
          final actionsWidth =
              _kProxyToolbarActionWidth *
              (1 +
                  (widget.onAddProxy == null ? 0 : 1) +
                  (widget.onEditExclusions == null ? 0 : 1) +
                  (widget.serverCount > 0 ? 1 : 0));
          final titleWidth = MediaQuery.textScalerOf(context).scale(90);
          final inlineActionsWidth =
              constraints.maxWidth >=
                  _kProxyToolbarTitleStart +
                      _kProxyToolbarTitleGap +
                      _kProxyToolbarActionsInset +
                      titleWidth +
                      actionsWidth
              ? actionsWidth
              : null;
          final list = _buildEmbeddedProxyList(
            context: context,
            l10n: l10n,
            stackedActions: inlineActionsWidth == null,
          );
          final metrics = widget.sheetMetricsListenable;
          if (metrics == null) {
            return _buildEmbeddedSheet(
              context: context,
              l10n: l10n,
              theme: theme,
              list: list,
              inlineActionsWidth: inlineActionsWidth,
            );
          }
          return ValueListenableBuilder<ProxyPanelMetrics>(
            valueListenable: metrics,
            child: list,
            builder: (context, metrics, list) => _buildEmbeddedSheet(
              context: context,
              l10n: l10n,
              theme: theme,
              list: list!,
              inlineActionsWidth: inlineActionsWidth,
              sheetAtMaxExtent: metrics.atMaxExtent,
              sheetCanFillScreen: metrics.canFillScreen,
              sheetExtent: metrics.progress,
              progressiveBlurEnabled:
                  widget.progressiveBlurEnabled && !metrics.dragging,
            ),
          );
        },
      );
    }

    final topPadding = appSystemStatusBarInset(context);
    final headerHeight = topPadding + kToolbarHeight;
    final footerHeight = appBottomNavigationTotalHeight(context);
    final listTopPadding = widget.progressiveBlurEnabled
        ? headerHeight + 8
        : 6.0;
    final listBottomPadding = footerHeight + 24;
    final headerBlurHeight = appHeaderBlurTotalHeight(context);

    return Scaffold(
      extendBodyBehindAppBar: widget.progressiveBlurEnabled,
      appBar: AppBar(
        title: Text(l10n.proxiesTitle),
        backgroundColor: widget.progressiveBlurEnabled
            ? Colors.transparent
            : theme.scaffoldBackgroundColor,
        surfaceTintColor: Colors.transparent,
        shadowColor: Colors.transparent,
        actions: [
          if (widget.onEditExclusions != null)
            _ProxyExclusionsButton(
              hasExclusions: widget.hasProxyExclusions,
              onPressed: widget.onEditExclusions!,
            ),
          if (widget.onAddProxy != null)
            IconButton(
              key: const ValueKey('proxy-add-source'),
              tooltip: l10n.add,
              onPressed: widget.onAddProxy,
              icon: const Icon(Icons.add_rounded),
            ),
          IconButton(
            tooltip: l10n.sort,
            onPressed: () => _showProxySortPicker(
              context,
              l10n: l10n,
              current: _sort,
              onSelected: _setSort,
              hideUnavailable: _hideUnavailable,
              onHideUnavailableChanged: _setHideUnavailable,
            ),
            icon: const Icon(FluentIcons.arrow_sort_24_regular),
          ),
        ],
      ),
      body: ColoredBox(
        color: theme.scaffoldBackgroundColor,
        child: Stack(
          children: [
            AppProgressiveEdgeBlur(
              enabled: widget.progressiveBlurEnabled,
              headerHeight: headerBlurHeight,
              footerHeight: 0,
              sigma: 16,
              tintColor: theme.scaffoldBackgroundColor.withValues(
                alpha: theme.brightness == Brightness.dark ? .08 : .06,
              ),
              child: NotificationListener<ScrollNotification>(
                onNotification: _handleProxyListScrollNotification,
                child: _buildProxyList(
                  context: context,
                  l10n: l10n,
                  listTopPadding: listTopPadding,
                  listBottomPadding: listBottomPadding,
                ),
              ),
            ),
            Positioned(
              right: 24,
              bottom: footerHeight + 24,
              child: widget.urlTestInFlightListenable != null
                  ? ValueListenableBuilder<bool>(
                      valueListenable: widget.urlTestInFlightListenable!,
                      builder: (context, inFlight, _) =>
                          _buildUrlTestFab(l10n, inFlight),
                    )
                  : _buildUrlTestFab(l10n, widget.urlTestInFlight),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildUrlTestFab(AppLocalizations l10n, bool inFlight) {
    return FloatingActionButton.small(
      onPressed: () => widget.onUrlTest(),
      tooltip: inFlight ? l10n.cancel : l10n.urlTestTitle,
      child: Icon(
        inFlight ? FluentIcons.dismiss_24_filled : FluentIcons.flash_24_filled,
      ),
    );
  }

  Widget _buildEmbeddedSheet({
    required BuildContext context,
    required AppLocalizations l10n,
    required ThemeData theme,
    required Widget list,
    required double? inlineActionsWidth,
    bool? sheetAtMaxExtent,
    bool? sheetCanFillScreen,
    double? sheetExtent,
    bool? progressiveBlurEnabled,
  }) {
    final effectiveSheetAtMaxExtent =
        sheetAtMaxExtent ?? widget.sheetAtMaxExtent;
    final effectiveSheetCanFillScreen =
        sheetCanFillScreen ?? widget.sheetCanFillScreen;
    final effectiveSheetExtent = sheetExtent ?? widget.sheetExtent;
    final effectiveProgressiveBlurEnabled =
        progressiveBlurEnabled ?? widget.progressiveBlurEnabled;
    final progressRange =
        widget.expandedHeaderExtent - widget.collapsedSheetExtent;
    final headerProgress = progressRange <= 0
        ? 1.0
        : ((effectiveSheetExtent - widget.collapsedSheetExtent) / progressRange)
              .clamp(0.0, 1.0)
              .toDouble();
    final sheetBody = RepaintBoundary(
      child: Stack(
        children: [
          NotificationListener<ScrollNotification>(
            onNotification: _handleProxyListScrollNotification,
            child: IgnorePointer(
              ignoring: !effectiveSheetAtMaxExtent,
              child: RepaintBoundary(child: list),
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            top: 0,
            child: ValueListenableBuilder<double>(
              valueListenable: _proxySheetHeaderScrollCollapse,
              builder: (context, scrollCollapse, _) {
                final effectiveScrollCollapse = effectiveSheetAtMaxExtent
                    ? scrollCollapse
                    : 0.0;
                final headerHeight = _proxySheetHeaderHeightForCollapse(
                  effectiveScrollCollapse,
                  stackedActions: inlineActionsWidth == null,
                );
                return _ProxySheetHeaderBackdrop(
                  enabled:
                      effectiveProgressiveBlurEnabled &&
                      !_groupSheetOpen &&
                      headerProgress >= _kProxySheetHeaderBlurStart,
                  cornerRadius: widget.sheetCornerRadius,
                  height: headerHeight,
                  child: _ProxySheetHeader(
                    height: headerHeight,
                    inlineActionsWidth: inlineActionsWidth,
                    progress: headerProgress,
                    scrollCollapse: effectiveScrollCollapse,
                    canFillScreen: effectiveSheetCanFillScreen,
                    activeProxy: widget.activeProxy,
                    activeProxyHideIp: widget.activeProxyHideIp,
                    l10n: l10n,
                    sort: _sort,
                    hideUnavailable: _hideUnavailable,
                    onHideUnavailableChanged: _setHideUnavailable,
                    connected: widget.connected,
                    serverCount: widget.serverCount,
                    urlTestInFlight: widget.urlTestInFlight,
                    urlTestInFlightListenable: widget.urlTestInFlightListenable,
                    urlTestProgressListenable: widget.urlTestProgressListenable,
                    hapticEnabled: widget.hapticEnabled,
                    speedBytesPerSecond: widget.speedBytesPerSecond,
                    trafficBytes: widget.trafficBytes,
                    trafficListenable: widget.trafficListenable,
                    onSortSelected: _setSort,
                    onUrlTest: widget.onUrlTest,
                    onAddProxy: widget.onAddProxy,
                    onEditExclusions: widget.onEditExclusions,
                    hasProxyExclusions: widget.hasProxyExclusions,
                    onRefreshIp: widget.onActiveProxyIpRefresh,
                    onTap: widget.onHeaderTap,
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
    return Material(
      color: theme.scaffoldBackgroundColor,
      elevation: 0,
      shadowColor: Colors.transparent,
      clipBehavior: Clip.none,
      child: sheetBody,
    );
  }

  Widget _buildEmbeddedProxyList({
    required BuildContext context,
    required AppLocalizations l10n,
    required bool stackedActions,
  }) {
    final listMounted = _embeddedListActivated;
    // Keep the sliver geometry stable while the pinned header collapses.
    // Mutating padding during a drag forces the list to relayout and makes the
    // first rows visibly jump under the finger.
    final listTopPadding =
        _proxySheetHeaderHeightForCollapse(0, stackedActions: stackedActions) +
        6;
    final bottomInset = appSystemNavigationBarInset(context);
    final entries = listMounted ? _visibleEntries() : const <_ProxyListEntry>[];
    final showPlaceholder = _showProxyListPlaceholder(entries);
    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: ListView.builder(
        controller: widget.scrollController,
        physics: listMounted ? null : const NeverScrollableScrollPhysics(),
        itemExtent: _proxyRowExtent(context),
        scrollCacheExtent: _kProxyListScrollCacheExtent,
        addAutomaticKeepAlives: false,
        addRepaintBoundaries: true,
        addSemanticIndexes: false,
        findChildIndexCallback: (key) => _visibleEntryIndexes[key],
        padding: listMounted
            ? EdgeInsets.only(
                top: listTopPadding,
                bottom: proxyPanelListBottomPadding,
              )
            : EdgeInsets.zero,
        itemCount: !listMounted
            ? 0
            : showPlaceholder
            ? 1
            : entries.length,
        itemBuilder: (context, index) {
          if (showPlaceholder) {
            return _buildEmptyOrLoadingState(context: context, l10n: l10n);
          }
          return KeyedSubtree(
            key: entries[index].key,
            child: _buildEmbeddedEntry(
              context: context,
              l10n: l10n,
              entry: entries[index],
            ),
          );
        },
      ),
    );
  }

  bool _handleProxyListScrollNotification(ScrollNotification notification) {
    if (notification.depth == 0) {
      _updateProxySheetHeaderScrollCollapse(notification.metrics);
      if (notification is ScrollStartNotification) {
        _listScrollActive = true;
      } else if (notification is ScrollEndNotification) {
        _listScrollActive = false;
        if (_runtimeResortPending) {
          _onRuntimeStatesChanged();
        }
      }
    }
    return false;
  }

  void _updateProxySheetHeaderScrollCollapse(ScrollMetrics metrics) {
    final nextCollapse = _effectiveSheetAtMaxExtent
        ? ((metrics.pixels - metrics.minScrollExtent) /
                  _kProxySheetHeaderCollapseDistance)
              .clamp(0.0, 1.0)
              .toDouble()
        : 0.0;
    if ((nextCollapse - _proxySheetHeaderScrollCollapse.value).abs() < 0.01) {
      return;
    }
    _proxySheetHeaderScrollCollapse.value = nextCollapse;
  }

  double _proxySheetHeaderHeightForCollapse(
    double collapse, {
    required bool stackedActions,
  }) {
    // Reserve room for the title and both status lines without shrinking text.
    final scaler = MediaQuery.textScalerOf(context);
    final textGrowth = max(
      0.0,
      (scaler.scale(16) - 16 + 2 * (scaler.scale(11) - 11)) * 1.6,
    );
    final t = Curves.easeOutCubic.transform(
      collapse.clamp(0.0, 1.0).toDouble(),
    );
    return lerpDouble(
          _kProxySheetHeaderHeight,
          _kProxySheetCompactHeaderHeight,
          t,
        )! +
        textGrowth +
        (stackedActions ? 28 : 0);
  }

  Widget _buildProxyList({
    required BuildContext context,
    required AppLocalizations l10n,
    required double listTopPadding,
    required double listBottomPadding,
  }) {
    final entries = _visibleEntries();
    if (_showProxyListPlaceholder(entries)) {
      return _buildEmptyOrLoadingState(context: context, l10n: l10n);
    }
    return ListView.builder(
      scrollCacheExtent: _kProxyListScrollCacheExtent,
      addAutomaticKeepAlives: false,
      addRepaintBoundaries: true,
      addSemanticIndexes: false,
      findChildIndexCallback: (key) => _visibleEntryIndexes[key],
      padding: EdgeInsets.only(top: listTopPadding, bottom: listBottomPadding),
      itemCount: entries.length,
      itemBuilder: (context, index) {
        return KeyedSubtree(
          key: entries[index].key,
          child: _buildEntry(
            context: context,
            l10n: l10n,
            entry: entries[index],
          ),
        );
      },
    );
  }

  bool _showProxyListPlaceholder(List<_ProxyListEntry> entries) =>
      widget.proxies.isEmpty ||
      (entries.isEmpty && (_presentationLoading || widget.hideProxyChains));

  Widget _buildEmptyOrLoadingState({
    required BuildContext context,
    required AppLocalizations l10n,
  }) {
    if (widget.loading || _presentationLoading) {
      return const Center(child: AppLoadingIndicator(size: 28));
    }
    return Center(
      child: Text(
        l10n.noProxies,
        style: Theme.of(context).textTheme.titleMedium,
      ),
    );
  }

  Widget _buildEntry({
    required BuildContext context,
    required AppLocalizations l10n,
    required _ProxyListEntry entry,
  }) {
    switch (entry.type) {
      case _ProxyListEntryType.currentChoice:
        final proxy = _presentationActiveProxy ?? entry.proxy!;
        Widget buildChoice(ProxyRuntimeVisualState? state) {
          final current = state?.presentation ?? proxy;
          return SizedBox(
            height: _proxyRowExtent(context),
            child: Container(
              key: const ValueKey('proxy-current-choice'),
              margin: const EdgeInsets.fromLTRB(6, 4, 6, 8),
              decoration: BoxDecoration(
                color: Theme.of(
                  context,
                ).colorScheme.secondaryContainer.withValues(alpha: .32),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: Theme.of(
                    context,
                  ).colorScheme.primary.withValues(alpha: .75),
                ),
              ),
              child: Material(
                type: MaterialType.transparency,
                child: InkWell(
                  borderRadius: BorderRadius.circular(16),
                  onLongPress: () => _openProxyActions(current),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 6,
                    ),
                    child: Row(
                      children: [
                        _ProxyListCountryBadge(
                          countryCode: current.countryCode,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                _localizedProxyTitle(l10n, current),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.bodyMedium
                                    ?.copyWith(fontWeight: FontWeight.w600),
                              ),
                              if (!current.isGroup ||
                                  (widget.showGroupMembers &&
                                      current.membersSelectable))
                                Text(
                                  _localizedProxySubtitle(l10n, current),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        SizedBox(
                          width: state?.selecting == true ? 104 : 72,
                          child: _ProxyLatencyAction(
                            key: ValueKey(
                              'proxy-current-latency-action-${proxy.tag}',
                            ),
                            proxy: current,
                            state: state,
                            animate: false,
                            onPressed: widget.onProxyUrlTest == null
                                ? null
                                : () => unawaited(
                                    widget.onProxyUrlTest!(proxy.tag),
                                  ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
        }
        final states = widget.runtimeStates;
        return states == null
            ? buildChoice(null)
            : ValueListenableBuilder<ProxyRuntimeVisualState?>(
                valueListenable: states.listenableFor(proxy.tag),
                builder: (context, state, _) => buildChoice(state),
              );
      case _ProxyListEntryType.tile:
        final proxy = entry.proxy!;
        final identity = _ProxyTileIdentity(proxy: proxy);
        Widget buildTile(ProxyRuntimeVisualState? state, Widget identity) =>
            ProxyTile(
              proxy: proxy,
              identityChild: identity,
              runtimeState: state,
              selected: proxy.tag == _presentationSelectedTag,
              highlighted: proxy.highlighted,
              animate: !widget.embedded && !widget.browserMode,
              forceBaseInset: widget.browserMode,
              pinned: widget.pinnedProxyTags.contains(proxy.tag),
              onTap: () => widget.onSelected(proxy.tag),
              onTestLatency: widget.onProxyUrlTest != null
                  ? () => unawaited(widget.onProxyUrlTest!(proxy.tag))
                  : null,
              onLongPress: () => _openProxyActions(proxy),
              onOpenGroup:
                  widget.showGroupMembers &&
                      proxy.isGroup &&
                      proxy.membersSelectable
                  ? (rect) => _openGroupOutbounds(proxy, rect)
                  : null,
            );
        final runtimeStates = widget.runtimeStates;
        final tile = runtimeStates == null
            ? buildTile(null, identity)
            : ValueListenableBuilder<ProxyRuntimeVisualState?>(
                valueListenable: runtimeStates.listenableFor(proxy.tag),
                child: identity,
                builder: (context, state, child) => buildTile(state, child!),
              );
        final onRequest = widget.onVisibleProxyNeedsLocation;
        if (onRequest == null ||
            !widget.connected ||
            proxy.isGroup ||
            proxy.countryCode.trim().isNotEmpty) {
          return tile;
        }
        return _VisibleProxyLocationLease(
          key: ValueKey('location-${proxy.tag}'),
          tag: proxy.tag,
          onRequest: onRequest,
          child: tile,
        );
      case _ProxyListEntryType.addChain:
        return _AddProxyChainTile(onTap: _openAddProxyChainSheet);
      case _ProxyListEntryType.divider:
        return const _ProxyListDivider();
    }
  }

  Widget _buildEmbeddedEntry({
    required BuildContext context,
    required AppLocalizations l10n,
    required _ProxyListEntry entry,
  }) {
    return _buildEntry(context: context, l10n: l10n, entry: entry);
  }

  Future<void> _openAddProxyChainSheet() async {
    final callback = widget.onAddProxyChain;
    if (callback == null || widget.hideProxyChains) {
      return;
    }
    final profileId = widget.profileId;
    final runtimeStates = widget.runtimeStates;
    final checkLatency = _chainLatencyCheck(profileId);
    final localTargets = widget.proxies
        .where(
          (proxy) =>
              !proxy.isGroup &&
              !_isProxyChain(proxy) &&
              !isSyntheticProxyTag(proxy.tag),
        )
        .toList(growable: false);
    final sources = await widget.loadProxyChainTargetSources?.call();
    if (!mounted || widget.profileId != profileId) {
      return;
    }
    final detours = widget.proxies
        .where((proxy) => !_isProxyChain(proxy))
        .toList(growable: false);
    if (detours.isEmpty) return;
    if (sources == null ||
        sources.isEmpty ||
        widget.loadProxyChainTargetsForSource == null) {
      if (localTargets.isEmpty) {
        return;
      }
      final selection = await showModalBottomSheet<_ProxyChainSelection>(
        context: context,
        useSafeArea: true,
        isScrollControlled: true,
        showDragHandle: true,
        builder: (context) => _AddProxyChainSheet.staticTargets(
          profileId: profileId,
          detours: detours,
          sort: _sort,
          targets: localTargets,
          runtimeStates: runtimeStates,
          checkLatency: checkLatency,
        ),
      );
      if (selection != null && mounted && widget.profileId == profileId) {
        await callback(selection.detourTag, selection.targetTag);
      }
      return;
    }
    final selection = await showModalBottomSheet<_ProxyChainSelection>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) => _AddProxyChainSheet(
        profileId: profileId,
        detours: detours,
        sort: _sort,
        sources: sources,
        loadTargetsForSource: widget.loadProxyChainTargetsForSource!,
        runtimeStates: runtimeStates,
        checkLatency: checkLatency,
      ),
    );
    if (selection == null || !mounted || widget.profileId != profileId) {
      return;
    }
    await callback(selection.detourTag, selection.targetTag);
  }

  Future<void> Function(String)? _chainLatencyCheck(String profileId) {
    final check = widget.onProxyUrlTest;
    if (check == null) return null;
    return (tag) async {
      if (mounted && widget.profileId == profileId) await check(tag);
    };
  }

  Future<void> _openProxyChainActionSheet(AppProxySummary proxy) async {
    if (widget.onRemoveProxyChain == null &&
        widget.onChangeProxyChainDetour == null &&
        widget.onRenameProxyChain == null) {
      return;
    }
    final l10n = AppLocalizations.of(context);
    final action = await showModalBottomSheet<_ProxyChainAction>(
      context: context,
      useSafeArea: true,
      showDragHandle: true,
      builder: (context) => SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: Text(_localizedProxyTitle(l10n, proxy)),
              subtitle: Text(_localizedProxyDetail(l10n, proxy)),
            ),
            if (widget.onChangeProxyChainDetour != null)
              ListTile(
                leading: const Icon(FluentIcons.arrow_routing_24_regular),
                title: Text(l10n.proxyChainChangeFirstHop),
                onTap: () => Navigator.of(context).pop(_ProxyChainAction.edit),
              ),
            if (widget.onRenameProxyChain != null)
              ListTile(
                leading: const Icon(FluentIcons.edit_24_regular),
                title: Text(l10n.proxyChainRenameAction),
                onTap: () =>
                    Navigator.of(context).pop(_ProxyChainAction.rename),
              ),
            ListTile(
              leading: const Icon(FluentIcons.delete_24_regular),
              title: Text(l10n.proxyChainRemoveAction),
              onTap: () => Navigator.of(context).pop(_ProxyChainAction.remove),
            ),
          ],
        ),
      ),
    );
    if (action == _ProxyChainAction.remove) {
      await widget.onRemoveProxyChain?.call(proxy.tag);
    } else if (action == _ProxyChainAction.edit) {
      await _openChangeProxyChainDetourSheet(proxy);
    } else if (action == _ProxyChainAction.rename) {
      await _openRenameProxyChainSheet(proxy);
    }
  }

  Future<void> _openRenameProxyChainSheet(AppProxySummary proxy) async {
    final callback = widget.onRenameProxyChain;
    if (callback == null) {
      return;
    }
    final l10n = AppLocalizations.of(context);
    final controller = TextEditingController(text: proxy.displayName);
    final name = await showModalBottomSheet<String>(
      context: context,
      useSafeArea: true,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => Padding(
        padding: EdgeInsets.only(
          left: 24,
          right: 24,
          top: 8,
          bottom: MediaQuery.viewInsetsOf(context).bottom + 24,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              l10n.proxyChainRenameTitle,
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 16),
            TextField(
              controller: controller,
              autofocus: true,
              textInputAction: TextInputAction.done,
              decoration: InputDecoration(labelText: l10n.proxyChainNameLabel),
              onSubmitted: (value) => Navigator.of(context).pop(value),
            ),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(controller.text),
              child: Text(l10n.proxyChainSaveAction),
            ),
          ],
        ),
      ),
    );
    controller.dispose();
    if (name == null || name.trim().isEmpty) {
      return;
    }
    await callback(proxy.tag, name);
  }

  Future<void> _openChangeProxyChainDetourSheet(AppProxySummary proxy) async {
    final callback = widget.onChangeProxyChainDetour;
    if (callback == null) {
      return;
    }
    final profileId = widget.profileId;
    final chain = widget.proxyChainForTag?.call(proxy.tag);
    final localExitTag = chain?.targetSourceId(profileId) == profileId
        ? chain?.targetTag
        : null;
    final detours = widget.proxies
        .where(
          (candidate) =>
              !_isProxyChain(candidate) &&
              candidate.tag != chain?.detourTag &&
              candidate.tag != localExitTag,
        )
        .toList(growable: false);
    if (detours.isEmpty) {
      return;
    }
    final detourTag = await _showProxyChainDetourPicker(
      context: context,
      detours: detours,
      sort: _sort,
      runtimeStates: widget.runtimeStates,
      checkLatency: _chainLatencyCheck(profileId),
    );
    if (detourTag == null ||
        detourTag.trim().isEmpty ||
        !mounted ||
        widget.profileId != profileId) {
      return;
    }
    await callback(proxy.tag, detourTag);
  }
}
