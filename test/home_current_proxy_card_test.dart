import 'package:flutter/foundation.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:meow_client/features/home/home_current_proxy_card.dart';
import 'package:meow_client/features/home/home_page.dart';
import 'package:meow_client/features/home/home_presentation.dart';
import 'package:meow_client/l10n/app_localizations.dart';
import 'package:meow_client/models/app_view_models.dart';
import 'package:meow_client/models/proxy_runtime_visual_state.dart';
import 'package:meow_client/models/server_connection_info.dart';
import 'package:meow_client/theme/app_theme.dart';
import 'package:meow_client/widgets/app_loading_indicator.dart';
import 'package:meow_client/widgets/country_flag_badge.dart';

const _proxy = AppProxySummary(
  tag: 'auto',
  displayName: 'Sweden server',
  countryCode: 'SE',
  type: 'vless',
  server: 'example.com',
  port: 443,
  detailText: 'VLESS',
  ip: '',
  latency: 42,
  latencyFresh: true,
  latencyChecking: false,
  latencyUnavailable: false,
  latencyError: null,
  protocolLabel: 'VLESS',
  endpointLabel: 'example.com:443',
);

Widget _app(Widget child, {ThemeData? theme, double textScale = 1}) =>
    MaterialApp(
      theme: theme,
      locale: const Locale('en'),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: appLocalizationsDelegates,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: child,
    );

HomePage _home({
  AppProxySummary proxy = _proxy,
  VoidCallback? open,
  VoidCallback? refresh,
  ValueChanged<String>? group,
  ProxyRuntimeVisualStore? states,
  bool panel = false,
  bool hideIp = false,
  ValueListenable<ServerConnectionInfo>? connection,
}) => HomePage(
  state: HomeViewState(
    connected: true,
    connecting: false,
    resolvingProxy: false,
    connectionStatusLabel: 'Connected',
    activeProfile: const AppProfileSummary(
      id: 'profile',
      name: 'Profile',
      consumed: 0,
      total: 0,
      remainingDays: null,
      outboundsCount: 2,
      sourceLabel: '',
    ),
    activeProxy: proxy,
    serverConnectionInfo: ServerConnectionInfo(
      connected: true,
      outboundTag: proxy.tag,
      exitIp: '203.0.113.7',
    ),
    serverConnectionListenable: connection,
    runtimeStates: states,
    hideServerIp: hideIp,
    hapticEnabled: false,
    speedBytesPerSecond: 0,
    trafficBytes: 0,
    brandName: 'Etonify',
    versionLabel: '0.3.9',
  ),
  actions: HomeViewActions(
    toggleConnection: () {},
    refreshLatency: refresh ?? () {},
    openSubscriptions: () {},
    addSubscription: () {},
    openSettings: () {},
    openChangelog: () {},
    openProxies: panel ? null : (open ?? () {}),
    openProxyGroup: group,
    openServerInfo: () {},
  ),
  bottomInset: 0,
);

void main() {
  test('a direct proxy cannot show an IP from a different outbound', () {
    const info = ServerConnectionInfo(
      connected: true,
      outboundTag: 'other',
      selectedProxyTag: 'auto',
      presentedChildTag: 'nested',
      presentedEndpoint: 'example.com:443',
      exitIp: '203.0.113.7',
    );
    expect(info.matchesDisplayedProxy(_proxy), isFalse);
    expect(
      info.matchesDisplayedProxy(_proxy.copyWith(selectedChildTag: 'nested')),
      isFalse,
    );
  });

  test('legacy Lowest may present an intermediate group for the exit IP', () {
    const info = ServerConnectionInfo(
      connected: true,
      outboundTag: 'leaf',
      selectedProxyTag: 'lowest',
      presentedChildTag: 'auto',
      presentedEndpoint: 'example.com:443',
      exitIp: '203.0.113.7',
    );
    final lowest = _proxy.copyWith(tag: 'lowest', selectedChildTag: 'auto');
    expect(info.matchesDisplayedProxy(lowest), isTrue);
  });

  testWidgets('panel footer follows child selection and masks its exit IP', (
    tester,
  ) async {
    final states = ProxyRuntimeVisualStore();
    addTearDown(states.dispose);
    final connection = ValueNotifier(
      const ServerConnectionInfo(
        connected: true,
        outboundTag: 'old',
        selectedProxyTag: 'auto',
        presentedChildTag: 'old',
        presentedEndpoint: 'example.com:443',
        exitIp: '203.0.113.7',
      ),
    );
    addTearDown(connection.dispose);
    final profile = _proxy.copyWith(
      displayName: 'Provider group',
      isGroup: true,
      selectedChildTag: 'old',
      selectedChildName: 'Stockholm',
    );
    await tester.pumpWidget(
      _app(
        _home(
          proxy: profile,
          states: states,
          panel: true,
          hideIp: true,
          connection: connection,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Provider group · Stockholm'), findsOneWidget);
    expect(find.text('203.0.*.*'), findsOneWidget);

    states.replaceAll({
      'auto': ProxyRuntimeVisualState(
        presentation: profile.copyWith(
          selectedChildTag: 'new',
          selectedChildName: 'proxy',
          endpointLabel: 'new.example.com:443',
          countryCode: 'FR',
        ),
      ),
    });
    await tester.pump();
    expect(find.text('203.0.*.*'), findsNothing);

    connection.value = const ServerConnectionInfo(
      connected: true,
      outboundTag: 'new',
      selectedProxyTag: 'auto',
      presentedChildTag: 'new',
      presentedEndpoint: 'new.example.com:443',
      protocol: 'VLESS',
      exitIp: '198.51.100.7',
    );
    await tester.pumpAndSettle();
    expect(find.text('Provider group · VLESS · FR'), findsOneWidget);
    expect(find.text('198.51.*.*'), findsOneWidget);
    expect(find.text('198.51.100.7'), findsNothing);
    expect(find.text('203.0.*.*'), findsNothing);
  });

  for (final textScale in [1.0, 2.0]) {
    testWidgets(
      'home ping does not resize the connection control ($textScale)',
      (tester) async {
        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final states = ProxyRuntimeVisualStore();
        addTearDown(states.dispose);
        await tester.pumpWidget(
          _app(_home(states: states), textScale: textScale),
        );
        await tester.pumpAndSettle();
        final control = find.byKey(const ValueKey('connection-button-logo'));
        final resting = tester.getRect(control);
        for (final (checking, latency) in [
          (true, 123),
          (false, 123),
          (true, 9999),
          (false, 9999),
        ]) {
          states.replaceAll({
            'auto': ProxyRuntimeVisualState(
              latency: latency,
              latencyFresh: true,
              latencyChecking: checking,
            ),
          });
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 90));
          expect(tester.getRect(control), resting);
          await tester.pump(const Duration(milliseconds: 250));
          expect(tester.getRect(control), resting);
          expect(tester.takeException(), isNull);
        }
      },
    );
  }

  testWidgets('mini-card and its short content stay compact and centered', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(393, 850);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(_app(_home()));
    await tester.pumpAndSettle();
    final card = tester.getRect(
      find.byKey(const ValueKey('home-current-proxy-card')),
    );
    final flag = tester.getRect(find.byType(CountryFlagBadge).last);
    final title = tester.getRect(find.text('Sweden server'));
    final subtitle = tester.getRect(find.text('203.0.113.7').last);
    expect(card.width, lessThanOrEqualTo(300));
    expect(card.center.dx, closeTo(196.5, 1));
    expect(flag.right, lessThan(title.left));
    expect(title.left, closeTo(subtitle.left, 1));
    expect(card.height, greaterThanOrEqualTo(48));
  });

  testWidgets('group arrow does not displace IP or enlarge the text gap', (
    tester,
  ) async {
    var details = 0;
    var groups = 0;
    var lists = 0;
    await tester.pumpWidget(
      _app(
        Scaffold(
          body: Center(
            child: HomeCurrentProxyCard(
              proxy: _proxy.copyWith(isGroup: true, childCount: 5),
              connectionInfo: const ServerConnectionInfo(
                connected: true,
                outboundTag: 'auto',
                exitIp: '203.0.113.7',
              ),
              onTap: () => lists++,
              onOpenInfo: () => details++,
              onOpenGroup: () => groups++,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final title = tester.getRect(find.text('Sweden server'));
    final ip = tester.getRect(find.text('203.0.113.7'));
    final arrow = find.byKey(const ValueKey('proxy-open-group-auto'));
    expect(ip.left, closeTo(title.left, 1));
    expect(ip.top - title.bottom, lessThanOrEqualTo(12));
    expect(tester.getRect(arrow).left, greaterThanOrEqualTo(title.right));
    expect(tester.getSize(arrow).height, greaterThanOrEqualTo(48));
    expect(
      tester
          .getSize(find.byKey(const ValueKey('home-current-proxy-card')))
          .height,
      lessThanOrEqualTo(96),
    );
    await tester.tap(find.text('203.0.113.7'));
    expect((details, groups, lists), (1, 0, 0));
    await tester.tap(arrow);
    expect((details, groups, lists), (1, 1, 0));
    await tester.tap(find.text('Sweden server'));
    expect((details, groups, lists), (1, 1, 1));
  });

  testWidgets(
    'central ping grows for large text instead of clipping its digits',
    (tester) async {
      var refreshes = 0;
      await tester.pumpWidget(
        _app(
          Scaffold(
            body: Center(
              child: ActiveProxyDelayIndicator(
                connected: true,
                proxy: _proxy,
                onRefresh: () => refreshes++,
              ),
            ),
          ),
          textScale: 2,
        ),
      );
      await tester.pumpAndSettle();
      final indicator = find.byType(ActiveProxyDelayIndicator);
      expect(tester.getSize(indicator).height, greaterThanOrEqualTo(56));
      await tester.tap(indicator);
      expect(refreshes, 1);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'central ping keeps its layout and disposes the completed loader',
    (tester) async {
      var refreshes = 0;
      Widget indicator(AppProxySummary proxy) => _app(
        Scaffold(
          body: Center(
            child: ActiveProxyDelayIndicator(
              connected: true,
              proxy: proxy,
              onRefresh: () => refreshes++,
            ),
          ),
        ),
        textScale: 2,
      );
      final ping = find.byType(ActiveProxyDelayIndicator);
      await tester.pumpWidget(
        indicator(_proxy.copyWith(latencyChecking: true)),
      );
      final checkingBounds = tester.getRect(ping);
      final checkingLabel = find.descendant(
        of: ping,
        matching: find.byType(Text),
      );
      expect(
        checkingBounds.width - tester.getSize(checkingLabel).width,
        closeTo(52, 1),
      );
      expect(find.byType(AppLoadingIndicator), findsOneWidget);
      await tester.pumpWidget(indicator(_proxy));
      expect(tester.getRect(ping), checkingBounds);
      expect(find.byType(AppLoadingIndicator), findsNothing);
      final fade = find.descendant(of: ping, matching: find.byType(Opacity));
      expect(tester.widget<Opacity>(fade).opacity, closeTo(.82, .01));
      await tester.pump(const Duration(milliseconds: 75));
      expect(tester.widget<Opacity>(fade).opacity, inExclusiveRange(.82, 1));
      await tester.pump(const Duration(milliseconds: 75));
      expect(tester.widget<Opacity>(fade).opacity, 1);
      await tester.tapAt(checkingBounds.centerLeft - const Offset(4, 0));
      await tester.tapAt(checkingBounds.centerRight + const Offset(4, 0));
      expect(refreshes, 0);
      await tester.tapAt(checkingBounds.center);
      expect(refreshes, 1);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'home shows confirmed leaf identity and IP after selection migration',
    (tester) async {
      final provider = _proxy.copyWith(
        displayName: 'Provider profile',
        isGroup: true,
        selectedChildTag: 'new-leaf',
        selectedChildName: 'Stockholm',
      );
      const connection = ServerConnectionInfo(
        connected: true,
        selectedProxyTag: 'lowest',
        outboundTag: 'new-leaf',
        presentedChildTag: 'new-leaf',
        presentedEndpoint: 'example.com:443',
        exitIp: '203.0.113.7',
      );
      await tester.pumpWidget(
        _app(
          HomeCurrentProxyCard(
            proxy: provider,
            connectionInfo: connection,
            onTap: () {},
          ),
        ),
      );
      expect(find.text('Provider profile · Stockholm'), findsOneWidget);
      expect(find.text('203.0.113.7'), findsOneWidget);

      await tester.pumpWidget(
        _app(
          HomeCurrentProxyCard(
            proxy: provider.copyWith(selectedChildTag: 'old-leaf'),
            connectionInfo: const ServerConnectionInfo(
              connected: true,
              selectedProxyTag: 'auto',
              outboundTag: 'new-leaf',
              presentedChildTag: 'old-leaf',
              presentedEndpoint: 'example.com:443',
              exitIp: '203.0.113.7',
            ),
            onTap: () {},
          ),
        ),
      );
      expect(find.text('203.0.113.7'), findsNothing);

      await tester.pumpWidget(
        _app(
          HomeCurrentProxyCard(
            proxy: _proxy.copyWith(displayName: 'proxy'),
            onTap: () {},
          ),
        ),
      );
      expect(find.text('VLESS · SE'), findsOneWidget);
      expect(find.text('proxy'), findsNothing);
    },
  );

  testWidgets(
    'reduced motion shows the mini-card immediately without a slide',
    (tester) async {
      await tester.pumpWidget(
        _app(
          MediaQuery(
            data: const MediaQueryData(disableAnimations: true),
            child: HomeCurrentProxyCard(proxy: _proxy, onTap: () {}),
          ),
        ),
      );
      final card = find.byKey(const ValueKey('home-current-proxy-card'));
      expect(
        find.ancestor(
          of: card,
          matching: find.byType(TweenAnimationBuilder<double>),
        ),
        findsNothing,
      );
      expect(card.hitTestable(), findsOneWidget);
    },
  );

  testWidgets(
    'mini-card enters gradually and ping updates do not replay entrance',
    (tester) async {
      final states = ProxyRuntimeVisualStore();
      addTearDown(states.dispose);
      await tester.pumpWidget(_app(_home(states: states)));
      final card = find.byKey(const ValueKey('home-current-proxy-card'));
      final opacity = find
          .ancestor(of: card, matching: find.byType(Opacity))
          .first;
      expect(opacity, findsOneWidget);
      expect(tester.widget<Opacity>(opacity).opacity, lessThan(1));
      await tester.pump(const Duration(milliseconds: 80));
      expect(tester.widget<Opacity>(opacity).opacity, inExclusiveRange(0, 1));
      await tester.pumpAndSettle();
      expect(tester.widget<Opacity>(opacity).opacity, 1);
      states.replaceAll({
        'auto': const ProxyRuntimeVisualState(latency: 83, latencyFresh: true),
      });
      await tester.pump();
      expect(tester.widget<Opacity>(opacity).opacity, 1);
      expect(find.byType(ActiveProxyDelayIndicator), findsOneWidget);
    },
  );

  testWidgets('home removes mini-card ping but keeps central ping clickable', (
    tester,
  ) async {
    var opens = 0;
    var pings = 0;
    await tester.pumpWidget(
      _app(_home(open: () => opens++, refresh: () => pings++)),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('proxy-latency-action-auto')),
      findsNothing,
    );
    await tester.tap(find.byType(ActiveProxyDelayIndicator));
    expect(pings, 1);
    expect(opens, 0);
    await tester.tap(find.text('Sweden server'));
    expect(opens, 1);
    expect(pings, 1);
  });

  testWidgets('home group subtitle has independent 48dp action', (
    tester,
  ) async {
    var opens = 0;
    final groups = <String>[];
    await tester.pumpWidget(
      _app(
        _home(
          proxy: _proxy.copyWith(isGroup: true, childCount: 5),
          open: () => opens++,
          group: groups.add,
        ),
      ),
    );
    await tester.pumpAndSettle();
    final group = find.byKey(const ValueKey('proxy-open-group-auto'));
    expect(tester.getSize(group).height, greaterThanOrEqualTo(48));
    await tester.tap(group);
    expect(groups, ['auto']);
    expect(opens, 0);
    await tester.tap(find.text('Sweden server'));
    expect(opens, 1);
  });

  testWidgets('home card follows updated runtime proxy identity', (
    tester,
  ) async {
    final states = ProxyRuntimeVisualStore();
    addTearDown(states.dispose);
    await tester.pumpWidget(_app(_home(states: states)));
    states.replaceAll({
      'auto': ProxyRuntimeVisualState(
        presentation: _proxy.copyWith(
          displayName: 'New current server',
          protocolLabel: 'Trojan',
          countryCode: 'FR',
        ),
      ),
    });
    await tester.pumpAndSettle();
    expect(find.text('New current server'), findsOneWidget);
    expect(find.text('Trojan'), findsNothing);
    expect(find.text('203.0.113.7'), findsOneWidget);
    expect(find.text('Sweden server'), findsNothing);
    expect(
      find.byKey(const ValueKey('proxy-latency-action-auto')),
      findsNothing,
    );
  });

  for (final group in [false, true]) {
    testWidgets('compact home card fits long names at 200% text group=$group', (
      tester,
    ) async {
      var opens = 0;
      final proxy = _proxy.copyWith(
        displayName:
            'A very long server name that must use all available width',
        isGroup: group,
        childCount: group ? 123 : 0,
      );
      await tester.pumpWidget(
        _app(
          Scaffold(
            body: Center(
              child: SizedBox(
                width: 288,
                child: HomeCurrentProxyCard(
                  proxy: proxy,
                  onTap: () => opens++,
                  onOpenGroup: () {},
                ),
              ),
            ),
          ),
          textScale: 2,
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final title = find.text(proxy.displayName);
      final card = find.byKey(const ValueKey('home-current-proxy-card'));
      expect(tester.getSize(title).width, greaterThan(group ? 120 : 180));
      expect(tester.getSize(card).height, greaterThanOrEqualTo(48));
      expect(
        tester.getRect(title).right,
        closeTo(tester.getRect(card).right - 16 - (group ? 48 : 0), 1),
      );
      await tester.tap(title);
      expect(opens, 1);
    });
  }

  testWidgets(
    'lowest card preserves selected name without inventing an exit IP',
    (tester) async {
      await tester.pumpWidget(
        _app(
          Scaffold(
            body: HomeCurrentProxyCard(
              proxy: _proxy.copyWith(
                tag: 'lowest',
                displayName: 'lowest · Sweden server',
                protocolLabel: '',
                isGroup: true,
                childCount: 5,
              ),
              onTap: () {},
            ),
          ),
        ),
      );
      expect(find.text('Lowest · Sweden server'), findsOneWidget);
      expect(find.text('Disconnected'), findsOneWidget);
    },
  );

  testWidgets('AMOLED connected moon retains green and toggle action', (
    tester,
  ) async {
    var toggles = 0;
    await tester.pumpWidget(
      _app(
        Scaffold(
          body: ConnectionButton(
            connected: true,
            connecting: false,
            resolvingProxy: false,
            statusLabel: 'Connected',
            onTap: () => toggles++,
          ),
        ),
        theme: buildAmoledTheme(),
      ),
    );
    final logo = find.byKey(const ValueKey('connection-button-logo'));
    expect(
      tester.widget<SvgPicture>(logo).colorFilter,
      const ColorFilter.mode(Color(0xFF34D399), BlendMode.srcIn),
    );
    final material = tester.widget<Material>(
      find.ancestor(of: logo, matching: find.byType(Material)).first,
    );
    expect(material.color!.computeLuminance(), lessThan(.01));
    await tester.tap(logo);
    expect(toggles, 1);
  });

  for (final brightness in Brightness.values) {
    testWidgets('connection surface preserves $brightness contrast', (
      tester,
    ) async {
      final dark = brightness == Brightness.dark;
      await tester.pumpWidget(
        _app(
          const Scaffold(
            body: ConnectionButton(
              connected: false,
              connecting: false,
              resolvingProxy: false,
              statusLabel: '',
              onTap: _noop,
            ),
          ),
          theme: ThemeData(
            brightness: brightness,
            extensions: [
              dark ? ConnectionButtonTheme.dark : ConnectionButtonTheme.light,
            ],
          ),
        ),
      );
      final logo = find.byKey(const ValueKey('connection-button-logo'));
      final material = tester.widget<Material>(
        find.ancestor(of: logo, matching: find.byType(Material)).first,
      );
      expect(
        material.color!.computeLuminance(),
        dark ? lessThan(.1) : equals(1),
      );
      expect(
        tester.widget<SvgPicture>(logo).colorFilter,
        ColorFilter.mode(
          dark ? Colors.white : const Color(0xFF2D5BFF),
          BlendMode.srcIn,
        ),
      );
    });
  }
}

void _noop() {}
