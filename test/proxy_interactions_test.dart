import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:meow_client/app/app_background_tasks.dart';
import 'package:meow_client/features/proxies/proxies_page.dart';
import 'package:meow_client/features/proxies/proxy_latency_button.dart';
import 'package:meow_client/features/proxies/proxy_panel_shell.dart';
import 'package:meow_client/l10n/app_localizations.dart';
import 'package:meow_client/models/app_view_models.dart';
import 'package:meow_client/models/proxy_runtime_visual_state.dart';
import 'package:meow_client/models/subscription.dart';
import 'package:meow_client/widgets/country_flag_badge.dart';

AppProxySummary _proxy(String tag, {List<String> children = const []}) =>
    AppProxySummary(
      tag: tag,
      displayName: tag,
      countryCode: 'US',
      type: children.isEmpty ? 'vless' : 'urltest',
      server: 'example.com',
      port: 443,
      detailText: 'vless',
      ip: '',
      latency: 42,
      latencyFresh: true,
      latencyChecking: false,
      latencyUnavailable: false,
      latencyError: null,
      protocolLabel: 'vless',
      endpointLabel: 'example.com:443',
      isGroup: children.isNotEmpty,
      childTags: children,
      childCount: children.length,
    );

Widget _app(
  Widget child, {
  TargetPlatform? platform,
  TextScaler? textScaler,
  Brightness brightness = Brightness.light,
  Locale locale = const Locale('en'),
}) => MaterialApp(
  theme: ThemeData(platform: platform, brightness: brightness),
  locale: locale,
  supportedLocales: AppLocalizations.supportedLocales,
  localizationsDelegates: appLocalizationsDelegates,
  home: child,
  builder: textScaler == null
      ? null
      : (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: textScaler),
          child: child!,
        ),
);

Widget _page({
  required List<AppProxySummary> proxies,
  required ValueChanged<String> onSelected,
  Map<String, List<AppProxySummary>> groups = const {},
  bool shell = false,
}) {
  Widget page({
    ValueListenable<ProxyPanelMetrics>? metrics,
    ScrollController? controller,
    VoidCallback? onHeaderTap,
  }) => ProxiesPage(
    proxies: proxies,
    selectedTag: '',
    connected: true,
    progressiveBlurEnabled: false,
    hapticEnabled: false,
    embedded: true,
    sheetAtMaxExtent: !shell,
    sheetExtent: 1,
    collapsedSheetExtent: 0,
    expandedHeaderExtent: 1,
    sheetMetricsListenable: metrics,
    scrollController: controller,
    onHeaderTap: onHeaderTap,
    showGroupMembers: true,
    groupChildrenByTag: groups,
    onSelected: onSelected,
    onUrlTest: () async {},
    outboundForTag: (tag) => Outbound(
      tag: tag,
      name: tag,
      config: const {
        'type': 'vless',
        'server': 'example.com',
        'server_port': 443,
        'uuid': '00000000-0000-0000-0000-000000000001',
      },
    ),
  );
  if (!shell) return Scaffold(body: page());
  return ProxyPanelShell(
    ready: true,
    onboardingCompleted: true,
    loading: const SizedBox(),
    welcome: const SizedBox(),
    visibleRows: proxies.length,
    hasActiveProfile: true,
    homeBuilder: (_, _) => const SizedBox.expand(),
    sheetBuilder: (_, _, metrics, controller, gestures) => page(
      metrics: metrics,
      controller: controller,
      onHeaderTap: gestures.onHeaderTap,
    ),
  );
}

void main() {
  testWidgets('fastest follows the manual choice and names the nested server', (
    tester,
  ) async {
    const subscription = Subscription(
      id: 'sub',
      name: 'Sub',
      url: '',
      outbounds: [
        Outbound(
          tag: 'se',
          name: 'Швеция',
          info: OutboundInfo(country: 'SE'),
          config: {
            'type': 'vless',
            'server': 'se.example',
            '_group_only': true,
          },
        ),
        Outbound(
          tag: 'de',
          name: 'Германия',
          config: {
            'type': 'vless',
            'server': 'de.example',
            '_group_only': true,
          },
        ),
      ],
      groups: [
        SubscriptionGroup(
          tag: 'north',
          name: 'LTE Авто',
          outboundTags: ['se'],
          config: {
            '_xray_profile': true,
            '_xray_profile_default': 'se',
            '_direct_outbounds': {
              'reject': {'type': 'block'},
            },
          },
        ),
        SubscriptionGroup(
          tag: 'west',
          name: 'EU Авто',
          outboundTags: ['de'],
          config: {'_xray_profile': true, '_xray_profile_default': 'de'},
        ),
      ],
    );
    final cache = buildProxyCache(
      const ProxyCacheBuildInput(
        subscription: subscription,
        selectedProxyTag: 'se',
        lowestLatency: 439,
        runtimeLowestOutboundTag: 'north',
        runtimeLowestSelections: {'lowest': 'north'},
        runtimeGroupSelections: {'north': 'se'},
        runtimeLatencies: {'se': 439},
        urlTestInFlight: false,
        unavailableLatencyTags: {},
        latencyErrors: {},
        markAllServersRussia: false,
      ),
    );
    expect(cache.displayProxy!.tag, 'se');
    expect(cache.totalTopLevelProxyCount, 2);
    final selections = <String>[];
    await tester.pumpWidget(
      _app(
        Scaffold(
          body: ProxiesPage(
            proxies: cache.activeProxies,
            selectedTag: 'se',
            activeProxy: cache.displayProxy,
            connected: true,
            progressiveBlurEnabled: false,
            hapticEnabled: false,
            onSelected: selections.add,
            onUrlTest: () async {},
          ),
        ),
        locale: const Locale('ru'),
      ),
    );
    await tester.pumpAndSettle();
    final fastest = find.byKey(const ValueKey('proxy-select-lowest'));
    expect(fastest, findsOneWidget);
    expect(
      tester.getTopLeft(fastest).dy,
      greaterThan(
        tester
            .getTopLeft(find.byKey(const ValueKey('proxy-current-choice')))
            .dy,
      ),
    );
    expect(
      tester.getTopLeft(fastest).dy,
      lessThan(
        tester.getTopLeft(find.byKey(const ValueKey('proxy-select-north'))).dy,
      ),
    );
    expect(find.text('Самый быстрый · Швеция'), findsOneWidget);
    expect(find.textContaining('Автовыбор · VLESS'), findsOneWidget);
    expect(cache.activeProxies.first.countryCode, 'SE');
    expect(cache.activeProxies.first.latency, 439);
    await tester.tap(fastest);
    expect(selections, ['lowest']);
  });

  testWidgets('manual chooser updates each ping without selecting the server', (
    tester,
  ) async {
    final ping = ValueNotifier<ProxyRuntimeVisualState?>(null);
    addTearDown(ping.dispose);
    var tested = 0;
    var selected = 0;
    await tester.pumpWidget(
      _app(
        Scaffold(
          body: ListTile(
            title: const Text('Server A'),
            onTap: () => selected++,
            trailing: ManualServerPing(
              name: 'Server A',
              state: ping,
              fallback: const ProxyRuntimeVisualState(latency: 140),
              onTest: () => tested++,
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('≈ 140 ms'));
    await tester.pump();
    expect(tested, 1);
    expect(selected, 0);
    ping.value = const ProxyRuntimeVisualState(latency: 27, latencyFresh: true);
    await tester.pump();
    expect(find.text('27 ms'), findsOneWidget);
    ping.value = const ProxyRuntimeVisualState(
      latency: 27,
      latencyUnavailable: true,
    );
    await tester.pump();
    expect(find.text('27 ms'), findsNothing);
    await tester.tap(find.text('Server A'));
    expect(selected, 1);
  });

  testWidgets('current choice keeps the group hint until protocols are known', (
    tester,
  ) async {
    final server = _proxy('server');
    final group = _proxy(
      'group',
      children: [server.tag],
    ).copyWith(protocolLabel: 'URLTest · 1 outbounds');
    Future<void> open(bool showGroupMembers) async {
      await tester.pumpWidget(
        _app(
          Scaffold(
            body: ProxiesPage(
              proxies: [group, server],
              selectedTag: group.tag,
              activeProxy: group,
              connected: false,
              showGroupMembers: showGroupMembers,
              progressiveBlurEnabled: false,
              hapticEnabled: false,
              onSelected: (_) {},
              onUrlTest: () async {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    final hint = find.descendant(
      of: find.byKey(const ValueKey('proxy-current-choice')),
      matching: find.textContaining('Automatic selection'),
    );
    await open(true);
    expect(hint, findsOneWidget);
    await open(false);
    expect(hint, findsNothing);
  });
  testWidgets('top proxy cards open their action sheets on long press', (
    tester,
  ) async {
    final server = _proxy('server');
    final fastest = _proxy('lowest', children: [server.tag]);
    final pins = <(String, bool)>[];
    await tester.pumpWidget(
      _app(
        Scaffold(
          body: ProxiesPage(
            proxies: [fastest, server],
            showGroupMembers: true,
            groupChildrenByTag: {
              fastest.tag: [server],
            },
            selectedTag: server.tag,
            activeProxy: server,
            connected: true,
            progressiveBlurEnabled: false,
            hapticEnabled: false,
            onSelected: (_) {},
            onUrlTest: () async {},
            onProxyUrlTest: (_) async {},
            onProxyPinChanged: (tag, pinned) async {
              pins.add((tag, pinned));
              return true;
            },
            outboundForTag: (tag) => Outbound(
              tag: tag,
              name: tag,
              config: const {
                'type': 'socks',
                'server': 'example.com',
                'server_port': 1080,
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.longPress(find.byKey(const ValueKey('proxy-current-choice')));
    await tester.pumpAndSettle();
    expect(find.text('Share link'), findsOneWidget);
    expect(find.text('Pin server'), findsOneWidget);
    await tester.ensureVisible(find.text('Pin server'));
    await tester.tap(find.text('Pin server'));
    await tester.pumpAndSettle();
    expect(pins, [(server.tag, true)]);

    await tester.longPress(find.byKey(const ValueKey('proxy-select-lowest')));
    await tester.pumpAndSettle();
    expect(find.text('Sharing the active server'), findsOneWidget);
    expect(find.text('Share link'), findsOneWidget);
    expect(find.text('Show servers'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(DraggableScrollableSheet),
        matching: find.text('Refresh latency'),
      ),
      findsNothing,
    );
  });

  testWidgets('filtered group still opens and hidden members can be restored', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(
        Scaffold(
          body: ProxiesPage(
            proxies: [
              _proxy('Root', children: ['Failed']),
              _proxy(
                'Failed',
              ).copyWith(parentGroupTag: 'Root', latencyUnavailable: true),
            ],
            selectedTag: '',
            connected: false,
            hideUnavailable: true,
            showGroupMembers: true,
            progressiveBlurEnabled: false,
            hapticEnabled: false,
            onSelected: (_) {},
            onUrlTest: () async {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('proxy-open-group-Root')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('proxy-group-current-name')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('proxy-select-Failed')), findsNothing);
    await tester.tap(find.byTooltip('Sort').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Hide unavailable'));
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('proxy-select-Failed')), findsOneWidget);
  });
  for (final browserMode in [false, true]) {
    for (final connected in [false, true]) {
      testWidgets(
        'ping targets stay independent in ${browserMode ? 'browser' : 'legacy'} '
        'root and nested groups with connected=$connected',
        (tester) async {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = const Size(393, 873);
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          final selected = <String>[];
          final tested = <String>[];
          final pending = Completer<void>();
          addTearDown(() => pending.complete());
          final states = ProxyRuntimeVisualStore();
          addTearDown(states.dispose);
          final root = _proxy('Root', children: ['Nested']);
          final nested = _proxy(
            'Nested',
            children: ['Error', 'Checking'],
          ).copyWith(clearLatency: true);
          final error = _proxy('Error').copyWith(
            clearLatency: true,
            latencyUnavailable: true,
            latencyError: 'Connection refused',
          );
          await tester.pumpWidget(
            _app(
              Scaffold(
                body: ProxiesPage(
                  proxies: [root],
                  showGroupMembers: true,
                  groupChildrenByTag: {
                    'Root': [nested],
                    'Nested': [
                      error,
                      _proxy('Checking').copyWith(clearLatency: true),
                      ...List.generate(30, (i) => _proxy('Node $i')),
                    ],
                  },
                  selectedTag: '',
                  connected: connected,
                  browserMode: browserMode,
                  progressiveBlurEnabled: false,
                  hapticEnabled: false,
                  runtimeStates: states,
                  onSelected: selected.add,
                  onUrlTest: () async {},
                  onProxyUrlTest: (tag) {
                    tested.add(tag);
                    return pending.future;
                  },
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          Finder action(String tag) =>
              find.byKey(ValueKey('proxy-latency-action-$tag')).last;
          Future<void> tapTextAndSpace(String tag) async {
            final target = action(tag);
            final bounds = tester.getRect(target);
            expect(bounds.width, 72);
            expect(bounds.height, greaterThanOrEqualTo(48));
            await tester.tap(
              find.descendant(of: target, matching: find.byType(Text)),
            );
            await tester.pump();
            await tester.tapAt(Offset(bounds.left + 2, bounds.center.dy));
            await tester.pump();
          }

          await tapTextAndSpace('Root');
          expect(tested, ['Root', 'Root']);
          expect(selected, isEmpty);
          expect(
            find.byKey(const ValueKey('proxy-open-group-Nested')),
            findsNothing,
          );
          await tester.longPress(action('Root'));
          await tester.pumpAndSettle();
          expect(tested, ['Root', 'Root']);
          expect(selected, isEmpty);
          expect(
            find.byKey(const ValueKey('proxy-open-group-Nested')),
            findsNothing,
          );

          await tester.tap(find.byKey(const ValueKey('proxy-open-group-Root')));
          await tester.pumpAndSettle();
          await tapTextAndSpace('Nested');
          expect(tested, ['Root', 'Root', 'Nested', 'Nested']);
          expect(selected, isEmpty);
          expect(
            find.byKey(const ValueKey('proxy-latency-action-Error')),
            findsNothing,
          );
          if (browserMode) {
            await tester.tap(find.byKey(const ValueKey('proxy-browser-test')));
            expect(tested.last, 'Root');
          }
          await tester.tap(
            find.byKey(const ValueKey('proxy-open-group-Nested')),
          );
          await tester.pumpAndSettle();
          await tester.tap(
            find.descendant(
              of: action('Error'),
              matching: find.byKey(const ValueKey('proxy-latency-unavailable')),
            ),
          );
          expect(tested.last, 'Error');
          expect(selected, isEmpty);

          states.replaceAll({
            'Checking': const ProxyRuntimeVisualState(latencyChecking: true),
          });
          await tester.pump();
          final checking = action('Checking');
          await tester.tap(
            find.descendant(
              of: checking,
              matching: find.byType(ProxyLatencyDots),
            ),
          );
          await tester.tap(checking);
          expect(tested.sublist(tested.length - 2), ['Checking', 'Checking']);
          expect(selected, isEmpty);
          final beforeScroll = tested.length;
          final list = browserMode
              ? find.byKey(const ValueKey('proxy-browser-list'))
              : find.byKey(const PageStorageKey('proxy-group-list-Nested'));
          final controller = tester.widget<ListView>(list).controller!;
          final beforeOffset = controller.offset;
          await tester.drag(checking, const Offset(0, -120));
          await tester.pump(const Duration(seconds: 1));
          expect(controller.offset, greaterThan(beforeOffset));
          expect(tested.length, beforeScroll);
          expect(selected, isEmpty);
          await tester.pumpWidget(const SizedBox());
          await tester.pump();
        },
      );
    }
  }

  testWidgets('legacy global latency test is available while disconnected', (
    tester,
  ) async {
    var tested = 0;
    await tester.pumpWidget(
      _app(
        ProxiesPage(
          proxies: [_proxy('Node')],
          selectedTag: '',
          connected: false,
          progressiveBlurEnabled: false,
          onSelected: (_) {},
          onUrlTest: () async => tested++,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byType(FloatingActionButton));
    expect(tested, 1);
  });

  testWidgets(
    'group selection reprioritizes after scroll ends in source order',
    (tester) async {
      final group = _proxy(
        'Group',
        children: ['A', 'B'],
      ).copyWith(selectedChildTag: 'A', selectedChildName: 'A');
      final store = ProxyRuntimeVisualStore();
      addTearDown(store.dispose);
      store.replaceAll({'Group': ProxyRuntimeVisualState(presentation: group)});
      await tester.pumpWidget(
        _app(
          Scaffold(
            body: ProxiesPage(
              proxies: [group],
              showGroupMembers: true,
              groupChildrenByTag: {
                'Group': [_proxy('A'), _proxy('B')],
              },
              selectedTag: 'Group',
              connected: true,
              progressiveBlurEnabled: false,
              initialSort: ProxySort.source,
              runtimeStates: store,
              onSelected: (_) {},
              onUrlTest: () async {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('proxy-open-group-Group')));
      await tester.pumpAndSettle();
      final list = find.byKey(const PageStorageKey('proxy-group-list-Group'));
      final context = tester.element(list);
      final metrics = tester.widget<ListView>(list).controller!.position;
      ScrollStartNotification(
        metrics: metrics,
        context: context,
      ).dispatch(context);
      store.replaceAll({
        'Group': ProxyRuntimeVisualState(
          presentation: group.copyWith(
            selectedChildTag: 'B',
            selectedChildName: 'B',
          ),
        ),
      });
      await tester.pump();
      expect(
        tester.getTopLeft(find.byKey(const ValueKey('proxy-row-A'))).dy,
        lessThan(
          tester.getTopLeft(find.byKey(const ValueKey('proxy-row-B'))).dy,
        ),
      );
      ScrollEndNotification(
        metrics: metrics,
        context: context,
      ).dispatch(context);
      await tester.pumpAndSettle();
      expect(
        tester.getTopLeft(find.byKey(const ValueKey('proxy-row-B'))).dy,
        lessThan(
          tester.getTopLeft(find.byKey(const ValueKey('proxy-row-A'))).dy,
        ),
      );
    },
  );
  testWidgets('open group header follows a live selection in source order', (
    tester,
  ) async {
    final group = _proxy(
      'Group',
      children: ['A', 'B'],
    ).copyWith(selectedChildTag: 'A', selectedChildName: 'A');
    final store = ProxyRuntimeVisualStore();
    addTearDown(store.dispose);
    store.replaceAll({'Group': ProxyRuntimeVisualState(presentation: group)});
    await tester.pumpWidget(
      _app(
        Scaffold(
          body: ProxiesPage(
            proxies: [group],
            showGroupMembers: true,
            groupChildrenByTag: {
              'Group': [_proxy('A'), _proxy('B')],
            },
            selectedTag: 'Group',
            connected: true,
            progressiveBlurEnabled: false,
            initialSort: ProxySort.source,
            runtimeStates: store,
            onSelected: (_) {},
            onUrlTest: () async {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('proxy-open-group-Group')));
    await tester.pumpAndSettle();
    expect(find.text('Group · A'), findsOneWidget);
    store.replaceAll({
      'Group': ProxyRuntimeVisualState(
        presentation: group.copyWith(
          selectedChildTag: 'B',
          selectedChildName: 'B',
        ),
      ),
    });
    await tester.pumpAndSettle();
    expect(find.text('Group · B'), findsOneWidget);
  });
  testWidgets(
    'runtime presentation changes one row without replacing its list',
    (tester) async {
      final original = _proxy('Node');
      final store = ProxyRuntimeVisualStore();
      addTearDown(store.dispose);
      store.replaceAll({'Node': const ProxyRuntimeVisualState(latency: 42)});
      await tester.pumpWidget(
        _app(
          Scaffold(
            body: ProxiesPage(
              proxies: [original],
              selectedTag: '',
              connected: true,
              progressiveBlurEnabled: false,
              runtimeStates: store,
              onSelected: (_) {},
              onUrlTest: () async {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      store.replaceAll({
        'Node': ProxyRuntimeVisualState(
          latency: 15,
          presentation: original.copyWith(
            displayName: 'Updated',
            countryCode: 'SE',
          ),
        ),
      });
      await tester.pump();
      expect(find.text('Updated'), findsOneWidget);
      expect(find.text('15 ms'), findsOneWidget);
      expect(
        tester
            .widget<CountryFlagBadge>(find.byType(CountryFlagBadge))
            .countryCode,
        'SE',
      );
    },
  );

  testWidgets(
    'large list preparation keeps old rows usable and rejects old profile',
    (tester) async {
      var proxies = [_proxy('Original')];
      var profile = 'first';
      var selected = '';
      late StateSetter update;
      await tester.pumpWidget(
        _app(
          StatefulBuilder(
            builder: (context, setState) {
              update = setState;
              return Scaffold(
                body: ProxiesPage(
                  profileId: profile,
                  proxies: proxies,
                  selectedTag: '',
                  connected: true,
                  progressiveBlurEnabled: false,
                  initialSort: ProxySort.source,
                  onSelected: (tag) => selected = tag,
                  onUrlTest: () async {},
                ),
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      update(() => proxies = [for (var i = 0; i < 4505; i++) _proxy('New $i')]);
      await tester.pump();
      expect(find.text('Original'), findsOneWidget);
      await tester.tap(find.text('Original'));
      expect(selected, 'Original');
      for (var i = 0; i < 150 && find.text('New 0').evaluate().isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 1));
      }
      expect(find.text('New 0'), findsOneWidget);
      update(() {
        profile = 'second';
        proxies = [for (var i = 0; i < 501; i++) _proxy('Other $i')];
      });
      await tester.pump();
      expect(find.text('New 0'), findsNothing);
      // Disposing with work pending must not apply a stale result or setState.
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(milliseconds: 1));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 40)),
      );
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('provider members stay inside all groups after auto and back', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(393, 873));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final subscription = Subscription(
      id: 'lte',
      name: 'LTE',
      url: '',
      selectedProxyTag: 'auto-se',
      groups: [
        for (final country in ['se', 'nl', 'de'])
          SubscriptionGroup(
            tag: 'auto-$country',
            name: {
              'se': 'LTE Sweden',
              'nl': 'LTE Netherlands',
              'de': 'LTE Germany',
            }[country]!,
            country: country.toUpperCase(),
            outboundTags: ['cand-$country-01', 'cand-$country-02'],
          ),
      ],
      outbounds: [
        for (final country in ['se', 'nl', 'de'])
          for (final index in ['01', '02'])
            Outbound(
              tag: 'cand-$country-$index',
              name: 'cand-$country-$index',
              info: OutboundInfo(country: country.toUpperCase()),
              config: {
                'type': 'vless',
                'server': '$country-$index.example.com',
                'server_port': 443,
                'uuid': '00000000-0000-0000-0000-000000000001',
              },
            ),
      ],
    );
    var selectedTag = '';
    var runtimeSelections = <String, String>{};
    late ProxyCacheBuildResult cache;
    await tester.pumpWidget(
      _app(
        StatefulBuilder(
          builder: (context, setState) {
            cache = buildProxyCache(
              ProxyCacheBuildInput(
                subscription: subscription,
                selectedProxyTag: selectedTag,
                lowestLatency: null,
                runtimeLowestOutboundTag: null,
                runtimeLowestSelections: const {},
                urlTestInFlight: false,
                runtimeLatencies: const {'cand-se-02': 11},
                unavailableLatencyTags: const {},
                latencyErrors: const {},
                runtimeGroupSelections: runtimeSelections,
                markAllServersRussia: false,
              ),
            );
            return Scaffold(
              body: ProxiesPage(
                proxies: cache.activeProxies,
                showGroupMembers: true,
                groupChildrenByTag: cache.groupChildrenByTag,
                selectedTag: selectedTag,
                connected: true,
                progressiveBlurEnabled: false,
                hapticEnabled: false,
                embedded: true,
                sheetAtMaxExtent: true,
                sheetExtent: 1,
                collapsedSheetExtent: 0,
                expandedHeaderExtent: 1,
                onUrlTest: () async {},
                onSelected: (tag) => setState(() {
                  selectedTag = tag;
                  runtimeSelections = {
                    'auto-se': 'cand-se-02',
                    'auto-nl': 'cand-nl-01',
                    'auto-de': 'cand-de-01',
                  };
                }),
              ),
            );
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('LTE Sweden'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('proxy-open-group-auto-se')));
    await tester.pumpAndSettle();
    final panel = find.byKey(const ValueKey('proxy-group-sheet-surface'));
    expect(
      find.descendant(of: panel, matching: find.text('cand-se-02')),
      findsOneWidget,
    );
    await tester.tap(find.byTooltip('Back').last);
    await tester.pumpAndSettle();
    expect(panel, findsNothing);
    expect(selectedTag, 'auto-se');
    expect(
      cache.activeProxies
          .map((proxy) => proxy.tag)
          .where((tag) => tag.startsWith('cand-')),
      isEmpty,
    );
    for (final title in ['LTE Sweden', 'LTE Netherlands', 'LTE Germany']) {
      expect(
        find.descendant(of: find.byType(ProxyTile), matching: find.text(title)),
        findsOneWidget,
      );
    }
    expect(find.textContaining('cand-'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('proxy-open-group-auto-nl')));
    await tester.pumpAndSettle();
    expect(find.text('cand-nl-01'), findsOneWidget);
    expect(find.text('cand-nl-02'), findsOneWidget);
    expect(find.text('cand-se-02'), findsNothing);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.textContaining('cand-'), findsNothing);
    expect(cache.groupChildrenByTag['auto-de']!.map((proxy) => proxy.tag), [
      'cand-de-01',
      'cand-de-02',
    ]);
  });

  for (final title in ['Node', 'A long title that wraps onto a second line']) {
    testWidgets('protocol follows title without a reserved gap: $title', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(320, 873));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        _app(
          Scaffold(
            body: Align(
              alignment: Alignment.topCenter,
              child: ProxyTile(
                proxy: _proxy(title),
                selected: false,
                onTap: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final nameFinder = find.text(title);
      final name = tester.getRect(nameFinder);
      final label = tester.widget<Text>(nameFinder);
      final painter = TextPainter(
        text: TextSpan(text: label.data, style: label.style),
        textDirection: TextDirection.ltr,
        maxLines: label.maxLines,
      )..layout(maxWidth: name.width);
      addTearDown(painter.dispose);
      final protocol = tester.getRect(find.text('vless'));
      expect(
        protocol.top - (name.top + painter.height),
        inInclusiveRange(2.0, 4.0),
      );
    });
  }

  testWidgets('group open action is outlined and does not cover empty space', (
    tester,
  ) async {
    var selected = 0;
    var opened = 0;
    await tester.pumpWidget(
      _app(
        Scaffold(
          body: ProxyTile(
            proxy: _proxy('Group', children: ['Node']),
            selected: false,
            onTap: () => selected++,
            onOpenGroup: (_) => opened++,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final action = find.byKey(const ValueKey('proxy-open-group-Group'));
    expect(tester.widget(action), isA<OutlinedButton>());
    final area = tester.getRect(action);
    expect(area.height, greaterThanOrEqualTo(28));
    final row = tester.getRect(find.byType(ProxyTile));
    await tester.tapAt(Offset(row.right - 170, area.center.dy));
    expect(opened, 0);
    expect(selected, 1);
    await tester.tap(action);
    expect(opened, 1);
    expect(selected, 1);
    await tester.drag(action, const Offset(0, -80));
    await tester.pumpAndSettle();
    expect(opened, 1);
  });

  for (final brightness in Brightness.values) {
    for (final scale in [1.0, 1.1, 2.0]) {
      testWidgets('outlined group fits Russian text in $brightness at $scale', (
        tester,
      ) async {
        await tester.binding.setSurfaceSize(const Size(320, 873));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final group = _proxy(
          '⚡ ⭐ LTE Авто - Нидерланды с длинным названием',
          children: ['Node'],
        );
        final selections = <String>[];
        await tester.pumpWidget(
          _app(
            _page(
              proxies: [group],
              groups: {
                group.tag: [_proxy('Node')],
              },
              onSelected: selections.add,
            ),
            brightness: brightness,
            locale: const Locale('ru'),
            platform: TargetPlatform.android,
            textScaler: TextScaler.linear(scale),
          ),
        );
        await tester.pumpAndSettle();
        final action = find.byKey(ValueKey('proxy-open-group-${group.tag}'));
        final button = tester.widget<OutlinedButton>(action);
        final theme = Theme.of(tester.element(action));
        expect(
          button.style!.side!.resolve({})!.color,
          theme.colorScheme.outlineVariant,
        );
        final name = tester.getRect(find.text(group.displayName));
        final area = tester.getRect(action);
        expect(area.top, greaterThanOrEqualTo(name.bottom + 2));
        expect(area.right, lessThanOrEqualTo(320));
        expect(tester.takeException(), isNull);
        await tester.tap(action);
        await tester.pumpAndSettle();
        expect(find.text('Node'), findsOneWidget);
        expect(selections, isEmpty);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.text('Node'), findsNothing);
        expect(tester.takeException(), isNull);
      });
    }
  }

  testWidgets(
    'open nested panel refreshes actual leaf and flag without losing scroll',
    (tester) async {
      final one = _proxy('One');
      final two = _proxy('Two').copyWith(countryCode: 'DE');
      var nested = _proxy('Nested', children: ['One', 'Two']).copyWith(
        selectedChildTag: 'One',
        selectedChildName: 'One',
        countryCode: 'US',
      );
      var root = _proxy('Root', children: ['Nested']);
      final leaves = [
        one,
        two,
        ...List.generate(30, (i) => _proxy('Extra $i')),
      ];
      late StateSetter refresh;
      await tester.pumpWidget(
        _app(
          StatefulBuilder(
            builder: (context, setState) {
              refresh = setState;
              return _page(
                proxies: [root],
                groups: {
                  'Root': [nested],
                  'Nested': leaves,
                },
                onSelected: (_) {},
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('proxy-open-group-Root')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('proxy-open-group-Nested')));
      await tester.pumpAndSettle();
      final panel = find.byKey(const ValueKey('proxy-group-sheet-surface'));
      final header = find.byKey(const ValueKey('proxy-group-header-Nested'));
      final scrollable = find.descendant(
        of: panel,
        matching: find.byType(Scrollable),
      );
      tester.state<ScrollableState>(scrollable).position.jumpTo(72);
      await tester.pumpAndSettle();
      refresh(() {
        nested = nested.copyWith(
          selectedChildTag: 'Two',
          selectedChildName: 'Two',
          countryCode: 'DE',
        );
        root = root.copyWith(
          selectedChildTag: 'Two',
          selectedChildName: 'Two',
          countryCode: 'DE',
        );
      });
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: header, matching: find.text('Nested · Two')),
        findsOneWidget,
      );
      expect(
        tester
            .widget<CountryFlagBadge>(
              find.descendant(
                of: header,
                matching: find.byType(CountryFlagBadge),
              ),
            )
            .countryCode,
        'DE',
      );
      expect(tester.state<ScrollableState>(scrollable).position.pixels, 72);
      expect(panel, findsOneWidget);
      await tester.tap(find.byTooltip('Back').last);
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('proxy-group-header-Root')),
          matching: find.text('Root · Two'),
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets('real cache provider group opens its preserved nested group', (
    tester,
  ) async {
    const subscription = Subscription(
      id: 'nested-provider',
      name: 'Nested provider',
      url: '',
      selectedProxyTag: 'Root',
      groups: [
        SubscriptionGroup(
          tag: 'Root',
          name: 'Root',
          outboundTags: ['leaf'],
          config: {
            'type': 'urltest',
            'outbounds': ['Nested'],
          },
        ),
        SubscriptionGroup(
          tag: 'Nested',
          name: 'Nested',
          outboundTags: ['leaf'],
          config: {
            'type': 'urltest',
            'outbounds': ['leaf'],
          },
        ),
      ],
      outbounds: [
        Outbound(
          tag: 'leaf',
          name: 'Leaf',
          config: {
            'type': 'vless',
            'server': 'example.com',
            'server_port': 443,
            'uuid': 'id',
          },
        ),
      ],
    );
    final cache = buildProxyCache(
      const ProxyCacheBuildInput(
        subscription: subscription,
        selectedProxyTag: 'Root',
        lowestLatency: null,
        runtimeLowestOutboundTag: null,
        runtimeLowestSelections: {},
        urlTestInFlight: false,
        runtimeLatencies: {},
        unavailableLatencyTags: {},
        latencyErrors: {},
        runtimeGroupSelections: {'Root': 'Nested', 'Nested': 'leaf'},
        markAllServersRussia: false,
      ),
    );
    final selections = <String>[];
    await tester.pumpWidget(
      _app(
        _page(
          proxies: cache.activeProxies,
          groups: cache.groupChildrenByTag,
          onSelected: selections.add,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('proxy-open-group-Root')));
    await tester.pumpAndSettle();
    final panel = find.byKey(const ValueKey('proxy-group-sheet-surface'));
    final nested = find.descendant(
      of: panel,
      matching: find.byKey(const ValueKey('proxy-row-Nested')),
    );
    expect(nested, findsOneWidget);
    await tester.tap(
      find.descendant(
        of: nested,
        matching: find.byKey(const ValueKey('proxy-open-group-Nested')),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: panel, matching: find.text('Leaf')),
      findsOneWidget,
    );
    expect(selections, isEmpty);
    await tester.tap(find.descendant(of: panel, matching: find.text('Leaf')));
    expect(selections, ['leaf']);
    await tester.tap(find.byTooltip('Back').last);
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(of: nested, matching: find.textContaining('Nested')),
    );
    expect(selections, ['leaf', 'Nested']);
  });

  testWidgets(
    'row whitespace and protocol select; ping and swipe are separate',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(393, 873));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      var selected = 0;
      var tested = 0;
      await tester.pumpWidget(
        _app(
          Scaffold(
            body: Align(
              alignment: Alignment.topCenter,
              child: ProxyTile(
                proxy: _proxy('Node'),
                selected: false,
                onTap: () => selected++,
                onTestLatency: () => tested++,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final tile = tester.getRect(find.byType(ProxyTile));
      await tester.tapAt(Offset(tile.right - 180, tile.center.dy));
      await tester.tapAt(Offset(tile.left + 25, tile.top + 2));
      expect(selected, 2);
      await tester.tap(find.text('Node'));
      expect(selected, 3);
      await tester.tapAt(Offset(tile.left + 30, tile.center.dy));
      expect(selected, 4);
      await tester.tap(find.text('42 ms'));
      expect(tested, 1);
      expect(selected, 4);
      await tester.tap(find.text('vless'));
      expect(selected, 5);
      await tester.drag(find.text('Node'), const Offset(0, -80));
      await tester.pumpAndSettle();
      expect(selected, 5);
    },
  );

  testWidgets('compact row keeps visible press feedback without animations', (
    tester,
  ) async {
    const boundaryKey = ValueKey('press-feedback');
    await tester.pumpWidget(
      _app(
        RepaintBoundary(
          key: boundaryKey,
          child: Scaffold(
            body: Align(
              alignment: Alignment.topCenter,
              child: ProxyTile(
                proxy: _proxy('Node'),
                selected: false,
                animate: false,
                onTap: () {},
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(boundaryKey),
    );
    Future<List<int>> pixels() async {
      final image = await boundary.toImage();
      try {
        return (await image.toByteData())!.buffer.asUint8List().toList();
      } finally {
        image.dispose();
      }
    }

    final idle = await tester.runAsync(pixels);
    final gesture = await tester.startGesture(
      tester.getCenter(find.text('Node')),
    );
    await tester.pump(const Duration(milliseconds: 150));
    await tester.pump(const Duration(milliseconds: 100));
    final pressed = await tester.runAsync(pixels);
    expect(pressed, isNot(orderedEquals(idle!)));
    await gesture.up();
    await tester.pumpAndSettle();
  });

  testWidgets('long press on row space acts once without selecting', (
    tester,
  ) async {
    var selected = 0;
    var held = 0;
    await tester.pumpWidget(
      _app(
        Scaffold(
          body: Align(
            alignment: Alignment.topCenter,
            child: ProxyTile(
              proxy: _proxy('Node'),
              selected: false,
              animate: false,
              onTap: () => selected++,
              onLongPress: () => held++,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final tile = tester.getRect(find.byType(ProxyTile));
    await tester.longPressAt(Offset(tile.right - 170, tile.center.dy));
    expect(held, 1);
    expect(selected, 0);
  });

  testWidgets('disabled ping and space outside a row never select', (
    tester,
  ) async {
    var selected = 0;
    await tester.pumpWidget(
      _app(
        Scaffold(
          body: Align(
            alignment: Alignment.topCenter,
            child: ProxyTile(
              proxy: _proxy('Node'),
              selected: false,
              animate: false,
              onTap: () => selected++,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final tile = tester.getRect(find.byType(ProxyTile));
    await tester.tap(find.text('42 ms'));
    await tester.tapAt(Offset(tile.center.dx, tile.bottom + 8));
    await tester.tapAt(Offset(tile.left + 1, tile.center.dy));
    expect(selected, 0);
  });

  testWidgets('holding the ping action does not trigger the row hold action', (
    tester,
  ) async {
    var selected = 0;
    var held = 0;
    var tested = 0;
    await tester.pumpWidget(
      _app(
        Scaffold(
          body: Align(
            alignment: Alignment.topCenter,
            child: ProxyTile(
              proxy: _proxy('Node'),
              selected: false,
              animate: false,
              onTap: () => selected++,
              onLongPress: () => held++,
              onTestLatency: () => tested++,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.longPress(find.text('42 ms'));
    expect(held, 0);
    expect(selected, 0);
    expect(tested, 0);
  });

  testWidgets('group subtitle opens without selecting; name still selects', (
    tester,
  ) async {
    var selected = 0;
    var opened = 0;
    var tested = 0;
    await tester.pumpWidget(
      _app(
        Scaffold(
          body: ProxyTile(
            proxy: _proxy('Group', children: ['Node']),
            selected: false,
            onTap: () => selected++,
            onOpenGroup: (_) => opened++,
            onTestLatency: () => tested++,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Automatic selection'));
    expect(opened, 1);
    expect(selected, 0);
    await tester.tap(find.text('Group'));
    expect(selected, 1);
    await tester.tap(find.text('42 ms'));
    expect(tested, 1);
    expect(selected, 1);
    expect(opened, 1);
    await tester.drag(
      find.textContaining('Automatic selection'),
      const Offset(0, -80),
    );
    await tester.pumpAndSettle();
    expect(opened, 1);
    expect(selected, 1);
  });

  testWidgets('group keeps its name outside and shows the actual leaf inside', (
    tester,
  ) async {
    final leaf = _proxy('Actual leaf');
    final nested = _proxy('Nested', children: [leaf.tag]);
    final group = _proxy(
      'Group',
      children: [nested.tag],
    ).copyWith(selectedChildTag: leaf.tag, selectedChildName: leaf.displayName);
    final selections = <String>[];
    await tester.pumpWidget(
      _app(
        _page(
          proxies: [group],
          groups: {
            'Group': [nested],
            'Nested': [leaf],
          },
          onSelected: selections.add,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Group'), findsOneWidget);
    expect(find.text('Group · Actual leaf'), findsNothing);
    await tester.tap(find.textContaining('Automatic selection'));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('proxy-group-header-Group')),
        matching: find.text('Group · Actual leaf'),
      ),
      findsOneWidget,
    );
    expect(selections, isEmpty);
  });

  testWidgets('nested groups use one panel; back restores parent scroll', (
    tester,
  ) async {
    final leaf = _proxy('Leaf');
    final nested = _proxy('Nested', children: ['Leaf', 'Root']);
    final root = _proxy('Root', children: ['Nested', 'Node']);
    final rootChildren = [
      nested,
      ...List.generate(30, (i) => _proxy('Node $i')),
    ];
    final selections = <String>[];
    await tester.pumpWidget(
      _app(
        _page(
          proxies: [root],
          groups: {
            'Root': rootChildren,
            'Nested': [
              leaf,
              root,
              ...List.generate(30, (i) => _proxy('Leaf $i')),
            ],
          },
          onSelected: selections.add,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Automatic selection'));
    await tester.pumpAndSettle();
    final surface = find.byKey(const ValueKey('proxy-group-sheet-surface'));
    expect(surface, findsOneWidget);
    final list = find.descendant(of: surface, matching: find.byType(ListView));
    final scrollable = find.descendant(
      of: list,
      matching: find.byType(Scrollable),
    );
    final position = tester.state<ScrollableState>(scrollable).position;
    position.jumpTo(72);
    await tester.pump();
    final nestedRow = find.byKey(const ValueKey('proxy-row-Nested'));
    await tester.tap(
      find.descendant(
        of: nestedRow,
        matching: find.textContaining('Automatic selection'),
      ),
    );
    await tester.pumpAndSettle();
    expect(surface, findsOneWidget);
    expect(find.text('Leaf'), findsOneWidget);
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('proxy-group-current-name')))
          .data,
      'Nested',
    );
    expect(selections, isEmpty);
    await tester.longPress(find.text('Leaf'));
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Leaf'), findsOneWidget);
    // A cycle back to an ancestor must not open another panel.
    final cycle = find.descendant(
      of: surface,
      matching: find.byKey(const ValueKey('proxy-row-Root')),
    );
    await tester.longPress(
      find.descendant(of: cycle, matching: find.text('Root')),
    );
    await tester.pumpAndSettle();
    expect(find.text('Leaf'), findsOneWidget);
    tester.state<ScrollableState>(scrollable).position.jumpTo(90);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Back').last);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('proxy-row-Nested')), findsOneWidget);
    expect(tester.state<ScrollableState>(scrollable).position.pixels, 72);
    expect(selections, isEmpty);
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('proxy-row-Nested')),
        matching: find.textContaining('Automatic selection'),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.state<ScrollableState>(scrollable).position.pixels, 90);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(tester.state<ScrollableState>(scrollable).position.pixels, 72);
    expect(selections, isEmpty);
  });

  testWidgets(
    'narrow group rows fit enlarged text and inherit platform physics',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(320, 873));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final group = _proxy(
        'A long automatic selection group name',
        children: ['Leaf'],
      );
      await tester.pumpWidget(
        _app(
          _page(
            proxies: [group],
            groups: {
              group.tag: [_proxy('Leaf')],
            },
            onSelected: (_) {},
          ),
          platform: TargetPlatform.iOS,
          textScaler: TextScaler.linear(2),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        tester.widget<ListView>(find.byType(ListView)).physics,
        isNot(isA<ClampingScrollPhysics>()),
      );
      await tester.tap(find.byKey(ValueKey('proxy-open-group-${group.tag}')));
      await tester.pumpAndSettle();
      final list = find.descendant(
        of: find.byKey(const ValueKey('proxy-group-sheet-surface')),
        matching: find.byType(ListView),
      );
      expect(
        tester.widget<ListView>(list).physics,
        isNot(isA<ClampingScrollPhysics>()),
      );
      final scrollable = find.descendant(
        of: list,
        matching: find.byType(Scrollable),
      );
      expect(
        tester.state<ScrollableState>(scrollable).position.physics.toString(),
        contains('BouncingScrollPhysics'),
      );
      final name = tester.getRect(
        find.byKey(const ValueKey('proxy-group-current-name')),
      );
      final back = tester.getRect(find.byTooltip('Back').last);
      expect(name.left, greaterThanOrEqualTo(back.right));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('full proxy panel retains rows after sharing and system back', (
    tester,
  ) async {
    var copies = 0;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') copies++;
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await tester.pumpWidget(
      _app(
        _page(
          proxies: List.generate(12, (i) => _proxy('Node $i')),
          onSelected: (_) {},
          shell: true,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('proxy-sheet-header')));
    await tester.pumpAndSettle();
    expect(find.text('Node 0'), findsOneWidget);
    await tester.longPress(find.text('Node 0'));
    await tester.pumpAndSettle();
    expect(find.text('Node 0'), findsNWidgets(2));
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Node 0'), findsOneWidget);
    expect(find.text('Node 1'), findsOneWidget);
    await tester.longPress(find.text('Node 0'));
    await tester.pumpAndSettle();
    final l10n = AppLocalizations.of(tester.element(find.byType(ProxiesPage)));
    await tester.tap(find.text(l10n.shareProxyLinkLabel));
    await tester.pumpAndSettle();
    expect(copies, 1);
    expect(find.text('Node 0'), findsOneWidget);
    expect(find.text('Node 1'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
