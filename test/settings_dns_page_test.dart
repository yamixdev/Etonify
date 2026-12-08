import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:meow_client/app/app_settings_controller.dart';
import 'package:meow_client/app/providers/app_dependency_providers.dart';
import 'package:meow_client/app/providers/app_settings_commands_provider.dart';
import 'package:meow_client/app/providers/app_settings_provider.dart';
import 'package:meow_client/data/local/app_settings_store.dart';
import 'package:meow_client/features/settings/settings_dns_page.dart';
import 'package:meow_client/l10n/app_localizations.dart';

class _DnsSettingsHarness extends StatefulWidget {
  const _DnsSettingsHarness({super.key});

  @override
  State<_DnsSettingsHarness> createState() => _DnsSettingsHarnessState();
}

class _DnsSettingsHarnessState extends State<_DnsSettingsHarness> {
  int trafficTick = 0;

  void rebuildForTrafficTick() {
    setState(() => trafficTick++);
  }

  @override
  Widget build(BuildContext context) {
    final _ = trafficTick;
    return const SettingsDnsPage();
  }
}

Widget _dnsSettingsApp({
  required GlobalKey<_DnsSettingsHarnessState> harnessKey,
  required ProviderContainer container,
}) {
  return UncontrolledProviderScope(
    container: container,
    child: MaterialApp(
      locale: const Locale('en'),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: appLocalizationsDelegates,
      home: _DnsSettingsHarness(key: harnessKey),
    ),
  );
}

Finder _directResolverField() =>
    find.byKey(const ValueKey('dns-resolver-input'));

final _directTile = find.byKey(const ValueKey('dns-edit-direct'));
final _proxyTile = find.byKey(const ValueKey('dns-edit-proxy'));

void main() {
  testWidgets('shared DNS and Yandex presets belong to the direct DNS editor', (
    tester,
  ) async {
    final controller = AppSettingsController();
    final commands = AppSettingsCommands();
    final container = ProviderContainer(
      overrides: [
        appSettingsControllerProvider.overrideWithValue(controller),
        appSettingsCommandsProvider.overrideWithValue(commands),
      ],
    );
    addTearDown(container.dispose);
    commands.bindDnsHandlers(
      setDnsDirectPreset: controller.setDnsDirectPreset,
      setDnsDirectResolver: controller.setDnsDirectResolver,
      setDnsProxyPreset: (_) {},
      setDnsProxyResolver: (_) {},
      setDnsSecureOnly: (_) {},
      setDnsDirectThroughProxy: controller.setDnsDirectThroughProxy,
    );
    await tester.pumpWidget(
      _dnsSettingsApp(
        harnessKey: GlobalKey<_DnsSettingsHarnessState>(),
        container: container,
      ),
    );
    await tester.tap(_directTile);
    await tester.pumpAndSettle();
    expect(find.text('Yandex DNS'), findsOneWidget);
    expect(find.text('Yandex DoH'), findsOneWidget);
    await tester.tap(find.text('Yandex DoH'));
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(controller.dnsDirectPreset, 'yandex_doh');
    expect(controller.dnsDirectResolver, yandexDohResolver);

    await tester.tap(_directTile);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Yandex DNS'));
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(controller.dnsDirectPreset, defaultDnsDirectPreset);
    expect(controller.dnsDirectResolver, defaultDnsDirectResolver);

    controller.setDnsDirectThroughProxy(true);
    await tester.tap(_directTile);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ChoiceChip, 'Same as proxy DNS'));
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(controller.dnsDirectPreset, sharedProxyDnsPreset);
    expect(controller.dnsDirectResolver, sharedProxyDnsResolver);

    await tester.tap(_proxyTile);
    await tester.pumpAndSettle();
    expect(find.text('Yandex DNS'), findsNothing);
    expect(find.text('Yandex DoH'), findsNothing);
    expect(find.widgetWithText(ChoiceChip, 'Same as proxy DNS'), findsNothing);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tap(_directTile);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ChoiceChip, 'Device network'));
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(controller.dnsDirectResolver, 'device://network');
    expect(controller.dnsDirectThroughProxy, isFalse);
  });

  testWidgets('resolver help opens inline without changing the draft', (
    tester,
  ) async {
    final container = ProviderContainer(
      overrides: [
        appSettingsControllerProvider.overrideWithValue(
          AppSettingsController(),
        ),
        appSettingsCommandsProvider.overrideWithValue(AppSettingsCommands()),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      _dnsSettingsApp(
        harnessKey: GlobalKey<_DnsSettingsHarnessState>(),
        container: container,
      ),
    );
    final help = find.byTooltip('What is this DNS server for?');
    final directHelp = find.textContaining('sites that connect directly');
    final proxyHelp = find.textContaining('sites that use the proxy');

    await tester.tap(_directTile);
    await tester.pumpAndSettle();
    expect(directHelp, findsNothing);
    await tester.enterText(_directResolverField(), 'https://dns.example/query');
    await tester.tap(help);
    await tester.pumpAndSettle();
    expect(directHelp, findsOneWidget);
    expect(proxyHelp, findsNothing);
    expect(
      tester.widget<TextField>(_directResolverField()).controller!.text,
      'https://dns.example/query',
    );
    await tester.tap(help);
    await tester.pumpAndSettle();
    expect(directHelp, findsNothing);
    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    await tester.pumpAndSettle();

    await tester.tap(_proxyTile);
    await tester.pumpAndSettle();
    await tester.tap(help);
    await tester.pumpAndSettle();
    expect(directHelp, findsNothing);
    expect(proxyHelp, findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Fake IP is available in DNS with compatibility guard', (
    tester,
  ) async {
    final controller = AppSettingsController();
    final commands = AppSettingsCommands();
    final container = ProviderContainer(
      overrides: [
        appSettingsControllerProvider.overrideWithValue(controller),
        appSettingsCommandsProvider.overrideWithValue(commands),
      ],
    );
    addTearDown(container.dispose);
    commands.bindExperimentalHandlers(
      setExperimentalTcpFastOpen: (_) {},
      setExperimentalTcpMultiPath: (_) {},
      setExperimentalInterruptExistingConnections: (_) {},
      setExperimentalUrlTestStrictTolerance: (_) {},
      setExperimentalFakeIpEnabled: (value) => container
          .read(appSettingsProvider.notifier)
          .mutate((c) => c.setExperimentalFakeIpEnabled(value)),
      setTlsFragmentationMode: (_) {},
      setMemoryLimitEnabled: (_, {warningDismissed = false}) {},
    );
    await tester.pumpWidget(
      _dnsSettingsApp(
        harnessKey: GlobalKey<_DnsSettingsHarnessState>(),
        container: container,
      ),
    );
    await tester.pumpAndSettle();
    final tile = find.byKey(const ValueKey('dns-fake-ip'));
    await tester.scrollUntilVisible(tile, 300);
    expect(tester.widget<SwitchListTile>(tile).onChanged, isNotNull);
    await tester.tap(tile);
    await tester.pumpAndSettle();
    expect(controller.experimentalFakeIpEnabled, isTrue);
    container
        .read(appSettingsProvider.notifier)
        .mutate((c) => c.setSplitRoutingMode(SplitRoutingMode.proxySelected));
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(tile).onChanged, isNull);
    expect(controller.experimentalFakeIpEnabled, isFalse);
  });
  testWidgets('restored system proxy DNS shows a repair explanation', (
    tester,
  ) async {
    final controller = AppSettingsController()
      ..dnsProxyPreset = 'device'
      ..dnsProxyResolver = 'device://network';
    final container = ProviderContainer(
      overrides: [
        appSettingsControllerProvider.overrideWithValue(controller),
        appSettingsCommandsProvider.overrideWithValue(AppSettingsCommands()),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      _dnsSettingsApp(
        harnessKey: GlobalKey<_DnsSettingsHarnessState>(),
        container: container,
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.textContaining('System DNS cannot be sent through a proxy'),
      findsOneWidget,
    );
    await tester.tap(find.byIcon(Icons.shield_rounded));
    await tester.pumpAndSettle();
    expect(find.text('Cloudflare DoT'), findsOneWidget);
    expect(find.widgetWithText(ChoiceChip, 'Device network'), findsNothing);
  });

  testWidgets('system DNS disables proxy detour with an explanation', (
    tester,
  ) async {
    final controller = AppSettingsController()
      ..dnsDirectPreset = 'device'
      ..dnsDirectResolver = 'device://network';
    final container = ProviderContainer(
      overrides: [
        appSettingsControllerProvider.overrideWithValue(controller),
        appSettingsCommandsProvider.overrideWithValue(AppSettingsCommands()),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      _dnsSettingsApp(
        harnessKey: GlobalKey<_DnsSettingsHarnessState>(),
        container: container,
      ),
    );
    await tester.pumpAndSettle();
    final switches = tester.widgetList<SwitchListTile>(
      find.byType(SwitchListTile),
    );
    expect(
      switches
          .firstWhere(
            (tile) =>
                (tile.title as Text).data ==
                'Send direct DNS queries through the proxy',
          )
          .onChanged,
      isNull,
    );
    expect(
      find.textContaining('System DNS cannot be sent through a proxy'),
      findsOneWidget,
    );
    await tester.tap(find.byIcon(Icons.shield_rounded));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(ChoiceChip, 'Device network'), findsNothing);
  });

  testWidgets('DNS selectors use shared settings title styling', (
    tester,
  ) async {
    final container = ProviderContainer(
      overrides: [
        appSettingsControllerProvider.overrideWithValue(
          AppSettingsController(),
        ),
        appSettingsCommandsProvider.overrideWithValue(AppSettingsCommands()),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      _dnsSettingsApp(
        harnessKey: GlobalKey<_DnsSettingsHarnessState>(),
        container: container,
      ),
    );
    await tester.pumpAndSettle();

    final resolver = find.text('DNS for direct traffic').first;
    final title = tester.widget<RichText>(
      find.descendant(of: resolver, matching: find.byType(RichText)),
    );
    expect(title.text.style?.fontSize, 16);
    expect(title.text.style?.fontWeight, FontWeight.w700);
    expect(tester.takeException(), isNull);
  });

  testWidgets('DNS switches use shared settings title styling', (tester) async {
    final container = ProviderContainer(
      overrides: [
        appSettingsControllerProvider.overrideWithValue(
          AppSettingsController(),
        ),
        appSettingsCommandsProvider.overrideWithValue(AppSettingsCommands()),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      _dnsSettingsApp(
        harnessKey: GlobalKey<_DnsSettingsHarnessState>(),
        container: container,
      ),
    );
    await tester.pumpAndSettle();

    final secureOnly = find.text('Use only encrypted DNS');
    await tester.ensureVisible(secureOnly);
    await tester.pumpAndSettle();
    final renderedTitle = tester.widget<RichText>(
      find.descendant(of: secureOnly, matching: find.byType(RichText)),
    );
    expect(renderedTitle.text.style?.fontSize, 16);
    expect(renderedTitle.text.style?.fontWeight, FontWeight.w700);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'DNS draft survives parent rebuild, validates, saves or dismisses without writing',
    (tester) async {
      final harnessKey = GlobalKey<_DnsSettingsHarnessState>();
      final controller = AppSettingsController()
        ..dnsDirectPreset = 'custom'
        ..dnsDirectResolver = 'udp://1.1.1.1'
        ..dnsProxyPreset = 'device'
        ..dnsProxyResolver = 'device://network';
      final commands = AppSettingsCommands();
      final container = ProviderContainer(
        overrides: [
          appSettingsControllerProvider.overrideWithValue(controller),
          appSettingsCommandsProvider.overrideWithValue(commands),
        ],
      );
      addTearDown(container.dispose);

      int directResolverChanges = 0;
      commands.bindDnsHandlers(
        setDnsDirectPreset: (value) {
          container
              .read(appSettingsProvider.notifier)
              .mutate((c) => c.setDnsDirectPreset(value));
        },
        setDnsDirectResolver: (value) {
          directResolverChanges++;
          container
              .read(appSettingsProvider.notifier)
              .mutate((c) => c.setDnsDirectResolver(value));
        },
        setDnsProxyPreset: (value) {
          container
              .read(appSettingsProvider.notifier)
              .mutate((c) => c.setDnsProxyPreset(value));
        },
        setDnsProxyResolver: (value) {
          container
              .read(appSettingsProvider.notifier)
              .mutate((c) => c.setDnsProxyResolver(value));
        },
        setDnsSecureOnly: (value) {
          container
              .read(appSettingsProvider.notifier)
              .mutate((c) => c.setDnsSecureOnly(value));
        },
        setDnsDirectThroughProxy: (value) {
          container
              .read(appSettingsProvider.notifier)
              .mutate((c) => c.setDnsDirectThroughProxy(value));
        },
      );

      await tester.pumpWidget(
        _dnsSettingsApp(harnessKey: harnessKey, container: container),
      );

      expect(tester.widget<ListTile>(_proxyTile).onTap, isNotNull);
      await tester.tap(_directTile);
      await tester.pumpAndSettle();
      final field = _directResolverField();
      expect(field, findsOneWidget);

      await tester.tap(field);
      await tester.enterText(field, '8.8.8.8');
      harnessKey.currentState!.rebuildForTrafficTick();
      await tester.pump();

      expect(tester.widget<TextField>(field).controller!.text, '8.8.8.8');
      expect(directResolverChanges, 0);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      expect(directResolverChanges, 0);

      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(controller.dnsDirectResolver, 'udp://8.8.8.8');
      expect(directResolverChanges, 1);

      await tester.tap(_directTile);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cloudflare DoT'));
      expect(directResolverChanges, 1);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(controller.dnsDirectResolver, 'udp://8.8.8.8');

      await tester.tap(_directTile);
      await tester.pumpAndSettle();
      await tester.enterText(field, 'https://');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Enter a DNS address'), findsOneWidget);
      expect(directResolverChanges, 1);
      await tester.tap(find.text('Cloudflare DoT'));
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(controller.dnsDirectPreset, 'cloudflare_dot');
      expect(controller.dnsDirectResolver, defaultSecureDnsDirectResolver);
    },
  );

  testWidgets('secure DNS hides plaintext resolver presets', (tester) async {
    final harnessKey = GlobalKey<_DnsSettingsHarnessState>();
    final controller = AppSettingsController()
      ..dnsDirectPreset = 'cloudflare'
      ..dnsDirectResolver = 'udp://1.1.1.1'
      ..dnsProxyPreset = 'cloudflare'
      ..dnsProxyResolver = 'udp://1.1.1.1';
    final commands = AppSettingsCommands();
    final container = ProviderContainer(
      overrides: [
        appSettingsControllerProvider.overrideWithValue(controller),
        appSettingsCommandsProvider.overrideWithValue(commands),
      ],
    );
    addTearDown(container.dispose);

    commands.bindDnsHandlers(
      setDnsDirectPreset: (value) {
        container
            .read(appSettingsProvider.notifier)
            .mutate((c) => c.setDnsDirectPreset(value));
      },
      setDnsDirectResolver: (value) {
        container
            .read(appSettingsProvider.notifier)
            .mutate((c) => c.setDnsDirectResolver(value));
      },
      setDnsProxyPreset: (value) {
        container
            .read(appSettingsProvider.notifier)
            .mutate((c) => c.setDnsProxyPreset(value));
      },
      setDnsProxyResolver: (value) {
        container
            .read(appSettingsProvider.notifier)
            .mutate((c) => c.setDnsProxyResolver(value));
      },
      setDnsSecureOnly: (value) {
        container
            .read(appSettingsProvider.notifier)
            .mutate((c) => c.setDnsSecureOnly(value));
      },
      setDnsDirectThroughProxy: (value) {
        container
            .read(appSettingsProvider.notifier)
            .mutate((c) => c.setDnsDirectThroughProxy(value));
      },
    );

    await tester.pumpWidget(
      _dnsSettingsApp(harnessKey: harnessKey, container: container),
    );

    final secureOnly = find.text('Use only encrypted DNS');
    await tester.ensureVisible(secureOnly);
    await tester.tap(secureOnly);
    await tester.pumpAndSettle();
    expect(
      container.read(appSettingsProvider).controller.dnsSecureOnly,
      isTrue,
    );

    await tester.drag(find.byType(ListView), const Offset(0, 1000));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.bolt_rounded));
    await tester.pumpAndSettle();

    expect(find.text('Cloudflare DoT'), findsOneWidget);
    expect(find.text('Cloudflare 1.1.1.1'), findsNothing);
    expect(find.widgetWithText(ChoiceChip, 'Device network'), findsNothing);
    await tester.enterText(_directResolverField(), '8.8.8.8');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Enter a DoH'), findsOneWidget);
    expect(controller.dnsDirectResolver, defaultSecureDnsDirectResolver);
  });
}
