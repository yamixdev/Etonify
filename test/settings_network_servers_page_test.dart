import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:meow_client/app/providers/vpn_runtime_state_provider.dart';
import 'package:meow_client/features/settings/settings_network_servers_page.dart';
import 'package:meow_client/l10n/app_localizations.dart';
import 'package:meow_client/models/subscription.dart';
import 'package:meow_client/singbox/singbox_api.g.dart';
import 'package:meow_client/widgets/country_flag_badge.dart';

Widget _settingsApp(ProviderContainer container, {required Widget home}) {
  return UncontrolledProviderScope(
    container: container,
    child: MaterialApp(
      localizationsDelegates: appLocalizationsDelegates,
      home: home,
    ),
  );
}

void main() {
  testWidgets(
    'a new network restores an available Wi-Fi choice without a tap',
    (tester) async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final read = BasicMessageChannel<Object?>(
        'dev.flutter.pigeon.meow_client.NetworkServerHostApi.read',
        NetworkServerHostApi.pigeonChannelCodec,
      );
      messenger.setMockDecodedMessageHandler(
        read,
        (_) async => <Object?>[
          NetworkServerSettingsMessage(
            enabled: true,
            remember: false,
            wifiExceptionsEnabled: true,
            configuredWifi: 'wifi',
            configuredMobile: 'cell',
          ),
        ],
      );
      addTearDown(() => messenger.setMockDecodedMessageHandler(read, null));
      var wifiAvailable = false;
      var loads = 0;
      final container = ProviderContainer.test();
      final network = container.read(vpnRuntimeStateProvider.notifier);
      network.updateNetwork(generation: 1, usable: true);
      await tester.pumpWidget(
        _settingsApp(
          container,
          home: SettingsNetworkServersPage(
            loadProfile: () async {
              loads++;
              return Subscription(
                id: 'profile',
                name: 'Test',
                url: '',
                outbounds: [
                  if (wifiAvailable)
                    const Outbound(
                      tag: 'wifi',
                      name: 'Home',
                      config: {'type': 'vless', 'server': 'wifi.test'},
                    ),
                  const Outbound(
                    tag: 'cell',
                    name: 'Mobile relay',
                    config: {'type': 'vless', 'server': 'cell.test'},
                  ),
                ],
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Server unavailable'), findsOneWidget);
      network.updateNetwork(generation: 2, usable: false);
      await tester.pumpAndSettle();
      expect(loads, 1);
      wifiAvailable = true;
      network.updateNetwork(generation: 3, usable: true);
      await tester.pumpAndSettle();
      expect(find.text('Home'), findsOneWidget);
      expect(find.text('Mobile relay'), findsOneWidget);
      expect(find.text('Server unavailable'), findsNothing);
      expect(loads, 2);
    },
  );

  testWidgets('saves group and member choices independently for each network', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(393, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    String? wifi = 'wifi-proxy';
    String? mobile = 'invalid-member';
    final writes = <(String, Object?)>[];
    var enabled = false;
    var remember = false;
    var wifiExceptionsEnabled = false;
    void mock(String method, void Function(List<Object?> arguments) handle) {
      final channel = BasicMessageChannel<Object?>(
        'dev.flutter.pigeon.meow_client.NetworkServerHostApi.$method',
        NetworkServerHostApi.pigeonChannelCodec,
      );
      messenger.setMockDecodedMessageHandler(channel, (message) async {
        final arguments = message! as List<Object?>;
        expect(arguments.first, 'profile');
        handle(arguments);
        return <Object?>[
          NetworkServerSettingsMessage(
            enabled: enabled,
            remember: remember,
            wifiExceptionsEnabled: wifiExceptionsEnabled,
            configuredWifi: wifi,
            configuredMobile: mobile,
          ),
        ];
      });
      addTearDown(() => messenger.setMockDecodedMessageHandler(channel, null));
    }

    var reads = 0;
    mock('read', (_) => reads++);
    mock('setEnabled', (arguments) {
      enabled = arguments[1]! as bool;
      writes.add(('enabled', enabled));
    });
    mock('setRemember', (arguments) {
      remember = arguments[1]! as bool;
      writes.add(('remember', remember));
    });
    mock('setWifiExceptionsEnabled', (arguments) {
      wifiExceptionsEnabled = arguments[1]! as bool;
      writes.add(('wifiExceptions', wifiExceptionsEnabled));
    });
    mock('setConfigured', (arguments) {
      final tag = arguments[2] as String?;
      switch (arguments[1]! as NetworkServerKind) {
        case NetworkServerKind.wifi:
          wifi = tag;
          writes.add(('wifi', tag));
        case NetworkServerKind.mobile:
          mobile = tag;
          writes.add(('mobile', tag));
      }
    });

    final container = ProviderContainer.test();
    final network = container.read(vpnRuntimeStateProvider.notifier);
    await tester.pumpWidget(
      _settingsApp(
        container,
        home: SettingsNetworkServersPage(
          loadProfile: () async => const Subscription(
            id: 'profile',
            name: 'Test profile',
            url: '',
            groups: [
              SubscriptionGroup(
                tag: 'provider-root',
                name: 'Provider selector',
                type: 'selector',
                outboundTags: ['wifi-proxy', 'mobile-proxy', 'extra', 'solo'],
                config: {
                  '_provider_root': true,
                  'outbounds': [
                    'wifi-proxy',
                    'travel-group',
                    'backup-group',
                    'mobile-proxy',
                    'solo',
                  ],
                },
              ),
              SubscriptionGroup(
                tag: 'travel-group',
                name: 'LTE - Sweden',
                outboundTags: [
                  'mobile-proxy',
                  'extra',
                  'excluded',
                  'unsupported',
                  'invalid-member',
                  'incompatible-member',
                ],
              ),
              SubscriptionGroup(
                tag: 'backup-group',
                name: 'Backup pool',
                outboundTags: ['extra'],
              ),
            ],
            outbounds: [
              Outbound(
                tag: 'wifi-proxy',
                name: 'Home server',
                config: {'type': 'vless', 'server': 'example.test'},
              ),
              Outbound(
                tag: 'mobile-proxy',
                name: 'cand-07',
                config: {'type': 'vless', 'server': 'example.test'},
              ),
              Outbound(
                tag: 'extra',
                name: 'Provider node B',
                config: {
                  'type': 'trojan',
                  'server': '0.0.0.0',
                  'tls': {'server_name': 'other.test'},
                },
              ),
              Outbound(
                tag: 'excluded',
                name: 'Excluded member',
                config: {
                  'type': 'vless',
                  'server': 'excluded.test',
                  '_excluded_by_user': true,
                },
              ),
              Outbound(
                tag: 'unsupported',
                name: 'Unsupported member',
                config: {'type': 'wireguard', 'server': 'unsupported.test'},
              ),
              Outbound(
                tag: 'invalid-member',
                name: 'Invalid address member',
                config: {'type': 'trojan', 'server': 'admin'},
              ),
              Outbound(
                tag: 'incompatible-member',
                name: 'Incompatible member',
                config: {
                  'type': 'vless',
                  'server': 'fragment.test',
                  'xray_fragment': <String, dynamic>{},
                },
              ),
              Outbound(
                tag: 'solo',
                name: 'cand-99',
                config: {'type': 'vless', 'server': 'solo.test'},
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Server unavailable'), findsOneWidget);

    final wifiExceptions = find.widgetWithText(
      SwitchListTile,
      'Wi-Fi exceptions',
    );
    expect(tester.widget<SwitchListTile>(wifiExceptions).onChanged, isNull);
    await tester.tap(find.text('Switch by network type'));
    await tester.pumpAndSettle();
    await tester.tap(wifiExceptions);
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(wifiExceptions).value, isTrue);
    await tester.ensureVisible(
      find.byKey(const ValueKey('network-servers-mobile')),
    );
    await tester.tap(find.byKey(const ValueKey('network-servers-mobile')));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<ListTile>(
            find.widgetWithText(ListTile, 'Keep current server'),
          )
          .selected,
      isFalse,
    );
    expect(find.text('cand-07'), findsNothing);
    expect(find.text('Provider node B'), findsNothing);
    expect(find.text('cand-99'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'Швеция');
    await tester.pumpAndSettle();
    expect(find.text('Home server'), findsNothing);
    expect(find.text('cand-99'), findsNothing);
    expect(
      tester
          .widget<CountryFlagBadge>(find.byType(CountryFlagBadge))
          .countryCode,
      'SE',
    );
    // A handover while the picker is open must not race the user's choice.
    network.updateNetwork(generation: 2, usable: true);
    network.updateNetwork(generation: 3, usable: true);
    await tester.pumpAndSettle();
    expect(reads, 1);
    await tester.tap(find.text('LTE - Sweden'));
    await tester.pumpAndSettle();
    expect(reads, 2);
    await tester.tap(find.text('Remember manual selection'));
    await tester.pumpAndSettle();

    expect(find.text('Home server'), findsOneWidget);
    expect(find.text('LTE - Sweden'), findsOneWidget);
    expect(writes, [
      ('enabled', true),
      ('wifiExceptions', true),
      ('mobile', 'travel-group'),
      ('remember', true),
    ]);

    await tester.tap(find.byKey(const ValueKey('network-servers-mobile')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Keep current server'));
    await tester.pumpAndSettle();
    expect(writes.last, ('mobile', null));
    expect(find.text('Home server'), findsOneWidget);
    expect(find.text('LTE - Sweden'), findsNothing);

    final mobileTile = find.byKey(const ValueKey('network-servers-mobile'));
    final wifiTile = find.byKey(const ValueKey('network-servers-wifi'));
    final members = find.byKey(
      const ValueKey('network-server-members-travel-group'),
    );
    final writeCountBeforeExpansion = writes.length;
    await tester.tap(mobileTile);
    await tester.pumpAndSettle();
    await tester.tap(members);
    await tester.pumpAndSettle();
    expect(find.text('cand-07'), findsOneWidget);
    expect(find.text('Provider node B'), findsOneWidget);
    expect(find.text('TROJAN · other.test'), findsOneWidget);
    expect(find.text('Excluded member'), findsNothing);
    expect(find.text('Unsupported member'), findsNothing);
    expect(find.text('Invalid address member'), findsNothing);
    expect(find.text('Incompatible member'), findsNothing);
    expect(writes, hasLength(writeCountBeforeExpansion));

    await tester.tap(members);
    await tester.pumpAndSettle();
    expect(find.text('Provider node B'), findsNothing);
    await tester.enterText(find.byType(TextField), 'other.test');
    await tester.pumpAndSettle();
    expect(find.text('LTE - Sweden'), findsOneWidget);
    expect(find.text('Backup pool'), findsOneWidget);
    expect(find.text('cand-07'), findsNothing);
    expect(find.text('Provider node B'), findsNWidgets(2));
    await tester.tap(find.text('Provider node B').first);
    await tester.pumpAndSettle();
    expect(writes.last, ('mobile', 'extra'));
    expect(
      find.descendant(of: mobileTile, matching: find.text('Provider node B')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: wifiTile, matching: find.text('Home server')),
      findsOneWidget,
    );

    await tester.tap(wifiTile);
    await tester.pumpAndSettle();
    await tester.tap(members);
    await tester.pumpAndSettle();
    await tester.tap(find.text('cand-07'));
    await tester.pumpAndSettle();
    expect(writes.last, ('wifi', 'mobile-proxy'));
    expect(
      find.descendant(of: mobileTile, matching: find.text('Provider node B')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: wifiTile, matching: find.text('cand-07')),
      findsOneWidget,
    );

    await tester.tap(wifiTile);
    await tester.pumpAndSettle();
    expect(find.text('cand-07'), findsOneWidget);
    final selectedMember = tester.widget<ListTile>(
      find.widgetWithText(ListTile, 'cand-07'),
    );
    expect(selectedMember.selected, isTrue);

    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(mobileTile);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'other.test');
    await tester.pumpAndSettle();
    expect(find.text('Provider node B'), findsNWidgets(2));
    expect(
      tester
          .widgetList<ListTile>(
            find.widgetWithText(ListTile, 'Provider node B'),
          )
          .where((tile) => tile.selected),
      hasLength(1),
    );
  });
}
