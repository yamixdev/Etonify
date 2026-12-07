part of 'proxies_page.dart';

class _GroupOutboundsSheet extends StatelessWidget {
  const _GroupOutboundsSheet({
    required this.group,
    required this.children,
    required this.groupChildrenByTag,
    required this.selectedTag,
    this.pinButton,
    required this.progressiveBlurEnabled,
    this.runtimeStates,
    required this.routeAnimation,
    required this.onSelected,
    required this.pinnedTags,
    required this.onOpenProxyActions,
    required this.initialSort,
    this.onSortChanged,
    this.hideUnavailable = false,
    this.onHideUnavailableChanged,
    this.onProxyUrlTest,
    this.onVisibleProxyNeedsLocation,
  });

  final AppProxySummary group;
  final List<AppProxySummary> children;
  final Map<String, List<AppProxySummary>> groupChildrenByTag;
  final String selectedTag;
  final Widget? pinButton;
  final bool progressiveBlurEnabled;
  final ProxyRuntimeVisualStore? runtimeStates;
  final Animation<double> routeAnimation;
  final ValueChanged<String> onSelected;
  final Set<String> pinnedTags;
  final Future<void> Function(AppProxySummary proxy, VoidCallback? openMembers)
  onOpenProxyActions;
  final ProxySort initialSort;
  final ValueChanged<ProxySort>? onSortChanged;
  final bool hideUnavailable;
  final ValueChanged<bool>? onHideUnavailableChanged;
  final Future<void> Function(String tag)? onProxyUrlTest;
  final void Function(String tag, ValueGetter<bool> isVisible)?
  onVisibleProxyNeedsLocation;

  @override
  Widget build(BuildContext context) {
    return _GroupOutboundsSheetBody(
      group: group,
      children: children,
      groupChildrenByTag: groupChildrenByTag,
      selectedTag: selectedTag,
      pinButton: pinButton,
      progressiveBlurEnabled: progressiveBlurEnabled,
      runtimeStates: runtimeStates,
      routeAnimation: routeAnimation,
      onSelected: onSelected,
      pinnedTags: pinnedTags,
      onOpenProxyActions: onOpenProxyActions,
      initialSort: initialSort,
      onSortChanged: onSortChanged,
      hideUnavailable: hideUnavailable,
      onHideUnavailableChanged: onHideUnavailableChanged,
      onProxyUrlTest: onProxyUrlTest,
      onVisibleProxyNeedsLocation: onVisibleProxyNeedsLocation,
    );
  }
}

class _GroupOutboundsSheetBody extends StatefulWidget {
  const _GroupOutboundsSheetBody({
    required this.group,
    required this.children,
    required this.groupChildrenByTag,
    required this.selectedTag,
    this.pinButton,
    required this.progressiveBlurEnabled,
    this.runtimeStates,
    required this.routeAnimation,
    required this.onSelected,
    required this.pinnedTags,
    required this.onOpenProxyActions,
    required this.initialSort,
    this.onSortChanged,
    this.hideUnavailable = false,
    this.onHideUnavailableChanged,
    this.onProxyUrlTest,
    this.onVisibleProxyNeedsLocation,
  });

  final AppProxySummary group;
  final List<AppProxySummary> children;
  final Map<String, List<AppProxySummary>> groupChildrenByTag;
  final String selectedTag;
  final Widget? pinButton;
  final bool progressiveBlurEnabled;
  final ProxyRuntimeVisualStore? runtimeStates;
  final Animation<double> routeAnimation;
  final ValueChanged<String> onSelected;
  final Set<String> pinnedTags;
  final Future<void> Function(AppProxySummary proxy, VoidCallback? openMembers)
  onOpenProxyActions;
  final ProxySort initialSort;
  final ValueChanged<ProxySort>? onSortChanged;
  final bool hideUnavailable;
  final ValueChanged<bool>? onHideUnavailableChanged;
  final Future<void> Function(String tag)? onProxyUrlTest;
  final void Function(String tag, ValueGetter<bool> isVisible)?
  onVisibleProxyNeedsLocation;

  @override
  State<_GroupOutboundsSheetBody> createState() =>
      _GroupOutboundsSheetBodyState();
}

class _GroupOutboundsSheetBodyState extends State<_GroupOutboundsSheetBody> {
  late ProxySort _sort;
  late bool _hideUnavailable;
  late String _selectedTag;
  Timer? _runtimeResortTimer;
  bool _listScrollActive = false;
  bool _runtimeResortPending = false;
  List<AppProxySummary>? _sortedChildrenCache;
  ProxySort? _sortedChildrenSort;
  Map<Key, int> _childIndexes = const <Key, int>{};
  AppProxySummary? _presentedGroup;
  bool _groupPresentationRefreshPending = false;
  late final List<AppProxySummary> _navigation;
  final Map<String, ScrollController> _scrollControllers = {};

  AppProxySummary get _group {
    final live = widget.runtimeStates
        ?.valueFor(_navigation.last.tag)
        ?.presentation;
    if (live != null) return live;
    if (_navigation.length == 1) return widget.group;
    final current = _navigation.last;
    final parentTag = _navigation[_navigation.length - 2].tag;
    for (final child
        in widget.groupChildrenByTag[parentTag] ?? const <AppProxySummary>[]) {
      if (child.tag == current.tag) return child;
    }
    return current;
  }

  List<AppProxySummary> get _children =>
      widget.groupChildrenByTag[_group.tag] ??
      (_navigation.length == 1 ? widget.children : const []);

  ScrollController get _scrollController =>
      _scrollControllers.putIfAbsent(_group.tag, () => ScrollController());

  Key get _groupHeaderKey => ValueKey('proxy-group-header-${_group.tag}');

  Key _childKey(AppProxySummary proxy) => ValueKey('proxy-row-${proxy.tag}');

  @override
  void initState() {
    super.initState();
    _sort = widget.initialSort;
    _hideUnavailable = widget.hideUnavailable || _sort == ProxySort.working;
    _selectedTag = widget.selectedTag;
    _navigation = [widget.group];
    widget.runtimeStates?.revision.addListener(_onRuntimeStatesChanged);
  }

  @override
  void didUpdateWidget(covariant _GroupOutboundsSheetBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.hideUnavailable != widget.hideUnavailable) {
      _hideUnavailable = widget.hideUnavailable;
      _sortedChildrenCache = null;
    }
    if (oldWidget.runtimeStates != widget.runtimeStates) {
      oldWidget.runtimeStates?.revision.removeListener(_onRuntimeStatesChanged);
      widget.runtimeStates?.revision.addListener(_onRuntimeStatesChanged);
    }
    if (oldWidget.children != widget.children ||
        oldWidget.groupChildrenByTag != widget.groupChildrenByTag ||
        oldWidget.group.selectedChildTag != widget.group.selectedChildTag ||
        !setEquals(oldWidget.pinnedTags, widget.pinnedTags)) {
      _sortedChildrenCache = null;
      _sortedChildrenSort = null;
    }
    if (oldWidget.selectedTag != widget.selectedTag) {
      _selectedTag = widget.selectedTag;
      _sortedChildrenCache = null;
      _sortedChildrenSort = null;
    }
  }

  @override
  void dispose() {
    _runtimeResortTimer?.cancel();
    widget.runtimeStates?.revision.removeListener(_onRuntimeStatesChanged);
    for (final controller in _scrollControllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  bool _canOpenGroup(AppProxySummary group) =>
      group.isGroup &&
      group.membersSelectable &&
      (widget.groupChildrenByTag[group.tag]?.isNotEmpty ?? false) &&
      !_navigation.any((ancestor) => ancestor.tag == group.tag);

  void _resetNavigationPresentation() {
    _groupPresentationRefreshPending = false;
    _runtimeResortTimer?.cancel();
    _runtimeResortTimer = null;
    _listScrollActive = false;
    _runtimeResortPending = false;
    _sortedChildrenCache = null;
    _sortedChildrenSort = null;
    _childIndexes = const {};
  }

  void _openGroup(AppProxySummary group) {
    if (!_canOpenGroup(group)) return;
    setState(() {
      _navigation.add(group);
      _resetNavigationPresentation();
    });
  }

  void _back() {
    if (_navigation.length == 1) {
      Navigator.of(context).pop();
      return;
    }
    setState(() {
      _navigation.removeLast();
      _resetNavigationPresentation();
    });
  }

  void _onRuntimeStatesChanged() {
    if (!mounted) return;
    final group = _group;
    final previous = _presentedGroup;
    if ((_groupPresentationRefreshPending && !_listScrollActive) ||
        (previous != null &&
            (previous.selectedChildTag != group.selectedChildTag ||
                previous.selectedChildName != group.selectedChildName ||
                previous.countryCode != group.countryCode))) {
      setState(() {
        if (!_listScrollActive) {
          _sortedChildrenCache = null;
          _sortedChildrenSort = null;
          _groupPresentationRefreshPending = false;
        } else {
          _groupPresentationRefreshPending = true;
          _runtimeResortPending = true;
        }
        _presentedGroup = group;
      });
    }
    if (!mounted ||
        (!_hideUnavailable &&
            _sort != ProxySort.latency &&
            _sort != ProxySort.working &&
            _sort != ProxySort.country)) {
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
    _runtimeResortTimer = Timer(_runtimeResortInterval(_children.length), () {
      _runtimeResortTimer = null;
      if (!mounted ||
          (!_hideUnavailable &&
              _sort != ProxySort.latency &&
              _sort != ProxySort.working &&
              _sort != ProxySort.country)) {
        return;
      }
      if (_listScrollActive) {
        _runtimeResortPending = true;
        return;
      }
      _runtimeResortPending = false;
      final previous = _sortedChildrenCache;
      _sortedChildrenCache = null;
      _sortedChildrenSort = null;
      if (!listEquals(previous, _sortedChildren())) {
        setState(() {});
      }
    });
  }

  bool _handleScrollNotification(ScrollNotification notification) {
    if (notification.depth == 0) {
      if (notification is ScrollStartNotification) {
        _listScrollActive = true;
      } else if (notification is ScrollEndNotification) {
        _listScrollActive = false;
        if (_runtimeResortPending || _groupPresentationRefreshPending) {
          _onRuntimeStatesChanged();
        }
      }
    }
    return false;
  }

  void _setSort(ProxySort value) {
    if (_sort == value) {
      return;
    }
    setState(() {
      _sort = value;
      _runtimeResortPending = false;
      _sortedChildrenCache = null;
      _sortedChildrenSort = null;
    });
    widget.onSortChanged?.call(value);
  }

  void _setHideUnavailable(bool value) {
    if (!mounted || _hideUnavailable == value) return;
    setState(() {
      _hideUnavailable = value;
      _sortedChildrenCache = null;
      _sortedChildrenSort = null;
    });
    widget.onHideUnavailableChanged?.call(value);
  }

  List<AppProxySummary> _sortedChildren() {
    final cached = _sortedChildrenCache;
    if (cached != null && _sortedChildrenSort == _sort) {
      return cached;
    }
    final sorted = _children
        .where(
          (proxy) => shouldShowProxyForSort(
            proxy,
            _sort,
            hideUnavailable: _hideUnavailable,
            runtimeState: widget.runtimeStates?.valueFor(proxy.tag),
          ),
        )
        .toList(growable: false);
    sortProxySummaries(
      sorted,
      _sort,
      keepPinnedFirst: false,
      prioritizedTag: _selectedTag == _group.tag
          ? (_group.selectedChildTag ?? '')
          : _selectedTag,
      runtimeStateFor: widget.runtimeStates?.valueFor,
    );
    final children = [
      for (final proxy in sorted)
        if (widget.pinnedTags.contains(proxy.tag)) proxy,
      for (final proxy in sorted)
        if (!widget.pinnedTags.contains(proxy.tag)) proxy,
    ];
    _sortedChildrenCache = children;
    _sortedChildrenSort = _sort;
    _childIndexes = <Key, int>{
      _groupHeaderKey: 0,
      for (var i = 0; i < children.length; i++) _childKey(children[i]): i + 1,
    };
    return children;
  }

  void _select(String tag) {
    setState(() {
      _selectedTag = tag;
      _sortedChildrenCache = null;
      _sortedChildrenSort = null;
    });
    widget.onSelected(tag);
  }

  Widget _runtimeTile({
    required AppProxySummary proxy,
    required bool selected,
    required bool highlighted,
    String? titleOverride,
    String? subtitleOverride,
    VoidCallback? onLongPress,
    ValueChanged<Rect>? onOpenGroup,
    required VoidCallback onTap,
  }) {
    final identity = _ProxyTileIdentity(
      proxy: proxy,
      titleOverride: titleOverride,
      subtitleOverride: subtitleOverride,
    );
    Widget buildTile(ProxyRuntimeVisualState? state, Widget identity) {
      return ProxyTile(
        proxy: proxy,
        identityChild: identity,
        runtimeState: state,
        selected: selected,
        highlighted: highlighted,
        pinned: widget.pinnedTags.contains(proxy.tag),
        titleOverride: titleOverride,
        subtitleOverride: subtitleOverride,
        forceBaseInset: true,
        animate: false,
        onTap: onTap,
        onTestLatency: widget.onProxyUrlTest == null
            ? null
            : () => unawaited(widget.onProxyUrlTest!(proxy.tag)),
        onLongPress: onLongPress,
        onOpenGroup: onOpenGroup,
      );
    }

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
        proxy.isGroup ||
        proxy.countryCode.trim().isNotEmpty) {
      return tile;
    }
    return _VisibleProxyLocationLease(
      key: ValueKey('group-location-${proxy.tag}'),
      tag: proxy.tag,
      onRequest: onRequest,
      child: tile,
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final bottomInset = appSystemNavigationBarInset(context);
    final group = _group;
    _presentedGroup = group;
    final activeChildTag = group.selectedChildTag;
    final children = _sortedChildren();
    AppProxySummary? activeChild;
    for (final proxy in children) {
      if (proxy.tag == activeChildTag) {
        activeChild = proxy;
        break;
      }
    }

    final groupBaseTitle = isLowestProxyTag(group.tag)
        ? _localizedLowestBaseLabel(l10n, group.tag)
        : group.displayName;
    final actualChildName = group.selectedChildName?.trim() ?? '';
    final selectedChildName = actualChildName.isNotEmpty
        ? actualChildName
        : activeChild == null
        ? ''
        : _localizedProxyTitle(l10n, activeChild);
    final groupTitle = selectedChildName.isEmpty
        ? groupBaseTitle
        : '$groupBaseTitle · $selectedChildName';
    final groupSubtitle = activeChild == null
        ? l10n.proxyAutomaticSelectionLabel
        : '${l10n.proxyAutomaticSelectionLabel} · '
              '${_localizedProxySubtitle(l10n, activeChild)}';

    final viewportSize = MediaQuery.sizeOf(context);
    final topReserve = (appSystemStatusBarInset(context) + 8)
        .clamp(0.0, max(0.0, viewportSize.height - _kProxySheetHeaderHeight))
        .toDouble();
    final panelRect = Rect.fromLTWH(
      0,
      topReserve,
      viewportSize.width,
      viewportSize.height - topReserve,
    );
    final rowExtent = _proxyRowExtent(context);
    final groupRowExtent = _proxyRowExtent(context, groupAction: true);
    final sheetBody = RepaintBoundary(
      child: SizedBox(
        width: panelRect.width,
        height: panelRect.height,
        child: ColoredBox(
          key: const ValueKey('proxy-group-sheet-surface'),
          color: Theme.of(context).scaffoldBackgroundColor,
          child: Stack(
            children: [
              NotificationListener<ScrollNotification>(
                onNotification: _handleScrollNotification,
                child: ListView.builder(
                  key: PageStorageKey('proxy-group-list-${group.tag}'),
                  controller: _scrollController,
                  itemExtentBuilder: (index, _) {
                    if (index == 0) return rowExtent;
                    if (index > children.length) return null;
                    return _canOpenGroup(children[index - 1])
                        ? groupRowExtent
                        : rowExtent;
                  },
                  scrollCacheExtent: _kProxyListScrollCacheExtent,
                  addAutomaticKeepAlives: false,
                  addRepaintBoundaries: true,
                  addSemanticIndexes: false,
                  findChildIndexCallback: (key) => _childIndexes[key],
                  padding: EdgeInsets.only(
                    top: _kProxyGroupSheetListTopReserve,
                    bottom: bottomInset + 18,
                  ),
                  itemCount: children.length + 1,
                  itemBuilder: (context, index) {
                    if (index == 0) {
                      return KeyedSubtree(
                        key: _groupHeaderKey,
                        child: _runtimeTile(
                          proxy: group,
                          selected: group.tag == _selectedTag,
                          highlighted: false,
                          titleOverride: groupTitle,
                          subtitleOverride: groupSubtitle,
                          onTap: () => _select(group.tag),
                          onLongPress: () =>
                              widget.onOpenProxyActions(group, null),
                        ),
                      );
                    }
                    final proxy = children[index - 1];
                    return KeyedSubtree(
                      key: _childKey(proxy),
                      child: _runtimeTile(
                        proxy: proxy,
                        selected: proxy.tag == _selectedTag,
                        highlighted:
                            proxy.tag == activeChildTag || proxy.highlighted,
                        onTap: () => _select(proxy.tag),
                        onLongPress: () => widget.onOpenProxyActions(
                          proxy,
                          _canOpenGroup(proxy) ? () => _openGroup(proxy) : null,
                        ),
                        onOpenGroup: _canOpenGroup(proxy)
                            ? (_) => _openGroup(proxy)
                            : null,
                      ),
                    );
                  },
                ),
              ),
              Positioned(
                left: 0,
                right: 0,
                top: 0,
                child: AnimatedBuilder(
                  animation: widget.routeAnimation,
                  builder: (context, child) => _ProxySheetHeaderBackdrop(
                    enabled:
                        widget.progressiveBlurEnabled &&
                        widget.routeAnimation.value >= 0.985,
                    cornerRadius: 28,
                    height: _kProxySheetHeaderHeight,
                    child: child!,
                  ),
                  child: _GroupOutboundsSheetHeader(
                    title: groupBaseTitle,
                    pinButton: group.tag == widget.group.tag
                        ? widget.pinButton
                        : null,
                    l10n: l10n,
                    sort: _sort,
                    hideUnavailable: _hideUnavailable,
                    onHideUnavailableChanged: _setHideUnavailable,
                    onSortSelected: _setSort,
                    onClose: _back,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );

    return PopScope(
      canPop: _navigation.length == 1,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: RepaintBoundary(
        child: AnimatedBuilder(
          animation: widget.routeAnimation,
          builder: (context, _) {
            final raw = widget.routeAnimation.value.clamp(0.0, 1.0).toDouble();
            final progress = Curves.easeOutCubic.transform(raw);
            final scrimProgress = Curves.easeInOutCubic.transform(raw);
            final animatedRect = panelRect.shift(
              Offset(0, panelRect.height * (1 - progress)),
            );
            return Stack(
              fit: StackFit.expand,
              children: [
                GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onTap: () => Navigator.of(context).pop(),
                  child: ColoredBox(
                    color: Colors.black.withValues(alpha: 0.32 * scrimProgress),
                    child: const SizedBox.expand(),
                  ),
                ),
                Positioned.fromRect(
                  rect: animatedRect,
                  child: IgnorePointer(
                    ignoring: raw < 0.6,
                    child: ClipRRect(
                      clipBehavior: Clip.hardEdge,
                      borderRadius: const BorderRadius.vertical(
                        top: Radius.circular(28),
                      ),
                      child: sheetBody,
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _GroupOutboundsSheetHeader extends StatelessWidget {
  const _GroupOutboundsSheetHeader({
    required this.title,
    this.pinButton,
    required this.l10n,
    required this.sort,
    required this.hideUnavailable,
    required this.onHideUnavailableChanged,
    required this.onSortSelected,
    required this.onClose,
  });

  final String title;
  final Widget? pinButton;
  final AppLocalizations l10n;
  final ProxySort sort;
  final bool hideUnavailable;
  final ValueChanged<bool> onHideUnavailableChanged;
  final ValueChanged<ProxySort> onSortSelected;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SizedBox(
      height: _kProxySheetHeaderHeight,
      child: Stack(
        clipBehavior: Clip.hardEdge,
        children: [
          Align(
            alignment: Alignment.topCenter,
            child: Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Container(
                width: 38,
                height: 4,
                decoration: BoxDecoration(
                  color: theme.colorScheme.onSurfaceVariant.withValues(
                    alpha: .34,
                  ),
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
            ),
          ),
          Positioned(
            left: 72,
            right: pinButton == null ? 72 : 120,
            top: 18,
            bottom: 0,
            child: Center(
              child: Text(
                title,
                key: const ValueKey('proxy-group-current-name'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: theme.textTheme.titleLarge,
              ),
            ),
          ),
          Positioned(
            left: 16,
            right: 16,
            top: 18,
            bottom: 0,
            child: Align(
              alignment: Alignment.centerLeft,
              child: IconButton(
                onPressed: onClose,
                tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                icon: const Icon(FluentIcons.chevron_left_24_regular),
              ),
            ),
          ),
          Positioned(
            left: 16,
            right: 16,
            top: 18,
            bottom: 0,
            child: Align(
              alignment: Alignment.centerRight,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ?pinButton,
                  IconButton(
                    tooltip: l10n.sort,
                    onPressed: () => _showProxySortPicker(
                      context,
                      l10n: l10n,
                      current: sort,
                      onSelected: onSortSelected,
                      hideUnavailable: hideUnavailable,
                      onHideUnavailableChanged: onHideUnavailableChanged,
                    ),
                    icon: const Icon(FluentIcons.arrow_sort_24_regular),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
