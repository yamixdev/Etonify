import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:material_ui/material_ui.dart';
import 'package:meow_client/app/app.dart';
import 'package:meow_client/app/app_settings_controller.dart';
import 'package:meow_client/app/providers/app_dependency_providers.dart';
import 'package:meow_client/app/providers/subscription_catalog_provider.dart';
import 'package:meow_client/app/providers/vpn_lifecycle_commands_provider.dart';
import 'package:meow_client/data/local/app_settings_store.dart';
import 'package:meow_client/data/subscription/subscription_store.dart';
import 'package:meow_client/features/home/home_page.dart';
import 'package:meow_client/features/home/traffic_dashboard_page.dart';
import 'package:meow_client/features/proxies/proxies_page.dart';
import 'package:meow_client/logging/app_log_store.dart';
import 'package:meow_client/models/proxy_exclusion_rules.dart';
import 'package:meow_client/models/subscription.dart';
import 'package:meow_client/models/xray_provider_profile.dart';
import 'package:meow_client/singbox/libbox_capabilities.dart';
import 'package:meow_client/singbox/singbox_runtime.dart';

import 'support/windows_storage_fixture.dart';

const _subscription = Subscription(
  id: 'external-stop',
  name: 'Test profile',
  url: '',
  selectedProxyTag: 'test',
  outbounds: [
    Outbound(
      tag: 'test',
      name: 'Test server',
      config: {'type': 'socks', 'server': '192.0.2.1', 'server_port': 1080},
    ),
  ],
);

enum _ReloadFailure { invalidRoute, staging, allExcluded }

class _Runtime extends Fake implements SingboxRuntime {
  final controller = StreamController<Map<String, dynamic>>.broadcast();
  var running = true;
  var startCalls = 0;
  var stopCalls = 0;
  var externalStopRevision = 0;
  var stateRevision = 1;
  var runtimeGeneration = 1;
  var prepareCalls = 0;
  var prepareStartupPingCalls = 0;
  var statusCalls = 0;
  var networkCalls = 0;
  bool legacyCore = false;
  final urlTestRequests = <(String, List<String>)>[];
  String? configPath;
  bool rejectExclusions = false;
  final exclusionCalls = <(List<String>, int)>[];
  @override
  Future<void> setUrlTestExcludedOutbounds({
    required List<String> tags,
    required int runtimeGeneration,
  }) async {
    exclusionCalls.add((List.of(tags), runtimeGeneration));
    if (rejectExclusions) throw StateError('native policy rejected');
  }

  Completer<bool>? prepareGate;
  Completer<void>? stopGate;
  Completer<Map<String, dynamic>>? statusGate;
  Completer<NetworkInterfaceSnapshot>? networkGate;
  Map<String, dynamic> externalIpInfo = {};
  NetworkInterfaceSnapshot network = const NetworkInterfaceSnapshot(
    available: true,
    interfaceName: 'wlan0',
    interfaceIndex: 1,
    generation: 1,
    reason: 'test',
    updatedAtMillis: 1,
  );

  @override
  Future<Map<String, dynamic>> lookupOutboundExternalInfo({
    required String outboundTag,
  }) async => externalIpInfo;

  Map<String, dynamic> snapshot() => {
    'running': running,
    'mode': running ? 'vpn' : '',
    'runtimeGeneration': running ? runtimeGeneration : 0,
    'externalStopRevision': externalStopRevision,
    'runtimeStateRevision': stateRevision,
    'runtimeIntentFresh': running,
    'activeRuntimeOwner': running,
    'recordedServiceAlive': running,
  };

  void stopFromNotification() {
    running = false;
    externalStopRevision++;
    stateRevision++;
    controller.add({'type': 'state', ...snapshot()});
  }

  @override
  Stream<Map<String, dynamic>> get events => controller.stream;
  @override
  Future<Map<String, dynamic>> status() async {
    statusCalls++;
    return statusGate == null ? snapshot() : statusGate!.future;
  }

  @override
  Future<AppVersionInfo> getAppVersionInfo() async => const AppVersionInfo(
    packageName: 'test',
    versionName: '0.3.9',
    versionCode: 39,
  );
  @override
  Future<LibboxCapabilities> getCoreCapabilities() async => legacyCore
      ? LibboxCapabilities.bundledLegacy
      : LibboxCapabilities.parseOrLegacy('''{
        "api_version":4,"core_version":"1.15.0","tun_stacks":["native","system"],
        "supports_url_test_handoff":true,"supports_group_url_test_sessions":true,
        "supports_targeted_url_test":true,
        "supports_url_test_concurrency":true,"supports_url_test_timeout":true,
        "supports_url_test_delta_stream":true,"supports_url_test_session_status":true,
        "url_test_completion_model":"session_events"
      }''');

  @override
  Future<void> urlTest({
    required String groupTag,
    String targetOutboundTag = '',
    String priorityOutboundTag = '',
    String excludeOutboundTag = '',
    String url = '',
    int timeoutMillis = 3000,
    int concurrency = 0,
    int deadlineMillis = 10000,
    bool force = true,
    String mode = 'background',
    List<String> includeOutboundTags = const [],
    String logicalSessionId = '',
    int physicalNetworkEpoch = 0,
    int startupLeaseToken = 0,
  }) async {
    urlTestRequests.add((targetOutboundTag, List.of(includeOutboundTags)));
  }

  @override
  Future<bool> prepareVpn({required bool requiresVpn}) async {
    prepareCalls++;
    return prepareGate == null ? false : prepareGate!.future;
  }

  @override
  Future<NetworkInterfaceSnapshot> getNetworkInterfaceState() async {
    networkCalls++;
    return networkGate == null ? network : networkGate!.future;
  }

  @override
  Future<void> start({
    required String config,
    required bool useVpn,
    int? expectedExternalStopRevision,
  }) async {
    if (expectedExternalStopRevision != null &&
        expectedExternalStopRevision != externalStopRevision) {
      throw StateError('stale external stop revision');
    }
    startCalls++;
    running = true;
    runtimeGeneration++;
    stateRevision++;
    controller.add({'type': 'state', ...snapshot()});
  }

  @override
  Future<void> startPrepared({
    required bool useVpn,
    int? expectedExternalStopRevision,
  }) => start(
    config: '',
    useVpn: useVpn,
    expectedExternalStopRevision: expectedExternalStopRevision,
  );
  @override
  Future<void> stop({String reason = 'unspecified'}) async {
    stopCalls++;
    await stopGate?.future;
    running = false;
    stateRevision++;
    controller.add({'type': 'state', ...snapshot()});
  }

  @override
  Future<Map<String, dynamic>> prepareStartupUrlTest({
    required int runtimeGeneration,
    required List<String> coveredTags,
  }) async {
    prepareStartupPingCalls++;
    return {};
  }

  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName == #getRuntimeFlags) {
      return Future.value(const RuntimeFlags());
    }
    if (invocation.memberName == #getCoreVersion) {
      return Future<String?>.value('1.15.0');
    }
    if (invocation.memberName == #getConfigPath) {
      return Future<String?>.value(configPath);
    }
    if ([
      #querySelectedOutbounds,
      #lookupOutboundExternalInfo,
      #getPerformanceSnapshot,
      #getPlatformDeviceInfo,
      #getSubscriptionRequestDeviceInfo,
    ].contains(invocation.memberName)) {
      return Future.value(<String, dynamic>{});
    }
    if ([
      #vpnPermissionGranted,
      #ensureNotificationPermission,
    ].contains(invocation.memberName)) {
      return Future.value(true);
    }
    return Future<void>.value();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  late _Runtime runtime;
  setUp(() async {
    runtime = _Runtime();
    for (final name in [
      'meow_client/deep_links',
      'meow_client/deep_link_events',
    ]) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(MethodChannel(name), (_) async => null);
    }
    directory = await Directory.systemTemp.createTemp('etonify-external-stop-');
    await bootstrapWindowsStorageFixture(directory);
    Hive.init(directory.path);
    await SubscriptionStore.init();
    await SubscriptionStore.save(_subscription);
  });
  tearDown(() async {
    await runtime.controller.close();
    await SubscriptionStore.close();
    await Hive.close();
    await directory.delete(recursive: true);
    for (final name in [
      'meow_client/deep_links',
      'meow_client/deep_link_events',
    ]) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(MethodChannel(name), null);
    }
  });

  Future<void> checkRejectedSubscriptionUpdate(
    WidgetTester tester, {
    required _ReloadFailure failure,
    bool stopFromNotification = false,
  }) async {
    final invalidRoute = failure == _ReloadFailure.invalidRoute;
    Future<void> pumpUntil(bool Function() condition) async {
      for (var attempt = 0; attempt < 30 && !condition(); attempt++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 35)),
        );
        await tester.pump(const Duration(milliseconds: 250));
      }
      expect(condition(), isTrue);
    }

    runtime.configPath = '${directory.path}/runtime-config.json';
    if (failure == _ReloadFailure.staging) {
      final blockedDirectory = File('${directory.path}/blocked-config-path');
      blockedDirectory.writeAsStringSync('Cannot use a file as a directory.');
      runtime.configPath = '${blockedDirectory.path}/runtime-config.json';
    }
    AppLogStore.clear();
    final state = AppSettingsController()
        .toState(
          onboardingCompleted: true,
          acceptedLegalVersion: '0.2.1',
          acceptedLegalAtMillis: 1,
          activeProfileId: _subscription.id,
          selectedProxyTag: 'test',
        )
        .copyWith(
          proxyExclusionsByProfile: {
            if (failure == _ReloadFailure.allExcluded)
              _subscription.id: ProxyExclusionRules(
                conditions: [ProxyExclusionCondition(country: 'DE')],
              ),
          },
          localeCode: 'en',
          autoConnectOnLaunch: false,
          autoCheckServers: false,
          autoCheckNoticeAcknowledged: true,
          hwidDefaultNoticeShown: true,
          homeNavigationMode: HomeNavigationMode.tabs,
        );
    final container = ProviderContainer(
      overrides: [singboxRuntimeProvider.overrideWithValue(runtime)],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MeowClient(store: MemoryAppSettingsStore(state)),
      ),
    );
    await tester.pumpAndSettle();
    final liveProfile = (await tester.runAsync(
      () => SubscriptionStore.get(_subscription.id),
    ))!;
    container
        .read(subscriptionCatalogProvider.notifier)
        .replace(
          subscriptions: [liveProfile],
          activeProfileId: liveProfile.id,
          selectedProxyTag: 'test',
        );
    runtime.stateRevision++;
    runtime.controller.add({'type': 'state', ...runtime.snapshot()});
    await tester.pumpAndSettle();
    tester.widget<HomePage>(find.byType(HomePage)).actions.openProxies!();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    final reload = tester
        .widget<ProxiesPage>(find.byType(ProxiesPage))
        .onLocalListChanged!;

    final refreshedTag = invalidRoute ? 'provider' : 'new-server';
    await tester.runAsync(
      () => SubscriptionStore.save(
        liveProfile.copyWith(
          selectedProxyTag: refreshedTag,
          outbounds: const [
            Outbound(
              tag: 'new-server',
              name: 'Updated server',
              info: OutboundInfo(country: 'DE'),
              config: {
                'type': 'socks',
                'server': '192.0.2.2',
                'server_port': 1080,
              },
            ),
          ],
          groups: [
            if (invalidRoute)
              const SubscriptionGroup(
                tag: 'provider',
                name: 'Updated provider route',
                outboundTags: ['new-server'],
                config: {
                  xrayProfileKey: true,
                  xrayProfileUnsupportedKey:
                      'unsupported Xray loopback fallback',
                },
              ),
          ],
        ),
      ),
    );
    reload(liveProfile.id);
    bool refreshRejected() => AppLogStore.entries.value.any(
      (entry) =>
          entry.message.contains('No usable provider route') ||
          entry.message.contains(
            'Failed to build or validate config reason=subscriptions reloaded',
          ) ||
          entry.message.contains(
            'keeping the active subscription until disconnect',
          ),
    );
    await pumpUntil(
      () =>
          refreshRejected() &&
          !tester
              .widget<HomePage>(find.byType(HomePage, skipOffstage: false))
              .connecting,
    );
    final catalog = container.read(subscriptionCatalogProvider);
    expect(catalog.activeSubscription!.outbounds.map((node) => node.tag), [
      'test',
    ]);
    expect(catalog.selectedProxyTag, 'test');
    expect(runtime.stopCalls, 0);
    expect(runtime.startCalls, 0);
    expect(
      SubscriptionStore.getMetadata(liveProfile.id)!.selectedProxyTag,
      refreshedTag,
    );

    if (stopFromNotification) {
      runtime.stopFromNotification();
    } else {
      tester
          .widget<HomePage>(find.byType(HomePage, skipOffstage: false))
          .onToggleConnection();
    }
    await pumpUntil(
      () =>
          container
              .read(subscriptionCatalogProvider)
              .activeSubscription
              ?.outbounds
              .firstOrNull
              ?.tag ==
          'new-server',
    );
    expect(runtime.running, isFalse);
    expect(
      container
          .read(subscriptionCatalogProvider)
          .activeSubscription!
          .outbounds
          .single
          .tag,
      'new-server',
    );
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 16));
    var storageClosed = false;
    unawaited(SubscriptionStore.close().then((_) => storageClosed = true));
    await pumpUntil(() => storageClosed);
  }

  testWidgets(
    'a rejected subscription update keeps the live server catalog',
    (tester) => checkRejectedSubscriptionUpdate(
      tester,
      failure: _ReloadFailure.invalidRoute,
    ),
  );
  testWidgets(
    'a subscription update that fails to stage keeps the live server catalog',
    (tester) => checkRejectedSubscriptionUpdate(
      tester,
      failure: _ReloadFailure.staging,
    ),
  );
  for (final external in [false, true]) {
    testWidgets(
      'all-excluded update is loaded after disconnect (notification=$external)',
      (tester) => checkRejectedSubscriptionUpdate(
        tester,
        failure: _ReloadFailure.allExcluded,
        stopFromNotification: external,
      ),
    );
  }

  Future<ProviderContainer> pumpOfflineHome(WidgetTester tester) async {
    runtime.running = false;
    final state = AppSettingsController()
        .toState(
          onboardingCompleted: true,
          acceptedLegalVersion: '0.2.1',
          acceptedLegalAtMillis: 1,
          activeProfileId: _subscription.id,
          selectedProxyTag: _subscription.selectedProxyTag,
        )
        .copyWith(
          localeCode: 'en',
          autoConnectOnLaunch: false,
          autoCheckNoticeAcknowledged: true,
          hwidDefaultNoticeShown: true,
          homeNavigationMode: HomeNavigationMode.tabs,
        );
    final container = ProviderContainer(
      overrides: [singboxRuntimeProvider.overrideWithValue(runtime)],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MeowClient(store: MemoryAppSettingsStore(state)),
      ),
    );
    await tester.pumpAndSettle();
    return container;
  }

  testWidgets('home refresh follows enabled sources in a file profile', (
    tester,
  ) async {
    final container = await pumpOfflineHome(tester);
    final local = _subscription.copyWith(url: 'meow-file://config.txt');
    final remote = SubscriptionSource(
      id: 'remote',
      snapshot: _subscription.copyWith(url: 'https://example.test/profile'),
    );
    for (final enabled in [true, false]) {
      final mixed = local.copyWith(
        disableAutoUpdate: true,
        sources: [
          ...local.effectiveSources,
          remote.copyWith(enabled: enabled),
        ],
      );
      container
          .read(subscriptionCatalogProvider.notifier)
          .replace(
            subscriptions: [mixed],
            activeProfileId: mixed.id,
            selectedProxyTag: mixed.selectedProxyTag,
          );
      await tester.pumpAndSettle();
      final home = tester.widget<HomePage>(find.byType(HomePage));
      expect(home.actions.refreshActiveSubscription != null, enabled);
    }
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 16));
  });

  testWidgets('a stale pin request shows a notice instead of throwing', (
    tester,
  ) async {
    final container = await pumpOfflineHome(tester);
    container
        .read(subscriptionCatalogProvider.notifier)
        .replace(
          subscriptions: [_subscription],
          activeProfileId: _subscription.id,
          selectedProxyTag: _subscription.selectedProxyTag,
        );
    await tester.pumpAndSettle();
    final home = tester.widget<HomePage>(find.byType(HomePage));
    home.actions.openProxies!();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    final proxies = tester.widget<ProxiesPage>(find.byType(ProxiesPage));

    expect(
      await proxies.onProxyPinChanged!('removed-by-refresh', true),
      isFalse,
    );
    await tester.pump();
    expect(
      find.text('Could not save the pin. The server may have changed.'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 16));
  });

  for (final rejectedDuringBuild in [false, true]) {
    testWidgets(
      'unusable provider offers manual selection '
      '${rejectedDuringBuild ? 'after building the config' : 'before VPN setup'}',
      (tester) async {
        final group = SubscriptionGroup(
          tag: 'provider',
          name: 'Provider auto',
          outboundTags: ['test'],
          config: {
            xrayProfileKey: true,
            if (!rejectedDuringBuild)
              xrayProfileUnsupportedKey: 'unsupported domain route data',
            xrayProfileDefaultKey: rejectedDuringBuild
                ? 'empty-balancer'
                : 'test',
          },
        );
        final subscription = _subscription.copyWith(
          groups: [
            group,
            if (rejectedDuringBuild)
              const SubscriptionGroup(
                tag: 'empty-balancer',
                name: 'Empty balancer',
                type: 'leastping',
                outboundTags: [],
                config: {xrayProfileBalancerKey: true, '_group_only': true},
              ),
          ],
          selectedProxyTag: group.tag,
        );
        runtime.running = false;
        runtime.prepareGate = Completer<bool>()..complete(true);
        final state = AppSettingsController()
            .toState(
              onboardingCompleted: true,
              acceptedLegalVersion: '0.2.1',
              acceptedLegalAtMillis: 1,
              activeProfileId: subscription.id,
              selectedProxyTag: group.tag,
            )
            .copyWith(
              localeCode: 'en',
              autoConnectOnLaunch: false,
              autoCheckNoticeAcknowledged: true,
              hwidDefaultNoticeShown: true,
              homeNavigationMode: HomeNavigationMode.tabs,
            );
        final container = ProviderContainer(
          overrides: [singboxRuntimeProvider.overrideWithValue(runtime)],
        );
        addTearDown(container.dispose);
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MeowClient(store: MemoryAppSettingsStore(state)),
          ),
        );
        await tester.pumpAndSettle();
        container
            .read(subscriptionCatalogProvider.notifier)
            .replace(
              subscriptions: [subscription],
              activeProfileId: subscription.id,
              selectedProxyTag: group.tag,
            );
        await tester.pumpAndSettle();

        Future<void> start() => container
            .read(vpnLifecycleCommandsProvider)
            .toggle(source: 'test.provider_start');
        final picker = find.byType(AlertDialog);
        Future<void> pumpUntil(bool Function() condition) async {
          for (var i = 0; i < 150 && !condition(); i++) {
            await tester.pump(const Duration(milliseconds: 250));
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 20)),
            );
          }
          expect(
            condition(),
            isTrue,
            reason: AppLogStore.entries.value.reversed
                .take(20)
                .map((entry) => '${entry.title}: ${entry.message}')
                .join('\n'),
          );
          await tester.pump(const Duration(milliseconds: 250));
        }

        var cancelled = false;
        unawaited(start().then((_) => cancelled = true));
        await pumpUntil(() => picker.evaluate().isNotEmpty);
        expect(
          find.descendant(of: picker, matching: find.text('Provider auto')),
          findsOneWidget,
        );
        final preflightCalls = rejectedDuringBuild ? 1 : 0;
        expect(runtime.prepareCalls, preflightCalls);
        await tester.tap(
          find.descendant(of: picker, matching: find.text('Cancel')),
        );
        await pumpUntil(() => cancelled && picker.evaluate().isEmpty);
        expect(
          container.read(subscriptionCatalogProvider).selectedProxyTag,
          group.tag,
        );

        if (!rejectedDuringBuild) {
          tester.widget<HomePage>(find.byType(HomePage)).actions.openProxies!();
          final profileRow = find
              .descendant(
                of: find.byType(ProxiesPage),
                matching: find.text('Provider auto'),
              )
              .hitTestable();
          await pumpUntil(() => profileRow.evaluate().isNotEmpty);
          await tester.tap(profileRow.last);
          await pumpUntil(() => picker.evaluate().isNotEmpty);
          expect(runtime.prepareCalls, 0);
          await tester.tap(
            find.descendant(of: picker, matching: find.text('Cancel')),
          );
          await pumpUntil(() => picker.evaluate().isEmpty);
        }

        var confirmed = false;
        unawaited(start().then((_) => confirmed = true));
        final node = find.descendant(
          of: picker,
          matching: find.text('Test server'),
        );
        await pumpUntil(() => node.evaluate().isNotEmpty);
        await tester.tap(node);
        await pumpUntil(() => confirmed);
        expect(runtime.prepareCalls, preflightCalls + 1);
        expect(runtime.startCalls, 1);
        expect(
          container.read(subscriptionCatalogProvider).selectedProxyTag,
          'test',
        );
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(seconds: 16));
        var storageClosed = false;
        unawaited(SubscriptionStore.close().then((_) => storageClosed = true));
        await pumpUntil(() => storageClosed);
      },
    );
  }

  for (final (scenario, legacy, changeSelection) in [
    ('checks exactly the selected proxy', false, false),
    ('never requests a whole profile on a legacy core', true, false),
    (
      'ignores the old tap when selection changes during readiness',
      false,
      true,
    ),
  ]) {
    testWidgets('home manual ping $scenario', (tester) async {
      runtime.legacyCore = legacy;
      final profile = changeSelection
          ? _subscription.copyWith(
              outbounds: [
                ..._subscription.outbounds,
                const Outbound(
                  tag: 'other',
                  name: 'Other',
                  config: {
                    'type': 'socks',
                    'server': '192.0.2.2',
                    'server_port': 1080,
                  },
                ),
              ],
            )
          : _subscription;
      final settings = AppSettingsController()
          .toState(
            onboardingCompleted: true,
            acceptedLegalVersion: '0.2.1',
            acceptedLegalAtMillis: 1,
            activeProfileId: _subscription.id,
            selectedProxyTag: 'test',
          )
          .copyWith(
            localeCode: 'en',
            autoConnectOnLaunch: false,
            autoCheckServers: false,
            autoCheckNoticeAcknowledged: true,
            hwidDefaultNoticeShown: true,
          );
      final container = ProviderContainer(
        overrides: [singboxRuntimeProvider.overrideWithValue(runtime)],
      );
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(seconds: 16));
        container.dispose();
      });
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MeowClient(store: MemoryAppSettingsStore(settings)),
        ),
      );
      await tester.pumpAndSettle();
      container
          .read(subscriptionCatalogProvider.notifier)
          .replace(
            subscriptions: [profile],
            activeProfileId: _subscription.id,
            selectedProxyTag: 'test',
          );
      await tester.pumpAndSettle();
      runtime.stateRevision++;
      runtime.controller.add({'type': 'state', ...runtime.snapshot()});
      await tester.pump();
      runtime.controller.add({
        'type': 'network',
        'reason': 'default_interface',
        'networkGeneration': 1,
        'interfaceName': 'wlan0',
        'interfaceIndex': 1,
      });
      await tester.pump();
      final home = tester.widget<HomePage>(find.byType(HomePage));
      expect(home.connected, isTrue);
      if (changeSelection) {
        runtime.controller.add({
          'type': 'network',
          'reason': 'no_default_interface',
          'networkGeneration': 2,
        });
        await tester.pump();
        final queries = runtime.networkCalls;
        final gate = runtime.networkGate =
            Completer<NetworkInterfaceSnapshot>();
        home.actions.refreshLatency();
        await tester.pump();
        expect(runtime.networkCalls, greaterThan(queries));
        expect(runtime.urlTestRequests, isEmpty);
        container
            .read(subscriptionCatalogProvider.notifier)
            .selectProxy('other');
        gate.complete(runtime.network);
        await tester.pump();
        expect(runtime.urlTestRequests, isEmpty);
      }
      home.actions.refreshLatency();
      await tester.pump();
      if (legacy) {
        expect(runtime.urlTestRequests, isEmpty);
        expect(
          AppLogStore.entries.value.any(
            (entry) => entry.message == 'active targeted URLTest not supported',
          ),
          isTrue,
        );
      } else {
        final (target, members) = runtime.urlTestRequests.single;
        expect(target, changeSelection ? 'other' : 'test');
        expect(members, isEmpty);
      }
    });
  }

  for (final connected in [false, true]) {
    for (final hasEligible in [false, true]) {
      for (final rejected in [false, true]) {
        testWidgets(
          'live exclusion connected=$connected eligible=$hasEligible ${rejected ? 'rejection preserves saved policy' : 'keeps current connection and card'}',
          (tester) async {
            runtime.running = connected;
            final profile = hasEligible
                ? _subscription.copyWith(
                    outbounds: [
                      ..._subscription.outbounds,
                      const Outbound(
                        tag: 'other',
                        name: 'Other',
                        config: {
                          'type': 'socks',
                          'server': '192.0.2.2',
                          'server_port': 1080,
                        },
                      ),
                    ],
                  )
                : _subscription;
            await tester.runAsync(() => SubscriptionStore.save(profile));
            final cachedConfig = File('${directory.path}/runtime-config.json');
            cachedConfig.writeAsStringSync('{"old":true}');
            runtime.configPath = cachedConfig.path;
            runtime.rejectExclusions = rejected;
            final state = AppSettingsController()
                .toState(
                  onboardingCompleted: true,
                  acceptedLegalVersion: '0.2.1',
                  acceptedLegalAtMillis: 1,
                  activeProfileId: _subscription.id,
                  selectedProxyTag: 'test',
                )
                .copyWith(
                  localeCode: 'en',
                  autoConnectOnLaunch: false,
                  autoCheckServers: false,
                  autoCheckNoticeAcknowledged: true,
                  hwidDefaultNoticeShown: true,
                  homeNavigationMode: HomeNavigationMode.tabs,
                );
            final store = MemoryAppSettingsStore(state);
            final container = ProviderContainer(
              overrides: [singboxRuntimeProvider.overrideWithValue(runtime)],
            );
            addTearDown(() async {
              await tester.pumpWidget(const SizedBox.shrink());
              await tester.pump(const Duration(seconds: 16));
              container.dispose();
            });
            await tester.pumpWidget(
              UncontrolledProviderScope(
                container: container,
                child: MeowClient(store: store),
              ),
            );
            await tester.pumpAndSettle();
            container
                .read(subscriptionCatalogProvider.notifier)
                .replace(
                  subscriptions: [profile],
                  activeProfileId: _subscription.id,
                  selectedProxyTag: 'test',
                );
            await tester.pumpAndSettle();
            runtime.stateRevision++;
            runtime.controller.add({'type': 'state', ...runtime.snapshot()});
            await tester.pump();
            runtime.controller.add({
              'type': 'network',
              'reason': 'default_interface',
              'networkGeneration': 1,
              'interfaceName': 'wlan0',
              'interfaceIndex': 1,
            });
            await tester.pump();
            runtime.controller.add({
              'type': 'groups',
              'runtimeGeneration': 1,
              'networkGeneration': 1,
              'groups': [
                {
                  'tag': 'select',
                  'selected': 'test',
                  'items': [
                    {'tag': 'test', 'type': 'socks'},
                  ],
                },
              ],
            });
            await tester.pump();
            tester
                .widget<HomePage>(find.byType(HomePage))
                .actions
                .openProxies!();
            await tester.pump(const Duration(milliseconds: 350));
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 100)),
            );
            await tester.pump();
            tester
                .widget<ProxiesPage>(find.byType(ProxiesPage))
                .onEditExclusions!();
            for (
              var i = 0;
              i < 20 &&
                  find
                      .byKey(const ValueKey('proxy-exclusion-test'))
                      .evaluate()
                      .isEmpty;
              i++
            ) {
              await tester.runAsync(
                () => Future<void>.delayed(const Duration(milliseconds: 20)),
              );
              await tester.pump(const Duration(milliseconds: 50));
            }
            await tester.pump(const Duration(milliseconds: 350));
            await tester.tap(
              find.byKey(const ValueKey('proxy-exclusion-test')),
            );
            await tester.pump();
            await tester.tap(
              find.byKey(const ValueKey('proxy-exclusions-apply')),
            );
            await tester.pump(const Duration(milliseconds: 350));
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 100)),
            );
            await tester.pump();
            expect(runtime.exclusionCalls, hasLength(connected ? 1 : 0));
            if (connected) {
              expect(runtime.exclusionCalls.single.$1, ['test']);
              expect(runtime.exclusionCalls.single.$2, 1);
            }
            expect(runtime.running, connected);
            expect(runtime.startCalls, 0);
            expect(runtime.stopCalls, 0);
            if (!(rejected && connected)) {
              for (
                var i = 0;
                i < 100 &&
                    cachedConfig.existsSync() &&
                    cachedConfig.readAsStringSync() == '{"old":true}';
                i++
              ) {
                await tester.runAsync(
                  () => Future<void>.delayed(const Duration(milliseconds: 25)),
                );
                await tester.pump();
              }
            }
            if (rejected && connected) {
              expect(cachedConfig.readAsStringSync(), '{"old":true}');
            } else if (!hasEligible) {
              expect(
                cachedConfig.existsSync(),
                isFalse,
                reason:
                    'No eligible servers: tile must not reload stale policy',
              );
            } else {
              final config =
                  jsonDecode(cachedConfig.readAsStringSync())
                      as Map<String, dynamic>;
              expect(
                (config['experimental'] as Map)['url_test_excluded_tags'],
                ['test'],
              );
              final selector = (config['outbounds'] as List)
                  .cast<Map<String, dynamic>>()
                  .firstWhere((o) => o['tag'] == 'select');
              expect(selector['default'], isNot('test'));
            }
            final saved = await store.loadState();
            expect(
              saved.proxyExclusionsByProfile[_subscription.id]?.excludedTags ??
                  <String>{},
              rejected && connected ? isEmpty : {'test'},
            );
            final page = tester.widget<ProxiesPage>(find.byType(ProxiesPage));
            expect(page.hasProxyExclusions, !(rejected && connected));
            expect(page.selectedTag, 'test');
            expect(page.activeProxy?.tag, 'test');
            expect(page.connected, connected);
          },
        );
      }
    }
  }

  for (final queryOnly in [false, true]) {
    testWidgets(
      queryOnly
          ? 'open server details clear the exit IP on query-only network handover'
          : 'open server details clear the confirmed exit IP immediately on network loss',
      (tester) async {
        runtime.externalIpInfo = {'ip': '203.0.113.7', 'countryCode': 'SE'};
        final state = AppSettingsController()
            .toState(
              onboardingCompleted: true,
              acceptedLegalVersion: '0.2.1',
              acceptedLegalAtMillis: 1,
              activeProfileId: _subscription.id,
              selectedProxyTag: 'test',
            )
            .copyWith(
              localeCode: 'en',
              autoConnectOnLaunch: false,
              autoCheckServers: false,
              autoCheckNoticeAcknowledged: true,
              hwidDefaultNoticeShown: true,
            );
        final container = ProviderContainer(
          overrides: [singboxRuntimeProvider.overrideWithValue(runtime)],
        );
        addTearDown(() async {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump(const Duration(seconds: 16));
          container.dispose();
        });
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MeowClient(store: MemoryAppSettingsStore(state)),
          ),
        );
        await tester.pumpAndSettle();
        container
            .read(subscriptionCatalogProvider.notifier)
            .replace(
              subscriptions: [_subscription],
              activeProfileId: _subscription.id,
              selectedProxyTag: 'test',
            );
        await tester.pumpAndSettle();
        runtime.stateRevision++;
        runtime.controller.add({'type': 'state', ...runtime.snapshot()});
        await tester.pump();
        runtime.controller.add({
          'type': 'network',
          'reason': 'default_interface',
          'networkGeneration': 1,
          'interfaceName': 'wlan0',
          'interfaceIndex': 1,
        });
        await tester.pump();
        runtime.controller.add({
          'type': 'groups',
          'runtimeGeneration': 1,
          'networkGeneration': 1,
          'groups': [
            {
              'tag': 'select',
              'selected': 'test',
              'items': [
                {'tag': 'test', 'type': 'socks'},
              ],
            },
          ],
        });
        await tester.pump();
        tester
            .widget<HomePage>(find.byType(HomePage))
            .actions
            .refreshActiveProxyIp!();
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<HomePage>(find.byType(HomePage))
              .state
              .serverConnectionListenable!
              .value
              .exitIp,
          '203.0.113.7',
          reason: AppLogStore.entries.value
              .map((e) => '${e.title}: ${e.message}')
              .join('\n'),
        );
        tester
            .widget<HomePage>(find.byType(HomePage))
            .actions
            .openServerInfo!();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        final page = tester.widget<TrafficDashboardPage>(
          find.byType(TrafficDashboardPage),
        );
        final source = page.serverConnectionListenable!;
        final oldKey = source.value.key;
        expect(source.value.exitIp, '203.0.113.7');
        runtime.network = NetworkInterfaceSnapshot(
          available: queryOnly,
          interfaceName: queryOnly ? 'rmnet_data0' : '',
          interfaceIndex: queryOnly ? 2 : 0,
          generation: 2,
          reason: 'no_default_interface',
          updatedAtMillis: 2,
        );
        if (queryOnly) {
          tester
              .widget<HomePage>(find.byType(HomePage))
              .actions
              .refreshActiveProxyIp!();
        } else {
          runtime.controller.add({
            'type': 'network',
            'reason': 'no_default_interface',
            'networkGeneration': 2,
            'interfaceName': '',
            'interfaceIndex': 0,
          });
        }
        await tester.pump();
        await tester.pump();
        if (queryOnly) {
          await tester.pump(const Duration(milliseconds: 100));
          await tester.pumpAndSettle();
        }
        expect(source.value.exitIp, isEmpty);
        expect(source.value.key, isNot(oldKey));
        expect(source.value.connected, isTrue);
      },
    );
  }

  testWidgets('handover confirms groups received before the server status', (
    tester,
  ) async {
    final profile = _subscription.copyWith(
      id: 'handover-profile',
      outbounds: [
        ..._subscription.outbounds,
        const Outbound(
          tag: 'mobile',
          name: 'Mobile server',
          config: {'type': 'socks', 'server': '192.0.2.2', 'server_port': 1080},
        ),
      ],
    );
    final state = AppSettingsController()
        .toState(
          onboardingCompleted: true,
          acceptedLegalVersion: '0.2.1',
          acceptedLegalAtMillis: 1,
          activeProfileId: _subscription.id,
          selectedProxyTag: 'test',
        )
        .copyWith(
          localeCode: 'en',
          autoConnectOnLaunch: false,
          autoCheckServers: false,
          autoCheckNoticeAcknowledged: true,
          hwidDefaultNoticeShown: true,
        );
    final container = ProviderContainer(
      overrides: [singboxRuntimeProvider.overrideWithValue(runtime)],
    );
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 16));
      container.dispose();
    });
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MeowClient(store: MemoryAppSettingsStore(state)),
      ),
    );
    await tester.pumpAndSettle();
    container
        .read(subscriptionCatalogProvider.notifier)
        .replace(
          subscriptions: [profile],
          activeProfileId: profile.id,
          selectedProxyTag: 'test',
        );
    await tester.pumpAndSettle();

    Future<void> network(int generation, String name) async {
      runtime.network = NetworkInterfaceSnapshot(
        available: true,
        interfaceName: name,
        interfaceIndex: generation,
        generation: generation,
        reason: 'default_interface',
        updatedAtMillis: generation,
      );
      runtime.controller.add({
        'type': 'network',
        'reason': 'default_interface',
        'networkGeneration': generation,
        'interfaceName': name,
        'interfaceIndex': generation,
      });
      await tester.pump();
    }

    Future<void> groups(int networkGeneration, String tag) async {
      runtime.controller.add({
        'type': 'groups',
        'runtimeGeneration': runtime.runtimeGeneration,
        'networkGeneration': networkGeneration,
        'groups': [
          {'tag': 'select', 'selected': tag, 'items': <Map<String, String>>[]},
        ],
      });
      await tester.pump();
    }

    Future<void> selection(int networkGeneration, String tag) async {
      runtime.stateRevision++;
      runtime.controller.add({
        'type': 'state',
        ...runtime.snapshot(),
        'networkServerSelection': {
          'profileId': profile.id,
          'tag': tag,
          'networkGeneration': networkGeneration,
        },
      });
      await tester.pump();
    }

    String selected() =>
        container.read(subscriptionCatalogProvider).selectedProxyTag;
    bool diagnosticsReady(int networkGeneration, String tag) =>
        AppLogStore.entries.value.any(
          (entry) => entry.message.contains(
            'runtime diagnostics ready nativeGeneration=1 '
            'networkGeneration=$networkGeneration selected=$tag',
          ),
        );

    runtime.stateRevision++;
    runtime.controller.add({'type': 'state', ...runtime.snapshot()});
    await tester.pump();
    await network(1, 'wlan0');
    await groups(1, 'test');
    expect(selected(), 'test');
    expect(
      diagnosticsReady(1, 'test'),
      isTrue,
      reason: AppLogStore.entries.value
          .map((entry) => entry.message)
          .join('\n'),
    );

    await network(2, 'rmnet_data0');
    await groups(2, 'mobile');
    expect(selected(), 'test');
    expect(diagnosticsReady(2, 'mobile'), isFalse);
    await selection(2, 'mobile');
    expect(selected(), 'mobile');
    expect(diagnosticsReady(2, 'mobile'), isTrue);

    await network(3, 'wlan0');
    await groups(1, 'test');
    await selection(3, 'test');
    expect(selected(), 'test');
    expect(diagnosticsReady(3, 'test'), isFalse);
    await groups(3, 'test');
    expect(diagnosticsReady(3, 'test'), isTrue);
    expect(runtime.startCalls, 0);
    expect(runtime.stopCalls, 0);
  });

  for (final arrivalOrder in [null, 'network first', 'groups first']) {
    testWidgets(
      arrivalOrder == null
          ? 'stop starts without a preflight and ignores late running events'
          : 'first ping starts immediately once ready ($arrivalOrder)',
      (tester) async {
        final state = AppSettingsController()
            .toState(
              onboardingCompleted: true,
              acceptedLegalVersion: '0.2.1',
              acceptedLegalAtMillis: 1,
              activeProfileId: _subscription.id,
              selectedProxyTag: 'test',
            )
            .copyWith(
              localeCode: 'en',
              autoConnectOnLaunch: false,
              autoCheckServers: false,
              autoCheckNoticeAcknowledged: true,
              hwidDefaultNoticeShown: true,
            );
        final container = ProviderContainer(
          overrides: [singboxRuntimeProvider.overrideWithValue(runtime)],
        );
        addTearDown(() async {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump(const Duration(seconds: 16));
          container.dispose();
        });
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MeowClient(store: MemoryAppSettingsStore(state)),
          ),
        );
        await tester.pumpAndSettle();
        container
            .read(subscriptionCatalogProvider.notifier)
            .replace(
              subscriptions: [_subscription],
              activeProfileId: _subscription.id,
              selectedProxyTag: 'test',
            );
        await tester.pumpAndSettle();
        expect(
          tester.widget<HomePage>(find.byType(HomePage)).state.connected,
          isTrue,
        );

        if (arrivalOrder != null) {
          runtime.stateRevision++;
          runtime.controller.add({'type': 'state', ...runtime.snapshot()});
          await tester.pump(const Duration(milliseconds: 16));
          final groupsFirst = arrivalOrder == 'groups first';
          final generation = groupsFirst ? 2 : 1;
          final networkEvent = {
            'type': 'network',
            'reason': 'default_interface',
            'networkGeneration': generation,
            'interfaceName': groupsFirst ? 'rmnet0' : 'wlan0',
            'interfaceIndex': generation,
          };
          final groupsEvent = {
            'type': 'groups',
            'runtimeGeneration': 1,
            'networkGeneration': generation,
            'groups': [
              {
                'tag': 'select',
                'selected': 'test',
                'items': [
                  {'tag': 'test', 'type': 'socks'},
                ],
              },
            ],
          };
          runtime.controller.add(groupsFirst ? groupsEvent : networkEvent);
          await tester.pump(const Duration(milliseconds: 16));
          expect(runtime.prepareStartupPingCalls, 0);
          runtime.controller.add(groupsFirst ? networkEvent : groupsEvent);
          await tester.pump(const Duration(milliseconds: 16));
          await tester.pump(const Duration(milliseconds: 16));
          expect(
            runtime.prepareStartupPingCalls,
            1,
            reason: AppLogStore.entries.value
                .map((entry) => '${entry.title}: ${entry.message}')
                .join('\n'),
          );
        } else {
          final statusGate = Completer<Map<String, dynamic>>();
          final stopGate = Completer<void>();
          runtime
            ..statusGate = statusGate
            ..stopGate = stopGate;
          final results = <bool>[];
          unawaited(
            container
                .read(vpnLifecycleCommandsProvider)
                .toggle(source: 'test.stop')
                .then(results.add),
          );
          await tester.pump(const Duration(milliseconds: 16));
          expect(
            runtime.stopCalls,
            1,
            reason: AppLogStore.entries.value
                .map((entry) => '${entry.title}: ${entry.message}')
                .join('\n'),
          );
          String connectionStatusLabel() => tester
              .widget<HomePage>(find.byType(HomePage))
              .connectionStatusLabel;
          expect(connectionStatusLabel(), 'Stopping VPN');

          runtime.stateRevision++;
          runtime.controller.add({'type': 'state', ...runtime.snapshot()});
          await tester.pump(const Duration(milliseconds: 16));
          expect(
            tester.widget<HomePage>(find.byType(HomePage)).state.connected,
            isFalse,
          );
          expect(connectionStatusLabel(), 'Stopping VPN');

          runtime.statusGate = null;
          statusGate.complete(runtime.snapshot());
          final statusCallsBeforeStopAck = runtime.statusCalls;
          stopGate.complete();
          await tester.pumpAndSettle();
          // The fake stream controller is created in setUp, outside the
          // widget clock. Let its subscription cancellation complete there.
          await tester.runAsync(() => Future<void>.delayed(Duration.zero));
          await tester.pumpAndSettle();
          expect(runtime.running, isFalse);
          expect(runtime.statusCalls, greaterThan(statusCallsBeforeStopAck));
          expect(
            results,
            [true],
            reason: AppLogStore.entries.value
                .map((entry) => '${entry.title}: ${entry.message}')
                .join('\n'),
          );
          expect(connectionStatusLabel(), isNot('Stopping VPN'));
          expect(runtime.startCalls, 0);
        }
      },
    );
  }

  for (final replayStoppedState in [false, true]) {
    testWidgets(
      replayStoppedState
          ? 'late stopped snapshot does not reset a newer manual connection'
          : 'notification stop routes the next single Connect to preparation, not Stop',
      (tester) async {
        final state = AppSettingsController()
            .toState(
              onboardingCompleted: true,
              acceptedLegalVersion: '0.2.1',
              acceptedLegalAtMillis: 1,
              activeProfileId: _subscription.id,
              selectedProxyTag: 'test',
            )
            .copyWith(
              localeCode: 'en',
              autoConnectOnLaunch: false,
              autoCheckServers: false,
              autoCheckNoticeAcknowledged: true,
              hwidDefaultNoticeShown: true,
            );
        final container = ProviderContainer(
          overrides: [singboxRuntimeProvider.overrideWithValue(runtime)],
        );
        addTearDown(() async {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump(const Duration(seconds: 16));
          container.dispose();
        });
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MeowClient(store: MemoryAppSettingsStore(state)),
          ),
        );
        await tester.pumpAndSettle();
        container
            .read(subscriptionCatalogProvider.notifier)
            .replace(
              subscriptions: [_subscription],
              activeProfileId: _subscription.id,
              selectedProxyTag: 'test',
            );
        await tester.pumpAndSettle();
        expect(
          tester.widget<HomePage>(find.byType(HomePage)).state.connected,
          isTrue,
        );
        runtime.stopFromNotification();
        await tester.pumpAndSettle();
        expect(
          tester.widget<HomePage>(find.byType(HomePage)).state.connected,
          isFalse,
        );
        final stoppedSnapshot = runtime.snapshot();
        if (replayStoppedState) runtime.prepareGate = Completer<bool>();
        final toggling = container
            .read(vpnLifecycleCommandsProvider)
            .toggle(source: 'test.single_connect');
        if (replayStoppedState) {
          await tester.pump();
          await tester.pump();
          expect(runtime.prepareCalls, 1);
          expect(
            tester.widget<HomePage>(find.byType(HomePage)).state.connecting,
            isTrue,
          );
          runtime.controller.add({'type': 'state', ...stoppedSnapshot});
          await tester.pump();
          expect(
            tester.widget<HomePage>(find.byType(HomePage)).state.connecting,
            isTrue,
          );
          runtime.prepareGate!.complete(false);
        }
        await toggling;
        await tester.pumpAndSettle();
        expect(
          runtime.stopCalls,
          0,
          reason: 'first Connect must not issue a redundant Stop',
        );
        expect(
          runtime.prepareCalls,
          1,
          reason: AppLogStore.entries.value
              .map((entry) => '${entry.title}: ${entry.message}')
              .join('\n'),
        );
        await tester.pumpAndSettle();
        expect(
          tester.widget<HomePage>(find.byType(HomePage)).state.connected,
          isFalse,
        );
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(seconds: 16));
        expect(tester.takeException(), isNull);
      },
    );
  }
}
